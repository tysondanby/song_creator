# src/models/sample_layer.jl
# Optional hybrid layers: a short recorded transient (or full sample) mixed on top of a
# synthesized voice. Only sources without IP restrictions qualify, the files live in the
# gitignored reference cache, and synthesis always works without them: if hybrid mode
# is off or the file is missing, the layer is silently skipped.

"Global switch for hybrid sample layers (off by default — pure synthesis)."
const USE_SAMPLE_LAYERS = Ref(false)

"Enable/disable hybrid sample layers globally."
use_sample_layers!(on::Bool=true) = (USE_SAMPLE_LAYERS[] = on)

"Directory searched for sample-layer files (default: `references/cache` in the repo)."
const SAMPLE_DIR = Ref(normpath(joinpath(@__DIR__, "..", "..", "references", "cache")))

const _SAMPLE_CACHE = Dict{String,Tuple{Vector{Float64},Float64}}()
const _SAMPLE_LOCK = ReentrantLock()

function _load_sample(path::String)
    lock(_SAMPLE_LOCK) do
        get!(_SAMPLE_CACHE, path) do
            y, fs = wavread(path)
            mono = size(y, 2) > 1 ? vec(sum(y; dims=2)) ./ size(y, 2) : vec(y)
            (Float64.(mono), Float64(fs))
        end
    end
end

"""
Parameter `:sample_layer => Dict(:file, :root_midi, :gain_db, :length, :fade)`: mix the
first `:length` seconds of `:file` (relative to `SAMPLE_DIR[]`), pitch-shifted from
`:root_midi` to the note, with a `:fade`-second fade-out into the synthesized body.
"""
function _add_sample_layer!(out::Vector{Float64}, p::Params, ctx::VoiceContext)
    USE_SAMPLE_LAYERS[] || return out
    haskey(p, :sample_layer) || return out
    d = p[:sample_layer]
    path = joinpath(SAMPLE_DIR[], String(get(d, :file, "")))
    isfile(path) || return out
    x, fs = _load_sample(path)
    root = _f(get(d, :root_midi, ctx.midi))
    ratio = (midi_to_hz(ctx.midi) / midi_to_hz(root)) * fs / ctx.sr
    len = min(ctx.n, round(Int, _f(get(d, :length, 0.08)) * ctx.sr))
    fade = max(1, round(Int, _f(get(d, :fade, 0.03)) * ctx.sr))
    g = db_to_amp(_f(get(d, :gain_db, 0.0))) * ctx.velocity * (maximum(abs, out) + 1e-9) / (maximum(abs, x) + 1e-9)
    for i in 1:len
        pos = 1 + (i - 1) * ratio
        j = floor(Int, pos)
        j + 1 > length(x) && break
        fr = pos - j
        v = x[j] * (1 - fr) + x[j + 1] * fr
        w = i > len - fade ? (len - i) / fade : 1.0
        out[i] += g * w * v
    end
    return out
end
