# src/models/waveguide.jl
# Digital waveguide models (after Smith / Cook's STK): a bowed string with a nonlinear
# stick–slip bow junction, a clarinet (cylindrical bore + reed table), and a flute (jet
# delay + bore with a cubic jet nonlinearity). All delays are fractional and are updated
# every sample from the frequency trajectory, so vibrato, bends, and legato work.

"""
Waveguide model. `:kind` ∈ `:bowed`, `:clarinet`, `:flute`, `:sax` (conical bore with the reed
part-way along it — the buzzy, brassy saxophone tone). Parameters:

- `:pressure` — bow velocity / breath pressure at full velocity (0–1.2);
  `:vel_pressure` — how much velocity scales it.
- `:bow_pos` (bowed) — bow position as a fraction of the string (β).
- `:bow_slope` (bowed) — bow-friction table slope (higher = grittier).
- `:loss` — round-trip loss (0.9–0.999); `:brightness` — loop low-pass (0–1, 1 = brightest).
- `:reed_offset`, `:reed_slope` (clarinet) — reed reflection table.
- `:reed_pos` (sax) — reed position along the bore (0.1–0.4).
- `:jet_ratio` (flute) — jet length re bore length; `:jet_offset` — jet/edge offset (even
  harmonics); `:breath_noise` — turbulence.
- `:body` — fixed-Hz resonances `[(freq, bw, gain_db), …]` (instrument body), `:body_mix`.
- `:tune` — fine pitch correction in cents for the loop's filter delays.
- `:tone_hz` — output tone low-pass at full velocity (scaled down for soft notes).
"""
struct WaveguideModel <: SynthModel end

"Phase delay (samples) of the 2-point loop low-pass `(1-S) + S·z⁻¹` at ω."
_lp_delay(S::Float64) = S

function synthesize(::WaveguideModel, ctx::VoiceContext)
    p = params_at(ctx.params, 0.0)
    kind = Symbol(get(p, :kind, :bowed))
    out = kind == :clarinet ? _wg_clarinet(p, ctx) : kind == :flute ? _wg_flute(p, ctx) :
          kind == :sax ? _wg_sax(p, ctx) : _wg_bowed(p, ctx)
    # gentler blowing/bowing excites fewer upper harmonics: velocity-dependent tone filter
    tone = fparam(p, :tone_hz, 7000.0) * (0.1 + 0.9ctx.velocity^2)
    process!(Biquad(:lowpass, tone, ctx.sr; q=0.6), out)
    body = _formants(get(p, :body, nothing))
    if !isempty(body)
        mix = fparam(p, :body_mix, 0.6)
        wet = zeros(ctx.n)
        for fm in body
            tmp = copy(out)
            process!(Biquad(:bandpass, fm.freq, ctx.sr; q=fm.freq / max(fm.bw, 1.0)), tmp)
            wet .+= db_to_amp(fm.gain_db) .* tmp
        end
        out .= (1 - mix) .* out .+ mix .* wet
    end
    # breath/bow pressure is a DC drive; remove it (and its attack transient) from the output
    process!(Biquad(:highpass, 40.0, ctx.sr; q=0.7071), out)
    pk = maximum(abs, out; init=0.0)
    pk > 0 && (out ./= pk)
    _add_noise_layers!(out, p, ctx)
    return out
end

"Excitation envelope (bow speed / breath): fast rise, held while the gate is open, quick fall after."
function _wg_drive(p::Params, ctx::VoiceContext, peak::Float64)
    sr, n = ctx.sr, ctx.n
    att = fparam(p, :drive_attack, 0.03)
    rel = fparam(p, :drive_release, 0.05)
    gate_n = isfinite(ctx.gate) ? ctx.gate * sr : Inf
    d = Vector{Float64}(undef, n)
    @inbounds for i in 1:n
        t = (i - 1) / sr
        a = t < att ? t / att : 1.0
        if i > gate_n
            a *= exp(-((i - gate_n) / sr) / rel)
        end
        d[i] = peak * a
    end
    return d
