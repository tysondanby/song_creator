# gui/generation.jl — AI generation of elements: prompt → LLM → validate/repair → render previews.
#
# Providers (no API key anywhere):
#   ClaudeCLI  `claude -p --model haiku --effort low …` (default)
#   LocalLLM   any OpenAI-compatible local server (Ollama, llama.cpp, LM Studio)
#   MockProvider  canned elements (tests / offline; SONGSTUDIO_MOCK=1)
#
# Requires projectdir.jl to be included first (uses ProjectFolder). Pure functions are separated from
# I/O so they can be tested without a network.

using SynthEngine, SynthEngine.Instruments, HTTP
using .ProjectDir
const SE = SynthEngine
const JSON = SE.JSON

const MAX_PROMPT_TOKENS = 60_000
const PREVIEW_SECONDS = 600.0      # previews longer than this are cut (use "Render full" for those)
const KIND_DESCRIPTIONS = Dict(
    "rhythm" => "a drum/percussion pattern (lanes of hits, one percussion instrument per lane)",
    "phrase" => "a melodic or bass line for exactly ONE pitched instrument",
    "harmony" => "a chord progression (chord symbols) played by one instrument, or explicit voices",
    "variation" => "a variation of the context phrase/rhythm/harmony, returned as a complete concrete body",
    "connective" => "short connective tissue (fill, riser, transition, intro, outro, bridge), several instruments allowed",
    "chorus" => "a chorus section: tracks of notes and/or layers referencing context elements",
    "verse" => "a verse section: tracks of notes and/or layers referencing context elements",
    "song" => "a full song: an ordered list of sections referencing context elements (verses, choruses, connectives)")

# ---------------------------------------------------------------------
# Providers
# ---------------------------------------------------------------------
abstract type LLMProvider end
struct ClaudeCLI <: LLMProvider
    model::String
    timeout::Float64
    effort::String
end
ClaudeCLI(model::AbstractString, timeout::Real) = ClaudeCLI(String(model), Float64(timeout), "low")
struct LocalLLM <: LLMProvider
    base_url::String
    model::String
    api_key::String
    timeout::Float64
end
struct MockProvider <: LLMProvider end

provider_name(::ClaudeCLI) = "claude_cli"
provider_name(::LocalLLM) = "local_llm"
provider_name(::MockProvider) = "mock"
model_name_of(p::ClaudeCLI) = string(p.model, " (", p.effort, ")")
model_name_of(p::LocalLLM) = p.model
model_name_of(::MockProvider) = "mock"
model_name_of(::LLMProvider) = "model"

"Provider from a settings dict (`SONGSTUDIO_MOCK=1` forces the mock)."
function provider_from_settings(s::AbstractDict)
    get(ENV, "SONGSTUDIO_MOCK", "") == "1" && return MockProvider()
    p = get(s, "provider", "claude_cli")
    p == "local_llm" && return LocalLLM(string(get(s, "base_url", "http://localhost:11434/v1")), string(get(s, "local_model", "")),
                                        get(ENV, "SONGSTUDIO_LOCAL_API_KEY", ""), 300.0)
    p == "mock" && return MockProvider()
    effort = string(get(s, "effort", "low"))
    effort in ("low", "medium", "high", "xhigh", "max") || (effort = "low")
    return ClaudeCLI(string(get(s, "model", "haiku")), effort in ("high", "xhigh", "max") ? 600.0 : 300.0, effort)
end

"Result of one LLM call: parsed JSON object + usage info."
struct LLMReply
    object::Any
    usage::Dict{String,Any}
end

strip_fences(s::AbstractString) = (m = match(r"```(?:json)?\s*(.*?)```"s, s); m === nothing ? String(strip(s)) : String(strip(m.captures[1])))

"Parse model text into JSON (tolerates code fences and leading/trailing chatter)."
function parse_model_json(text::AbstractString)
    t = strip_fences(text)
    try
        return JSON.parse(t; dicttype=Dict{String,Any})
    catch
    end
    i, j = findfirst('{', t), findlast('}', t)
    (i === nothing || j === nothing || j <= i) && throw(ArgumentError("model did not return JSON"))
    return JSON.parse(t[i:j]; dicttype=Dict{String,Any})
end

