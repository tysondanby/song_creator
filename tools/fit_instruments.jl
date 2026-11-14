# tools/fit_instruments.jl
# Fit instrument parameters to the reference recordings (Nelder–Mead on the summed
# `feature_distance` score of every reference of that preset) and store the result in
# src/instruments/fitted.json, which the library applies on load.
#
#   julia --project=tools -t auto tools/fit_instruments.jl [presets...] [--iters=N] [--dry]

using SynthEngine, SynthEngine.Instruments, Optim, Printf
const JSON = SynthEngine.JSON
include(joinpath(@__DIR__, "RefTools.jl"))
using .RefTools
const SE = SynthEngine

# (target, path, lo, hi[, :log]) — target is :default or a profile name; path indexes into the
# params (Symbol → Dict key, Int → vector/tuple element).
const SPECS = Dict{String,Vector{Any}}(
    "piano" => [(:default, (:tilt,), -10, -1), (:default, (:strike_pos,), 0.07, 0.17),
                (:default, (:partial_t60,), 3, 40, :log), (:default, (:t60_exp,), 0.2, 1.8),
                (:default, (:two_stage, 1), 0.4, 0.98), (:default, (:two_stage, 2), 2, 30, :log),
                (:default, (:noise, :level), -45, -8), (:default, (:noise, :lp), 500, 5000, :log),
                (:default, (:env, :attack), 0.0005, 0.012, :log), (:default, (:vel_tilt,), 0, 14),
                (:default, (:inharmonicity,), 5e-5, 2e-3, :log), (:default, (:body_floor_db,), -50, -10),
                (:default, (:soundboard, :t60), 0.3, 2.0, :log), (:default, (:soundboard, :mix), 0.2, 0.7)],
    "acoustic_guitar" => [(:default, (:t60,), 0.8, 12, :log), (:default, (:t60_exp,), 0, 1.5),
                          (:default, (:brightness,), 0.55, 0.995), (:default, (:pluck_pos,), 0.06, 0.35),
                          (:default, (:pick_lp,), 800, 12000, :log), (:default, (:pick_noise,), 0, 1),
                          (:default, (:body_mix,), 0, 1), (:default, (:stiffness,), 0, 0.5),
                          (:default, (:polarization, 1), 0.1, 3, :log), (:default, (:polarization, 2), 0, 0.6),
                          (:default, (:polarization, 3), 0.1, 1.5, :log)],
    "electric_guitar" => [(:default, (:t60,), 0.8, 14, :log), (:default, (:t60_exp,), 0, 1.5),
                          (:default, (:brightness,), 0.55, 0.995), (:default, (:pluck_pos,), 0.06, 0.35),
                          (:default, (:pick_lp,), 800, 12000, :log), (:default, (:pick_noise,), 0, 1),
                          (:default, (:pickup_pos,), 0.04, 0.3), (:default, (:pickup_hz,), 1500, 7000, :log),
                          (:default, (:pickup_q,), 0.5, 4, :log), (:default, (:stiffness,), 0, 0.5),
                          (:default, (:polarization, 1), 0.1, 3, :log), (:default, (:polarization, 2), 0, 0.6)],
    "electric_bass" => [(:default, (:t60,), 0.8, 12, :log), (:default, (:t60_exp,), 0, 1.5),
                        (:default, (:brightness,), 0.5, 0.99), (:default, (:pluck_pos,), 0.06, 0.35),
                        (:default, (:pick_lp,), 500, 8000, :log), (:default, (:pick_noise,), 0, 1),
                        (:default, (:pickup_pos,), 0.06, 0.35), (:default, (:pickup_hz,), 800, 5000, :log),
                        (:default, (:pickup_q,), 0.5, 4, :log), (:default, (:stiffness,), 0, 0.6),
                        (:default, (:polarization, 1), 0.1, 3, :log), (:default, (:polarization, 2), 0, 0.6)],
    # the registration (drawbars) is a musical choice, not fitted; the tonewheel physics are
    # (the key click is a tonewheel trait the electronic reference organs lack, so it isn't fitted)
    "organ" => [(:default, (:env, :attack), 0.001, 0.02, :log), (:default, (:env, :release), 0.01, 0.06, :log),
                (:default, (:sustain_noise, :level), -80, -30), (:default, (:sustain_noise, :hp), 300, 4000, :log),
                (:default, (:sustain_noise, :lp), 3000, 12000, :log)],
    "violin" => [(:default, (:body_detail, :depth_db), 7, 14), (:default, (:pulse_noise, :level), -45, -15), (:default, (:tilt,), -9, 0), (:default, (:bow_pos,), 0.04, 0.22), (:default, (:formant_floor_db,), -40, -8),
                 (:default, (:sustain_noise, :level), -55, -18), (:default, (:env, :attack), 0.015, 0.3, :log),
                 (:default, (:env, :sustain), 0.4, 1.0), (:default, (:env, :decay), 0.02, 0.6, :log),
                 (:default, (:harm_attack, 1), 0.003, 0.08, :log), (:default, (:max_hz,), 5000, 16000)],
    "cello" => [(:default, (:body_detail, :depth_db), 7, 14), (:default, (:pulse_noise, :level), -45, -15), (:default, (:tilt,), -9, 0), (:default, (:bow_pos,), 0.04, 0.22), (:default, (:formant_floor_db,), -40, -8),
                (:default, (:sustain_noise, :level), -55, -18), (:default, (:env, :attack), 0.015, 0.3, :log),
                (:default, (:env, :sustain), 0.4, 1.0), (:default, (:env, :decay), 0.02, 0.6, :log),
                (:default, (:harm_attack, 1), 0.003, 0.08, :log), (:default, (:max_hz,), 4000, 16000)],
    "trumpet" => [(:default, (:cutoff_harm,), 2, 25, :log), (:default, (:tilt,), -8, 4), (:default, (:vel_cutoff,), 0.3, 3),
                  (:default, (:eq, 1, 2), 100, 1200, :log), (:default, (:eq, 2, 2), 500, 3000, :log),
                  (:default, (:eq, 2, 4), -6, 14), (:default, (:eq, 3, 2), 2000, 12000, :log),
                  (:default, (:sustain_noise, :level), -60, -20), (:default, (:env, :attack), 0.005, 0.08, :log),
                  (:default, (:harm_attack, 1), 0.002, 0.05, :log)],
    "trombone" => [(:default, (:cutoff_harm,), 2, 25, :log), (:default, (:tilt,), -8, 4), (:default, (:vel_cutoff,), 0.3, 3),
                   (:default, (:eq, 1, 2), 60, 800, :log), (:default, (:eq, 2, 2), 250, 2000, :log),
                   (:default, (:eq, 2, 4), -6, 14), (:default, (:eq, 3, 2), 1500, 10000, :log),
                   (:default, (:sustain_noise, :level), -60, -20), (:default, (:env, :attack), 0.005, 0.1, :log)],
    "tuba" => [(:default, (:cutoff_harm,), 2, 25, :log), (:default, (:tilt,), -8, 4), (:default, (:eq, 1, 2), 30, 400, :log),
               (:default, (:eq, 2, 2), 150, 1200, :log), (:default, (:eq, 2, 4), -6, 14), (:default, (:eq, 3, 2), 600, 6000, :log),
               (:default, (:sustain_noise, :level), -60, -15), (:default, (:env, :attack), 0.005, 0.1, :log)],
    "flute" => [(:default, (:tilt,), -24, -4), (:default, (:second_db,), -20, 6), (:default, (:sustain_noise, :level), -45, -10),
                (:default, (:sustain_noise, :q), 1, 20, :log), (:default, (:noise, :level), -40, -6),
                (:default, (:env, :attack), 0.01, 0.15, :log), (:default, (:harm_attack, 1), 0.003, 0.1, :log)],
    "clarinet" => [(:default, (:tilt,), -12, 0), (:default, (:even_db,), -40, -5), (:default, (:even_cut_hz,), 600, 4000, :log),
                   (:default, (:eq, 1, 2), 1500, 12000, :log), (:default, (:eq, 2, 2), 600, 3000, :log), (:default, (:eq, 2, 4), -6, 10),
                   (:default, (:sustain_noise, :level), -60, -20), (:default, (:env, :attack), 0.005, 0.1, :log)],
    "saxophone" => [(:default, (:layers, 1, :mix), 0.15, 0.6), (:default, (:pulse_noise, :level), -45, -18), (:default, (:cutoff_harm,), 3, 30, :log), (:default, (:tilt,), -8, 3),
                    (:default, (:formants, 1, 1), 300, 900, :log), (:default, (:formants, 2, 1), 900, 2200, :log),
                    (:default, (:formants, 2, 3), -12, 6), (:default, (:formants, 3, 1), 2000, 4000, :log),
                    (:default, (:formants, 3, 3), -20, 2), (:default, (:sustain_noise, :level), -55, -18),
                    (:default, (:env, :attack), 0.005, 0.08, :log)],
    "oboe" => [(:default, (:cutoff_harm,), 3, 30, :log), (:default, (:tilt,), -8, 3), (:default, (:formants, 1, 1), 600, 1800, :log),
               (:default, (:formants, 2, 1), 1200, 2600, :log), (:default, (:formants, 2, 3), -12, 6), (:default, (:formants, 3, 1), 2200, 4500, :log),
               (:default, (:formants, 3, 3), -20, 2), (:default, (:eq, 1, 2), 100, 900, :log), (:default, (:sustain_noise, :level), -60, -25),
               (:default, (:env, :attack), 0.005, 0.08, :log)],
    "bassoon" => [(:default, (:cutoff_harm,), 3, 30, :log), (:default, (:tilt,), -8, 3), (:default, (:formants, 1, 1), 250, 800, :log),
                  (:default, (:formants, 2, 1), 700, 1800, :log), (:default, (:formants, 2, 3), -14, 4), (:default, (:formants, 3, 1), 1600, 3500, :log),
                  (:default, (:formants, 3, 3), -24, 0), (:default, (:sustain_noise, :level), -60, -25), (:default, (:env, :attack), 0.005, 0.08, :log)],
    "french_horn" => [(:default, (:cutoff_harm,), 2, 15, :log), (:default, (:tilt,), -8, 4), (:default, (:vel_cutoff,), 0.3, 3),
                      (:default, (:eq, 1, 2), 30, 300, :log), (:default, (:eq, 2, 2), 200, 1200, :log), (:default, (:eq, 2, 4), -6, 12),
                      (:default, (:eq, 3, 2), 1000, 6000, :log), (:default, (:sustain_noise, :level), -60, -25), (:default, (:env, :attack), 0.01, 0.12, :log)],
    # vowel formants fitted to spoken vowels (envelope features): F1/F2 of each vowel profile
    # (breath/tilt are not fitted: speech recordings are breathier than singing)
    "tenor" => [
                (:A, (:formants, 1, 1), 450, 900, :log), (:A, (:formants, 2, 1), 850, 1500, :log),
                (:E, (:formants, 1, 1), 300, 650, :log), (:E, (:formants, 2, 1), 1400, 2300, :log),
                (:I, (:formants, 1, 1), 220, 420, :log), (:I, (:formants, 2, 1), 1700, 2600, :log),
                (:O, (:formants, 1, 1), 300, 600, :log), (:O, (:formants, 2, 1), 600, 1100, :log),
                (:U, (:formants, 1, 1), 250, 450, :log), (:U, (:formants, 2, 1), 500, 1100, :log)],
    "bells" => [(:default, (:partial_t60,), 1, 20, :log), (:default, (:t60_exp,), 0, 1.5), (:default, (:noise, :level), -40, -4),
                (:default, (:partials, 1, 2), -60, 0), (:default, (:partials, 3, 2), -40, 0), (:default, (:partials, 4, 2), -30, 6),
                (:default, (:partials, 5, 2), -40, 6), (:default, (:partials, 6, 2), -40, 6)],
    "kick_drum" => [(:default, (:tune_hz,), 38, 90, :log), (:default, (:modes, 1, 3), 0.08, 1.2, :log), (:default, (:sweep, 1), 0.3, 5, :log),
                    (:default, (:sweep, 2), 0.004, 0.08, :log), (:default, (:click, :level), -40, 0), (:default, (:click, :lp), 1500, 12000, :log),
                    (:default, (:noise, 1, :level), -45, 0), (:default, (:noise, 1, :lp), 200, 6000, :log), (:default, (:noise, 1, :t60), 0.01, 0.4, :log),
                    (:default, (:modes, 2, 2), -40, 0)],
    "snare_drum" => [(:default, (:tune_hz,), 120, 300, :log), (:default, (:modes, 1, 3), 0.05, 0.6, :log),
                     (:default, (:noise, 1, :level), -20, 6), (:default, (:noise, 1, :hp), 500, 4000, :log),
                     (:default, (:noise, 1, :lp), 4000, 16000, :log), (:default, (:noise, 1, :t60), 0.05, 0.6, :log),
                     (:default, (:noise, 2, :level), -40, 0), (:default, (:click, :level), -40, 0),
                     (:rimshot, (:click, :level), -20, 6), (:rimshot, (:noise, 2, :level), -30, 6), (:rimshot, (:noise, 2, :peaks, 1, 1), 400, 3000, :log),
                     (:rimshot, (:tune_hz,), 200, 300, :log)],
    "hihat_closed" => [(:default, (:metal, :level), -40, 6), (:default, (:metal, :t60), 0.01, 0.8, :log), (:default, (:metal, :bp_hz), 3000, 14000, :log),
                       (:default, (:noise, 1, :level), -30, 6), (:default, (:noise, 1, :hp), 1500, 10000, :log), (:default, (:noise, 1, :t60), 0.01, 0.8, :log),
                       (:default, (:noise, 2, :level), -40, 0), (:default, (:noise, 2, :t60), 0.01, 0.6, :log), (:default, (:cloud, :t60), 0.02, 0.8, :log),
                       (:default, (:cloud, :level), -40, 6), (:default, (:cloud, :fmin), 1000, 8000, :log), (:default, (:click, :level), -40, 0),
                       (:open, (:metal, :t60), 0.2, 3, :log), (:open, (:noise, 1, :t60), 0.2, 3, :log), (:open, (:cloud, :t60), 0.2, 3, :log),
                       (:pedal, (:metal, :t60), 0.01, 0.2, :log), (:pedal, (:noise, 1, :t60), 0.01, 0.2, :log), (:pedal, (:click, :level), -30, 6)],
    "crash_cymbal" => [(:default, (:cloud, :t60), 0.5, 8, :log), (:default, (:cloud, :t60_exp), 0, 1.2), (:default, (:cloud, :tilt), -6, 4),
                       (:default, (:cloud, :fmin), 150, 2000, :log), (:default, (:cloud, :level), -10, 6), (:default, (:noise, 1, :level), -30, -6),
                       (:default, (:noise, 1, :t60), 0.1, 2, :log), (:default, (:noise, 1, :hp), 500, 8000, :log), (:default, (:click, :level), -40, 0),
                       (:default, (:metal, :level), -20, 6), (:default, (:metal, :t60), 0.3, 6, :log)],
    "ride_cymbal" => [(:default, (:cloud, :t60), 0.5, 10, :log), (:default, (:cloud, :t60_exp), 0, 1.2), (:default, (:cloud, :tilt), -6, 4),
                      (:default, (:cloud, :fmin), 150, 2000, :log), (:default, (:cloud, :level), -10, 6), (:default, (:noise, 1, :level), -36, -12),
                      (:default, (:noise, 1, :t60), 0.1, 2, :log), (:default, (:click, :level), -30, 0), (:default, (:metal, :level), -20, 6),
                      (:default, (:metal, :t60), 0.3, 6, :log), (:bell, (:metal, :level), -20, 10), (:bell, (:metal, :t60), 0.3, 6, :log)],
    "china_cymbal" => [(:default, (:cloud, :t60), 0.5, 8, :log), (:default, (:cloud, :t60_exp), 0, 1.2), (:default, (:cloud, :tilt), -6, 4),
                       (:default, (:cloud, :fmin), 150, 2000, :log), (:default, (:cloud, :level), -10, 6), (:default, (:noise, 1, :level), -30, -6),
                       (:default, (:noise, 1, :t60), 0.1, 2, :log), (:default, (:metal, :level), -20, 6), (:default, (:metal, :t60), 0.3, 6, :log)],
    "splash_cymbal" => [(:default, (:cloud, :t60), 0.2, 5, :log), (:default, (:cloud, :t60_exp), 0, 1.2), (:default, (:cloud, :tilt), -6, 4),
                        (:default, (:cloud, :fmin), 300, 3000, :log), (:default, (:cloud, :level), -10, 6), (:default, (:noise, 1, :level), -30, -6),
                        (:default, (:noise, 1, :t60), 0.05, 1.5, :log), (:default, (:metal, :level), -20, 6), (:default, (:metal, :t60), 0.2, 4, :log)],
    "tambourine" => [(:default, (:noise, 1, :t60), 0.03, 1, :log), (:default, (:noise, 1, :hp), 1500, 9000, :log), (:default, (:noise, 1, :lp), 6000, 18000, :log),
                     (:default, (:noise, 1, :burst_gap), 0.002, 0.03, :log), (:default, (:cloud, :t60), 0.05, 1.5, :log), (:default, (:cloud, :level), -30, 6)],
    # dry decay only: the recordings include their room, and the mixer adds its own reverb
    "clap" => [(:default, (:noise, 1, :t60), 0.03, 0.18, :log), (:default, (:noise, 1, :hp), 300, 3000, :log), (:default, (:noise, 1, :lp), 2500, 12000, :log),
               (:default, (:noise, 1, :peaks, 1, 1), 600, 3000, :log), (:default, (:noise, 1, :peaks, 1, 3), -3, 14),
               (:default, (:noise, 1, :burst_gap), 0.003, 0.02, :log)],
    "shaker" => [(:default, (:noise, 1, :t60), 0.02, 0.4, :log), (:default, (:noise, 1, :attack), 0.002, 0.06, :log),
                 (:default, (:noise, 1, :hp), 1000, 8000, :log), (:default, (:noise, 1, :lp), 6000, 18000, :log),
                 (:default, (:noise, 1, :peaks, 1, 1), 2500, 12000, :log), (:default, (:noise, 1, :peaks, 1, 3), -6, 12)],
    "synth_bass" => [(:default, (:cutoff,), 150, 3000, :log), (:default, (:q,), 0.5, 4, :log), (:default, (:fenv, 1), 0, 4),
                     (:default, (:fenv, 3), 0.03, 1.0, :log), (:default, (:key_track,), 0, 1), (:default, (:drive,), 0, 1),
                     (:default, (:sub_db,), -24, 0), (:default, (:oscs, 2, 2), -18, 0),
                     (:default, (:env, :decay), 0.05, 1.5, :log), (:default, (:env, :sustain), 0.3, 1.0)],
    "cowbell" => [(:default, (:tune_hz,), 350, 900, :log), (:default, (:modes, 1, 3), 0.05, 1, :log), (:default, (:modes, 2, 1), 1.2, 1.9),
                  (:default, (:modes, 2, 2), -20, 6), (:default, (:modes, 3, 2), -30, 0), (:default, (:click, :level), -40, 0)],
)
for (k, tune) in (("tom_high", (100, 300)), ("tom_mid", (70, 220)), ("tom_floor", (50, 160)))
    # the toms must ring (listening feedback): fundamental decay ≥ 0.6 s, noise kept well below the modes
    SPECS[k] = [(:default, (:tune_hz,), tune[1], tune[2], :log), (:default, (:modes, 1, 3), 1.2, 3.0, :log), (:default, (:sweep, 1), 0.05, 1.5, :log),
                (:default, (:sweep, 2), 0.005, 0.15, :log), (:default, (:click, :level), -40, 0), (:default, (:noise, 1, :level), -45, -14),
                (:default, (:noise, 1, :lp), 300, 6000, :log), (:default, (:modes, 2, 2), -30, 0), (:default, (:modes, 6, 2), -24, 0)]
