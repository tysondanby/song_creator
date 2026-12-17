# gui/server.jl — local web GUI for SynthEngine.
#
#   julia --project=gui -t auto gui/server.jl [--port=8765] [--no-browser]
#
# then open http://localhost:8765. Everything runs locally/offline. Projects are stored as
# JSON in gui/projects/ (the same format Julia scripts read/write with `load_project` /
# `save_project`).

using SynthEngine, SynthEngine.Instruments, HTTP, Base64, Sockets
const SE = SynthEngine
const JSON = SE.JSON

include(joinpath(@__DIR__, "schema.jl"))

const STATIC = joinpath(@__DIR__, "static")
const PROJECTS = joinpath(@__DIR__, "projects")
const SR = 44100
mkpath(PROJECTS)

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------
json_response(x; status=200) = HTTP.Response(status, ["Content-Type" => "application/json"], JSON.json(SE._sorted(x)))
error_response(msg; status=400) = json_response(Dict("error" => msg); status=status)
body_json(req) = JSON.parse(String(req.body); dicttype=Dict{String,Any})
query(req) = HTTP.queryparams(HTTP.URI(req.target))

function wav_bytes(L::AbstractVector, R::Union{Nothing,AbstractVector}, sr; bits=16)
    io = IOBuffer()
    data = R === nothing ? reshape(Float64.(L), :, 1) : hcat(Float64.(L), Float64.(R))
    SE.WAV.wavwrite(clamp.(data, -1, 1), io; Fs=sr, nbits=bits, compression=SE.WAV.WAVE_FORMAT_PCM)
    return take!(io)
end

safe_name(s) = replace(String(s), r"[^A-Za-z0-9_\- ]" => "_")

"Model name of an instrument (for the designer schema)."
model_key(inst) = string(SE.model_name(inst.model))

function preset_info(key)
    inst = PRESETS[key]
    return Dict("key" => key, "name" => inst.name, "model" => model_key(inst), "percussion" => inst.is_percussion,
                "bus" => string(get(inst.params, :bus, :main)), "profiles" => string.(profile_names(inst)),
                "ref_midi" => SE.fparam(inst.params, :ref_midi, 60.0), "params" => SE.encode_value(inst.params),
                "profile_params" => Dict(string(k) => SE.encode_value(v) for (k, v) in inst.profiles),
                "effects" => SE.encode_value(inst.effects))
end

"Instrument from a request: {preset, params?, profiles?} (project instrument definition)."
instrument_of(def) = SE.instrument_from_def(def)

function analysis(x)
    f, db = average_spectrum(x, SR; t0=0.0, dur=min(0.6, length(x) / SR), nfft=4096)
    m = (f .>= 20) .& (f .<= 20000)
    # log-spaced decimation for plotting
    idx = unique(round.(Int, exp.(range(log(findfirst(m)), log(findlast(m)); length=400))))
    env = rms_envelope(x, SR; hop=0.01, window=0.02)
    pk = maximum(env; init=-120)
    # spectrogram: 72 log-spaced bands × ≤ 120 frames over the first 2 s (dB re max)
    seg = x[1:min(length(x), 2SR)]
    M, fr, tt = stft_mag(seg, SR; nfft=2048, hop=max(256, cld(length(seg), 120)))
    edges = exp.(range(log(30.0), log(16000.0); length=73))
    spec = zeros(72, size(M, 2))
    for b in 1:72
        sel = findall((fr .>= edges[b]) .& (fr .< edges[b + 1]))
        isempty(sel) && (sel = [argmin(abs.(fr .- sqrt(edges[b] * edges[b + 1])))])   # narrow low bands: nearest bin
        spec[b, :] .= 20 .* log10.(vec(maximum(M[sel, :]; dims=1)) .+ 1e-9)
    end
    spec .-= maximum(spec)
    return Dict("spectrum" => Dict("f" => f[idx], "db" => db[idx] .- maximum(db[idx])),
                "spectrogram" => Dict("f_edges" => edges, "dt" => tt[min(2, end)] - tt[1], "db" => [max.(spec[:, j], -80.0) for j in 1:size(spec, 2)]),
                "envelope" => Dict("dt" => 0.01, "db" => max.(env .- pk, -80)),
                "centroid" => spectral_centroid(x, SR; dur=min(0.5, length(x) / SR)))
end

