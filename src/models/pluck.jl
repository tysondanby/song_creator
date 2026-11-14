# src/models/pluck.jl
# Extended Karplus–Strong plucked string: fractional-delay loop (tunes accurately and
# follows bends/vibrato/legato), frequency-dependent loop loss (high partials decay
# faster, automatically), pluck-position comb, velocity-dependent pick brightness,
# finger-mute on gate-off, pickup/body coloration, and natural/pinch harmonics.

"""
Plucked-string model. Parameters:

- `:t60` (s) decay of the fundamental at `:t60_ref_hz`; `:t60_exp` pitch dependence
  (higher notes decay faster when > 0).
- `:brightness` ∈ (0,1]: loop loss of high partials (1 = very bright/long, 0.5 = dull).
- `:pluck_pos` ∈ (0, 0.5): distance of the pick from the bridge (fraction of string).
- `:pick_lp` (Hz) excitation brightness at full velocity; `:pick_noise` ∈ [0,1] noisiness.
- `:mute_t60` (s) decay after gate-off (finger/palm damping).
- `:harmonic` (Int > 1) touch-node harmonic (12th fret = 2); `:pinch` (Int) pinch harmonic.
- `:pickup_pos` ∈ (0,0.5) electric pickup position comb; `:pickup_hz`, `:pickup_q` resonance.
- `:body` formants `[(freq, bw, gain_db), …]` (acoustic body), `:body_mix` ∈ [0,1].
- `:thump` Dict(`:level` dB, `:lp` Hz, `:t60` s) — slap/finger thump; `:fret_noise` dB.
- `:hammer_level` excitation level of legato (hammer-on/pull-off) onsets, re the pluck.
- `:polarization` — `(cents, mix, t60_ratio)`: a second, slightly detuned and differently
  damped vibration plane (beating, two-stage decay).
- `:stiffness` ∈ [0, 0.7): string stiffness — a dispersive all-pass in the loop makes upper
  partials progressively sharp (inharmonicity), as on real steel strings.
"""
struct PluckModel <: SynthModel end

function _pluck_excitation(p::Params, ctx::VoiceContext, L0::Float64, level::Float64)
    sr = ctx.sr
    vel = ctx.velocity
    len = max(4, round(Int, L0))
    harm = _i(get(p, :harmonic, 1))
    if harm > 1
        # periodic with L/h → only multiples of the h-th harmonic survive (touch harmonic)
        sub = max(2, round(Int, L0 / harm))
        base = [2rand(ctx.rng) - 1 for _ in 1:sub]
        e = [base[mod(i - 1, sub) + 1] for i in 1:len]
    else
        noise = fparam(p, :pick_noise, 0.6) * (0.35 + 0.65vel)   # soft plucks: rounder (flesh), less pick noise
        # blend of noise and a smooth "pluck shape" (triangle with apex at pluck_pos)
        pp = fparam(p, :pluck_pos, 0.2)
        e = Vector{Float64}(undef, len)
        apex = max(1, round(Int, pp * len))
        for i in 1:len
            tri = i <= apex ? i / apex : (len - i) / max(len - apex, 1)
            e[i] = (1 - noise) * (2tri - 1) + noise * (2rand(ctx.rng) - 1)
        end
    end
    # pick brightness: soft = darker. The excitation is one period of a periodic string
    # shape, so every filter is applied circularly — a seam would ring as a click forever.
    lp = fparam(p, :pick_lp, 6000.0) * (0.12 + 0.88vel^2)
    e3 = vcat(e, e, e, e)
    op = Biquad(:lowpass, lp, sr; q=0.6)
    process!(op, e3)
    op2 = Biquad(:lowpass, lp, sr; q=0.6)
    process!(op2, e3)
    e = e3[3len+1:4len]
    # pluck-position comb: notches at harmonics that have a node at the pick
    pp = fparam(p, :pluck_pos, 0.2)
    d = max(1, round(Int, pp * L0))
    c = [e[i] - e[mod(i - d - 1, len) + 1] for i in 1:len]
    pinch = _i(get(p, :pinch, 0))
    if pinch > 1
        dd = max(1, round(Int, L0 / pinch))
        for i in 1:len
            c[i] += 0.8 * e[mod(i - dd - 1, len) + 1]
        end
    end
    c .-= sum(c) / len
    m = maximum(abs, c)
    m > 0 && (c .*= level / m)
    return c
end