end

function _wg_bowed(p::Params, ctx::VoiceContext)
    sr, n, freq = ctx.sr, ctx.n, ctx.freq
    vp = fparam(p, :vel_pressure, 0.3)   # soft notes must stay above the oscillation threshold
    bowv = _wg_drive(p, ctx, fparam(p, :pressure, 0.6) * ((1 - vp) + vp * ctx.velocity))
    β = clamp(fparam(p, :bow_pos, 0.127), 0.02, 0.5)
    slope = fparam(p, :bow_slope, 3.0)
    loss = fparam(p, :loss, 0.995)
    S = clamp(1 - fparam(p, :brightness, 0.8), 0.0, 0.5)
    tune = cents_to_ratio(fparam(p, :tune, 0.0))
    fmin = max(minimum(freq), 20.0)
    neck = DelayLine(ceil(Int, sr / fmin) + 8)
    bridge = DelayLine(ceil(Int, sr / fmin) + 8)
    out = zeros(n)
    prev = 0.0
    nlast = 0.0
    blast = 0.0
    jitter = smooth_noise(substream(ctx.rng), n, sr, 40.0)
    @inbounds for i in 1:n
        L = max(sr / (freq[i] * tune) - S, 4.0)          # loop = bridge + neck + loss-filter delay
        Lb = max(L * β, 1.5)
        Ln = max(L * (1 - β), 1.5)
        bl = read(bridge, Lb - 1.0)
        nl = read(neck, Ln - 1.0)
        # bridge reflection through the loss filter, nut reflection inverting
        bref = -loss * ((1 - S) * bl + S * prev)
        prev = bl
        nref = -nl
        sv = bref + nref
        vb = bowv[i] * (1 + 0.01 * jitter[i])
        Δ = vb - sv
        f = (abs(Δ * slope) + 0.75)^-4
        f = min(f, 1.0)
        newv = Δ * f
        write!(neck, bref + newv)
        write!(bridge, nref + newv)
        out[i] = bl
    end
    return out
end

function _wg_clarinet(p::Params, ctx::VoiceContext)
    sr, n, freq = ctx.sr, ctx.n, ctx.freq
    vp = fparam(p, :vel_pressure, 0.3)   # soft notes must stay above the oscillation threshold
    breath = _wg_drive(p, ctx, fparam(p, :pressure, 0.75) * ((1 - vp) + vp * ctx.velocity))
    noise_amt = fparam(p, :breath_noise, 0.04)
    noise = white_noise(substream(ctx.rng), n)
    roff = fparam(p, :reed_offset, 0.7)
    rslope = fparam(p, :reed_slope, -0.3)
    loss = fparam(p, :loss, 0.95)
    S = clamp(1 - fparam(p, :brightness, 0.5), 0.0, 0.5)
    tune = cents_to_ratio(fparam(p, :tune, 0.0))
    fmin = max(minimum(freq), 20.0)
    bore = DelayLine(ceil(Int, sr / (2fmin)) + 8)
    out = zeros(n)
    prev = 0.0
    @inbounds for i in 1:n
        L = max(0.5sr / (freq[i] * tune) - S, 2.0)      # quarter-wave: period = 2 × (bore + filter)
        bo = read(bore, L - 1.0)
        refl = -loss * ((1 - S) * bo + S * prev)       # open end: inverting, lossy
        prev = bo
        pm = breath[i] * (1 + noise_amt * noise[i])
        Δ = refl - pm
        r = clamp(roff + rslope * Δ, -1.0, 1.0)
        write!(bore, pm + Δ * r)
        out[i] = bo
    end
    return out
end

