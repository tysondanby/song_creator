# src/models/sourcefilter.jl
# Source–filter model for voices, brass, reeds, bowed strings, and flutes: a
# phase-coherent harmonic source (exact, alias-free, follows vibrato/bends) shaped
# by fixed-Hz formants and EQ curves evaluated at each harmonic's frequency.
# Formants/EQ may morph over time (vowel glides, wah mutes), and each harmonic
# can have its own attack time (brass brightness build-up).

"""
Source–filter model. Parameters:

- `:source` — harmonic amplitude law: `:glottal` (voice), `:saw` (bowed string, uses
  `:bow_pos`), `:brass`, `:reed_odd` (clarinet: even harmonics weak below `:even_cut_hz`),
  `:conical` (saxophone), `:flute`.
- `:tilt` dB/octave; `:vel_tilt` extra dB/oct darkening per unit velocity below 1.
- `:cutoff_harm` (brass): harmonic number of the spectral roll-off at full velocity,
  `:vel_cutoff` exponent (louder → brighter).
- `:formants` — `[(freq, bw, gain_db), …]` at fixed Hz; `:formant_floor_db`;
  `:formant_mode` — `:parallel` (sum of peaks with the given gains) or `:cascade` (Klatt-style:
  F1–F3 as a product of resonators — natural vowel spectra — plus F4+ in parallel).
- `:body_detail` — Dict(`:n, :fmin, :fmax, :q, :depth_db, :seed`): a dense, irregular set of sharp
  body resonances (peaks and dips). Evaluated at each control block's current pitch, so under
  vibrato every harmonic's level flickers, as on real bowed strings.
- `:pulse_noise` — Dict(`:level` dB, `:width` (fraction of a period), `:hp, :lp`): noise bursts
  synchronised to each period (bow stick–slip scrape, glottal-pulse breath, reed buzz).
  `:formant_tracking` → raise F1 to follow f0 when f0 approaches it (sopranos).
- `:eq` — `[(kind, fc, q, gain_db), …]` biquad-shaped weights (e.g. bell high-pass);
  `:mute_eq` — same, for mutes (kept separate so profiles can swap them).
- `:harm_attack` — `(τ, spread)`: harmonic k reaches full level with time constant
  `τ·(1+spread·(k−1))`.
- `:scoop` — `(cents, time)`: onset pitch scoop from below.
- `:jitter` (fraction) / `:shimmer` (fraction): random pitch/amplitude micro-fluctuation.
- `:max_harm`, `:max_hz` limit the harmonic count.
- Noise: `:noise` (onset transient, e.g. flute chiff / tongue / consonant-like burst) and
  `:sustain_noise` (breath, bow hair, aspiration) — see `AdditiveModel`.
"""
struct SourceFilterModel <: SynthModel end

function _source_amps(p::Params, f0::Float64, K::Int, vel::Float64)
    src = Symbol(get(p, :source, :glottal))
    tilt = fparam(p, :tilt, -9.0) - fparam(p, :vel_tilt, 0.0) * (1 - vel)
    a = Vector{Float64}(undef, K)
    for k in 1:K
        a[k] = db_to_amp(tilt * log2(k))
    end
    if src == :saw
        β = fparam(p, :bow_pos, 0.11)
        for k in 1:K
            a[k] *= max(abs(sin(π * k * β)), 0.05) / max(abs(sin(π * β)), 0.05)
        end
    elseif src == :brass || src == :conical
        kc = fparam(p, :cutoff_harm, 8.0) * (0.25 + 0.75vel^fparam(p, :vel_cutoff, 1.0))
        for k in 1:K
            a[k] *= exp(-max(k - 1, 0) / kc)
        end
    elseif src == :reed_odd
        cut = fparam(p, :even_cut_hz, 1600.0)
        ev = db_to_amp(fparam(p, :even_db, -24.0))
        for k in 2:2:K
            fk = k * f0
            a[k] *= fk < cut ? ev : ev + (1 - ev) * min(1.0, (fk - cut) / cut)
        end
    elseif src == :flute
        # strong fundamental, quickly falling upper harmonics, slightly stronger 2nd in low register
        for k in 1:K
            a[k] *= k == 2 ? db_to_amp(fparam(p, :second_db, -6.0)) / db_to_amp(tilt) : 1.0
        end
    end
    return a
end

