# src/dsp/filters.jl
# Recursive filters: RBJ biquads, a TPT state-variable filter (safe to modulate),
# one-pole smoothers, a DC blocker, and spectral-envelope helpers for additive models.

# ---------------------------------------------------------------------
# Biquad (transposed direct form II)
# ---------------------------------------------------------------------
mutable struct Biquad
    b0::Float64
    b1::Float64
    b2::Float64
    a1::Float64
    a2::Float64
    z1::Float64
    z2::Float64
end
Biquad() = Biquad(1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)

"""
    Biquad(kind, fc, sr; q=0.7071, gain_db=0.0)

RBJ-cookbook biquad. `kind` ∈ `:lowpass, :highpass, :bandpass, :notch, :peak,
:lowshelf, :highshelf, :allpass`. `:bandpass` has 0 dB peak gain.
"""
function Biquad(kind::Symbol, fc::Real, sr::Real; q::Real=0.7071, gain_db::Real=0.0)
    bq = Biquad()
    design!(bq, kind, fc, sr; q=q, gain_db=gain_db)
    return bq
end

function design!(bq::Biquad, kind::Symbol, fc::Real, sr::Real; q::Real=0.7071, gain_db::Real=0.0)
    fc = clamp(Float64(fc), 1.0, 0.49 * sr)
    w0 = 2π * fc / sr
    cw, sw = cos(w0), sin(w0)
    alpha = sw / (2 * max(q, 1e-3))
    A = 10.0^(gain_db / 40)
    if kind == :lowpass
        b0, b1, b2 = (1 - cw) / 2, 1 - cw, (1 - cw) / 2
        a0, a1, a2 = 1 + alpha, -2cw, 1 - alpha
    elseif kind == :highpass
        b0, b1, b2 = (1 + cw) / 2, -(1 + cw), (1 + cw) / 2
        a0, a1, a2 = 1 + alpha, -2cw, 1 - alpha
    elseif kind == :bandpass
        b0, b1, b2 = alpha, 0.0, -alpha
        a0, a1, a2 = 1 + alpha, -2cw, 1 - alpha
    elseif kind == :notch
        b0, b1, b2 = 1.0, -2cw, 1.0
        a0, a1, a2 = 1 + alpha, -2cw, 1 - alpha
    elseif kind == :peak
        b0, b1, b2 = 1 + alpha * A, -2cw, 1 - alpha * A
        a0, a1, a2 = 1 + alpha / A, -2cw, 1 - alpha / A
    elseif kind == :lowshelf
        sa = 2 * sqrt(A) * alpha
        b0 = A * ((A + 1) - (A - 1) * cw + sa)
        b1 = 2A * ((A - 1) - (A + 1) * cw)
        b2 = A * ((A + 1) - (A - 1) * cw - sa)
        a0 = (A + 1) + (A - 1) * cw + sa
        a1 = -2 * ((A - 1) + (A + 1) * cw)
        a2 = (A + 1) + (A - 1) * cw - sa
    elseif kind == :highshelf
        sa = 2 * sqrt(A) * alpha
        b0 = A * ((A + 1) + (A - 1) * cw + sa)
        b1 = -2A * ((A - 1) + (A + 1) * cw)
        b2 = A * ((A + 1) + (A - 1) * cw - sa)
        a0 = (A + 1) - (A - 1) * cw + sa
        a1 = 2 * ((A - 1) - (A + 1) * cw)
        a2 = (A + 1) - (A - 1) * cw - sa
    elseif kind == :allpass
        b0, b1, b2 = 1 - alpha, -2cw, 1 + alpha
        a0, a1, a2 = 1 + alpha, -2cw, 1 - alpha
    else
        throw(ArgumentError("Unknown biquad kind :$kind"))
    end
    bq.b0, bq.b1, bq.b2, bq.a1, bq.a2 = b0 / a0, b1 / a0, b2 / a0, a1 / a0, a2 / a0
    return bq
end

@inline function tick(bq::Biquad, x::Float64)
    y = bq.b0 * x + bq.z1
    bq.z1 = bq.b1 * x - bq.a1 * y + bq.z2
    bq.z2 = bq.b2 * x - bq.a2 * y
    return y
end

reset!(bq::Biquad) = (bq.z1 = 0.0; bq.z2 = 0.0; bq)

"Filter `x` in place."
function process!(bq::Biquad, x::AbstractVector{<:Real})
    @inbounds for i in eachindex(x)
        x[i] = tick(bq, Float64(x[i]))
    end
    return x
end

"Magnitude response of a biquad at frequency `f`."
function magnitude(bq::Biquad, f::Real, sr::Real)
    z = cis(-2π * f / sr)
    num = bq.b0 + bq.b1 * z + bq.b2 * z^2
    den = 1 + bq.a1 * z + bq.a2 * z^2
    return abs(num / den)
end

"A cascade of biquads applied in series."
struct FilterChain
    stages::Vector{Biquad}