function _run_with_timeout(cmd::Cmd, input::AbstractString, timeout::Real)
    out, err = IOBuffer(), IOBuffer()
    proc = run(pipeline(cmd; stdin=IOBuffer(input), stdout=out, stderr=err); wait=false)
    t0 = time()
    while process_running(proc)
        if time() - t0 > timeout
            kill(proc)
            throw(ErrorException("the model took longer than $(round(Int, timeout)) s"))
        end
        sleep(0.1)
    end
    success(proc) || throw(ErrorException("claude exited with an error: " * first(String(take!(err)), 400)))
    return String(take!(out))
end

function complete(p::ClaudeCLI, system::AbstractString, user::AbstractString, schema::AbstractDict)
    Sys.which("claude") === nothing && throw(ErrorException("The `claude` CLI was not found on PATH. Install Claude Code, or choose a local LLM in Settings."))
    args = ["claude", "-p", "--model", p.model, "--effort", p.effort, "--tools", "", "--no-session-persistence",
            "--disable-slash-commands", "--output-format", "json", "--json-schema", JSON.json(schema),
            "--append-system-prompt", system]
    cmd = Cmd(Cmd(args); dir=tempdir())          # run outside the repo so no project instructions are loaded
    raw = _run_with_timeout(cmd, user, p.timeout)
    env = JSON.parse(raw; dicttype=Dict{String,Any})
    get(env, "is_error", false) === true && throw(ErrorException("claude: " * string(get(env, "result", "unknown error"))))
    obj = get(env, "structured_output", nothing)
    obj === nothing && (obj = parse_model_json(string(get(env, "result", ""))))
    u = get(env, "usage", Dict())
    return LLMReply(obj, Dict{String,Any}("cost_usd" => get(env, "total_cost_usd", nothing),
                                          "input_tokens" => get(u, "input_tokens", 0) + get(u, "cache_creation_input_tokens", 0) + get(u, "cache_read_input_tokens", 0),
                                          "output_tokens" => get(u, "output_tokens", 0)))
end

function complete(p::LocalLLM, system::AbstractString, user::AbstractString, schema::AbstractDict)
    isempty(p.model) && throw(ErrorException("Choose a local model name in Settings."))
    headers = ["Content-Type" => "application/json"]
    isempty(p.api_key) || push!(headers, "Authorization" => "Bearer " * p.api_key)
    msgs = [Dict("role" => "system", "content" => system * "\nReply with ONLY a JSON object matching the schema."),
            Dict("role" => "user", "content" => user)]
    body(rf) = JSON.json(Dict("model" => p.model, "messages" => msgs, "temperature" => 0.9, "stream" => false, "response_format" => rf))
    url = rstrip(p.base_url, '/') * "/chat/completions"
    r = try
        HTTP.post(url, headers, body(Dict("type" => "json_schema", "json_schema" => Dict("name" => "elements", "schema" => schema)));
                  readtimeout=p.timeout, status_exception=false)
    catch e
        throw(ErrorException("could not reach the local LLM at $(p.base_url): " * sprint(showerror, e)))
    end
    if r.status >= 400      # servers without json_schema support
        r = HTTP.post(url, headers, body(Dict("type" => "json_object")); readtimeout=p.timeout, status_exception=false)
    end
    r.status >= 400 && throw(ErrorException("local LLM error $(r.status): " * first(String(r.body), 300)))
    j = JSON.parse(String(r.body); dicttype=Dict{String,Any})
    obj = parse_model_json(string(j["choices"][1]["message"]["content"]))
    obj isa AbstractVector && (obj = Dict{String,Any}("candidates" => obj))
    u = get(j, "usage", Dict())
    return LLMReply(obj, Dict{String,Any}("cost_usd" => nothing, "input_tokens" => get(u, "prompt_tokens", 0), "output_tokens" => get(u, "completion_tokens", 0)))
end

"Quick connectivity check → (ok, message)."
function test_provider(p::ClaudeCLI)
    Sys.which("claude") === nothing && return (false, "The `claude` CLI was not found on PATH.")
    try
        r = complete(p, "You reply with JSON.", "Return {\"ok\": true}.", Dict("type" => "object", "properties" => Dict("ok" => Dict("type" => "boolean")), "required" => ["ok"]))
        return (true, "Claude CLI works (model $(p.model), effort $(p.effort))" * (r.usage["cost_usd"] === nothing ? "" : ", cost \$$(round(r.usage["cost_usd"]; digits=4))"))
    catch e
        return (false, sprint(showerror, e))
    end
