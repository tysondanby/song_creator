# gui/songstudio.jl — Song Studio API routes (project folder, element library, AI generation).
# Included by server.jl after `using SynthEngine…`; adds routes under /api/ss/.

include(joinpath(@__DIR__, "projectdir.jl"))
using .ProjectDir
include(joinpath(@__DIR__, "generation.jl"))

const SS_FOLDER = Ref{Union{Nothing,ProjectFolder}}(nothing)
const LAST_REQUEST = Ref(time())
const MAX_BODY = 5_000_000

function need_folder()
    pf = SS_FOLDER[]
    pf === nothing && throw(ArgumentError("Open or create a project folder first."))
    return pf
end

bad_request(msg; status=400) = error_response(msg; status=status)
parse_body(req) = (length(req.body) > MAX_BODY ? throw(ArgumentError("request too large")) : body_json(req))

function folder_info(pf)
    pf === nothing ? nothing : Dict("root" => pf.root, "name" => pf.name)
end

function ss_state(req)
    s = load_settings()
    return json_response(Dict("settings" => s, "folder" => folder_info(SS_FOLDER[]), "mock" => get(ENV, "SONGSTUDIO_MOCK", "") == "1",
                              "kinds" => [Dict("kind" => k, "description" => KIND_DESCRIPTIONS[k], "dir" => SE.KIND_DIRS[k]) for k in SE.ELEMENT_KINDS],
                              "presets" => [Dict("key" => k, "name" => PRESETS[k].name, "percussion" => PRESETS[k].is_percussion) for k in sort(collect(keys(PRESETS)))]))
end

function ss_settings(req)
    s = merge(load_settings(), parse_body(req))
    s["n_outputs"] = clamp(Int(get(s, "n_outputs", 3)), 2, 5)
    save_settings(s)
    return json_response(load_settings())
end

function ss_test_llm(req)
    p = provider_from_settings(merge(load_settings(), parse_body(req)))
    ok, msg = test_provider(p)
    return json_response(Dict("ok" => ok, "message" => msg, "provider" => provider_name(p)))
end

function ss_browse(req)
    return json_response(list_dir(get(query(req), "path", "")))
end

function ss_folder_open(req)
    b = parse_body(req)
    path = string(get(b, "path", ""))
    isempty(strip(path)) && return bad_request("Enter a folder path.")
    pf = open_folder(path; create=Bool(get(b, "create", false)), name=get(b, "name", nothing))
    SS_FOLDER[] = pf
    s = load_settings()
    s["last_folder"] = pf.root
    s["recent"] = first(unique([pf.root; string.(get(s, "recent", []))]), 8)
    save_settings(s)
    return json_response(Dict("folder" => folder_info(pf), "library" => scan_library!(pf)))
end

ss_library(req) = json_response(Dict("library" => scan_library!(need_folder())))

function ss_element(req)
    pf = need_folder()
    el = get_element(pf, get(query(req), "id", ""))
    el === nothing && return bad_request("no such element"; status=404)
    return json_response(el)
end

function ss_context_upload(req)
    pf = need_folder()
    length(req.body) > MAX_BODY && return bad_request("file too large")
    id = import_element!(pf, String(req.body))
    el = get_element(pf, id)
    return json_response(Dict("id" => id, "name" => el["name"], "kind" => el["kind"], "library" => scan_library!(pf)))
end

function ss_generate(req)
    pf = need_folder()
    b = parse_body(req)
    kind = string(get(b, "kind", ""))
    kind in SE.ELEMENT_KINDS || return bad_request("Unknown element type.")
    style = string(get(b, "style", ""))
    isempty(strip(style)) && return bad_request("Write a style prompt first.")
    n = clamp(Int(get(b, "n", 3)), 2, 5)
    ids = [string(i) for i in get(b, "context_ids", [])]
    lib = library_lookup(pf)
    ctx = Dict{String,Any}[]
    for i in ids
        el = lib(i)
        el === nothing && return bad_request("Context element $i is not in the project.")
        push!(ctx, el)
    end
    kind == "variation" && isempty(ctx) && return bad_request("A variation needs a context element to vary.")
    kind == "song" && isempty(ctx) && return bad_request("A song is built from existing verses/choruses: add them as context.")
    roles = Dict{String,String}(string(k) => string(v) for (k, v) in get(b, "roles", Dict()))
    opts = get(b, "options", Dict())
    defaults = Dict{String,Any}()
    for (k, dk) in (("bpm", "bpm"), ("meter_num", "meter_num"), ("meter_den", "meter_den"))
        get(opts, k, nothing) isa Real && (defaults[dk] = opts[k])
    end
    for k in ("key", "mode", "bars", "instrument_hints")
        v = get(opts, k, nothing)
        v === nothing || v == "" || v == [] || (defaults[k] = v)
    end
    s = load_settings()
    provider = provider_from_settings(s)
    r = GenRequest(kind, n, style, ctx, roles, Dict(i => pf.index[i] for i in ids), defaults, model_name_of(provider), provider_name(provider))
    job = start_job!(pf, provider, r)
    return json_response(Dict("job" => job.id))
