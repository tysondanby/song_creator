# src/models/additive.jl
# Additive synthesis with per-partial decay (one- or two-stage), inharmonic
# stretching, fixed-Hz body resonances (formants), velocity-dependent brightness,
# unison detuning (beating), and shaped-noise transients.

"""
    partial_bank!(out, freq, ratios, amps, rate_fast, rate_slow, w_fast, sr; phases)

Add decaying partials into `out`. Partial k has frequency `freq·ratios[k]` and amplitude
`amps[k]·(w_fast[k]·e^{-rate_fast[k]·t} + (1-w_fast[k])·e^{-rate_slow[k]·t})`.
Constant frequency uses an exact complex-rotation recurrence (fast); otherwise
the phase is integrated. Partials fade out near Nyquist (no aliasing).
"""
function partial_bank!(out::Vector{Float64}, freq::Vector{Float64}, ratios::Vector{Float64},
                       amps::Vector{Float64}, rate_fast::Vector{Float64}, rate_slow::Vector{Float64},
                       w_fast::Vector{Float64}, sr::Float64; phases::Vector{Float64}=zeros(length(ratios)))
    n = length(out)
    nyq = sr / 2
    if all(==(freq[1]), freq)
        f0 = freq[1]
        @inbounds for k in eachindex(ratios)
            fk = f0 * ratios[k]
            g = amps[k] * _nyq_gain(fk, nyq, 0.9)
            g == 0 && continue
            rot = cis(2π * fk / sr)
            m1 = rot * exp(-rate_fast[k] / sr)
            m2 = rot * exp(-rate_slow[k] / sr)
            z1 = g * w_fast[k] * cis(phases[k])
            z2 = g * (1 - w_fast[k]) * cis(phases[k])
            for i in 1:n
                out[i] += imag(z1) + imag(z2)
                z1 *= m1
                z2 *= m2
            end
        end
    else
        φ = integrate_phase(freq, sr)
        @inbounds for k in eachindex(ratios)
            r = ratios[k]
            a = amps[k]
            a == 0 && continue
            d1f = exp(-rate_fast[k] / sr)
            d2f = exp(-rate_slow[k] / sr)
            d1 = a * w_fast[k]
            d2 = a * (1 - w_fast[k])
            ph = phases[k]
            for i in 1:n
                g = _nyq_gain(freq[i] * r, nyq, 0.9)
                if g > 0
                    out[i] += g * (d1 + d2) * sin(2π * r * φ[i] + ph)
                end
                d1 *= d1f
                d2 *= d2f
            end
        end
    end
    return out
end

"""
Additive model. Parameters (all optional):

- `:partials` — explicit list of `(ratio, amp_db)` or `(ratio, amp_db, t60_scale)`; otherwise
  `n_partials` harmonics are generated with:
  - `:tilt` (dB/octave of partial number), `:odd_db` / `:even_db` offsets,
  - `:strike_pos` (0–0.5, comb-filter notches at multiples of 1/pos, e.g. piano hammer 1/8),
  - `:inharmonicity` B (stretched partials `k·√(1+B·k²)`), `:inharm_slope` (B doubles every
    `12/slope` semitones above C4).
- `:body` — fixed-Hz formants `[(freq, bw, gain_db), …]` weighting partials by absolute frequency
  (register-dependent timbre); `:body_floor_db`.
- `:vel_tilt` — extra dB/octave per unit of velocity below 1 (soft = darker).
- `:partial_t60` — T60 (s) of a partial at `:t60_ref_hz` (default 262 Hz); `:t60_exp` makes higher
  partials decay faster: `T60(f) = partial_t60·(f/ref)^(-t60_exp)`; `Inf` = no per-partial decay.
- `:two_stage` — `(w_fast, fast_ratio)`: weight of a fast "prompt" component that decays
  `fast_ratio`× faster (piano double decay).
- `:unison` — detunes in cents for coupled strings (e.g. `[-0.8, 0.0, 0.9]`) → beating.
- `:noise` — Dict(`:level` (dB re partials), `:t60`, `:hp`, `:lp`, `:peaks`, `:attack`) transient
  (hammer knock, key click, pick noise); `:sustain_noise` — Dict for steady breath/bow noise.
- `:sympathetic` — Dict(`:level_db, :detune, :t60_scale, :build`): undamped strings that share the
  note's harmonics ring along, slightly detuned — a slow-building, long, shimmering halo.
- `:soundboard` — Dict(`:t60, :mix, :n, :low_hz, :high_hz, :t60_exp, :box_hz, :box_db, :seed`):
  the strings drive a soundboard/case modelled as a dense set of damped modes (convolution), which
  gives an acoustic piano its bloom and resonance (grand: long, wide; upright: short, boxy).
"""
struct AdditiveModel <: SynthModel end