end
function test_provider(p::LocalLLM)
    try
        r = HTTP.get(rstrip(p.base_url, '/') * "/models"; readtimeout=10, status_exception=false)
        r.status == 200 || return (false, "server answered $(r.status)")
        ids = [string(m["id"]) for m in JSON.parse(String(r.body); dicttype=Dict{String,Any})["data"]]
        return (true, "reachable; models: " * join(first(ids, 8), ", "))
    catch e
        return (false, sprint(showerror, e))
    end
end
test_provider(::MockProvider) = (true, "mock provider")

# ---------------------------------------------------------------------
# Prompt & schema
# ---------------------------------------------------------------------
"Instrument catalogue lines for the system prompt."
function instrument_catalogue()
    lines = String[]
    for k in sort(collect(keys(PRESETS)))
        inst = PRESETS[k]
        profs = SE.profile_names(inst)
        push!(lines, string("- ", k, " — ", inst.name, inst.is_percussion ? " [percussion]" : string(" [pitched, register ≈ MIDI ", round(Int, SE.fparam(inst.params, :ref_midi, 60.0)), "]"),
                            isempty(profs) ? "" : string("; profiles: ", join(profs, ","))))
    end
    return join(lines, "\n")
end

const NOTE_SCHEMA = Dict("type" => "object", "properties" => Dict("t" => Dict("type" => "number"), "d" => Dict("type" => "number"),
                         "p" => Dict("type" => ["string", "number"]), "v" => Dict("type" => "number")), "required" => ["t", "d"])
_arr(x) = Dict("type" => "array", "items" => x)
_obj(props, req=String[]) = isempty(req) ? Dict("type" => "object", "properties" => props) : Dict("type" => "object", "properties" => props, "required" => req)
const _STR = Dict("type" => "string")
const _NUM = Dict("type" => "number")
_track() = _obj(Dict("instrument" => _STR, "notes" => _arr(NOTE_SCHEMA)), ["instrument", "notes"])
_layer() = _obj(Dict("ref" => _STR, "offset" => _NUM, "transpose" => _NUM), ["ref"])

"JSON Schema of the body of each kind."
function body_schema(kind::AbstractString)
    kind == "rhythm" && return _obj(Dict("lanes" => _arr(_obj(Dict("instrument" => _STR, "hits" => _arr(NOTE_SCHEMA)), ["instrument", "hits"]))), ["lanes"])
    kind == "phrase" && return _obj(Dict("instrument" => _STR, "profile" => _STR, "notes" => _arr(NOTE_SCHEMA)), ["instrument", "notes"])
    kind == "harmony" && return _obj(Dict("instrument" => _STR, "progression" => _arr(_obj(Dict("t" => _NUM, "d" => _NUM, "chord" => _STR), ["t", "d", "chord"]))), ["progression"])
    kind == "variation" && return _obj(Dict("base" => _obj(Dict("ref" => _STR), ["ref"]), "transform" => _STR, "result_kind" => _STR,
                                            "result" => Dict("type" => "object")), ["base", "result_kind", "result"])
    kind == "connective" && return _obj(Dict("role" => _STR, "tracks" => _arr(_track())), ["tracks"])
    kind in ("chorus", "verse") && return _obj(Dict("bars" => _NUM, "tracks" => _arr(_track()), "layers" => _arr(_layer())))
    kind == "song" && return _obj(Dict("form" => _STR, "sections" => _arr(_obj(Dict("label" => _STR, "ref" => _STR, "repeat" => _NUM, "transpose" => _NUM), ["label", "ref"]))), ["sections"])
    throw(ArgumentError("unknown kind $kind"))
end

"Schema of the whole model reply: `{candidates: [N items]}`."
function reply_schema(kind::AbstractString, n::Integer)
    cand = _obj(Dict("name" => _STR, "bpm" => _NUM, "meter" => _arr(_NUM), "length_beats" => _NUM,
                     "key" => _obj(Dict("root" => _STR, "mode" => _STR)), "body" => body_schema(kind)), ["name", "body"])
    return Dict{String,Any}("type" => "object", "properties" => Dict("candidates" => merge(_arr(cand), Dict("minItems" => n, "maxItems" => n))), "required" => ["candidates"])
end