"""
One Karplus–Strong string loop. `t60_scale` scales the decay (second polarization) and
`freq` may differ from the context's (detuned polarization).
"""
function _ks_loop(p::Params, ctx::VoiceContext, freq::Vector{Float64}, exc::Vector{Float64},
                  legato_exc::Dict{Int,Vector{Float64}}, t60_scale::Float64)
    sr = ctx.sr
    n = ctx.n
    out = zeros(n)
    S = clamp(1.0 - fparam(p, :brightness, 0.8), 0.0, 0.5)   # 2-point loop lowpass coefficient
    t60_ref = fparam(p, :t60, 3.0) * t60_scale
    ref = fparam(p, :t60_ref_hz, 110.0)
    texp = fparam(p, :t60_exp, 0.6)
    mute = fparam(p, :mute_t60, 0.08)
    fmin = max(minimum(freq), 20.0)
    dl = DelayLine(ceil(Int, sr / fmin) + 8)
    gate_n = isfinite(ctx.gate) ? round(Int, ctx.gate * sr) : typemax(Int)
    prev = 0.0
    ρs = 1.0
    ap = -clamp(fparam(p, :stiffness, 0.0), 0.0, 0.7)     # all-pass coefficient (a < 0 → dispersion)
    apx1 = 0.0
    apy1 = 0.0
    apd = 0.0
    apf = -1.0
    active = Tuple{Int,Vector{Float64}}[]   # (start index, excitation) for legato taps
    @inbounds for i in 1:n
        f = freq[i]
        if ap != 0.0 && f != apf
            # phase delay of the dispersion all-pass at the fundamental (keeps the note in tune)
            ω1 = 2π * f / sr
            z = cis(-ω1)
            apd = -angle((ap + z) / (1 + ap * z)) / ω1
            apf = f
        end
        L = sr / f - S - apd                # compensate loop-filter and all-pass phase delay
        L = max(L, 2.0)
        # loop gain for the requested T60 of the fundamental at this pitch
        t60 = t60_ref * (f / ref)^(-texp)
        ω = 2π * f / sr
        Hmag = sqrt(max(1 - 2S * (1 - S) * (1 - cos(ω)), 1e-9))
        ρ_on = 10.0^(-3 / (f * t60)) / Hmag
        if i > gate_n
            ρ_off = 10.0^(-3 / (f * mute)) / Hmag
            ρs = ρs * 0.995 + ρ_off * 0.005  # smooth damping onset (≈ 5 ms)
        else
            ρs = ρ_on
        end
        s = read(dl, L - 1.0)
        if ap != 0.0
            v = ap * s + apx1 - ap * apy1
            apx1 = s
            apy1 = v
            s = v
        end
        y = min(ρs, 0.99999) * ((1 - S) * s + S * prev)
        prev = s
        if i <= length(exc)
            y += exc[i]
        end
        if haskey(legato_exc, i)
            push!(active, (i, legato_exc[i]))
        end
        if !isempty(active)
            for (st, e) in active
                j = i - st + 1
                j <= length(e) && (y += e[j])
            end
        end
        write!(dl, y)
        out[i] = y
    end
    return out
end

function synthesize(::PluckModel, ctx::VoiceContext)
    p = params_at(ctx.params, 0.0)
    sr = ctx.sr
    n = ctx.n
    freq = ctx.freq
    n == 0 && return zeros(n)
    exc = _pluck_excitation(p, ctx, sr / freq[1], 1.0)
    hammer = fparam(p, :hammer_level, 0.35)
    legato_exc = Dict{Int,Vector{Float64}}()
    for idx in ctx.legato_onsets
        (idx <= 1 || idx > n) && continue
        legato_exc[idx] = _pluck_excitation(p, ctx, sr / freq[idx], hammer)
    end
    out = _ks_loop(p, ctx, freq, exc, legato_exc, 1.0)
    # second polarization: the string also vibrates in the other plane, very slightly
    # detuned and damped differently → natural beating and a two-stage decay
    pol = get(p, :polarization, nothing)
    if pol !== nothing
        c, mix, tr = _f(pol[1]), _f(pol[2]), _f(pol[3])
        out2 = _ks_loop(p, ctx, freq .* cents_to_ratio(c), exc, legato_exc, tr)
        out .= (1 - mix) .* out .+ mix .* out2
    end
    # pickup position comb (electric) and pickup resonance
    if haskey(p, :pickup_pos)
        pk = fparam(p, :pickup_pos, 0.15)
        d = max(1, round(Int, pk * sr / freq[1]))
        combed = copy(out)
        for i in (d + 1):n
            combed[i] = out[i] - out[i - d]
        end
        out = combed
    end
    if haskey(p, :pickup_hz)
        process!(Biquad(:lowpass, fparam(p, :pickup_hz, 3500.0), sr; q=fparam(p, :pickup_q, 1.5)), out)
    end
    body = _formants(get(p, :body, nothing))
    if !isempty(body)
        mix = fparam(p, :body_mix, 0.6)
        wet = zeros(n)
        for fm in body
            tmp = copy(out)
            process!(Biquad(:bandpass, fm.freq, sr; q=fm.freq / max(fm.bw, 1.0)), tmp)
            wet .+= db_to_amp(fm.gain_db) .* tmp
        end
        out .= (1 - mix) .* out .+ mix .* wet
    end
    _pluck_extras!(out, p, ctx)
    _add_sample_layer!(out, p, ctx)
    return out
end

"Slap thump and fret noise transients."
function _pluck_extras!(out, p::Params, ctx::VoiceContext)
    sr = ctx.sr
    pk = maximum(abs, out) + 1e-9
    if haskey(p, :thump)
        d = p[:thump]
        lvl = db_to_amp(_f(get(d, :level, -6.0))) * pk * ctx.velocity
        m = min(ctx.n, round(Int, 0.08sr))
        x = colored_noise(ctx.rng, m, sr; hp=40.0, lp=_f(get(d, :lp, 400.0)))
        r = t60_to_rate(_f(get(d, :t60, 0.03)))
        for i in 1:m
            out[i] += lvl * x[i] * exp(-r * (i - 1) / sr)
        end
    end
    if haskey(p, :fret_noise)
        lvl = db_to_amp(fparam(p, :fret_noise, -24.0)) * pk * ctx.velocity
        m = min(ctx.n, round(Int, 0.03sr))
        x = colored_noise(ctx.rng, m, sr; hp=2500.0, lp=9000.0)
        r = t60_to_rate(0.012)
        for i in 1:m
            out[i] += lvl * x[i] * exp(-r * (i - 1) / sr)
        end
    end
    return out
end