function _harmonic_table(p::Params, f0::Float64, velocity::Float64, midi::Float64, sr::Float64, rng)
    if haskey(p, :partials)
        tab = p[:partials]
        ratios = Float64[t[1] for t in tab]
        amps = Float64[db_to_amp(t[2]) for t in tab]
        t60s = Float64[length(t) >= 3 ? t[3] : 1.0 for t in tab]
    else
        nmax = _i(get(p, :n_partials, 30))
        nmax = max(1, min(nmax, floor(Int, 0.47sr / f0)))
        B0 = fparam(p, :inharmonicity, 0.0)
        B = B0 * 2.0^((midi - 60) / 12 * fparam(p, :inharm_slope, 0.0))
        tilt = fparam(p, :tilt, -6.0) + fparam(p, :vel_tilt, 0.0) * (1.0 - velocity) * -1
        odd = db_to_amp(fparam(p, :odd_db, 0.0))
        even = db_to_amp(fparam(p, :even_db, 0.0))
        sp = fparam(p, :strike_pos, 0.0)
        ratios = Float64[k * sqrt(1 + B * k^2) for k in 1:nmax]
        amps = Float64[]
        for k in 1:nmax
            a = db_to_amp(tilt * log2(k))
            a *= isodd(k) ? odd : even
            if sp > 0
                a *= max(abs(sin(π * k * sp)), 0.02)
            end
            push!(amps, a)
        end
        t60s = ones(nmax)
    end
    body = _formants(get(p, :body, nothing))
    if !isempty(body)
        floor_db = fparam(p, :body_floor_db, -40.0)
        ref = spectral_envelope(f0, body; floor_db=floor_db)
        for k in eachindex(amps)
            amps[k] *= spectral_envelope(f0 * ratios[k], body; floor_db=floor_db) / max(ref, 1e-6)
        end
    end
    return ratios, amps, t60s
end

function synthesize(::AdditiveModel, ctx::VoiceContext)
    p = params_at(ctx.params, 0.0)
    sr = ctx.sr
    n = ctx.n
    f0 = ctx.freq[1]
    out = zeros(n)
    ratios, amps, t60scale = _harmonic_table(p, max(f0, 1.0), ctx.velocity, ctx.midi, sr, ctx.rng)
    # normalise the partial set so the fundamental-weighted sum has unit peak-ish level
    s = sqrt(sum(abs2, amps))
    s > 0 && (amps ./= s)
    pt60 = fparam(p, :partial_t60, Inf)
    tref = fparam(p, :t60_ref_hz, 261.63)
    texp = fparam(p, :t60_exp, 0.0)
    ts = get(p, :two_stage, (0.0, 1.0))
    wf, fr = _f(ts[1]), _f(ts[2])
    unison = Float64.(collect(get(p, :unison, [0.0])))
    nk = length(ratios)
    rate_slow = Vector{Float64}(undef, nk)
    for k in 1:nk
        fk = f0 * ratios[k]
        t60 = pt60 * t60scale[k] * (max(fk, 20.0) / tref)^(-texp)
        rate_slow[k] = t60_to_rate(t60)
    end
    rate_fast = rate_slow .* fr
    wfast = fill(wf, nk)
    ug = 1.0 / sqrt(length(unison))
    for (ui, dc) in enumerate(unison)
        fr_vec = dc == 0 ? ctx.freq : ctx.freq .* cents_to_ratio(dc)
        phases = [2π * rand(ctx.rng) for _ in 1:nk]
        partial_bank!(out, fr_vec, ratios, amps .* ug, rate_fast, rate_slow, wfast, sr; phases=phases)
    end
    if haskey(p, :sympathetic)
        d = p[:sympathetic]
        lvl = db_to_amp(fparam(d, :level_db, -22.0))
        det = fparam(d, :detune, 2.5)
        ts = fparam(d, :t60_scale, 1.6)
        build = max(fparam(d, :build, 0.04), 1e-3)
        sr2 = substream(ctx.rng)
        rs = rate_slow ./ ts
        rb = rs .+ 1 / build
        ph = [2π * rand(sr2) for _ in 1:nk]
        fv = ctx.freq .* cents_to_ratio(det * (2rand(sr2) - 1))
        # rising-then-decaying response: e^{-rs t} − e^{-(rs + 1/build) t}
        partial_bank!(out, fv, ratios, amps .* lvl, rs, rs, zeros(nk), sr; phases=ph)
        partial_bank!(out, fv, ratios, amps .* -lvl, rb, rb, zeros(nk), sr; phases=ph)
    end
    _add_noise_layers!(out, p, ctx)
    haskey(p, :soundboard) && (out = _soundboard!(out, p[:soundboard], sr))
    _add_sample_layer!(out, p, ctx)
    return out