"Cascade-formant magnitude: product of 2nd-order resonators normalised to 1 at DC."
@inline function _cascade(f::Float64, fm::AbstractVector{Formant})
    w = 1.0
    @inbounds for x in fm
        F, B = x.freq, max(x.bw, 1.0)
        w *= F^2 / sqrt((F^2 - f^2)^2 + (f * B)^2)        # relative levels follow from F and B
    end
    return w
end

"Seeded dense body resonances: (freqs, Qs, signs) for `:body_detail`."
function _detail_peaks(d)
    n = _i(get(d, :n, 48)); fmin = _f(get(d, :fmin, 200.0)); fmax = _f(get(d, :fmax, 6000.0))
    q = get(d, :q, (12.0, 35.0))
    r = Xoshiro(UInt64(_i(get(d, :seed, 17))))
    fr = [fmin * (fmax / fmin)^rand(r) for _ in 1:n]
    qs = [_f(q[1]) + (_f(q[2]) - _f(q[1])) * rand(r) for _ in 1:n]
    sg = [rand(r) < 0.6 ? 1.0 : -1.0 for _ in 1:n]
    return fr, qs, sg
end

"Spectral weight at frequency f from formants, body detail and EQ curves."
function _filter_weight(f::Float64, fm::Vector{Formant}, floor_db::Float64, eqs::Vector{Biquad}, sr::Float64;
                        cascade::Bool=false, detail=nothing)
    w = if isempty(fm)
        1.0
    elseif cascade
        # Klatt-style: F1–F3 in cascade (vowel identity, natural relative levels) and the higher
        # formants in parallel, scaled to the F1 peak (speech/singing brilliance above 3 kHz)
        c = @view fm[1:min(3, length(fm))]
        wc = _cascade(f, c)
        if length(fm) > 3
            ref = _cascade(fm[1].freq, c)
            for i in 4:length(fm)
                x = fm[i]
                wc += ref * db_to_amp(x.gain_db) * resonance_mag(f, x.freq, x.bw)
            end
        end
        max(wc, db_to_amp(floor_db) * _cascade(fm[1].freq, c))
    else
        spectral_envelope(f, fm; floor_db=floor_db)
    end
    for bq in eqs
        w *= magnitude(bq, f, sr)
    end
    if detail !== nothing
        fr, qs, sg, depth = detail
        # squared (power) responses: sharp, separated peaks/dips, so a small pitch change moves a
        # harmonic on or off a resonance
        acc = 0.0
        @inbounds for i in eachindex(fr)
            acc += sg[i] * resonance_mag(f, fr[i], fr[i] / qs[i])^2
        end
        w *= db_to_amp(depth * clamp(acc, -1.2, 1.2))
    end
    return w
end

function _eq_biquads(p::Params, sr::Float64)
    eqs = Biquad[]
    for key in (:eq, :mute_eq)
        for e in get(p, key, [])
            push!(eqs, Biquad(Symbol(e[1]), _f(e[2]), sr; q=_f(e[3]), gain_db=length(e) >= 4 ? _f(e[4]) : 0.0))
        end
    end
    return eqs
end

function _formants_for(p::Params, f0::Float64)
    fm = copy(_formants(get(p, :formants, nothing)))
    if get(p, :formant_tracking, false) && !isempty(fm)
        F1 = fm[1]
        if f0 > 0.85F1.freq
            fm[1] = Formant(1.08 * f0, F1.bw, F1.gain_db)   # (not `1.08f0`: that is a Float32 literal!)
        end
    end
    return fm
end

"Harmonic amplitudes (source × filter) for parameters `p` at fundamental `f0`."
function _harmonic_amps(p::Params, f0::Float64, K::Int, vel::Float64, sr::Float64)
    a = _source_amps(p, f0, K, vel)
    fm = _formants_for(p, f0)
    floor_db = fparam(p, :formant_floor_db, -50.0)
    eqs = _eq_biquads(p, sr)
    cascade = Symbol(get(p, :formant_mode, :parallel)) == :cascade
    bd = get(p, :body_detail, nothing)
    detail = bd === nothing ? nothing : (_detail_peaks(bd)..., fparam(bd, :depth_db, 8.0))
    for k in 1:K
        a[k] *= _filter_weight(k * f0, fm, floor_db, eqs, sr; cascade=cascade, detail=detail)
    end
    return a
end