end

function ss_generate_status(req)
    job = get_job(get(query(req), "job", ""))
    job === nothing && return bad_request("unknown job"; status=404)
    st = job_status(job)
    for c in st["candidates"]                    # keep the poll light: summary only; the element comes via ?id=
        c["summary"] = SE.summarize_element(c["element"]; max_notes=0)
        c["note_count"] = sum(length(g[3]) for g in SE.note_groups(c["element"]); init=0)
    end
    return json_response(st)
end

function ss_generate_cancel(req)
    job = get_job(string(get(parse_body(req), "job", "")))
    job === nothing || (job.cancelled = true)
    return json_response(Dict("ok" => true))
end

function wav_response(path, req)
    data = read(path)
    headers = ["Content-Type" => "audio/wav", "Accept-Ranges" => "bytes", "Cache-Control" => "no-store"]
    rng = HTTP.header(req, "Range", "")
    m = match(r"bytes=(\d*)-(\d*)", rng)
    if m !== nothing && !isempty(m.captures[1] * m.captures[2])
        n = length(data)
        a = isempty(m.captures[1]) ? max(0, n - parse(Int, m.captures[2])) : parse(Int, m.captures[1])
        z = isempty(m.captures[2]) || isempty(m.captures[1]) ? n - 1 : min(parse(Int, m.captures[2]), n - 1)
        (a > z || a >= n) && return HTTP.Response(416, ["Content-Range" => "bytes */$n"])
        return HTTP.Response(206, [headers; "Content-Range" => "bytes $a-$z/$n"], data[a+1:z+1])
    end
    return HTTP.Response(200, headers, data)
end

function ss_preview(req)
    pf = need_folder()
    id = get(query(req), "id", "")
    occursin(r"^[A-Za-z0-9_\-]+$", id) || return bad_request("bad id")
    f = joinpath(pf.root, ".cache", "previews", id * ".wav")
    isfile(f) || return bad_request("no preview"; status=404)
    return wav_response(f, req)
end

"POST {job, candidate_id} → re-render a (truncated) candidate preview at full length."
function ss_render_full(req)
    pf = need_folder()
    b = parse_body(req)
    job = get_job(string(get(b, "job", "")))
    job === nothing && return bad_request("That generation has expired; generate again."; status=404)
    cid = string(get(b, "candidate_id", ""))
    occursin(r"^[A-Za-z0-9_\-]+$", cid) || return bad_request("bad id")
    el = lock(() -> get(job.elements, cid, nothing), job.lock)
    el === nothing && return bad_request("unknown candidate"; status=404)
    path = joinpath(pf.root, ".cache", "previews", cid * ".wav")
    full, trunc = render_preview(el, library_lookup(pf), path; limit=3600.0)
    return json_response(Dict("audio" => "/api/ss/preview?id=" * cid * "&v=" * string(time_ns()), "duration_s" => full, "truncated" => trunc))
end

function ss_save(req)
    pf = need_folder()
    b = parse_body(req)
    job = get_job(string(get(b, "job", "")))
    job === nothing && return bad_request("That generation has expired; generate again.", status=404)
    cid = string(get(b, "candidate_id", ""))
    el = lock(() -> get(job.elements, cid, nothing), job.lock)
    el === nothing && return bad_request("unknown candidate"; status=404)
    name = strip(string(get(b, "name", el["name"])))
    isempty(name) && return bad_request("Give it a name.")
    rel = save_new_element!(pf, el; name=name, embed=Bool(get(b, "embed", false)))
    saved = [x for x in scan_library!(pf) if x["path"] == rel][1]
    if Bool(get(b, "render_audio", false))
        render_saved_audio(pf, saved["id"])
    end
    return json_response(Dict("saved" => saved, "library" => scan_library!(pf)))
