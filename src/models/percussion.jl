# src/models/percussion.jl
# Layered drum/percussion model: inharmonic membrane/body modes with tension pitch
# sweep, stick/beater click, spectrally shaped (non-white) noise layers (snare wires,
# cymbal wash, clap bursts, shakers), metallic oscillator clusters, and dense
# cymbal mode clouds.

"""
Drum model. Every layer is optional; levels are in dB.

- `:tune_hz` fundamental (or `:follow_pitch => true` to use the note pitch).
- `:modes` — `[(ratio, level_db, t60), …]` relative to `tune_hz` (membrane modes,
  e.g. Bessel ratios 1.0, 1.59, 2.14, 2.30, 2.65, …). `:mode_vel` — how much louder higher
  modes get with velocity (dB at full velocity per mode index).
- `:sweep` — `(depth, time)`: pitch starts `depth`× higher and settles with time constant
  `time` (s); scaled by velocity.
- `:click` — Dict(`:level, :hp, :lp, :t60`).
- `:noise` — vector of Dicts (`:level, :hp, :lp, :hp_q, :lp_q, :peaks, :t60, :attack,
  :bursts, :burst_gap, :tilt`). Several layers model e.g. snare wires + shell noise.
- `:metal` — Dict(`:freqs` [Hz], `:level, :t60, :hp, :bp_hz, :bp_q, :square`) — clusters
  of inharmonic oscillators (hi-hats, cowbells).
- `:cloud` — Dict(`:n, :fmin, :fmax, :level, :t60, :t60_exp, :tilt`) — dense random modes
  for cymbal shimmer; `:t60_exp > 0` makes high modes die faster.
"""
struct DrumModel <: SynthModel end

"Natural ringing length (s) of a one-shot drum hit at its slowest layer, to ~−80 dB."
function natural_length(::DrumModel, p::Params, f0::Real=100.0)
    t = 0.05
    for (_, _, t60) in get(p, :modes, [])
        t = max(t, _f(t60))
    end
    haskey(p, :click) && (t = max(t, _f(get(p[:click], :t60, 0.01))))
    for d in get(p, :noise, [])
        tt = _f(get(d, :t60, 0.1)) + _f(get(d, :attack, 0.0)) +
             _i(get(d, :bursts, 1)) * _f(get(d, :burst_gap, 0.0))
        t = max(t, tt)
    end
    haskey(p, :metal) && (t = max(t, _f(get(p[:metal], :t60, 0.1))))
    haskey(p, :cloud) && (t = max(t, _f(get(p[:cloud], :t60, 1.0))))
    return 1.35t + 0.01
end
natural_length(::SynthModel, ::Params, f0::Real=100.0) = nothing