end

# --- nested get/set on params ------------------------------------------------
getp(x, path) = isempty(path) ? x : getp(x isa AbstractDict ? x[path[1]] : x[path[1]], path[2:end])
function setp(x, path, v)
    isempty(path) && return v
    k = path[1]
    if x isa AbstractDict
        y = copy(x); y[k] = setp(x[k], path[2:end], v); return y
    elseif x isa Tuple
        return Tuple(i == k ? setp(x[i], path[2:end], v) : x[i] for i in eachindex(x))
    else
        y = Any[x...]; y[k] = setp(x[k], path[2:end], v); return y
    end
end

to_unit(v, lo, hi, scale) = scale == :log ? log(v / lo) / log(hi / lo) : (v - lo) / (hi - lo)
from_unit(u, lo, hi, scale) = (u = clamp(u, 0.0, 1.0); scale == :log ? lo * (hi / lo)^u : lo + u * (hi - lo))

function build(base::Instrument, spec, θ)
    pdef = copy(base.params)
    profs = Dict{Symbol,SE.Params}()
    for (i, s) in enumerate(spec)
        tgt, path, lo, hi = s[1], s[2], s[3], s[4]
        v = from_unit(θ[i], lo, hi, length(s) >= 5 ? s[5] : :lin)
        if tgt == :default
            pdef = setp(pdef, path, v)
        else
            cur = get(profs, tgt, haskey(base.profiles, tgt) ? copy(base.profiles[tgt]) : SE.Params())
            # profiles store overrides; start from the resolved value when the key isn't overridden yet
            haskey(cur, path[1]) || (cur[path[1]] = profile_params(base, tgt)[path[1]])
            profs[tgt] = setp(cur, path, v)
        end
    end
    return with(base; params=pdef, profiles=isempty(profs) ? nothing : profs), pdef, profs
