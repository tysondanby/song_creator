# test/helpers.jl — shared test utilities

const SR = 44100
const TEST_OUT = joinpath(@__DIR__, "output")
mkpath(TEST_OUT)
const QUICK = get(ENV, "SYNTHENGINE_QUICK", "0") == "1"

"A pure-sine test instrument with a given envelope (no calibration, unit volume)."
sine_inst(; env=Dict(:attack => 0.01, :release => 0.1), extra...) =
    Instrument("Sine", AdditiveModel(); params=Dict(:partials => [(1.0, 0.0)], :env => env, extra...), normalize=false)

"Mono render of an element (sum of all stems), no bus effects or mastering."
render_mono(el; sr=SR, seed=1, tuning=Tuning(:equal)) = render(el, sr; seed=seed, tuning=tuning)

"RMS of x over [t0, t0+dur] seconds."
rms_at(x, t0, dur; sr=SR) = (i0 = round(Int, t0 * sr) + 1; i1 = min(length(x), i0 + round(Int, dur * sr) - 1);
                              sqrt(sum(abs2, @view x[i0:i1]) / max(i1 - i0 + 1, 1)))

"Peak amplitude in a window."
peak_at(x, t0, dur; sr=SR) = (i0 = round(Int, t0 * sr) + 1; i1 = min(length(x), i0 + round(Int, dur * sr) - 1);
                               maximum(abs, @view x[i0:i1]))

"Pitch (Hz) of x around time t (YIN on a 60 ms window)."
pitch_at(x, t; sr=SR, fmin=40.0) = detect_pitch(x, sr; t0=t, dur=0.06, fmin=fmin)

"Cents between two frequencies."
cents(a, b) = 1200 * log2(a / b)

"Magnitude (dB re max) of the spectrum of x near frequency f."
function level_near(x, f; sr=SR, t0=0.0, dur=Inf, tol=0.02)
    fr, db = average_spectrum(x, sr; t0=t0, dur=dur, nfft=16384)
    m = (fr .>= f * (1 - tol)) .& (fr .<= f * (1 + tol))
    return maximum(db[m]) - maximum(db)
end

"Is the envelope-level function continuous (max jump between consecutive 0.1 ms samples ≤ tol)?"
function max_level_jump(env::Envelope, gate; dt=1e-4, tmax=gate + env.release + 0.1)
    prev = envelope_level(env, 0.0, gate)
    worst = 0.0
    t = dt
    while t <= tmax
        v = envelope_level(env, t, gate)
        worst = max(worst, abs(v - prev))
        prev = v
        t += dt
    end
    return worst
end