const BODY_HELP = Dict(
    "rhythm" => "body = {lanes:[{instrument:<percussion preset>, hits:[{t,d,v}]}]}. Hits need no pitch. Use hihat/ride for pulse, kick/snare for backbone.",
    "phrase" => "body = {instrument:<ONE pitched preset>, profile?:<profile name>, notes:[{t,d,p,v}]}. p is a note name like \"E3\" or a MIDI number.",
    "harmony" => "body = {instrument?:<pitched preset, default piano>, progression:[{t,d,chord}]} with chord symbols like Em, C, D, F#m7, Bbmaj7, Asus4, G5.",
    "variation" => "body = {base:{ref:<context id>}, transform:<short word>, result_kind:<rhythm|phrase|harmony|connective>, result:<a COMPLETE body of that kind>}. Example for result_kind phrase: result = {\"instrument\":\"electric_bass\",\"notes\":[{\"t\":0,\"d\":1,\"p\":\"E2\",\"v\":0.8}]}; for rhythm: {\"lanes\":[{\"instrument\":\"kick_drum\",\"hits\":[{\"t\":0,\"d\":0.25,\"v\":0.9}]}]}. result has ONLY the body fields (no id/name/timing/parts).",
    "connective" => "body = {role:fill|riser|transition|intro|outro|bridge, tracks:[{instrument, notes:[{t,d,p,v}]}]}. Keep it short (≤ 8 bars). Use several instruments (e.g. drums plus bass/harmony/lead) unless the style asks otherwise.",
    "chorus" => "body = {bars, tracks:[{instrument, notes}], layers:[{ref:<context id>, offset?, transpose?}]}. Write a FULL ARRANGEMENT: layer the context elements AND add your own tracks so that drums/percussion, bass, harmony/chords and a lead or counter-melody are all present (use different instrument keys per track). Never return only drums or only one instrument.",
    "verse" => "body = {bars, tracks:[{instrument, notes}], layers:[{ref:<context id>, offset?, transpose?}]}. Write a FULL ARRANGEMENT: layer the context elements AND add your own tracks so that drums/percussion, bass, harmony/chords and a lead or counter-melody are all present (use different instrument keys per track). Never return only drums or only one instrument.",
    "song" => "body = {form, sections:[{label, ref:<context id of a verse/chorus/connective/…>, repeat?, transpose?}]}. Build the song ONLY from the context elements.")

function build_system_prompt(kind::AbstractString, n::Integer)
    return """
You are the composition engine of a software synthesizer. You output musical elements as JSON; the program validates and renders them.

TASK: create $n DISTINCT candidate element(s) of kind "$kind": $(KIND_DESCRIPTIONS[kind]).
Return exactly $n candidates in {"candidates":[…]}. Make them meaningfully different from each other (rhythm, contour, register, density).

Each candidate: {name, bpm, meter:[num,den], length_beats, key:{root,mode}, body}.
- $(BODY_HELP[kind])
- Times t and durations d are in BEATS (a quarter note = 1 beat) from the element start; every note must start before length_beats.
- Velocity v is 0.1–1.0. Vary velocities for accents and phrasing; leave rests.
- length_beats should be a whole number of bars: bars × meter numerator (e.g. 4 bars of 7/4 = 28 beats; 4/4 → 4 beats per bar, 6/8 counts 6 beats of eighths → use meter [6,8] and length_beats = bars × 3).
- Stay in the key/mode and meter/tempo of any context elements unless the style prompt says otherwise. Keep notes inside each instrument's register.
- Use ONLY instrument keys from the catalogue below (exact spelling). Do not output audio, comments, or text outside the JSON.
- Keep each candidate under 400 notes.
- For sections (verse, chorus, connective): the result must sound like a whole band, not a single part. Include tracks for several instrument families (percussion, bass, chords/pad, melody) even when the context elements only contain drums.
- Context elements are shown in a COMPACT format (notes as [t,d,pitch,v] arrays). Your output must NOT use that format: every note is an object {"t":0,"d":1,"p":"E2","v":0.8}, and bodies follow the shapes above exactly.

INSTRUMENT CATALOGUE:
$(instrument_catalogue())
"""
end

