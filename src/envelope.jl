# src/envelope.jl
# ADSR envelope with a decaying sustain (sum of exponentials), per-segment curve
# shapes, and guaranteed continuity at every join: attack → decay → sustain →
# release always start from the level the previous stage actually reached.

"Curve parameter for a linear segment."
const LINEAR = 0.0
"""
Curve parameter for an exponential segment that covers 80 dB over its length
(ln(10^4) ≈ 9.21). Larger values bend harder; negative values bend the other way.
"""
const EXPONENTIAL = log(1e4)

"""
    Envelope(; attack, decay, sustain, release, peak=1.0,
               attack_curve, decay_curve, release_curve,
               sustain_amps=[1.0], sustain_rates=[0.0], floor_db=-80.0)

Amplitude envelope.

- **attack** (s): 0 → `peak`.
- **decay** (s): `peak` → `sustain` (the overshoot of brass, plucks, etc.).
- **sustain**: level held while the gate is open, multiplied by the sustain-decay curve
  `D(τ) = Σ aᵢ·exp(−rᵢ·τ)` (`sustain_amps` are normalised so `D(0) = 1`; `sustain_rates`
  in 1/s; all zero means a true, non-decaying sustain).
- **release** (s): from whatever level the note had at gate-off down to 0.

Curves: `0` = linear, `EXPONENTIAL` = natural exponential, any other value = custom bend.
Every curved segment is normalised to hit its end level exactly, so there are no
jumps between stages. `floor_db` is the level below which a decaying note is "finished".
"""
struct Envelope
    attack::Float64
    decay::Float64
    sustain::Float64
    release::Float64
    peak::Float64
    attack_curve::Float64
    decay_curve::Float64
    release_curve::Float64
    sustain_amps::Vector{Float64}
    sustain_rates::Vector{Float64}
    floor_db::Float64
end

function Envelope(; attack::Real=0.01, decay::Real=0.0, sustain::Real=1.0, release::Real=0.1,
                  peak::Real=1.0, attack_curve::Real=LINEAR, decay_curve::Real=EXPONENTIAL,
                  release_curve::Real=EXPONENTIAL, sustain_amps=[1.0], sustain_rates=[0.0],
                  floor_db::Real=-80.0)
    amps = Float64.(collect(sustain_amps))
    rates = Float64.(collect(sustain_rates))
    length(amps) == length(rates) || throw(ArgumentError("sustain_amps and sustain_rates must have equal length"))
    s = sum(amps)
    amps = s > 0 ? amps ./ s : fill(1.0 / length(amps), length(amps))
    return Envelope(max(attack, 0.0), max(decay, 0.0), clamp(sustain, 0.0, 10.0), max(release, 1e-4),
                    peak, attack_curve, decay_curve, release_curve, amps, rates, floor_db)
end

"""
Legacy two-argument form: `Envelope(attack_time, release_time)` — linear attack to full
level, flat sustain, linear release (the original engine's behaviour, minus its bugs).
"""
Envelope(attack_time::Real, decay_time::Real) =
    Envelope(attack=attack_time, decay=0.0, sustain=1.0, release=decay_time,
             attack_curve=LINEAR, release_curve=LINEAR)

"Normalised curve from 0 to 1 over x ∈ [0,1]; c = 0 is linear, c > 0 rises fast then settles."
@inline function shape(x::Float64, c::Float64)
    x = clamp(x, 0.0, 1.0)
    abs(c) < 1e-6 && return x
    return (1.0 - exp(-c * x)) / (1.0 - exp(-c))
end

"Sustain-decay multiplier D(τ) for time τ spent in the sustain stage."
@inline function sustain_decay(env::Envelope, τ::Float64)
    τ <= 0 && return 1.0
    acc = 0.0
    @inbounds for i in eachindex(env.sustain_amps)
        acc += env.sustain_amps[i] * exp(-env.sustain_rates[i] * τ)
    end
    return acc
end

"Envelope level at time `t` assuming the gate is still open (attack/decay/sustain stages)."
@inline function gated_level(env::Envelope, t::Float64)
    if t < env.attack
        return env.peak * shape(t / env.attack, env.attack_curve)
    end
    td = t - env.attack
    if td < env.decay
        return env.peak + (env.sustain - env.peak) * shape(td / env.decay, env.decay_curve)
    end
    return env.sustain * sustain_decay(env, td - env.decay)
end

"Release stage level `τ` seconds after gate-off, starting from `level_off`."
@inline release_level(env::Envelope, level_off::Float64, τ::Float64) =
    level_off * (1.0 - shape(τ / env.release, env.release_curve))

"Envelope level at time `t` for a note whose gate closes at `gate`."
@inline function envelope_level(env::Envelope, t::Float64, gate::Float64)
    t <= gate && return gated_level(env, t)
    return release_level(env, gated_level(env, gate), t - gate)
end

"""
Earliest time the gated envelope falls below `floor_db` (relative to `peak`) and stays
there, or `Inf` for a sustain that never decays below the floor.
"""
function silence_time(env::Envelope)
    floor_amp = db_to_amp(env.floor_db) * env.peak
    env.sustain <= floor_amp && return env.attack + env.decay
    slow = minimum(env.sustain_rates)
    slow <= 0 && return Inf
    # D(τ) ≤ Σ aᵢ e^{-rmin τ} = e^{-rmin τ}; solve sustain·e^{-rmin τ} = floor
    τ = log(env.sustain / floor_amp) / slow
    return env.attack + env.decay + τ
end

"""
    envelope_length(env, gate) -> seconds

Total audible length of a note gated for `gate` seconds: gate + release, or
shorter if the sustain decays into silence before the gate closes.
"""
function envelope_length(env::Envelope, gate::Real)
    ts = silence_time(env)
    return ts < gate ? ts + min(env.release, 0.01) : gate + env.release
end

"""
    render_envelope(env, n, gate, sr) -> Vector{Float64}

Sample the envelope for `n` samples with gate-off at `gate` seconds. If the sustain has
decayed into silence the remaining samples fade out over ≤ 10 ms so the note ends at
exactly zero.
"""
function render_envelope(env::Envelope, n::Integer, gate::Real, sr::Real)
    out = Vector{Float64}(undef, n)
    gate = Float64(gate)
    ts = silence_time(env)
    early = ts < gate
    eff_gate = early ? ts : gate
    level_off = gated_level(env, eff_gate)
    rel = early ? min(env.release, 0.01) : env.release
    inv = 1.0 / sr
    @inbounds for i in 1:n
        t = (i - 1) * inv
        if t <= eff_gate
            out[i] = gated_level(env, t)
        else
            τ = t - eff_gate
            out[i] = τ >= rel ? 0.0 : level_off * (1.0 - shape(τ / rel, env.release_curve))
        end
    end
    return out
end

"""
Copy of `env` with sustain-decay rates scaled for pitch: `rate·(f/ref_hz)^exponent`.
High notes on pianos and guitars die faster (exponent ≈ 0.5–1).
"""
function pitch_scaled(env::Envelope, f::Real, ref_hz::Real, exponent::Real)
    exponent == 0 && return env
    s = (max(f, 1.0) / ref_hz)^exponent
    return Envelope(env.attack, env.decay, env.sustain, env.release, env.peak, env.attack_curve,
                    env.decay_curve, env.release_curve, env.sustain_amps, env.sustain_rates .* s,
                    env.floor_db)
end

"Convert a decay time to −60 dB (T60, seconds) into an exponential rate (1/s)."
t60_to_rate(t60::Real) = t60 <= 0 || isinf(t60) ? 0.0 : log(1000.0) / t60