end

function initial(base::Instrument, spec)
    map(spec) do s
        tgt, path, lo, hi = s[1], s[2], s[3], s[4]
        v = try
            Float64(getp(tgt == :default ? base.params : profile_params(base, tgt), path))
        catch
            (lo + hi) / 2
        end
        to_unit(clamp(v, lo, hi), lo, hi, length(s) >= 5 ? s[5] : :lin)
    end
end

function objective(base, spec, ids, θ)
    inst, = build(base, spec, θ)
    scores = Vector{Float64}(undef, length(ids))
    Threads.@threads for i in eachindex(ids)
        r = compare_entry(ids[i]; inst=inst)
        scores[i] = r.d["score"]
    end
    return sum(scores) / length(scores)
end

iters = parse(Int, something(match(r"--iters=(\d+)", join(ARGS, " ")), (; captures=["150"])).captures[1])
dry = "--dry" in ARGS
keys_ = filter(a -> !startswith(a, "--"), ARGS)
isempty(keys_) && (keys_ = sort(collect(keys(SPECS))))

fitted_file = joinpath(ROOT, "src", "instruments", "fitted.json")
fitted = JSON.parse(read(fitted_file, String); dicttype=Dict{String,Any})

for key in keys_
    ids = refs_for(key)
    isempty(ids) && (println("skip $key (no references)"); continue)
    base = preset(key)
    spec = SPECS[key]
    θ0 = initial(base, spec)
    f0 = objective(base, spec, ids, θ0)
    t = @elapsed res = optimize(θ -> objective(base, spec, ids, θ), θ0, NelderMead(initial_simplex=Optim.AffineSimplexer(0.15, 0.0)),
                                Optim.Options(iterations=iters, show_trace=false))
    θ = Optim.minimizer(res)
    f1 = Optim.minimum(res)
    @printf("%-16s refs=%d  score %.1f → %.1f  (%d evals, %.0f s)\n", key, length(ids), f0, f1, Optim.f_calls(res), t)
    f1 < f0 || continue
    _, pdef, profs = build(base, spec, θ)
    entry = Dict{String,Any}()
    pd = Dict{Symbol,Any}()
    for s in spec
        s[1] == :default && (pd[s[2][1]] = pdef[s[2][1]])
    end
    entry["params"] = SE.encode_value(pd)
    isempty(profs) || (entry["profiles"] = SE.encode_value(Dict(k => Dict(p => v[p] for p in unique(s[2][1] for s in spec if s[1] == k)) for (k, v) in profs)))
    entry["score"] = round(f1; digits=2)
    entry["references"] = ids
    if haskey(fitted, key)   # keep earlier fitted keys that this spec doesn't touch
        old = fitted[key]
        haskey(old, "params") && (entry["params"] = merge(old["params"], entry["params"]))
        haskey(old, "profiles") && haskey(entry, "profiles") && (entry["profiles"] = merge(old["profiles"], entry["profiles"]))
    end
    fitted[key] = entry
    dry || open(io -> JSON.json(io, SE._sorted(fitted); pretty=2), fitted_file, "w")
end
println(dry ? "dry run: fitted.json not written" : "updated $fitted_file — re-run the package build (precompile) to apply")
