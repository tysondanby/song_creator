# src/dsp/noise.jl
# Seeded noise sources. Real instrument noise (snare wires, breath, cymbal wash)
# is broadband but spectrally shaped, so most callers use `colored_noise`.

"""
An independent random stream derived from `rng` with a single draw. Consumers whose number
of draws depends on the note length use their own sub-stream, so a shortened (choked/cut)
note is sample-identical to the full one up to the cut.
"""
substream(rng::AbstractRNG) = Xoshiro(rand(rng, UInt64))

"Uniform white noise in [-1, 1]."
white_noise(rng::AbstractRNG, n::Integer) = [2rand(rng) - 1.0 for _ in 1:n]

"Pink (−3 dB/octave) noise, Paul Kellet's refined filter. Roughly unit peak."
function pink_noise(rng::AbstractRNG, n::Integer)
    b0 = b1 = b2 = b3 = b4 = b5 = b6 = 0.0
    out = Vector{Float64}(undef, n)
    @inbounds for i in 1:n
        w = 2rand(rng) - 1.0
        b0 = 0.99886b0 + w * 0.0555179
        b1 = 0.99332b1 + w * 0.0750759
        b2 = 0.96900b2 + w * 0.1538520
        b3 = 0.86650b3 + w * 0.3104856
        b4 = 0.55000b4 + w * 0.5329522
        b5 = -0.7616b5 - w * 0.0168980
        out[i] = (b0 + b1 + b2 + b3 + b4 + b5 + b6 + w * 0.5362) * 0.11
        b6 = w * 0.115926
    end
    return out
end

"""
    colored_noise(rng, n, sr; hp=20, lp=sr/2, peaks=[], tilt=:white) -> Vector{Float64}

Broadband noise with a shaped spectrum: `tilt` (`:white`, `:pink`, or `:brown`),
then high/low-pass (12 dB/oct each, set `hp_q`/`lp_q` for resonance) and any number of
`(freq, q, gain_db)` peaking bands. Output is normalised to unit RMS.
"""
function colored_noise(rng::AbstractRNG, n::Integer, sr::Real; hp::Real=20.0, lp::Real=0.45sr,
                       hp_q::Real=0.7071, lp_q::Real=0.7071, peaks=(), tilt::Symbol=:white)
    x = tilt == :pink ? pink_noise(rng, n) : white_noise(rng, n)
    if tilt == :brown
        op = OnePole(80.0, sr)
        x = [tick(op, v) for v in x]
    end
    hp > 20 && process!(Biquad(:highpass, hp, sr; q=hp_q), x)
    lp < 0.45sr && process!(Biquad(:lowpass, lp, sr; q=lp_q), x)
    for pk in peaks
        process!(Biquad(:peak, pk[1], sr; q=pk[2], gain_db=pk[3]), x)
    end
    r = sqrt(sum(abs2, x) / max(n, 1))
    r > 0 && (x ./= r)
    return x
end

"""
    smooth_noise(rng, n, sr, rate_hz) -> Vector{Float64}

Slowly wandering random signal in roughly [-1, 1]: random control points every
`1/rate_hz` seconds joined by cosine interpolation. Used for vibrato drift,
jitter, and shimmer.
"""
function smooth_noise(rng::AbstractRNG, n::Integer, sr::Real, rate_hz::Real)
    out = zeros(n)
    n == 0 && return out
    step = max(1, round(Int, sr / max(rate_hz, 1e-3)))
    npts = n ÷ step + 3
    pts = [2rand(rng) - 1.0 for _ in 1:npts]
    @inbounds for i in 1:n
        k = (i - 1) ÷ step
        x = ((i - 1) - k * step) / step
        w = 0.5 * (1 - cos(π * x))
        out[i] = pts[k + 1] * (1 - w) + pts[k + 2] * w
    end
    return out
end