function synthesize(::SourceFilterModel, ctx::VoiceContext)
    sr = ctx.sr
    n = ctx.n
    out = zeros(n)
    n == 0 && return out
    p0 = params_at(ctx.params, 0.0)
    freq = copy(ctx.freq)
    # onset scoop and micro-fluctuations
    sc = get(p0, :scoop, (0.0, 0.05))
    if _f(sc[1]) != 0
        τ = max(_f(sc[2]), 1e-3)
        for i in 1:n
            freq[i] *= cents_to_ratio(-_f(sc[1]) * exp(-((i - 1) / sr) / τ))
        end
    end
    jit = fparam(p0, :jitter, 0.0)
    if jit > 0
        jr = substream(ctx.rng)
        jn = smooth_noise(jr, n, sr, 25.0) .+ 0.5 .* smooth_noise(jr, n, sr, 3.0)
        freq .*= 1 .+ jit .* jn
    end
    f_ref = ctx.freq[1]
    maxhz = min(fparam(p0, :max_hz, 0.45sr), 0.45sr)
    K = max(1, min(_i(get(p0, :max_harm, 80)), floor(Int, maxhz / max(maximum(freq), 1.0))))
    # Harmonic amplitudes per control block of B samples (morphing profiles, per-harmonic
    # attacks, and the Nyquist fade all change at control rate); samples interpolate
    # linearly between block boundaries, so the inner loop is a cheap recurrence.
    B = 128
    nb = cld(n, B) + 1
    # body detail must follow the moving pitch (vibrato), so it forces per-block evaluation
    static = is_static(ctx.params) && !haskey(p0, :body_detail)
    a_static = static ? _harmonic_amps(p0, f_ref, K, ctx.velocity, sr) : Float64[]
    PB = static ? nothing : [params_at(ctx.params, (b - 1) * B / sr) for b in 1:nb]
    E = Matrix{Float64}(undef, K, nb)
    for b in 1:nb
        idx = min(n, (b - 1) * B + 1)
        E[:, b] .= static ? a_static : _harmonic_amps(PB[b], freq[idx], K, ctx.velocity, sr)
    end
    # normalise so the loudest block has unit harmonic energy
    norm = maximum(sqrt(sum(abs2, @view E[:, b])) for b in 1:nb)
    norm = norm > 0 ? 1.0 / norm : 1.0
    ha = get(p0, :harm_attack, (0.0, 0.0))
    τa, spread = _f(ha[1]), _f(ha[2])
    nyq = 0.5sr
    @inbounds for b in 1:nb
        t = (b - 1) * B / sr
        fb = freq[min(n, (b - 1) * B + 1)]
        for k in 1:K
            g = norm
            τa > 0 && (g *= 1 - exp(-t / (τa * (1 + spread * (k - 1)))))
            g *= _nyq_gain(k * fb, nyq, 0.9)
            E[k, b] *= g
        end
    end
    shim = fparam(p0, :shimmer, 0.0)
    shimmer = shim > 0 ? 1 .+ shim .* smooth_noise(substream(ctx.rng), n, sr, 30.0) : nothing
    φ = integrate_phase(freq, sr)
    @inbounds for i in 1:n
        b = (i - 1) ÷ B + 1
        w = ((i - 1) % B) / B
        θ = 2π * φ[i]
        c2 = 2cos(θ)
        sk_1 = 0.0          # sin(0·θ)
        sk = sin(θ)         # sin(1·θ)
        acc = 0.0
        for k in 1:K
            a0 = E[k, b]
            acc += (a0 + w * (E[k, b + 1] - a0)) * sk
            sk, sk_1 = c2 * sk - sk_1, sk
        end
        out[i] = shimmer === nothing ? acc : acc * shimmer[i]
    end
    # period-synchronous noise (stick–slip scrape, glottal breath, reed buzz)
    if haskey(p0, :pulse_noise)
        d = p0[:pulse_noise]
        lvl = db_to_amp(fparam(d, :level, -24.0))
        width = fparam(d, :width, 0.06)
        x = colored_noise(substream(ctx.rng), n, sr; hp=get(d, :hp, 1500.0), lp=get(d, :lp, 8000.0))
        @inbounds for i in 1:n
            ph = φ[i] - floor(φ[i])
            dist = min(ph, 1.0 - ph) / width
            out[i] += lvl * exp(-dist * dist) * x[i]
        end
    end
    # breath/bow/onset noise also leaves through the bell, mute, and body EQ
    nz = zeros(n)
    _add_noise_layers!(nz, p0, ctx)
    for bq in _eq_biquads(p0, sr)
        process!(bq, nz)
    end
    # sung consonants (lyrics): voicing gain, frication, aspiration — all time-varying
    if PB !== nothing && haskey(p0, :voicing_db)
        _articulate!(out, nz, PB, B, ctx)
    else
        out .+= nz
    end
    _add_sample_layer!(out, p0, ctx)
    return out
