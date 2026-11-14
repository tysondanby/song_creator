# src/dsp/oscillators.jl
# Band-limited oscillators driven by per-sample frequency vectors. Phase is always
# integrated (phase accumulator), so vibrato, bends, and glides stay in tune.

"""
    integrate_phase(freq, sr; phase0=0.0) -> Vector{Float64}

Running phase in cycles (not wrapped) for a per-sample frequency vector (Hz):
`φ[n] = phase0 + Σ_{m<n} freq[m]/sr`. This is the fix for the old
`sin(2π·f(t)·t)` bug, whose pitch error grew with time.
"""
function integrate_phase(freq::AbstractVector{Float64}, sr::Real; phase0::Float64=0.0)
    φ = Vector{Float64}(undef, length(freq))
    acc = phase0
    inv = 1.0 / sr
    @inbounds for i in eachindex(freq)
        φ[i] = acc
        acc += freq[i] * inv
    end
    return φ
end

"PolyBLEP residual for a discontinuity at phase 0 (t = phase in [0,1), dt = f/sr)."
@inline function polyblep(t::Float64, dt::Float64)
    if t < dt
        x = t / dt
        return x + x - x * x - 1.0
    elseif t > 1.0 - dt
        x = (t - 1.0) / dt
        return x * x + x + x + 1.0
    end
    return 0.0
end

"Band-limited sawtooth (PolyBLEP) for a per-sample frequency vector."
function saw_blep(freq::AbstractVector{Float64}, sr::Real; phase0::Float64=0.0)
    out = Vector{Float64}(undef, length(freq))
    p = mod(phase0, 1.0)
    @inbounds for i in eachindex(freq)
        dt = clamp(freq[i] / sr, 0.0, 0.5)
        out[i] = 2p - 1.0 - polyblep(p, dt)
        p += dt
        p >= 1.0 && (p -= 1.0)
    end
    return out
end

"Band-limited pulse/square wave (PolyBLEP) with pulse `width` in (0,1)."
function pulse_blep(freq::AbstractVector{Float64}, sr::Real; width::Float64=0.5, phase0::Float64=0.0)
    out = Vector{Float64}(undef, length(freq))
    p = mod(phase0, 1.0)
    w = clamp(width, 0.01, 0.99)
    @inbounds for i in eachindex(freq)
        dt = clamp(freq[i] / sr, 0.0, 0.5)
        v = p < w ? 1.0 : -1.0
        v += polyblep(p, dt)
        q = p - w
        q < 0 && (q += 1.0)
        v -= polyblep(q, dt)
        out[i] = v
        p += dt
        p >= 1.0 && (p -= 1.0)
    end
    return out
end

"Band-limited triangle: leaky integration of a PolyBLEP square."
function triangle_blep(freq::AbstractVector{Float64}, sr::Real; phase0::Float64=0.0)
    sq = pulse_blep(freq, sr; phase0=phase0)
    out = similar(sq)
    y = -1.0
    @inbounds for i in eachindex(sq)
        dt = clamp(freq[i] / sr, 0.0, 0.5)
        y = 0.9995 * y + 4dt * sq[i]
        out[i] = y
    end
    # remove the start-up offset of the leaky integrator
    m = sum(out) / max(length(out), 1)
    out .-= m
    return out
end

"""
    bl_wave(kind, freq, sr; phase0=0.0, width=0.5)

Band-limited classic waveform (`:saw`, `:square`, `:pulse`, `:triangle`). High notes
(where PolyBLEP's residual aliasing becomes audible) are synthesized exactly as a sum
of harmonics up to Nyquist; low notes use PolyBLEP (fast, aliasing negligible there).
"""
function bl_wave(kind::Symbol, freq::AbstractVector{Float64}, sr::Real; phase0::Float64=0.0, width::Float64=0.5)
    fmax = maximum(freq; init=0.0)
    if fmax > sr / 96 && kind != :pulse
        return _additive_wave(kind, freq, sr, phase0)
    end
    kind == :saw && return saw_blep(freq, sr; phase0=phase0)
    kind == :square && return pulse_blep(freq, sr; phase0=phase0)
    kind == :pulse && return pulse_blep(freq, sr; width=width, phase0=phase0)
    kind == :triangle && return triangle_blep(freq, sr; phase0=phase0)
    throw(ArgumentError("unknown waveform :$kind"))
end

"Exact Fourier-series saw/square/triangle (amplitudes ±1 like the PolyBLEP versions)."
function _additive_wave(kind::Symbol, freq::AbstractVector{Float64}, sr::Real, phase0::Float64)
    n = length(freq)
    out = zeros(n)
    nyq = sr / 2
    K = max(1, floor(Int, 0.5sr / max(minimum(freq; init=1.0), 1.0)))
    K = min(K, 400)
    # Fourier series matching the PolyBLEP shapes for phase p ∈ [0,1):
    #   saw 2p−1 = −(2/π)Σ sin(2πkp)/k;  square (+1 for p<½) = (4/π)Σ_odd sin(2πkp)/k;
    #   triangle (−1+4p for p<½) = −(8/π²)Σ_odd cos(2πkp)/k²  (cos via a quarter-cycle shift)
    amp = zeros(K)
    for k in 1:K
        amp[k] = kind == :saw ? -(2 / π) / k :
                 kind == :square ? (isodd(k) ? (4 / π) / k : 0.0) :
                 (isodd(k) ? -(8 / π^2) / k^2 * (iseven((k - 1) ÷ 2) ? 1.0 : -1.0) : 0.0)
    end
    φ = integrate_phase(freq, sr; phase0=phase0)
    shift = kind == :triangle ? 0.25 : 0.0
    @inbounds for i in 1:n
        θ = 2π * (φ[i] + shift)
        c2 = 2cos(θ)
        sk_1 = 0.0
        sk = sin(θ)
        fi = freq[i]
        acc = 0.0
        for k in 1:K
            fk = k * fi
            fk >= nyq && break
            a = amp[k]
            if a != 0.0
                acc += a * _nyq_gain(fk, nyq, 0.9) * sk
            end
            sk, sk_1 = c2 * sk - sk_1, sk
        end
        out[i] = acc
    end
    return out