"User prompt: style, project defaults, and compact context elements."
function build_user_prompt(kind::AbstractString, n::Integer, style::AbstractString, contexts::AbstractVector;
                           defaults::AbstractDict=Dict(), roles::AbstractDict=Dict(), feedback::AbstractString="")
    io = IOBuffer()
    println(io, "STYLE PROMPT:\n", isempty(strip(style)) ? "(none)" : strip(style), "\n")
    isempty(defaults) || println(io, "USER SETTINGS (use unless the style prompt overrides): ", JSON.json(defaults), "\n")
    if isempty(contexts)
        println(io, "CONTEXT: none.\n")
    else
        println(io, "CONTEXT ELEMENTS (reference them by id where the body allows `ref`):")
        for c in contexts
            role = get(roles, string(get(c, "id", "")), "")
            println(io, "- id=", c["id"], isempty(role) ? "" : "  (role: $role)")
            println(io, "  ", JSON.json(SE.summarize_element(c)))
        end
        println(io)
    end
    println(io, "Create $n candidate(s) of kind \"$kind\".")
    isempty(feedback) || println(io, "\n", feedback)
    return String(take!(io))
end

estimate_tokens(s::AbstractString) = ceil(Int, sizeof(s) / 3.5)

# ---------------------------------------------------------------------
# Mock provider
# ---------------------------------------------------------------------
function complete(::MockProvider, system::AbstractString, user::AbstractString, schema::AbstractDict)
    kind = match(r"of kind \"(\w+)\"", system).captures[1]
    n = schema["properties"]["candidates"]["minItems"]
    ids = [m.captures[1] for m in eachmatch(r"- id=(\S+)", user)]
    cands = Any[]
    for i in 1:n
        s = i - 1
        body = if kind == "rhythm"
            Dict("lanes" => Any[Dict("instrument" => "kick_drum", "hits" => Any[Dict("t" => 0.0, "d" => 0.25, "v" => 0.9), Dict("t" => 2.0 + 0.5s, "d" => 0.25, "v" => 0.8)]),
                                Dict("instrument" => "snare_drum", "hits" => Any[Dict("t" => 1.0, "d" => 0.25, "v" => 0.8), Dict("t" => 3.0, "d" => 0.25, "v" => 0.8)])])
        elseif kind == "phrase"
            Dict("instrument" => "electric_bass", "notes" => Any[Dict("t" => 0.0, "d" => 1.0, "p" => 40 + s, "v" => 0.8), Dict("t" => 1.0 + 0.5s, "d" => 1.0, "p" => 43 + s, "v" => 0.7), Dict("t" => 2.5, "d" => 1.5, "p" => 47, "v" => 0.8)])
        elseif kind == "harmony"
            Dict("instrument" => "piano", "progression" => Any[Dict("t" => 0, "d" => 2, "chord" => ["Em", "Am", "C", "G", "Dm"][i]), Dict("t" => 2, "d" => 2, "chord" => "D")])
        elseif kind == "variation"
            Dict("base" => Dict("ref" => isempty(ids) ? "none" : ids[1]), "transform" => "free", "result_kind" => "phrase",
                 "result" => Dict("instrument" => "electric_bass", "notes" => Any[Dict("t" => 0.0, "d" => 0.5, "p" => 40 + s), Dict("t" => 1.5, "d" => 1.0, "p" => 45)]))
        elseif kind == "connective"
            Dict("role" => "fill", "tracks" => Any[Dict("instrument" => "snare_drum", "notes" => Any[Dict("t" => 0.5 * j, "d" => 0.2 + 0.05s, "v" => 0.5 + 0.1 * j) for j in 0:3])])
        elseif kind in ("chorus", "verse")
            Dict("bars" => 1, "tracks" => Any[Dict("instrument" => "synth_pad", "notes" => Any[Dict("t" => 0.0, "d" => 4.0, "p" => 52 + s, "v" => 0.5)])],
                 "layers" => Any[Dict("ref" => id) for id in ids])
        else
            Dict("form" => "AB", "sections" => Any[Dict("label" => "Part $j", "ref" => id, "repeat" => i) for (j, id) in enumerate(ids)])
        end
        push!(cands, Dict("name" => "Mock $kind $i", "bpm" => 120, "meter" => [4, 4], "length_beats" => 4, "key" => Dict("root" => "E", "mode" => "aeolian"), "body" => body))
    end
    return LLMReply(Dict("candidates" => cands), Dict{String,Any}("cost_usd" => 0.0, "input_tokens" => 0, "output_tokens" => 0))
end