end
FilterChain() = FilterChain(Biquad[])
@inline function tick(fc::FilterChain, x::Float64)
    @inbounds for s in fc.stages
        x = tick(s, x)
    end
    return x
end
function process!(fc::FilterChain, x::AbstractVector{<:Real})
    for s in fc.stages
        process!(s, x)
    end
    return x
end

# ---------------------------------------------------------------------
# TPT state-variable filter (Zavalishin / Simper). Stable under fast modulation.
# ---------------------------------------------------------------------
mutable struct SVF
    a1::Float64
    a2::Float64
    a3::Float64
    k::Float64
    ic1::Float64
    ic2::Float64
end
SVF() = SVF(0.0, 0.0, 0.0, 1.0, 0.0, 0.0)
function SVF(fc::Real, q::Real, sr::Real)
    f = SVF()
    set!(f, fc, q, sr)
    return f
end

@inline function set!(f::SVF, fc::Real, q::Real, sr::Real)
    g = tan(π * clamp(fc, 5.0, 0.49 * sr) / sr)
    k = 1.0 / max(q, 0.05)
    f.k = k
    f.a1 = 1.0 / (1.0 + g * (g + k))
    f.a2 = g * f.a1
    f.a3 = g * f.a2
    return f
end

"Advance the SVF one sample; returns `(low, band, high)`."
@inline function tick(f::SVF, x::Float64)
    v3 = x - f.ic2
    v1 = f.a1 * f.ic1 + f.a2 * v3
    v2 = f.ic2 + f.a2 * f.ic1 + f.a3 * v3
    f.ic1 = 2v1 - f.ic1
    f.ic2 = 2v2 - f.ic2
    return (v2, v1, x - f.k * v1 - v2)
end
reset!(f::SVF) = (f.ic1 = 0.0; f.ic2 = 0.0; f)

# ---------------------------------------------------------------------
# One-pole filters and DC blocker
# ---------------------------------------------------------------------
mutable struct OnePole
    a::Float64
    y::Float64
    # inner constructor only: `OnePole(fc, sr)` must never fall back to the raw field
    # constructor (which would silently treat a Float64 cutoff as the coefficient)
    OnePole(fc::Real, sr::Real) = new(1.0 - exp(-2π * fc / sr), 0.0)
end
set!(op::OnePole, fc::Real, sr::Real) = (op.a = 1.0 - exp(-2π * fc / sr); op)
@inline tick(op::OnePole, x::Float64) = (op.y += op.a * (x - op.y); op.y)

"One-pole lowpass of a whole vector (returns a new vector)."
function onepole_lowpass(x::AbstractVector{<:Real}, fc::Real, sr::Real)
    op = OnePole(fc, sr)
    return [tick(op, Float64(v)) for v in x]
end

mutable struct DCBlocker
    r::Float64
    x1::Float64
    y1::Float64
end
DCBlocker(sr::Real; fc::Real=10.0) = DCBlocker(exp(-2π * fc / sr), 0.0, 0.0)
@inline function tick(d::DCBlocker, x::Float64)
    y = x - d.x1 + d.r * d.y1
    d.x1 = x
    d.y1 = y
    return y
end

# ---------------------------------------------------------------------
# Spectral envelopes (fixed-Hz resonances) for weighting additive partials
# ---------------------------------------------------------------------
"""
A resonance at a fixed frequency: center `freq` (Hz), bandwidth `bw` (Hz), level `gain_db`.
Used for vocal formants and instrument body resonances.
"""
struct Formant
    freq::Float64
    bw::Float64
    gain_db::Float64
end
Formant(t::Union{Tuple,AbstractVector}) = Formant(Float64(t[1]), Float64(t[2]), Float64(t[3]))

"Magnitude (linear, peak = 1) of a 2nd-order resonance centred at `F` with bandwidth `B`, at `f`."
@inline function resonance_mag(f::Float64, F::Float64, B::Float64)
    f <= 0 && return 0.0
    Q = F / max(B, 1.0)
    return 1.0 / sqrt(1.0 + Q^2 * (f / F - F / f)^2)
end

"""
    spectral_envelope(f, formants; floor_db=-60) -> linear gain

Sum of fixed-frequency resonances evaluated at frequency `f`, with a floor so
energy between formants is attenuated rather than removed.
"""
function spectral_envelope(f::Real, formants::AbstractVector{Formant}; floor_db::Real=-60.0)
    acc = 0.0
    @inbounds for fm in formants
        acc += db_to_amp(fm.gain_db) * resonance_mag(Float64(f), fm.freq, fm.bw)
    end
    return max(acc, db_to_amp(floor_db))
end

"Parse a formant list from params: vector of `Formant`s or of `(freq, bw, gain_db)` triples."
to_formants(x::AbstractVector{Formant}) = x
to_formants(x::AbstractVector) = Formant[Formant(v) for v in x]
to_formants(::Nothing) = Formant[]
"Type-asserted `to_formants` for values read from parameter Dicts."
_formants(x)::Vector{Formant} = to_formants(x)