end

"Sine for a per-sample frequency vector."
function sine_osc(freq::AbstractVector{Float64}, sr::Real; phase0::Float64=0.0)
    φ = integrate_phase(freq, sr; phase0=phase0)
    return @. sin(2π * φ)
end

"""
    additive!(out, freq, ratios, amps, sr; phases=nothing, nyquist_fade=0.9)

Add partials `amps[k]·sin(2π·ratios[k]·φ + phases[k])` into `out`, where φ is the
integrated phase of `freq`. Partials are faded out as they approach Nyquist, so
there is no aliasing even under strong vibrato. Uses a fast rotation recurrence
when the frequency is constant.
"""
function additive!(out::AbstractVector{Float64}, freq::AbstractVector{Float64},
                   ratios::AbstractVector{<:Real}, amps::AbstractVector{<:Real}, sr::Real;
                   phases=nothing, nyquist_fade::Float64=0.9)
    n = length(out)
    nyq = sr / 2
    constant = all(==(freq[1]), freq)
    if constant
        f0 = freq[1]
        for k in eachindex(ratios)
            fk = f0 * ratios[k]
            g = amps[k] * _nyq_gain(fk, nyq, nyquist_fade)
            g == 0 && continue
            ph = phases === nothing ? 0.0 : phases[k]
            w = cis(2π * fk / sr)
            z = cis(ph)
            @inbounds for i in 1:n
                out[i] += g * imag(z)
                z *= w
                # renormalise occasionally to stop magnitude drift
                if (i & 1023) == 0
                    z /= abs(z)
                end
            end
        end
    else
        φ = integrate_phase(freq, sr)
        for k in eachindex(ratios)
            r = Float64(ratios[k])
            a = Float64(amps[k])
            a == 0 && continue
            ph = phases === nothing ? 0.0 : phases[k]
            @inbounds for i in 1:n
                g = _nyq_gain(freq[i] * r, nyq, nyquist_fade)
                g == 0 && continue
                out[i] += a * g * sin(2π * r * φ[i] + ph)
            end
        end
    end
    return out
end

@inline function _nyq_gain(f::Float64, nyq::Float64, fade::Float64)
    lo = fade * nyq
    f <= lo && return 1.0
    f >= nyq && return 0.0
    x = (f - lo) / (nyq - lo)
    return 0.5 * (1 + cos(π * x))
end

# ---------------------------------------------------------------------
# Legacy waveform functions `w(t, freq)` (kept for the old Oscillator API).
# They are callable structs so the renderer can swap in band-limited versions.
# ---------------------------------------------------------------------
abstract type WaveShape <: Function end
struct SineWave <: WaveShape end
struct SquareWave <: WaveShape end
struct TriangleWave <: WaveShape end
struct SawtoothWave <: WaveShape end
struct NoiseWave <: WaveShape end

(::SineWave)(t, freq) = sin(2π * freq * t)
(::SquareWave)(t, freq) = sign(sin(2π * freq * t))
(::TriangleWave)(t, freq) = 2.0 * abs(2.0 * ((t * freq + 0.25) - floor(t * freq + 0.75))) - 1.0
(::SawtoothWave)(t, freq) = 2.0 * ((t * freq + 0.5) - floor(t * freq + 0.5)) - 1.0
(::NoiseWave)(t, freq) = 0.0

const sine_wave = SineWave()
const square_wave = SquareWave()
const triangle_wave = TriangleWave()
const sawtooth_wave = SawtoothWave()
const noise_wave = NoiseWave()

"Band-limited rendering of a legacy waveform for a frequency vector (phase-correct)."
bandlimited(::SineWave, freq, sr) = sine_osc(freq, sr)
bandlimited(::SquareWave, freq, sr) = bl_wave(:square, freq, sr)
bandlimited(::TriangleWave, freq, sr) = bl_wave(:triangle, freq, sr; phase0=0.25)
bandlimited(::SawtoothWave, freq, sr) = bl_wave(:saw, freq, sr; phase0=0.5)
bandlimited(::NoiseWave, freq, sr) = zeros(length(freq))
function bandlimited(w::Function, freq, sr)
    # Arbitrary user function of (t, f): evaluate at an "effective time" φ/f so that
    # f·t equals the integrated phase. Correct for any periodic g(f·t); not band-limited.
    φ = integrate_phase(freq, sr)
    return [freq[i] > 0 ? Float64(w(φ[i] / freq[i], freq[i])) : 0.0 for i in eachindex(freq)]
end