# ---------------------------------------------------------------------
# Candidate assembly
# ---------------------------------------------------------------------
function _timing_from(raw::AbstractDict, inherit::Union{Nothing,AbstractDict}, defaults::AbstractDict)
    bpm = get(raw, "bpm", nothing)
    meter = get(raw, "meter", nothing)
    base = inherit === nothing ? SE.default_timing(; bpm=get(defaults, "bpm", 120.0), num=get(defaults, "meter_num", 4), den=get(defaults, "meter_den", 4)) :
           JSON.parse(JSON.json(inherit); dicttype=Dict{String,Any})
    bpm isa Real && 20 <= bpm <= 400 && (base["tempo"] = Any[Dict{String,Any}("beat" => 0.0, "bpm" => Float64(bpm), "ramp" => false)])
    if meter isa AbstractVector && length(meter) == 2 && all(x -> x isa Real, meter) && meter[1] >= 1 && meter[2] in (1, 2, 4, 8, 16)
        base["meter"] = Any[Dict{String,Any}("bar" => 1, "num" => Int(meter[1]), "den" => Int(meter[2]))]
    end
    l = get(raw, "length_beats", nothing)
    base["length_beats"] = l isa Real && l > 0 ? Float64(l) : nothing
    return base
end

"""
Make a model-produced body tolerant: `[t,d,p,v]` note arrays become objects, a `parts` list (the
compact context format) becomes the real body fields.
"""
function normalize_body!(kind::AbstractString, body::AbstractDict)
    function note_obj(n)
        n isa AbstractVector || return n
        d = Dict{String,Any}("t" => n[1], "d" => n[2])
        length(n) >= 3 && n[3] !== nothing && (d["p"] = n[3])
        length(n) >= 4 && (d["v"] = n[4])
        return d
    end
    function fix!(x)
        if x isa AbstractDict
            for k in ("notes", "hits")
                haskey(x, k) && x[k] isa AbstractVector && (x[k] = Any[note_obj(n) for n in x[k]])
            end
            foreach(fix!, values(x))
        elseif x isa AbstractVector
            foreach(fix!, x)
        end
    end
    res = get(body, "result", nothing)
    if kind == "variation" && res isa AbstractDict && haskey(res, "parts") && !haskey(res, "notes") && !haskey(res, "lanes")
        parts = res["parts"]
        rk = string(get(body, "result_kind", "phrase"))
        newres = Dict{String,Any}()
        if rk == "rhythm"
            newres["lanes"] = Any[Dict{String,Any}("instrument" => p["instrument"], "hits" => get(p, "notes", [])) for p in parts]
        elseif rk == "phrase" && !isempty(parts)
            newres["instrument"] = parts[1]["instrument"]; newres["notes"] = get(parts[1], "notes", [])
        else
            newres["tracks"] = Any[Dict{String,Any}("instrument" => p["instrument"], "notes" => get(p, "notes", [])) for p in parts]
        end
        body["result"] = newres
    end
    fix!(body)
    return body
end

"Turn one raw model candidate into a validated element → (element, ok, errors, warnings)."
function assemble_candidate(kind::AbstractString, raw, req, lib)
    raw isa AbstractDict || return (nothing, false, ["candidate is not an object"], String[])
    body = get(raw, "body", nothing)
    body isa AbstractDict || return (nothing, false, ["candidate has no body object"], String[])
    ctx = req.contexts
    inherit = isempty(ctx) ? nothing : get(ctx[1], "timing", nothing)
    timing = _timing_from(raw, inherit, req.defaults)
    # a stored length from a context shouldn't leak into a candidate that declared none
    haskey(raw, "length_beats") || inherit === nothing || (timing["length_beats"] = nothing)
    key = get(raw, "key", nothing)
    key isa AbstractDict || (key = isempty(ctx) ? nothing : get(ctx[1], "key", nothing))
    el = SE.new_element(kind; name=string(get(raw, "name", "")), body=normalize_body!(kind, JSON.parse(JSON.json(body); dicttype=Dict{String,Any})),
                        timing=timing, key=key, style_prompt=req.style,
                        generated_by=Dict{String,Any}("model" => req.model, "provider" => req.provider, "context_ids" => [string(c["id"]) for c in ctx]),
                        context=Any[Dict{String,Any}("id" => string(c["id"]), "path" => get(req.paths, string(c["id"]), nothing),
                                                     "role" => get(req.roles, string(c["id"]), "reference"), "content_hash" => SE.content_hash(c)) for c in ctx])
    isempty(strip(string(el["name"]))) && (el["name"] = "")
    while lib(el["id"]) !== nothing
        el["id"] = SE.new_element_id(kind)
    end
    SE.repair_element!(el)
    ok, errs, warns = SE.validate_element(el, lib)
    return (el, ok, errs, warns)