end

"TPT state-variable band-pass (peak gain 1), coefficients updated per block."
mutable struct _SVF
    ic1::Float64
    ic2::Float64
end
@inline function _svf_bp!(s::_SVF, x::Float64, g::Float64, k::Float64)
    a1 = 1 / (1 + g * (g + k)); a2 = g * a1; a3 = g * a2
    v3 = x - s.ic2
    v1 = a1 * s.ic1 + a2 * v3
    v2 = s.ic2 + a2 * s.ic1 + a3 * v3
    s.ic1 = 2v1 - s.ic1; s.ic2 = 2v2 - s.ic2
    return k * v1
end
"Gain that gives band-passed unit-variance white noise unit RMS."
_bp_norm(f, q, sr) = 1 / sqrt(min(π * f / (q * sr), 1.0))

"""
Apply the lyric controls block by block: scale the voiced sound (and its breath noise) by
`:voicing_db`, then add band-passed frication (`:fric_db/_hz/_q`) and aspiration (`:asp_db`,
noise through the current F1–F3) with levels interpolated per sample.
"""
function _articulate!(out::Vector{Float64}, nz::Vector{Float64}, PB::Vector{Params}, B::Int, ctx::VoiceContext)
    n, sr = ctx.n, ctx.sr
    nb = length(PB)
    vg = [db_to_amp(fparam(p, :voicing_db, 0.0)) for p in PB]
    fl = [fparam(p, :fric_db, -100.0) for p in PB]
    al = [fparam(p, :asp_db, -100.0) for p in PB]
    @inbounds for i in 1:n
        b = (i - 1) ÷ B + 1
        w = ((i - 1) % B) / B
        out[i] = (out[i] + nz[i]) * (vg[b] + w * (vg[min(b + 1, nb)] - vg[b]))
    end
    rng = substream(ctx.rng)
    if maximum(fl) > -90
        s = _SVF(0.0, 0.0); s2 = _SVF(0.0, 0.0)      # two cascaded band-passes: s/sh/f stay distinct
        @inbounds for b in 1:nb
            i0 = (b - 1) * B + 1
            i0 > n && break
            f = min(fparam(PB[b], :fric_hz, 3000.0), 0.45sr); q = max(fparam(PB[b], :fric_q, 1.0), 0.2)
            g = tan(π * f / sr); k = 1 / q; nm = _bp_norm(f, 1.55q, sr)
            l0 = db_to_amp(fl[b]); l1 = db_to_amp(fl[min(b + 1, nb)])
            for i in i0:min(i0 + B - 1, n)
                w = (i - i0) / B
                out[i] += (l0 + w * (l1 - l0)) * nm * _svf_bp!(s2, _svf_bp!(s, randn(rng), g, k), g, k)
            end
        end
    end
    if maximum(al) > -90
        ss = [_SVF(0.0, 0.0) for _ in 1:3]
        @inbounds for b in 1:nb
            i0 = (b - 1) * B + 1
            i0 > n && break
            fm = _formants(get(PB[b], :formants, nothing))
            nf = min(3, length(fm))
            nf == 0 && continue
            gs = [tan(π * min(fm[j].freq, 0.45sr) / sr) for j in 1:nf]
            qs = [max(fm[j].freq / (2fm[j].bw), 1.0) for j in 1:nf]
            ws = [db_to_amp(fm[j].gain_db) * _bp_norm(fm[j].freq, qs[j], sr) for j in 1:nf]
            wn = 1 / sqrt(sum(db_to_amp(fm[j].gain_db)^2 for j in 1:nf))
            l0 = db_to_amp(al[b]); l1 = db_to_amp(al[min(b + 1, nb)])
            for i in i0:min(i0 + B - 1, n)
                x = randn(rng)
                y = 0.0
                for j in 1:nf
                    y += ws[j] * _svf_bp!(ss[j], x, gs[j], 1 / qs[j])
                end
                out[i] += (l0 + (i - i0) / B * (l1 - l0)) * wn * y
            end
        end
    end
    return out
end
