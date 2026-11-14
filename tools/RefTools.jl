# tools/RefTools.jl — shared helpers for comparing/fitting instruments against references.
module RefTools

using SynthEngine, SynthEngine.Instruments, TOML, WAV

export ROOT, CACHE, REPORT, MANIFEST, SR, load_ref, render_counterpart, compare_entry, refs_for

const ROOT = normpath(joinpath(@__DIR__, ".."))
const CACHE = joinpath(ROOT, "references", "cache")
const REPORT = joinpath(ROOT, "references", "report")
const MANIFEST = TOML.parsefile(joinpath(@__DIR__, "references.toml"))
const SR = 44100

"Cached reference audio (mono, peak-normalised) or `nothing`."
function load_ref(id)
    f = joinpath(CACHE, "$id.wav")
    isfile(f) || return nothing
    x, fs = wavread(f)
    @assert fs == SR
    x = vec(x)
    return x ./ maximum(abs, x)
end

"How long a reference note is held (s): until its envelope first falls 25 dB below peak."
function held_duration(x)
    env = rms_envelope(x, SR; hop=0.01, window=0.02)
    env .-= maximum(env)
    i = findfirst(<(-25), env[argmax(env):end])
    return i === nothing ? length(x) / SR : (argmax(env) + i) * 0.01
end

"Is this instrument/profile a sustained (bowed/blown/held) sound?"
function sustained(inst, prof)
    p = profile_params(inst, prof)
    m = SynthEngine.model_of(inst, p)
    return Symbol(get(p, :gate_mode, :gated)) == :gated && !(m isa PluckModel) && !haskey(p, :partial_t60)
end

"Render the synth counterpart of reference entry `e` with instrument `inst` (default: the preset)."
function render_counterpart(e, xref; inst=preset(e["preset"]), seed=1)
    prof = haskey(e, "profile") ? Symbol(e["profile"]) : nothing
    midi = get(e, "play_midi", e["midi"] > 0 ? e["midi"] : SynthEngine.fparam(inst.params, :ref_midi, 60.0))
    gated = sustained(inst, prof)
    dur = gated ? clamp(held_duration(xref) - 0.15, 0.3, 3.0) : min(length(xref) / SR, 3.0)
    y = render_note(inst, midi, dur, e["velocity"]; profile=prof, seed=seed, vibrato=nothing, sr=SR)
    haskey(e, "bandlimit_hz") && (y = SynthEngine.bandlimit(y, e["bandlimit_hz"], SR))   # match a low-rate reference
    y = y[1:min(length(y), length(xref))]
    return y ./ (maximum(abs, y) + 1e-12), dur, gated
end

const _REF_FEATURES = Dict{String,Any}()

"Synth vs reference comparison for one manifest id (optionally with a modified instrument)."
function compare_entry(id; inst=nothing)
    e = MANIFEST[id]
    xr = load_ref(id)
    xr === nothing && return nothing
    i = inst === nothing ? preset(e["preset"]) : inst
    xs, dur, gated = render_counterpart(e, xr; inst=i)
    n = gated ? min(round(Int, dur * SR), length(xr), length(xs)) : length(xr)
    xr = xr[1:n]
    xs = xs[1:min(n, length(xs))]
    fr = get!(() -> reference_features(xr, SR; midi=e["midi"]), _REF_FEATURES, "$id:$n")
    fs = reference_features(xs, SR; midi=e["midi"])
    return (id=id, e=e, xr=xr, xs=xs, fr=fr, fs=fs, d=feature_distance(fs, fr; sustained=gated), dur=dur, gated=gated)
end

"Manifest ids whose preset is `key`."
refs_for(key) = sort([id for (id, e) in MANIFEST if e["preset"] == key && isfile(joinpath(CACHE, "$id.wav"))])

end