end

# ---------------------------------------------------------------------
# Generation pipeline
# ---------------------------------------------------------------------
"Everything one generation needs (immutable request)."
struct GenRequest
    kind::String
    n::Int
    style::String
    contexts::Vector{Dict{String,Any}}
    roles::Dict{String,String}
    paths::Dict{String,String}
    defaults::Dict{String,Any}
    model::String
    provider::String
end

"""
    generate_elements(provider, req, lib; on_state) -> (accepted, dropped, usage)

Calls the LLM (at most twice: initial + one top-up/retry), repairs and validates each candidate,
removes exact duplicates. `accepted` is a vector of `(element, warnings)`; `dropped` of messages.
"""
function generate_elements(provider::LLMProvider, req::GenRequest, lib; on_state=(s, m) -> nothing, cancelled=() -> false)
    schema_for(k) = reply_schema(req.kind, k)
    system = build_system_prompt(req.kind, req.n)
    accepted = Tuple{Dict{String,Any},Vector{String}}[]
    dropped = String[]
    usage = Dict{String,Any}("cost_usd" => 0.0, "input_tokens" => 0, "output_tokens" => 0, "calls" => 0)
    seen = Set{String}()
    feedback = ""
    for attempt in 1:2
        need = req.n - length(accepted)
        need <= 0 && break
        cancelled() && throw(InterruptException())
        user = build_user_prompt(req.kind, need, req.style, req.contexts; defaults=req.defaults, roles=req.roles, feedback=feedback)
        estimate_tokens(system * user) > MAX_PROMPT_TOKENS &&
            throw(ArgumentError("The prompt is too large (≈$(estimate_tokens(system * user)) tokens). Remove some context elements."))
        on_state("calling", attempt == 1 ? "Asking $(model_name_of(provider))…" : "Asking for $need more…")
        reply = complete(provider, build_system_prompt(req.kind, need), user, schema_for(need))
        usage["calls"] += 1
        usage["input_tokens"] += get(reply.usage, "input_tokens", 0)
        usage["output_tokens"] += get(reply.usage, "output_tokens", 0)
        c = get(reply.usage, "cost_usd", nothing)
        c === nothing || (usage["cost_usd"] += c)
        raw = reply.object isa AbstractDict ? get(reply.object, "candidates", nothing) : reply.object
        raw isa AbstractVector || throw(ErrorException("The model did not return a candidates list."))
        on_state("validating", "Checking $(length(raw)) candidate(s)…")
        errors_for_feedback = String[]
        for r in first(raw, need + 2)
            el, ok, errs, warns = assemble_candidate(req.kind, r, req, lib)
            if !ok
                push!(dropped, "dropped one candidate: " * first(errs))
                append!(errors_for_feedback, first(errs, 3))
                continue
            end
            h = SE.content_hash(el)
            if h in seen
                push!(dropped, "dropped a duplicate candidate")
                continue
            end
            push!(seen, h)
            length(accepted) < req.n && push!(accepted, (el, warns))
        end
        isempty(errors_for_feedback) ||
            (feedback = "Your previous attempt had these problems; avoid them:\n- " * join(unique(errors_for_feedback), "\n- "))
    end
    return accepted, dropped, usage
end

# ---------------------------------------------------------------------
# Jobs (background generation + preview rendering)
# ---------------------------------------------------------------------
mutable struct Job
    id::String
    state::String                      # queued|calling|validating|rendering|done|error|cancelled
    message::String
    candidates::Vector{Dict{String,Any}}
    elements::Dict{String,Dict{String,Any}}   # candidate id → element (kept server-side until saved)
    usage::Dict{String,Any}
    dropped::Vector{String}
    cancelled::Bool
    lock::ReentrantLock
    fraction::Float64                  # overall progress 0…1, or -1 when unknown (waiting on the LLM)
