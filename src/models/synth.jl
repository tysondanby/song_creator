# src/models/synth.jl
# Virtual-analog synthesizer voice (for the synth lead/pad/bass presets): detuned
# band-limited oscillators, sub oscillator, noise, and a resonant state-variable
# lowpass with its own envelope, key tracking, and velocity sensitivity.

"""
Virtual-analog model. Parameters:

- `:oscs` — `[(wave, level_db, detune_cents, octave), …]`, wave ∈ `:saw, :square, :pulse,
  :triangle, :sine`; `:pulse_width`.
- `:unison` (voices per oscillator), `:spread` (cents between unison voices).
- `:sub_db` square sub-oscillator one octave down; `:noise_db`.
- `:cutoff` (Hz), `:q`, `:key_track` (0–1), `:vel_cutoff` (octaves at full velocity),
  `:fenv` — `(amount_octaves, attack, decay)` filter envelope.
- `:drive` — soft saturation before the filter.
"""
struct SynthModel_VA <: SynthModel end

function _va_wave(w::Symbol, fv::Vector{Float64}, sr::Float64, pw::Float64, ph::Float64)
    w in (:saw, :square, :pulse, :triangle) && return bl_wave(w, fv, sr; phase0=ph, width=pw)
    return sine_osc(fv, sr; phase0=ph)
end

function synthesize(::SynthModel_VA, ctx::VoiceContext)
    p = params_at(ctx.params, 0.0)
    sr = ctx.sr
    n = ctx.n
    out = zeros(n)
    n == 0 && return out
    pw = fparam(p, :pulse_width, 0.35)
    uni = _i(get(p, :unison, 1))
    spread = fparam(p, :spread, 12.0)
    for o in get(p, :oscs, [(:saw, 0.0, 0.0, 0)])
        w, lvl, det, oct = Symbol(o[1]), _f(o[2]), _f(o[3]), _f(o[4])
        for u in 1:uni
            off = uni == 1 ? 0.0 : spread * ((u - 1) / (uni - 1) - 0.5)
            fv = ctx.freq .* (2.0^oct * cents_to_ratio(det + off))
            out .+= (db_to_amp(lvl) / sqrt(uni)) .* _va_wave(w, fv, sr, pw, rand(ctx.rng))
        end
    end
    if haskey(p, :sub_db)
        # the sub fades out below ~30 Hz (inaudible rumble that only muddies the low end)
        subf = ctx.freq .* 0.5
        w = clamp((subf[1] - 22.0) / 16.0, 0.0, 1.0)
        w > 0 && (out .+= (w * db_to_amp(fparam(p, :sub_db, -6.0))) .* bl_wave(:square, subf, sr))
    end
    if haskey(p, :noise_db)
        out .+= db_to_amp(fparam(p, :noise_db, -30.0)) .* white_noise(ctx.rng, n)
    end
    drive = fparam(p, :drive, 0.0)
    if drive > 0
        g = 1 + 4drive
        out .= tanh.(g .* out) ./ tanh(g)
    end
    # resonant lowpass with envelope
    cutoff = fparam(p, :cutoff, 4000.0)
    kt = fparam(p, :key_track, 0.5)
    q = fparam(p, :q, 0.9)
    vc = fparam(p, :vel_cutoff, 1.0)
    fe = get(p, :fenv, (2.0, 0.005, 0.3))
    famt, fatt, fdec = _f(fe[1]), max(_f(fe[2]), 1e-4), max(_f(fe[3]), 1e-4)
    base = cutoff * (ctx.freq[1] / 261.63)^kt * 2.0^(vc * (ctx.velocity - 1))
    svf = SVF()
    @inbounds for i in 1:n
        t = (i - 1) / sr
        e = t < fatt ? t / fatt : exp(-(t - fatt) / fdec)
        if (i & 15) == 1
            set!(svf, base * 2.0^(famt * e), q, sr)
        end
        out[i] = tick(svf, out[i])[1]
    end
    dc = DCBlocker(sr; fc=15.0)             # like the output coupling capacitor of an analog synth
    @inbounds for i in 1:n
        out[i] = tick(dc, out[i])
    end
    _add_sample_layer!(out, p, ctx)
    return out
end

# Model names usable in profile `:model` overrides and project files
MODEL_NAMES[:additive] = AdditiveModel
MODEL_NAMES[:pluck] = PluckModel
MODEL_NAMES[:drum] = DrumModel
MODEL_NAMES[:sourcefilter] = SourceFilterModel
MODEL_NAMES[:va] = SynthModel_VA
MODEL_NAMES[:waveguide] = WaveguideModel