# ---------------------------------------------------------------------------
# handlers
# ---------------------------------------------------------------------------
function api_presets(req)
    return json_response(Dict("presets" => [preset_info(k) for k in preset_names()],
                              "schema" => Dict(k => [Dict("path" => p, "label" => l, "min" => a, "max" => b, "scale" => s, "help" => h)
                                                     for (p, l, a, b, s, h) in vcat(COMMON, v)] for (k, v) in MODEL_SCHEMA),
                              "buses" => string.(sort(collect(keys(default_mixer().buses)))),
                              "tunings" => ["equal", "stretched", "just", "werckmeister3", "meantone"],
                              "default_mixer" => SE.mixer_to_doc(default_mixer()),
                              "models" => sort(string.(collect(keys(SE.MODEL_NAMES)))),
                              "effect_templates" => Dict(string(nameof(T)) => SE.encode_value(T()) for T in
                                                         (Drive, Cabinet, EQ, Compressor, Delay, Chorus, Rotary, Reverb, Gain))))
end

"POST {instrument: def, pitch, duration, velocity, profile, vibrato, lyric, analyse} → {wav (base64), analysis}"
function api_audition(req)
    b = body_json(req)
    inst = instrument_of(b["instrument"])
    prof = get(b, "profile", nothing)
    prof = (prof === nothing || prof == "" || prof == "default") ? nothing : Symbol(prof)
    vib = get(b, "vibrato", nothing)
    t = @elapsed x = render_note(inst, Float64(get(b, "pitch", 60)), Float64(get(b, "duration", 0.8)),
                                 Float64(get(b, "velocity", 0.8)); profile=prof, lyric=get(b, "lyric", nothing),
                                 vibrato=vib === nothing ? nothing : SE.decode_value(vib))
    pk = maximum(abs, x; init=0.0)
    y = pk > 0.95 ? x .* (0.95 / pk) : x
    out = Dict{String,Any}("wav" => base64encode(wav_bytes(y, nothing, SR)), "render_ms" => round(1000t; digits=1))
    get(b, "analyse", true) && merge!(out, analysis(x))
    return json_response(out)
end

function api_projects(req)
    files = sort([splitext(f)[1] for f in readdir(PROJECTS) if endswith(f, ".json")])
    return json_response(Dict("projects" => files))
end

function api_project_get(req)
    name = safe_name(get(query(req), "name", ""))
    f = joinpath(PROJECTS, name * ".json")
    isfile(f) || return error_response("no project \"$name\""; status=404)
    return json_response(load_project(f).doc)
end

function api_project_save(req)
    name = safe_name(get(query(req), "name", ""))
    isempty(name) && return error_response("missing name")
    p = SE.parse_project(String(req.body))
    save_project(p, joinpath(PROJECTS, name * ".json"))
    return json_response(Dict("saved" => name))
end

"""
POST project JSON → WAV of a range: `?from=beat&to=beat` (to omitted = song end incl. tail),
`preroll=seconds` (render this much earlier so tails/compressors carry into the window, then
cut it off), `gain=linear` (fixed output gain, for seamless consecutive windows; default:
normalise this render's peak), `master=1` (full mastering instead).
Headers: X-Gain (gain used), X-Start-Seconds, X-End (1 if the song ended in this window).
"""
function api_render(req)
    q = query(req)
    p = SE.parse_project(String(req.body))
    from = parse(Float64, get(q, "from", "0"))
    to = parse(Float64, get(q, "to", "1e9"))
    preroll = parse(Float64, get(q, "preroll", "0"))
    tempo = SE.tempo_from_doc(p)
    t0 = beat_to_sec(from, tempo)
    t1 = to < 1e8 ? beat_to_sec(to, tempo) : Inf
    rfrom = SE.sec_to_beat(max(0.0, t0 - preroll), tempo)
    score, _, _, mx, mst = project_to_score(p; range=(rfrom, to))
    sr = Int(get(p.doc, "sample_rate", SR))
    tun = SE.tuning_from_doc(p)
    tt = @elapsed begin
        if isempty(score.elements)
            L = zeros(isfinite(t1) ? max(1, round(Int, (t1 - t0) * sr)) : 1); R = copy(L); ended = !isfinite(t1)
        else
            song = translate(score, tempo)
            stems = render_stems(song; sr=sr, seed=Int(get(p.doc, "seed", 1)), tuning=tun)
            L, R = mix(stems, mx, sr)
            # exact sample window [round(t0·sr)+1, round(t1·sr)] so consecutive windows tile perfectly
            i0 = round(Int, t0 * sr) + 1
            i1 = isfinite(t1) ? round(Int, t1 * sr) : length(L)
            ended = i1 >= length(L)
            pad = max(0, i1 - length(L))
            L = vcat(L[min(i0, length(L) + 1):min(i1, length(L))], zeros(pad))
            R = vcat(R[min(i0, length(R) + 1):min(i1, length(R))], zeros(pad))
        end
        g = 1.0
        if get(q, "master", "0") == "1"
            L, R, _ = master(L, R, sr, mst)
        else
            pk = max(maximum(abs, L; init=0.0), maximum(abs, R; init=0.0))
            g = haskey(q, "gain") ? parse(Float64, q["gain"]) : (pk > 0 ? min(4.0, 0.9 / pk) : 1.0)
            # fixed gain + gentle soft clip above 0.9 (only matters if a later window is louder)
            sc(x) = (y = g * x; abs(y) <= 0.9 ? y : sign(y) * (0.9 + 0.1tanh((abs(y) - 0.9) / 0.1)))
            L = sc.(L); R = sc.(R)
        end
    end
    return HTTP.Response(200, ["Content-Type" => "audio/wav", "X-Render-Seconds" => string(round(tt; digits=3)),
                               "X-Start-Seconds" => string(t0), "X-Gain" => string(g), "X-End" => ended ? "1" : "0"],
                         wav_bytes(L, R, sr))