end

audio_rel(pf, id) = joinpath("audio", id * ".wav")

function render_saved_audio(pf, id)
    el = get_element(pf, id)
    path = joinpath(pf.root, audio_rel(pf, id))
    p = SE.compile_element(el, library_lookup(pf))
    L, R = lock(RENDER_LOCK) do
        SE.render_project(p)
    end
    SE.write_wav(path, L, R, Int(p.doc["sample_rate"]); bits=16)
    return path
end

"Full-length WAV of a saved element (cached in audio/; re-rendered if the element file is newer)."
function ss_element_audio(req)
    pf = need_folder()
    id = get(query(req), "id", "")
    el = get_element(pf, id)
    el === nothing && return bad_request("no such element"; status=404)
    path = joinpath(pf.root, audio_rel(pf, id))
    src = joinpath(pf.root, pf.index[id])
    (isfile(path) && mtime(path) >= mtime(src)) || render_saved_audio(pf, id)
    return wav_response(path, req)
end

function ss_element_delete(req)
    pf = need_folder()
    b = parse_body(req)
    id = string(get(b, "id", ""))
    try
        users = delete_element!(pf, id; force=Bool(get(b, "force", false)))
        rm(joinpath(pf.root, audio_rel(pf, id)); force=true)
        return json_response(Dict("deleted" => id, "was_used_by" => users, "library" => scan_library!(pf)))
    catch e
        e isa ArgumentError && return json_response(Dict("error" => e.msg, "needs_force" => true); status=409)
        e isa KeyError && return bad_request("no such element"; status=404)
        rethrow()
    end
end

function ss_element_rename(req)
    pf = need_folder()
    b = parse_body(req)
    rename_element!(pf, string(get(b, "id", "")), string(get(b, "name", "")))
    return json_response(Dict("library" => scan_library!(pf)))
end

"Compile a saved element into a studio project (gui/projects/<name>.json) for manual editing."
function ss_to_studio(req)
    pf = need_folder()
    id = string(get(parse_body(req), "id", ""))
    el = get_element(pf, id)
    el === nothing && return bad_request("no such element"; status=404)
    p = SE.compile_element(el, library_lookup(pf))
    name = "ss-" * slugify(string(el["name"]))
    save_project(p, joinpath(PROJECTS, name * ".json"))
    return json_response(Dict("project" => name))
end

function ss_quit(req)
    @async (sleep(0.4); exit(0))
    return json_response(Dict("ok" => true))
end

# user-input problems (ArgumentError) are 400s on the Song Studio routes
ss_guard(f) = req -> try
    f(req)
catch e
    e isa ArgumentError ? bad_request(e.msg) : rethrow()
end

const _SS_RAW = Dict(
    ("GET", "/api/ss/state") => ss_state, ("POST", "/api/ss/settings") => ss_settings, ("POST", "/api/ss/test_llm") => ss_test_llm,
    ("GET", "/api/ss/browse") => ss_browse, ("POST", "/api/ss/folder/open") => ss_folder_open, ("GET", "/api/ss/library") => ss_library,
    ("GET", "/api/ss/element") => ss_element, ("POST", "/api/ss/context/upload") => ss_context_upload,
    ("POST", "/api/ss/generate") => ss_generate, ("GET", "/api/ss/generate/status") => ss_generate_status,
    ("POST", "/api/ss/generate/cancel") => ss_generate_cancel, ("GET", "/api/ss/preview") => ss_preview, ("POST", "/api/ss/render_full") => ss_render_full,
    ("POST", "/api/ss/save") => ss_save, ("GET", "/api/ss/element/audio") => ss_element_audio,
    ("POST", "/api/ss/element/delete") => ss_element_delete, ("POST", "/api/ss/element/rename") => ss_element_rename,
    ("POST", "/api/ss/element/to_studio") => ss_to_studio, ("POST", "/api/quit") => ss_quit,
)

const SS_ROUTES = Dict(k => ss_guard(f) for (k, f) in _SS_RAW)