function _wg_flute(p::Params, ctx::VoiceContext)
    sr, n, freq = ctx.sr, ctx.n, ctx.freq
    vp = fparam(p, :vel_pressure, 0.3)   # soft notes must stay above the oscillation threshold
    breath = _wg_drive(p, ctx, fparam(p, :pressure, 1.1) * ((1 - vp) + vp * ctx.velocity))
    noise_amt = fparam(p, :breath_noise, 0.1)
    noise = white_noise(substream(ctx.rng), n)
    jr = fparam(p, :jet_ratio, 0.32)
    jrefl = fparam(p, :jet_reflection, 0.5)
    joff = fparam(p, :jet_offset, 0.25)
    joff3 = joff * (joff * joff - 1.0)
    erefl = fparam(p, :end_reflection, 0.5)
    loss = fparam(p, :loss, 0.97)
    lp = OnePole(fparam(p, :lp_hz, 4000.0), sr)
    tune = cents_to_ratio(fparam(p, :tune, 0.0))
    fmin = max(minimum(freq), 20.0)
    bore = DelayLine(ceil(Int, sr / fmin) + 8)
    jet = DelayLine(ceil(Int, sr / fmin) + 8)
    dc = DCBlocker(sr; fc=20.0)
    out = zeros(n)
    @inbounds for i in 1:n
        # like the STK flute, the jet drives the bore's 3/2 mode: size the bore for ⅔·f,
        # (measured: the oscillation period is ⅔ of the bore delay; the filter delay cancels out)
        L = max(1.5sr / (freq[i] * tune), 4.0)
        Lj = max(L * jr, 1.5)
        bo = read(bore, L - 1.0)
        temp = -loss * tick(lp, bo)                      # open-end reflection inverts
        temp = tick(dc, temp)
        pd = breath[i] * (1 + noise_amt * noise[i]) - jrefl * temp
        write!(jet, pd)
        jo = read(jet, Lj - 1.0)
        jx = jo + joff                                   # the jet is offset from the edge →
        jo = clamp(jx * (jx * jx - 1.0), -1.0, 1.0) - joff3   # asymmetric x³ − x → even harmonics
        write!(bore, jo + erefl * temp)
        out[i] = bo
    end
    return out
end

function _wg_sax(p::Params, ctx::VoiceContext)
    sr, n, freq = ctx.sr, ctx.n, ctx.freq
    vp = fparam(p, :vel_pressure, 0.3)
    breath = _wg_drive(p, ctx, fparam(p, :pressure, 0.75) * ((1 - vp) + vp * ctx.velocity))
    noise_amt = fparam(p, :breath_noise, 0.2)
    noise = white_noise(substream(ctx.rng), n)
    pos = clamp(fparam(p, :reed_pos, 0.2), 0.05, 0.45)
    roff = fparam(p, :reed_offset, 0.7)
    rslope = fparam(p, :reed_slope, 0.3)
    loss = fparam(p, :loss, 0.95)
    S = clamp(1 - fparam(p, :brightness, 0.5), 0.0, 0.5)
    tune = cents_to_ratio(fparam(p, :tune, 0.0))
    fmin = max(minimum(freq), 20.0)
    d0 = DelayLine(ceil(Int, sr / fmin) + 8)
    d1 = DelayLine(ceil(Int, sr / fmin) + 8)
    out = zeros(n)
    prev = 0.0
    last0 = 0.0
    last1 = 0.0
    @inbounds for i in 1:n
        L = max(sr / (freq[i] * tune) - S, 4.0)
        L0 = max((1 - pos) * L, 1.5)
        L1 = max(pos * L, 1.5)
        last0 = read(d0, L0 - 1.0)
        last1 = read(d1, L1 - 1.0)
        temp = -loss * ((1 - S) * last0 + S * prev)
        prev = last0
        y = temp - last1
        bp = breath[i] * (1 + noise_amt * noise[i])
        Δ = bp - y
        r = clamp(roff + rslope * Δ, -1.0, 1.0)
        write!(d1, temp)
        write!(d0, bp - Δ * r - temp)
        out[i] = y
    end
    return out
end
