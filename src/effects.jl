# src/effects.jl
# Effects. Each effect is an immutable settings struct; `process` builds fresh state on
# every call, so instruments and buses can be shared between threads and phrases.
#
#   process(fx, x, sr)        mono in → mono out (instrument insert chains, pre-pan)
#   process(fx, L, R, sr)     stereo in → stereo out (buses); defaults to per-channel mono

process(fx::AbstractEffect, L::Vector{Float64}, R::Vector{Float64}, sr::Real) =
    (process(fx, L, sr), process(fx, R, sr))

"Apply a chain of effects to a mono signal (the very end is faded so filter ringing never clicks)."
function process_chain(fxs::AbstractVector, x::Vector{Float64}, sr::Real)
    isempty(fxs) && return x
    for fx in fxs
        x = process(fx, x, sr)
    end
    return _fade_tail!(x, sr)
end

function _fade_tail!(x::Vector{Float64}, sr::Real; time::Real=0.004)
    f = min(length(x), round(Int, time * sr))
    @inbounds for k in 1:f
        x[end - f + k] *= (f - k) / f
    end
    return x
end
"Apply a chain of effects to a stereo signal."
function process_chain(fxs::AbstractVector, L::Vector{Float64}, R::Vector{Float64}, sr::Real)
    for fx in fxs
        L, R = process(fx, L, R, sr)
    end
    return L, R
end

# Effects compare and hash by value (so decoded project effects equal the originals).
Base.:(==)(a::T, b::T) where {T<:AbstractEffect} = all(getfield(a, f) == getfield(b, f) for f in fieldnames(T))
Base.hash(a::AbstractEffect, h::UInt) = foldl((acc, f) -> hash(getfield(a, f), acc), fieldnames(typeof(a)); init=hash(typeof(a), h))

"Extra time an effect needs after the input ends (reverb/delay tails, filter ringing)."
tail_seconds(::AbstractEffect) = 0.05

# ---------------------------------------------------------------------
"Static gain in dB."
struct Gain <: AbstractEffect
    db::Float64
end
Gain() = Gain(0.0)
process(fx::Gain, x::Vector{Float64}, sr::Real) = x .* db_to_amp(fx.db)

# ---------------------------------------------------------------------
"""
    EQ(bands)

Biquad equalizer; `bands` = `[(kind, freq, q, gain_db), …]` with kinds as for `Biquad`
(`:lowpass, :highpass, :peak, :lowshelf, :highshelf, :bandpass, :notch`).
"""
struct EQ <: AbstractEffect
    bands::Vector{Tuple{Symbol,Float64,Float64,Float64}}
end
EQ() = EQ([(:peak, 1000.0, 1.0, 0.0)])
EQ(bands::AbstractVector) = EQ([(Symbol(b[1]), Float64(b[2]), Float64(b[3]), length(b) >= 4 ? Float64(b[4]) : 0.0) for b in bands])
function process(fx::EQ, x::Vector{Float64}, sr::Real)
    y = copy(x)
    for (k, f, q, g) in fx.bands
        process!(Biquad(k, f, sr; q=q, gain_db=g), y)
    end
    return y
end

# ---------------------------------------------------------------------
"""
    Drive(; gain_db=24, tone=4500, tight=100, asym=0.15, mix=1.0, level_db=0, oversample=4)

Overdrive/distortion: pre-emphasis high-pass (`tight`), asymmetric soft clipping run at
`oversample`× the sample rate with antiderivative anti-aliasing, then a `tone` low-pass.
Saturation depends on the input level (soft playing is cleaner); the output keeps the
input's peak level.
"""
Base.@kwdef struct Drive <: AbstractEffect
    gain_db::Float64 = 24.0
    tone::Float64 = 4500.0
    tight::Float64 = 100.0
    asym::Float64 = 0.15
    mix::Float64 = 1.0
    level_db::Float64 = 0.0
    oversample::Int = 4
end