end

const _SOUNDBOARD_IR = Dict{UInt64,Vector{Float64}}()
const _SOUNDBOARD_LOCK = ReentrantLock()

"Impulse response of a soundboard/case: seeded damped modes, log-spaced, darker and shorter up high."
function soundboard_ir(d::AbstractDict, sr::Real)
    key = hash((sort([(String(k), string(v)) for (k, v) in d]), sr))
    lock(_SOUNDBOARD_LOCK) do
        get!(_SOUNDBOARD_IR, key) do
            n = _i(get(d, :n, 220)); lo = _f(get(d, :low_hz, 45.0)); hi = min(_f(get(d, :high_hz, 7000.0)), 0.45sr)
            t60 = _f(get(d, :t60, 0.8)); texp = _f(get(d, :t60_exp, 0.6))
            r = Xoshiro(UInt64(_i(get(d, :seed, 31))))
            len = round(Int, 1.3t60 * (lo / 200)^(-texp) * sr)
            len = clamp(len, round(Int, 0.05sr), round(Int, 4sr))
            h = zeros(len)
            for _ in 1:n
                f = lo * (hi / lo)^rand(r)
                a = (f / 200)^(-0.35) * (0.3 + 0.7rand(r))
                rate = t60_to_rate(max(t60 * (f / 200)^(-texp), 0.03))
                ph = 2π * rand(r)
                w = 2π * f / sr
                dk = exp(-rate / sr)
                g = a
                @inbounds for i in 1:len
                    h[i] += g * sin(w * (i - 1) + ph)
                    g *= dk
                end
            end
            if haskey(d, :box_hz)                       # upright case resonance
                process!(Biquad(:peak, _f(d[:box_hz]), sr; q=1.2, gain_db=_f(get(d, :box_db, 6.0))), h)
            end
            h ./= sqrt(sum(abs2, h)) + 1e-12
            h
        end
    end
end

function _soundboard!(out::Vector{Float64}, d::AbstractDict, sr::Real)
    mix = _f(get(d, :mix, 0.35))
    wet = _fft_convolve(out, soundboard_ir(d, sr))
    # keep the dry level reference: scale the wet part to the dry RMS
    rd = sqrt(sum(abs2, out) / max(length(out), 1)) + 1e-12
    rw = sqrt(sum(abs2, wet) / max(length(wet), 1)) + 1e-12
    return (1 - mix) .* out .+ (mix * rd / rw) .* wet
end