end
Job() = Job(string(rand(UInt64); base=16), "queued", "", Dict{String,Any}[], Dict{String,Dict{String,Any}}(), Dict{String,Any}(), String[], false, ReentrantLock(), -1.0)

const JOBS = Dict{String,Job}()
const JOBS_LOCK = ReentrantLock()
const RENDER_LOCK = ReentrantLock()      # one preview render at a time (RAM); rendering is itself threaded

function job_set!(j::Job, state, msg)
    lock(j.lock) do
        j.state = state; j.message = msg
        j.fraction = state in ("calling", "queued") ? -1.0 : state == "validating" ? 0.3 : state == "done" ? 1.0 : j.fraction
    end
end

"Render an element to a preview WAV (≤ 60 s). Returns the duration of the full element in seconds."
function render_preview(el::AbstractDict, lib, path::AbstractString; progress=nothing, limit::Real=PREVIEW_SECONDS)
    p = SE.compile_element(el, lib)
    L, R = lock(RENDER_LOCK) do
        SE.render_project(p; progress=progress)
    end
    sr = Int(p.doc["sample_rate"])
    full = length(L) / sr
    nmax = round(Int, limit * sr)
    if length(L) > nmax
        L, R = L[1:nmax], R[1:nmax]
        fade = min(sr ÷ 4, nmax)
        w = range(1.0, 0.0; length=fade)
        L[end-fade+1:end] .*= w; R[end-fade+1:end] .*= w
    end
    SE.write_wav(path, L, R, sr; bits=16)
    return full, length(L) / sr < full
end

"Start a generation job in the background; returns the Job."
function start_job!(pf::ProjectFolder, provider::LLMProvider, req::GenRequest)
    job = Job()
    lock(JOBS_LOCK) do
        # keep the table small
        length(JOBS) > 20 && foreach(k -> delete!(JOBS, k), first(collect(keys(JOBS)), 10))
        JOBS[job.id] = job
    end
    lib = library_lookup(pf)
    Threads.@spawn try
        accepted, dropped, usage = generate_elements(provider, req, lib;
            on_state=(s, m) -> job_set!(job, s, m), cancelled=() -> job.cancelled)
        lock(job.lock) do
            job.usage = usage
            job.dropped = dropped
        end
        isempty(accepted) && throw(ErrorException("No valid candidates came back. " * join(unique(dropped), " ")))
        for (i, (el, warns)) in enumerate(accepted)
            job.cancelled && throw(InterruptException())
            job_set!(job, "rendering", "Rendering $i of $(length(accepted))…")
            cid = string(el["id"])
            path = joinpath(pf.root, ".cache", "previews", cid * ".wav")
            cand = Dict{String,Any}("id" => cid, "kind" => req.kind, "name" => el["name"], "valid" => true, "warnings" => warns,
                                    "element" => el, "audio" => nothing, "duration_s" => nothing, "truncated" => false)
            try
                full, trunc = render_preview(el, lib, path; progress=(k, m) -> lock(job.lock) do
                    job.fraction = 0.3 + 0.7 * ((i - 1) + k / m) / length(accepted)
                end)
                cand["audio"] = "/api/ss/preview?id=" * cid
                cand["duration_s"] = full
                cand["truncated"] = trunc
            catch e
                push!(cand["warnings"], "could not render: " * sprint(showerror, e))
                cand["valid"] = false
            end
            lock(job.lock) do
                push!(job.candidates, cand)
                job.elements[cid] = el
            end
        end
        shortfall = req.n - length(accepted)
        job_set!(job, "done", shortfall > 0 ? "Got $(length(accepted)) of $(req.n) valid options." : "Done.")
    catch e
        e isa InterruptException ? job_set!(job, "cancelled", "Cancelled.") :
            (@error "generation failed" exception = (e, catch_backtrace()); job_set!(job, "error", e isa ArgumentError || e isa ErrorException ? e.msg : sprint(showerror, e)))
    end
    return job
end

get_job(id) = lock(() -> get(JOBS, id, nothing), JOBS_LOCK)

"JSON-able job status."
function job_status(j::Job)
    lock(j.lock) do
        Dict{String,Any}("job" => j.id, "state" => j.state, "message" => j.message, "fraction" => j.fraction, "usage" => j.usage, "dropped" => j.dropped,
                         "candidates" => [Dict{String,Any}(k => v for (k, v) in c) for c in j.candidates])
    end
end