function process(fx::Drive, x::Vector{Float64}, sr::Real)
    isempty(x) && return copy(x)
    y = copy(x)
    process!(Biquad(:highpass, fx.tight, sr; q=0.7071), y)
    peak = maximum(abs, y) + 1e-12
    # Drive responds to absolute level like a real amp: playing softer cleans the tone up.
    # (Voices reach roughly ±1 at full velocity before the instrument's mix volume.)
    g = db_to_amp(fx.gain_db)
    os = max(fx.oversample, 1)
    up::Vector{Float64} = os > 1 ? DSP.resample(y, os // 1) : copy(y)
    _adaa_tanh!(up, g, fx.asym)
    z = os > 1 ? DSP.resample(up, 1 // os) : up
    z = length(z) >= length(x) ? z[1:length(x)] : vcat(z, zeros(length(x) - length(z)))
    dc = DCBlocker(sr)
    @inbounds for i in eachindex(z)
        z[i] = tick(dc, z[i])
    end
    process!(Biquad(:lowpass, fx.tone, sr; q=0.7071), z)
    zp = maximum(abs, z) + 1e-12
    z .*= peak / zp * db_to_amp(fx.level_db)      # keep the input's peak level
    return fx.mix == 1 ? z : (1 - fx.mix) .* x .+ fx.mix .* z
end

"Asymmetric tanh waveshaper (→ even harmonics) with first-order antiderivative anti-aliasing."
function _adaa_tanh!(up::Vector{Float64}, g::Float64, a::Float64)
    ta = tanh(a)
    prev = 0.0
    Fprev = _logcosh(a)
    @inbounds for i in eachindex(up)
        v = g * up[i]
        Fv = _logcosh(v + a) - v * ta
        Δ = v - prev
        up[i] = abs(Δ) > 1e-7 ? (Fv - Fprev) / Δ : tanh(0.5 * (v + prev) + a) - ta
        prev = v
        Fprev = Fv
    end
    return up
end

@inline _logcosh(x::Float64) = (ax = abs(x); ax + log1p(exp(-2ax)) - log(2.0))

# ---------------------------------------------------------------------
"""
    Cabinet(kind=:closed_4x12)

Speaker-cabinet coloration (EQ model of a mic'd cabinet): low resonance, mid scoop,
presence peak, and the steep top-end roll-off that turns raw distortion into a guitar
tone. Kinds: `:closed_4x12`, `:open_1x12`, `:combo_2x12`, `:bass_8x10`.
"""
struct Cabinet <: AbstractEffect
    kind::Symbol
end
Cabinet() = Cabinet(:closed_4x12)

const _CAB_EQ = Dict(
    :closed_4x12 => [(:highpass, 75.0, 0.8, 0.0), (:peak, 110.0, 1.4, 4.0), (:peak, 450.0, 1.0, -3.0),
                     (:peak, 2300.0, 1.6, 4.0), (:lowpass, 4800.0, 0.9, 0.0), (:lowpass, 5600.0, 0.6, 0.0)],
    :open_1x12   => [(:highpass, 90.0, 0.7, 0.0), (:peak, 130.0, 1.0, 2.0), (:peak, 1800.0, 1.2, 3.0),
                     (:peak, 3200.0, 2.0, 2.0), (:lowpass, 5800.0, 0.8, 0.0), (:lowpass, 7000.0, 0.6, 0.0)],
    :combo_2x12  => [(:highpass, 80.0, 0.7, 0.0), (:peak, 120.0, 1.2, 3.0), (:peak, 600.0, 1.0, -2.0),
                     (:peak, 2600.0, 1.4, 3.5), (:lowpass, 5200.0, 0.9, 0.0), (:lowpass, 6400.0, 0.6, 0.0)],
    :bass_8x10   => [(:highpass, 38.0, 0.8, 0.0), (:peak, 70.0, 1.0, 3.0), (:peak, 800.0, 1.0, 2.0),
                     (:lowpass, 3500.0, 0.8, 0.0), (:lowpass, 4500.0, 0.6, 0.0)],
)
process(fx::Cabinet, x::Vector{Float64}, sr::Real) = process(EQ(_CAB_EQ[fx.kind]), x, sr)

# ---------------------------------------------------------------------
"""
    Compressor(; threshold_db=-18, ratio=4, attack=0.005, release=0.08, knee_db=6, makeup_db=0)

Feed-forward RMS compressor with soft knee.
"""
Base.@kwdef struct Compressor <: AbstractEffect
    threshold_db::Float64 = -18.0
    ratio::Float64 = 4.0
    attack::Float64 = 0.005
    release::Float64 = 0.08
    knee_db::Float64 = 6.0
    makeup_db::Float64 = 0.0
end

function _comp_gain_db(fx::Compressor, lvl_db::Float64)
    over = lvl_db - fx.threshold_db
    k = fx.knee_db / 2
    if over <= -k
        return 0.0
    elseif over >= k
        return -over * (1 - 1 / fx.ratio)
    end
    return -(1 - 1 / fx.ratio) * (over + k)^2 / (2fx.knee_db)
end

function _compress(fx::Compressor, det::Vector{Float64}, sr::Real)
    n = length(det)
    gains = Vector{Float64}(undef, n)
    aa = exp(-1 / (fx.attack * sr))
    ar = exp(-1 / (fx.release * sr))
    rms = OnePole(1 / (2π * 0.01), sr)
    g = 0.0
    @inbounds for i in 1:n
        lvl = sqrt(max(tick(rms, det[i]^2), 1e-20))
        target = _comp_gain_db(fx, amp_to_db(lvl))
        coef = target < g ? aa : ar
        g = coef * g + (1 - coef) * target
        gains[i] = db_to_amp(g + fx.makeup_db)
    end
    return gains
end

process(fx::Compressor, x::Vector{Float64}, sr::Real) = x .* _compress(fx, x, sr)
function process(fx::Compressor, L::Vector{Float64}, R::Vector{Float64}, sr::Real)
    g = _compress(fx, max.(abs.(L), abs.(R)), sr)   # linked stereo
    return L .* g, R .* g
end

# ---------------------------------------------------------------------
"""
    Delay(; time=0.375, feedback=0.35, mix=0.25, lp=5000, pingpong=true)

Feedback echo with a low-passed feedback path; `pingpong` alternates echoes L/R.
"""
Base.@kwdef struct Delay <: AbstractEffect
    time::Float64 = 0.375
    feedback::Float64 = 0.35
    mix::Float64 = 0.25
    lp::Float64 = 5000.0
    pingpong::Bool = true
end
tail_seconds(fx::Delay) = fx.time * log(1e-3) / log(max(fx.feedback, 1e-3))

function process(fx::Delay, x::Vector{Float64}, sr::Real)
    L, R = process(fx, x, copy(x), sr)
    return 0.5 .* (L .+ R)
end
function process(fx::Delay, L::Vector{Float64}, R::Vector{Float64}, sr::Real)
    n = length(L)
    d = max(1, round(Int, fx.time * sr))
    bl, br = DelayLine(d + 4), DelayLine(d + 4)
    lpl, lpr = OnePole(fx.lp, sr), OnePole(fx.lp, sr)
    oL, oR = similar(L), similar(R)
    @inbounds for i in 1:n
        el = read_int(bl, d - 1)
        er = read_int(br, d - 1)
        if fx.pingpong
            write!(bl, 0.5 * (L[i] + R[i]) + fx.feedback * tick(lpr, er))
            write!(br, fx.feedback * tick(lpl, el))
        else
            write!(bl, L[i] + fx.feedback * tick(lpl, el))
            write!(br, R[i] + fx.feedback * tick(lpr, er))
        end
        oL[i] = L[i] + fx.mix * el
        oR[i] = R[i] + fx.mix * er
    end
    return oL, oR
end

# ---------------------------------------------------------------------
"""
    Chorus(; rate=0.8, depth_ms=2.5, base_ms=12, mix=0.4, voices=2)

Modulated short delays, opposite phase per channel for stereo width.
"""
Base.@kwdef struct Chorus <: AbstractEffect
    rate::Float64 = 0.8
    depth_ms::Float64 = 2.5
    base_ms::Float64 = 12.0
    mix::Float64 = 0.4
    voices::Int = 2
end

function _chorus_channel(fx::Chorus, x::Vector{Float64}, sr::Real, phase::Float64)
    n = length(x)
    dl = DelayLine(ceil(Int, (fx.base_ms + fx.depth_ms + 2) * 1e-3 * sr))
    y = similar(x)
    @inbounds for i in 1:n
        write!(dl, x[i])
        acc = 0.0
        for v in 1:fx.voices
            ph = phase + 2π * (v - 1) / fx.voices
            d = (fx.base_ms + fx.depth_ms * (0.5 + 0.5sin(2π * fx.rate * (i - 1) / sr + ph))) * 1e-3 * sr
            acc += read(dl, d)
        end
        y[i] = (1 - fx.mix) * x[i] + fx.mix * acc / fx.voices
    end
    return y
end
process(fx::Chorus, x::Vector{Float64}, sr::Real) = _chorus_channel(fx, x, sr, 0.0)
process(fx::Chorus, L::Vector{Float64}, R::Vector{Float64}, sr::Real) =
    (_chorus_channel(fx, L, sr, 0.0), _chorus_channel(fx, R, sr, π / 2))

# ---------------------------------------------------------------------
"""
    Rotary(; rate=6.5, depth=0.35, mix=0.7)

Rotating-speaker (Leslie) approximation for organs: amplitude and Doppler modulation
of a horn (highs) and drum (lows) at different rates, spread in stereo.
"""
Base.@kwdef struct Rotary <: AbstractEffect
    rate::Float64 = 6.5
    depth::Float64 = 0.35
    mix::Float64 = 0.7
end
function process(fx::Rotary, L::Vector{Float64}, R::Vector{Float64}, sr::Real)
    x = 0.5 .* (L .+ R)
    n = length(x)
    lo = copy(x); process!(Biquad(:lowpass, 800.0, sr), lo)
    hi = x .- lo
    dl_h, dl_l = DelayLine(round(Int, 0.004sr) + 8), DelayLine(round(Int, 0.004sr) + 8)
    oL, oR = similar(x), similar(x)
    @inbounds for i in 1:n
        t = (i - 1) / sr
        θh = 2π * fx.rate * t
        θl = 2π * fx.rate * 0.85 * t
        write!(dl_h, hi[i]); write!(dl_l, lo[i])
        h = read(dl_h, (1.5 + 1.0sin(θh)) * 1e-3 * sr)
        l = read(dl_l, (1.5 + 0.6sin(θl)) * 1e-3 * sr)
        ah = 1 - fx.depth * (0.5 + 0.5cos(θh))
        al = 1 - 0.5fx.depth * (0.5 + 0.5cos(θl))
        pan_h = 0.5 + 0.5sin(θh)
        pan_l = 0.5 + 0.5sin(θl)
        oL[i] = (1 - fx.mix) * L[i] + fx.mix * (ah * h * sqrt(1 - pan_h) + al * l * sqrt(1 - pan_l))
        oR[i] = (1 - fx.mix) * R[i] + fx.mix * (ah * h * sqrt(pan_h) + al * l * sqrt(pan_l))
    end
    return oL, oR
end
process(fx::Rotary, x::Vector{Float64}, sr::Real) = (r = process(fx, x, copy(x), sr); 0.5 .* (r[1] .+ r[2]))

# ---------------------------------------------------------------------
"""
    Reverb(; t60=1.8, size=1.0, damping=0.4, predelay=0.02, mix=1.0, width=1.0, diffusion=0.7)

8-line feedback-delay-network room reverb with frequency-dependent decay (`damping`:
high frequencies decay faster), input diffusion, and decorrelated stereo outputs.
On a send bus use `mix = 1.0` (wet only).
"""
Base.@kwdef struct Reverb <: AbstractEffect
    t60::Float64 = 1.8
    size::Float64 = 1.0
    damping::Float64 = 0.4
    predelay::Float64 = 0.02
    mix::Float64 = 1.0
    width::Float64 = 1.0
    diffusion::Float64 = 0.7
end
tail_seconds(fx::Reverb) = 1.2fx.t60 + fx.predelay

const _FDN_MS = [29.7, 37.1, 41.1, 43.7, 53.0, 59.3, 67.1, 73.7]
const _AP_MS = [4.77, 3.59, 12.73, 9.31]

function process(fx::Reverb, L::Vector{Float64}, R::Vector{Float64}, sr::Real)
    n = length(L)
    N = 8
    lens = [max(8, round(Int, ms * fx.size * 1e-3 * sr)) for ms in _FDN_MS]
    lines = [DelayLine(l + 2) for l in lens]
    gains = [10.0^(-3 * l / (fx.t60 * sr)) for l in lens]
    # damping: one-pole lowpass in each line, cutoff set so HF T60 ≈ (1-damping)·T60
    damp = [OnePole(clamp(12000.0 * (1 - fx.damping) + 1500.0, 500.0, 0.45sr), sr) for _ in 1:N]
    aps = [DelayLine(round(Int, ms * 1e-3 * sr) + 2) for ms in _AP_MS]
    apl = [round(Int, ms * 1e-3 * sr) for ms in _AP_MS]
    g_ap = fx.diffusion
    pd = max(1, round(Int, fx.predelay * sr))
    pre = DelayLine(pd + 2)
    oL, oR = zeros(n), zeros(n)
    s = zeros(N)
    @inbounds for i in 1:n
        write!(pre, 0.5 * (L[i] + R[i]))
        x = read_int(pre, pd - 1)
        for a in 1:4                                  # Schroeder allpass diffusion
            d = read_int(aps[a], apl[a] - 1)
            v = x + g_ap * d
            write!(aps[a], v)
            x = d - g_ap * v
        end
        for j in 1:N
            s[j] = tick(damp[j], read_int(lines[j], lens[j] - 1)) * gains[j]
        end
        tot = sum(s) * (2 / N)                        # Householder reflection
        for j in 1:N
            write!(lines[j], (s[j] - tot) + x * (isodd(j) ? 1.0 : -1.0) * 0.35)
        end
        wl = s[1] + s[3] - s[5] + s[7]
        wr = s[2] - s[4] + s[6] + s[8]
        mid = 0.5 * (wl + wr)
        side = 0.5 * (wl - wr) * fx.width
        oL[i] = (1 - fx.mix) * L[i] + fx.mix * (mid + side) * 0.5
        oR[i] = (1 - fx.mix) * R[i] + fx.mix * (mid - side) * 0.5
    end
    return oL, oR
end
process(fx::Reverb, x::Vector{Float64}, sr::Real) = (r = process(fx, x, copy(x), sr); 0.5 .* (r[1] .+ r[2]))

# ---------------------------------------------------------------------
"""
    ConvolutionReverb(ir_left, ir_right; mix=1.0)
    ConvolutionReverb(; t60=2.0, sr=44100, seed=1, mix=1.0)   # synthetic room IR

Convolution with a stereo impulse response (FFT overlap-add). The keyword form builds
a synthetic IR: sparse early reflections + exponentially decaying, progressively
darker decorrelated noise.
"""
struct ConvolutionReverb <: AbstractEffect
    irL::Vector{Float64}
    irR::Vector{Float64}
    mix::Float64
end
ConvolutionReverb(irL::AbstractVector, irR::AbstractVector; mix::Real=1.0) =
    ConvolutionReverb(Float64.(irL), Float64.(irR), Float64(mix))
function ConvolutionReverb(; t60::Real=2.0, sr::Real=44100, seed::Integer=1, mix::Real=1.0)
    L, R = synthetic_ir(t60, sr; seed=seed)
    return ConvolutionReverb(L, R, Float64(mix))
end
tail_seconds(fx::ConvolutionReverb) = length(fx.irL) / 44100

"Synthetic stereo room impulse response with frequency-dependent decay."
function synthetic_ir(t60::Real, sr::Real; seed::Integer=1, predelay::Real=0.012)
    rng = Xoshiro(seed)
    n = round(Int, (1.2t60 + predelay) * sr)
    out = Vector{Vector{Float64}}(undef, 2)
    for ch in 1:2
        x = zeros(n)
        p0 = round(Int, predelay * sr)
        for _ in 1:14                                        # early reflections
            k = p0 + rand(rng, 1:round(Int, 0.08sr))
            k <= n && (x[k] += (2rand(rng) - 1) * 0.6)
        end
        lp = OnePole(14000.0, sr)
        r = t60_to_rate(t60)
        for i in (p0 + 1):n
            t = (i - p0) / sr
            set!(lp, max(1500.0, 14000.0 * exp(-2.0t / t60)), sr)   # gets darker as it decays
            x[i] += tick(lp, randn(rng)) * exp(-r * t) * 0.25
        end
        out[ch] = x ./ (sqrt(sum(abs2, x)) + 1e-12)
    end
    return out[1], out[2]
end

function _fft_convolve(x::Vector{Float64}, h::Vector{Float64})
    nx, nh = length(x), length(h)
    (nx == 0 || nh == 0) && return zeros(nx)
    B = nextpow(2, max(nh, 4096))
    nfft = nextpow(2, B + nh - 1)
    H = rfft(vcat(h, zeros(nfft - nh)))
    y = zeros(nx + nh - 1)
    for start in 1:B:nx
        stop = min(start + B - 1, nx)
        seg = vcat(x[start:stop], zeros(nfft - (stop - start + 1)))
        yseg = irfft(rfft(seg) .* H, nfft)
        m = min(nfft, length(y) - start + 1)
        @views y[start:start + m - 1] .+= yseg[1:m]
    end
    return y[1:nx]
end

function process(fx::ConvolutionReverb, L::Vector{Float64}, R::Vector{Float64}, sr::Real)
    m = 0.5 .* (L .+ R)
    wl = _fft_convolve(m, fx.irL)
    wr = _fft_convolve(m, fx.irR)
    return (1 - fx.mix) .* L .+ fx.mix .* wl, (1 - fx.mix) .* R .+ fx.mix .* wr
end
process(fx::ConvolutionReverb, x::Vector{Float64}, sr::Real) = (r = process(fx, x, copy(x), sr); 0.5 .* (r[1] .+ r[2]))