end

"POST project JSON → mastered 24-bit WAV download."
function api_export_wav(req)
    p = SE.parse_project(String(req.body))
    f = tempname() * ".wav"
    render_project(p, f)
    data = read(f)
    rm(f)
    return HTTP.Response(200, ["Content-Type" => "audio/wav",
                               "Content-Disposition" => "attachment; filename=\"$(safe_name(p.doc["name"])).wav\""], data)
end

# --- background export with progress -------------------------------------------------
mutable struct ExportJob
    fraction::Float64
    state::String            # running | done | error
    message::String
    name::String
    data::Vector{UInt8}
end
const EXPORTS = Dict{String,ExportJob}()
const EXPORTS_LOCK = ReentrantLock()

"POST project JSON → {job}; poll /api/export/status?job=, fetch /api/export/result?job="
function api_export_start(req)
    p = SE.parse_project(String(req.body))
    id = string(rand(UInt64); base=16)
    job = ExportJob(0.0, "running", "Rendering…", safe_name(p.doc["name"]), UInt8[])
    lock(EXPORTS_LOCK) do
        length(EXPORTS) > 8 && empty!(EXPORTS)
        EXPORTS[id] = job
    end
    Threads.@spawn try
        f = tempname() * ".wav"
        SE.render_project(p, f; progress=(i, n) -> (job.fraction = 0.9 * i / n))
        job.message = "Writing file…"; job.fraction = 0.97
        job.data = read(f); rm(f)
        job.fraction = 1.0; job.state = "done"
    catch e
        @error "export failed" exception = (e, catch_backtrace())
        job.state = "error"; job.message = sprint(showerror, e)
    end
    return json_response(Dict("job" => id))
end

function api_export_status(req)
    job = lock(() -> get(EXPORTS, get(query(req), "job", ""), nothing), EXPORTS_LOCK)
    job === nothing && return error_response("no such export"; status=404)
    return json_response(Dict("fraction" => job.fraction, "state" => job.state, "message" => job.message))
end

function api_export_result(req)
    job = lock(() -> get(EXPORTS, get(query(req), "job", ""), nothing), EXPORTS_LOCK)
    (job === nothing || job.state != "done") && return error_response("export not ready"; status=404)
    return HTTP.Response(200, ["Content-Type" => "audio/wav", "Content-Disposition" => "attachment; filename=\"$(job.name).wav\""], job.data)
end

# --- key audition: a precompiled chord or scale ----------------------------------------
const KEY_ROOTS = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
const KEY_CACHE = Dict{String,Vector{UInt8}}()

"Scale/mode names offered in the key drop-down (display order)."
const KEY_MODES = ["major", "minor", "ionian", "dorian", "phrygian", "lydian", "mixolydian", "aeolian", "locrian",
                   "harmonic_minor", "melodic_minor", "major_pentatonic", "minor_pentatonic", "blues"]

"GET ?root=E&mode=aeolian&what=chord|scale → WAV (piano). Chord = stacked 1-3-5 of the scale."
function api_key_audition(req)
    q = query(req)
    root = get(q, "root", "C"); mode = get(q, "mode", "major"); what = get(q, "what", "chord")
    root in KEY_ROOTS || return error_response("unknown key $root")
    mode in KEY_MODES || return error_response("unknown mode $mode")
    what in ("chord", "scale") || return error_response("what must be chord or scale")
    ck = join((root, mode, what), "|")
    data = lock(EXPORTS_LOCK) do
        get(KEY_CACHE, ck, nothing)
    end
    if data === nothing
        r = 48 + (findfirst(==(root), KEY_ROOTS) - 1)            # octave 3
        steps = SE.SCALES[Symbol(mode)]
        inst = PRESETS["piano"]
        notes = if what == "chord"
            [(0.0, r + s) for s in (steps[1], steps[min(3, end)], steps[min(5, end)], 12)]
        else
            [(0.4 * (i - 1), r + s) for (i, s) in enumerate(vcat(steps, 12))]
        end
        dur = what == "chord" ? 2.0 : 0.6
        parts = [(t0, render_note(inst, Float64(p), dur, 0.75)) for (t0, p) in notes]
        n = maximum(round(Int, t0 * SR) + length(x) for (t0, x) in parts)
        y = zeros(n)
        for (t0, x) in parts
            i0 = round(Int, t0 * SR)
            @views y[i0+1:i0+length(x)] .+= x
        end
        pk = maximum(abs, y); pk > 0.8 && (y .*= 0.8 / pk)
        data = wav_bytes(y, nothing, SR)
        lock(EXPORTS_LOCK) do
            KEY_CACHE[ck] = data
        end
    end
    return HTTP.Response(200, ["Content-Type" => "audio/wav"], data)