function synthesize(::DrumModel, ctx::VoiceContext)
    p = params_at(ctx.params, 0.0)
    sr = ctx.sr
    n = ctx.n
    vel = ctx.velocity
    out = zeros(n)
    n == 0 && return out
    f0 = get(p, :follow_pitch, false) ? ctx.freq[1] : fparam(p, :tune_hz, 100.0)
    # --- membrane / body modes with pitch sweep
    if haskey(p, :modes)
        modes = p[:modes]
        sweep = get(p, :sweep, (0.0, 0.05))
        depth = _f(sweep[1]) * (0.4 + 0.6vel)
        τ = max(_f(sweep[2]), 1e-4)
        fvec = Vector{Float64}(undef, n)
        @inbounds for i in 1:n
            fvec[i] = f0 * (1 + depth * exp(-((i - 1) / sr) / τ))
        end
        mv = fparam(p, :mode_vel, 3.0)
        ratios = Float64[m[1] for m in modes]
        amps = Float64[db_to_amp(_f(m[2]) - mv * (k - 1) * (1 - vel)) for (k, m) in enumerate(modes)]
        rates = Float64[t60_to_rate(_f(m[3])) for m in modes]
        phases = zeros(length(ratios))   # struck membranes start in phase (sharp transient)
        partial_bank!(out, fvec, ratios, amps, rates, rates, zeros(length(ratios)), sr; phases=phases)
    end
    # --- stick / beater click
    if haskey(p, :click)
        d = p[:click]
        lvl = db_to_amp(_f(get(d, :level, -12.0)))
        M = round(Int, 0.05sr)                 # generate the full layer, then truncate:
        m = min(n, M)                          # a choked hit must match an unchoked one until the choke
        x = colored_noise(ctx.rng, M, sr; hp=get(d, :hp, 1000.0), lp=_f(get(d, :lp, 8000.0)) * (0.5 + 0.5vel))
        r = t60_to_rate(_f(get(d, :t60, 0.006)))
        @inbounds for i in 1:m
            out[i] += lvl * x[i] * exp(-r * (i - 1) / sr)
        end
    end
    # --- shaped noise layers
    for d in get(p, :noise, [])
        lvl = db_to_amp(_f(get(d, :level, -10.0)))
        t60 = _f(get(d, :t60, 0.15))
        att = _f(get(d, :attack, 0.0005))
        bursts = _i(get(d, :bursts, 1))
        gap = _f(get(d, :burst_gap, 0.0))
        lp = _f(get(d, :lp, 10000.0)) * (0.6 + 0.4vel)
        M = ceil(Int, (1.35t60 + att + bursts * gap) * sr) + 1
        m = min(n, M)
        x = colored_noise(ctx.rng, M, sr; hp=get(d, :hp, 200.0), lp=lp, hp_q=get(d, :hp_q, 0.7071),
                          lp_q=get(d, :lp_q, 0.7071), peaks=get(d, :peaks, ()), tilt=get(d, :tilt, :white))
        r = t60_to_rate(t60)
        @inbounds for i in 1:m
            t = (i - 1) / sr
            e = 0.0
            for b in 0:(bursts - 1)
                tb = t - b * gap
                tb < 0 && continue
                g = b == bursts - 1 ? 1.0 : 0.7
                e += g * (tb < att ? tb / att : exp(-r * (tb - att)))
            end
            out[i] += lvl * e * x[i]
        end
    end
    # --- metallic oscillator cluster (inharmonic squares → band-pass)
    if haskey(p, :metal)
        d = p[:metal]
        lvl = db_to_amp(_f(get(d, :level, -10.0)))
        t60 = _f(get(d, :t60, 0.2))
        M = ceil(Int, 1.35t60 * sr) + 1
        m = min(n, M)
        x = zeros(M)
        sq = get(d, :square, true)
        for f in get(d, :freqs, [205.3, 304.4, 369.6, 522.7, 540.0, 800.0])
            fv = fill(_f(f) * (1 + 0.002 * (2rand(ctx.rng) - 1)), M)
            x .+= sq ? pulse_blep(fv, sr; phase0=rand(ctx.rng)) : sine_osc(fv, sr; phase0=rand(ctx.rng))
        end
        haskey(d, :bp_hz) && process!(Biquad(:bandpass, _f(d[:bp_hz]), sr; q=_f(get(d, :bp_q, 1.0))), x)
        haskey(d, :hp) && process!(Biquad(:highpass, _f(d[:hp]), sr; q=0.7071), x)
        rm = sqrt(sum(abs2, x) / max(M, 1))
        rm > 0 && (x ./= rm)
        r = t60_to_rate(t60)
        @inbounds for i in 1:m
            out[i] += lvl * x[i] * exp(-r * (i - 1) / sr)
        end
    end
    # --- dense cymbal mode cloud
    if haskey(p, :cloud)
        d = p[:cloud]
        nm = _i(get(d, :n, 80))
        fmin = _f(get(d, :fmin, 300.0))
        fmax = min(_f(get(d, :fmax, 16000.0)), 0.45sr)
        t60 = _f(get(d, :t60, 2.0))
        texp = _f(get(d, :t60_exp, 0.3))
        tilt = _f(get(d, :tilt, -2.0))
        lvl = db_to_amp(_f(get(d, :level, -6.0)))
        crng = Xoshiro(UInt64(get(d, :seed, 7)))   # fixed geometry: the same cymbal every hit
        freqs = sort([fmin * (fmax / fmin)^rand(crng) for _ in 1:nm])
        # peaky (not uniform) mode levels: individual cymbal tones stand out of the shimmer
        amps = Float64[db_to_amp(tilt * log2(f / fmin)) * (0.1 + 1.6rand(crng)^2) for f in freqs]
        amps .*= lvl / sqrt(sum(abs2, amps))
        rates = Float64[t60_to_rate(t60 * (f / 1000.0)^(-texp)) for f in freqs]
        M = ceil(Int, 1.35t60 * (fmin / 1000)^(-texp) * sr) + 1
        m = min(n, M)
        buf = zeros(m)
        phases = [2π * rand(ctx.rng) for _ in 1:nm]
        partial_bank!(buf, fill(1.0, m), freqs, amps, rates, rates, zeros(nm), sr; phases=phases)   # deterministic per sample
        out[1:m] .+= buf
    end
    _add_sample_layer!(out, p, ctx)
    return out
end
