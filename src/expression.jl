# src/expression.jl
# Vibrato, pitch bends, and glides: per-note expression curves expressed in cents
# (pitch) and dB (volume), turned into per-sample trajectories at render time.

"""
    Vibrato(; rate=5.5, depth=25, amp_rate=rate, amp_depth=0, delay=0.25, fade=0.35,
              drift=0.0, sync=0)

Periodic pitch and volume modulation.

- `rate` (Hz) / `depth` (cents, peak deviation) — pitch vibrato.
- `amp_rate` (Hz) / `amp_depth` (dB, peak deviation) — volume vibrato (tremolo).
- `delay` (s) before vibrato begins and `fade` (s) to reach full depth, like a player
  who starts a note straight and then adds vibrato.
- `drift` ∈ [0,1]: slow seeded random wander of rate and depth (0 = perfectly regular).
- `sync` > 0: tempo-synced rate in cycles per beat; replaces `rate` (and scales
  `amp_rate` proportionally) once the tempo is known (score translation).

Use `NO_VIBRATO` to switch vibrato off for a note/phrase that would otherwise inherit it.
"""
struct Vibrato
    rate::Float64
    depth::Float64
    amp_rate::Float64
    amp_depth::Float64
    delay::Float64
    fade::Float64
    drift::Float64
    sync::Float64
end

function Vibrato(; rate::Real=5.5, depth::Real=25.0, amp_rate::Union{Nothing,Real}=nothing,
                 amp_depth::Real=0.0, delay::Real=0.25, fade::Real=0.35, drift::Real=0.0, sync::Real=0.0)
    return Vibrato(rate, depth, amp_rate === nothing ? rate : amp_rate, amp_depth,
                   max(delay, 0.0), max(fade, 0.0), clamp(drift, 0.0, 1.0), max(sync, 0.0))
end

"Vibrato from a parameter Dict (as stored in instrument params / project files)."
function Vibrato(d::AbstractDict)
    g(k, dflt) = get(d, k, get(d, String(k), dflt))
    ar = g(:amp_rate, nothing)
    return Vibrato(rate=g(:rate, 5.5), depth=g(:depth, 25.0), amp_rate=ar, amp_depth=g(:amp_depth, 0.0),
                   delay=g(:delay, 0.25), fade=g(:fade, 0.35), drift=g(:drift, 0.0), sync=g(:sync, 0.0))
end
Vibrato(v::Vibrato) = v

const NO_VIBRATO = Vibrato(depth=0.0, amp_depth=0.0, delay=0.0, fade=0.0)

is_active(v::Vibrato) = v.depth != 0 || v.amp_depth != 0
is_active(::Nothing) = false

"Resolve tempo sync: a copy of `v` whose rates are set from `bpm`."
function synced(v::Vibrato, bpm::Real)
    v.sync <= 0 && return v
    r = v.sync * bpm / 60
    ar = v.rate > 0 ? v.amp_rate * r / v.rate : r
    return Vibrato(r, v.depth, ar, v.amp_depth, v.delay, v.fade, v.drift, 0.0)
end

"Scale vibrato timing parameters given in beats into seconds (for score notes)."
beats_to_seconds(v::Vibrato, spb::Real) =
    Vibrato(v.rate, v.depth, v.amp_rate, v.amp_depth, v.delay * spb, v.fade * spb, v.drift, v.sync)

dict(v::Vibrato) = Dict{Symbol,Any}(:rate => v.rate, :depth => v.depth, :amp_rate => v.amp_rate,
                                    :amp_depth => v.amp_depth, :delay => v.delay, :fade => v.fade,
                                    :drift => v.drift, :sync => v.sync)

"Onset weight (0 → 1) of vibrato depth at time t."
@inline function _vib_onset(v::Vibrato, t::Float64)
    t < v.delay && return 0.0
    v.fade <= 0 && return 1.0
    x = (t - v.delay) / v.fade
    return x >= 1 ? 1.0 : 0.5 * (1 - cos(π * x))
end

"""
    vibrato_curves(v, n, sr, rng; t0=0.0) -> (cents, amp_db)

Per-sample pitch offset (cents) and volume offset (dB) for `n` samples. `t0` is the
time (s) since note onset of the first sample (used by legato continuations).
"""
function vibrato_curves(v::Vibrato, n::Integer, sr::Real, rng::AbstractRNG; t0::Float64=0.0)
    cents = zeros(n)
    amp = zeros(n)
    (n == 0 || !is_active(v)) && return cents, amp
    rate_w = v.drift > 0 ? 1 .+ 0.18v.drift .* smooth_noise(rng, n, sr, 1.3) : ones(n)
    depth_w = v.drift > 0 ? 1 .+ 0.45v.drift .* smooth_noise(rng, n, sr, 1.9) : ones(n)
    ph = 2π * rand(rng) * (v.drift > 0)   # random starting phase only when humanised
    pa = ph + π / 3
    inv = 1.0 / sr
    @inbounds for i in 1:n
        t = t0 + (i - 1) * inv
        w = _vib_onset(v, t) * depth_w[i]
        cents[i] = v.depth * w * sin(ph)
        amp[i] = v.amp_depth * w * sin(pa)
        ph += 2π * v.rate * rate_w[i] * inv
        pa += 2π * v.amp_rate * rate_w[i] * inv
    end
    return cents, amp
end

"""
Pitch-bend curve in cents from breakpoints `[(time_s, cents), ...]` (time from note
onset). Segments use a smooth S-curve; the curve holds its first value before the first
point and its last value after the last.
"""
function bend_curve(points::AbstractVector, n::Integer, sr::Real; t0::Float64=0.0)
    out = zeros(n)
    isempty(points) && return out
    pts = sort([(Float64(p[1]), Float64(p[2])) for p in points], by=first)
    inv = 1.0 / sr
    j = 1
    @inbounds for i in 1:n
        t = t0 + (i - 1) * inv
        if t <= pts[1][1]
            out[i] = pts[1][2]
        elseif t >= pts[end][1]
            out[i] = pts[end][2]
        else
            while pts[j + 1][1] < t
                j += 1
            end
            (ta, ca), (tb, cb) = pts[j], pts[j + 1]
            x = tb > ta ? (t - ta) / (tb - ta) : 1.0
            out[i] = ca + (cb - ca) * (x * x * (3 - 2x))
        end
    end
    return out
end

"""
Portamento curve in cents: starts at `from_cents` (offset of the previous pitch relative
to this note) and slides to 0 over `time` seconds with a smooth S-curve.
"""
function glide_curve(from_cents::Real, time::Real, n::Integer, sr::Real)
    out = zeros(n)
    (time <= 0 || from_cents == 0) && return out
    m = min(n, ceil(Int, time * sr))
    @inbounds for i in 1:m
        x = (i - 1) / (time * sr)
        out[i] = from_cents * (1 - x * x * (3 - 2x))
    end
    return out
end

"Helper: a bend that rises by `cents` over `time` seconds, holds, and (optionally) releases back at `release_at`."
function bend_up(cents::Real, time::Real; start::Real=0.0, release_at::Union{Nothing,Real}=nothing, release_time::Real=time)
    pts = Tuple{Float64,Float64}[(start, 0.0), (start + time, cents)]
    release_at === nothing || append!(pts, [(release_at, cents), (release_at + release_time, 0.0)])
    return pts
end