end

function api_import_midi(req)
    f = tempname() * ".mid"
    write(f, Vector{UInt8}(codeunits(String(req.body))))
    p = SE.midi_to_project(f; name=get(query(req), "name", "Imported MIDI"))
    rm(f)
    return json_response(p.doc)
end

function api_export_midi(req)
    p = SE.parse_project(String(req.body))
    f = tempname() * ".mid"
    SE.project_to_midi(p, f)
    data = read(f)
    rm(f)
    return HTTP.Response(200, ["Content-Type" => "audio/midi",
                               "Content-Disposition" => "attachment; filename=\"$(safe_name(p.doc["name"])).mid\""], data)
end

api_new(req) = json_response(new_project(name=get(query(req), "name", "Untitled")).doc)

const MIME = Dict(".html" => "text/html; charset=utf-8", ".js" => "application/javascript", ".css" => "text/css",
                  ".svg" => "image/svg+xml", ".png" => "image/png", ".json" => "application/json")

function serve_static(req)
    path = HTTP.URI(req.target).path
    path == "/" && (path = "/index.html")
    f = normpath(joinpath(STATIC, lstrip(path, '/')))
    (startswith(f, STATIC) && isfile(f)) || return HTTP.Response(404, "not found")
    return HTTP.Response(200, ["Content-Type" => get(MIME, splitext(f)[2], "application/octet-stream")], read(f))
end

const ROUTES = Dict(
    ("GET", "/api/presets") => api_presets, ("POST", "/api/audition") => api_audition,
    ("GET", "/api/projects") => api_projects, ("GET", "/api/project") => api_project_get,
    ("POST", "/api/project") => api_project_save, ("POST", "/api/render") => api_render,
    ("POST", "/api/export/wav") => api_export_wav, ("POST", "/api/export/start") => api_export_start,
    ("GET", "/api/export/status") => api_export_status, ("GET", "/api/export/result") => api_export_result,
    ("GET", "/api/key_audition") => api_key_audition, ("POST", "/api/import/midi") => api_import_midi,
    ("POST", "/api/export/midi") => api_export_midi, ("GET", "/api/new") => api_new,
)

include(joinpath(@__DIR__, "songstudio.jl"))
merge!(ROUTES, SS_ROUTES)

function handle(req::HTTP.Request)
    LAST_REQUEST[] = time()
    path = HTTP.URI(req.target).path
    h = get(ROUTES, (req.method, path), nothing)
    h === nothing && return req.method == "GET" ? serve_static(req) : HTTP.Response(404, "not found")
    try
        return h(req)
    catch err
        @error "request failed" path exception = (err, catch_backtrace())
        return error_response(sprint(showerror, err); status=500)
    end
end

"Start the GUI server (returns the server; `close(server)` stops it)."
function start(; port::Integer=8765, host="127.0.0.1")
    println("SynthEngine GUI → http://localhost:$port  (Ctrl+C to stop)")
    return HTTP.serve!(handle, host, port)
end

"Compile the audition/playback paths so the first click is fast."
function warmup()
    try
        render_note(PRESETS["piano"], 60, 0.2, 0.5)
        wp = new_project(name="warmup")
        for (k, m) in (("piano", 60), ("kick_drum", 36), ("violin", 69), ("distorted_guitar", 52))
            t = add_track!(wp; name=k, instrument=k)
            s = isempty(wp["sections"]) ? add_section!(wp; name="w", length=2) : wp["sections"][1]["id"]
            add_note!(add_clip!(wp, s, t), 0, m, 0.5, 0.7)
        end
        arrange!(wp, wp["sections"][1]["id"], 0)
        api_render(HTTP.Request("POST", "/api/render?from=0&to=2", [], SE.project_json(wp)))
        println("renderer warmed up")
    catch err
        @warn "warm-up failed" exception = err
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    m = match(r"--port=(\d+)", join(ARGS, " "))
    port = m === nothing ? 8765 : parse(Int, m.captures[1])
    server = start(; port=port)
    @async warmup()
    if !("--no-browser" in ARGS)
        try
            run(`xdg-open http://localhost:$port`; wait=false)
        catch
        end
    end
    wait(server)
end