"Add transient (`:noise`) and steady (`:sustain_noise`) shaped-noise layers."
function _add_noise_layers!(out::Vector{Float64}, p::Params, ctx::VoiceContext)
    sr = ctx.sr
    n = ctx.n
    if haskey(p, :noise)
        d = p[:noise]
        lvl = db_to_amp(_f(get(d, :level, -20.0))) * (0.4 + 0.6ctx.velocity)
        t60 = _f(get(d, :t60, 0.05))
        att = _f(get(d, :attack, 0.001))
        M = ceil(Int, (t60 * 1.2 + att) * sr) + 1   # full layer, truncated (length-independent noise)
        m = min(n, M)
        lp = _f(get(d, :lp, 8000.0)) * (0.5 + 0.5ctx.velocity)
        x = colored_noise(ctx.rng, M, sr; hp=get(d, :hp, 60.0), lp=lp, peaks=get(d, :peaks, ()))
        r = t60_to_rate(t60)
        @inbounds for i in 1:m
            t = (i - 1) / sr
            e = t < att ? t / att : exp(-r * (t - att))
            out[i] += lvl * e * x[i]
        end
    end
    if haskey(p, :sustain_noise)
        d = p[:sustain_noise]
        lvl = db_to_amp(_f(get(d, :level, -30.0)))
        x = colored_noise(substream(ctx.rng), n, sr; hp=get(d, :hp, 200.0), lp=get(d, :lp, 6000.0), peaks=get(d, :peaks, ()))
        if get(d, :track_pitch, false)
            # breath/bow noise concentrated around the fundamental and its harmonics
            f0 = ctx.freq[1]
            y = zeros(n)
            for h in 1:4
                bp = Biquad(:bandpass, f0 * h, sr; q=get(d, :q, 4.0))
                tmp = copy(x)
                process!(bp, tmp)
                y .+= tmp ./ h
            end
            x = 0.5 .* x .+ y
        end
        if get(d, :through_formants, false)
            # aspiration: noise shaped by the same vocal-tract formants as the voiced source
            fm = _formants(get(p, :formants, nothing))
            if !isempty(fm)
                y = zeros(n)
                for f in fm
                    tmp = copy(x)
                    process!(Biquad(:bandpass, f.freq, sr; q=f.freq / max(f.bw, 1.0)), tmp)
                    y .+= db_to_amp(f.gain_db) .* tmp
                end
                x = y
            end
        end
        mod = 1 .+ 0.5 .* smooth_noise(substream(ctx.rng), n, sr, 12.0)
        @inbounds for i in 1:n
            out[i] += lvl * mod[i] * x[i]
        end
    end
    return out
end

# ---------------------------------------------------------------------
# Legacy oscillator model (the original engine's Oscillator/Harmonic API)
# ---------------------------------------------------------------------
"A harmonic overtone: frequency `ratio` × fundamental at linear `amplitude`."
struct Harmonic
    ratio::Float64
    amplitude::Float64
end

"""
Original-engine oscillator: a waveform function `w(t, freq)`, extra harmonics (same
waveform at `ratio × freq`), and white noise. Built-in waveforms (`sine_wave`,
`sawtooth_wave`, `square_wave`, `triangle_wave`) are rendered band-limited and
phase-correct.
"""
struct Oscillator
    wave_func::Function
    harmonics::Vector{Harmonic}
    noise_amp::Float64
end
Oscillator(w::Function, h::AbstractVector, noise::Real) = Oscillator(w, Harmonic[h...], Float64(noise))

struct LegacyModel <: SynthModel
    osc::Oscillator
end

function synthesize(m::LegacyModel, ctx::VoiceContext)
    osc = m.osc
    out = bandlimited(osc.wave_func, ctx.freq, ctx.sr)
    for h in osc.harmonics
        out .+= h.amplitude .* bandlimited(osc.wave_func, ctx.freq .* h.ratio, ctx.sr)
    end
    if osc.noise_amp > 0
        out .+= osc.noise_amp .* white_noise(ctx.rng, ctx.n)
    end
    return out
end

"""
Legacy constructor: `Instrument(name, Oscillator(...), Envelope(attack, release), is_percussion, volume=1.0)`.
Percussion keeps the old one-shot behaviour (gate closes after the attack).
"""
function Instrument(name::AbstractString, osc::Oscillator, env::Envelope, is_perc::Bool, user_vol::Real=1.0)
    params = Params(:env => env, :gate_mode => is_perc ? :attack_only : :gated, :mono => !is_perc,
                    :bus => is_perc ? :drums : :main, :ref_midi => is_perc ? 43.0 : 69.0)
    return Instrument(name, LegacyModel(osc); params=params, volume=user_vol, percussion=is_perc)
end

"Ringing length of a one-shot additive voice (bells): from its slowest partial decay."
function natural_length(::AdditiveModel, p::Params, f0::Real=261.63)
    pt60 = fparam(p, :partial_t60, Inf)
    isfinite(pt60) || return nothing
    scale = haskey(p, :partials) ? maximum(length(t) >= 3 ? _f(t[3]) : 1.0 for t in p[:partials]) : 1.0
    t = pt60 * scale * (max(f0, 20.0) / fparam(p, :t60_ref_hz, 261.63))^(-fparam(p, :t60_exp, 0.0))
    return 1.35t + 0.02
end
