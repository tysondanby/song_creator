# src/instruments/library.jl
# The instrument library: `using SynthEngine.Instruments` brings every preset into scope.
# Parameters are physically motivated and fitted against reference recordings
# (see tools/ and test/reference_targets.toml).

module Instruments

using ..SynthEngine
using ..SynthEngine: Params, Formant, AdditiveModel, PluckModel, DrumModel, SourceFilterModel, SynthModel_VA,
                     Vibrato, Instrument, default_profile, with

export piano, electric_piano, organ, acoustic_guitar, electric_guitar, distorted_guitar, electric_bass,
       violin, cello, trumpet, trombone, french_horn, tuba, flute, clarinet, saxophone, oboe, bassoon, bells, harpsichord,
       soprano, alto, tenor, bass_voice,
       synth_lead, synth_pad, synth_bass,
       kick_drum, snare_drum, rimshot, hihat_closed, hihat_open, crash_cymbal, ride_cymbal,
       china_cymbal, splash_cymbal, tom_high, tom_mid, tom_floor,
       tambourine, shaker, cowbell, clap,
       PRESETS, preset, preset_names, VOWEL_FORMANTS

const PRESETS = Dict{String,Instrument}()

# Parameter values fitted against reference recordings by tools/fit_instruments.jl.
# They override the hand-written defaults below (params and profiles), so re-fitting
# never requires editing this file.
const FITTED_FILE = joinpath(@__DIR__, "fitted.json")
include_dependency(FITTED_FILE)
const FITTED = SynthEngine.JSON.parse(read(FITTED_FILE, String); dicttype=Dict{String,Any})

"Fitted overrides for a preset key: (params, profiles) or `nothing`s."
function fitted_overrides(key::String)
    haskey(FITTED, key) || return nothing, nothing
    f = FITTED[key]
    params = haskey(f, "params") ? SynthEngine.decode_params(f["params"]) : nothing
    profiles = haskey(f, "profiles") ?
        Dict{Symbol,Params}(Symbol(k) => SynthEngine.decode_params(v) for (k, v) in f["profiles"]) : nothing
    return params, profiles
end

"Apply the fitted overrides stored under `fit_key` to an instrument (re-calibrating its level)."
function apply_fitted(inst::Instrument, fit_key::String)
    fp, fprof = fitted_overrides(fit_key)
    (fp === nothing && fprof === nothing) && return inst
    prof = fprof === nothing ? nothing :
           Dict{Symbol,Params}(k => SynthEngine.merge_params(get(inst.profiles, k, Params()), v) for (k, v) in fprof)
    return with(inst; params=fp, profiles=prof, normalize=true, volume=inst.volume / SynthEngine.calibration_gain(inst))
end

"Fitted values of `keys` from another preset's fit (instruments that share physics, e.g. strings)."
function fitted_subset(fit_key::String, keys)
    fp, _ = fitted_overrides(fit_key)
    fp === nothing && return Params()
    return Params(k => fp[k] for k in keys if haskey(fp, k))
end

"Register a preset under `key` (used by projects, MIDI import, and the GUI), applying fitted values."
function register!(key::String, inst::Instrument; fit_key::String=key)
    inst = with(apply_fitted(inst, fit_key); preset=key)
    PRESETS[key] = inst
    return inst
end

"Look up a library instrument by preset key, e.g. `preset(\"violin\")`."
preset(key::AbstractString) = haskey(PRESETS, key) ? PRESETS[key] :
    throw(ArgumentError("Unknown preset \"$key\". Available: $(join(preset_names(), ", "))"))
preset_names() = sort(collect(keys(PRESETS)))

d(pairs...) = Params(pairs...)

# =====================================================================
# Keys
# =====================================================================
const _PIANO_CORE = Instrument("Piano", AdditiveModel();
    params=d(
        :n_partials => 48, :tilt => -4.0, :vel_tilt => 7.0, :strike_pos => 0.122,
        :inharmonicity => 3.8e-4, :inharm_slope => 1.6,
        :partial_t60 => 14.0, :t60_ref_hz => 261.63, :t60_exp => 0.9, :two_stage => (0.72, 7.0),
        :unison => [-0.65, 0.0, 0.75],
        :body => [(110.0, 120.0, -4.0), (260.0, 220.0, 0.0), (600.0, 500.0, -1.0), (2400.0, 2600.0, -6.0)],
        :body_floor_db => -30.0,
        :noise => d(:level => -22.0, :t60 => 0.045, :hp => 40.0, :lp => 2200.0, :attack => 0.0008),
        :env => d(:attack => 0.0015, :sustain => 1.0, :release => 0.28, :release_curve => :exp),
        :stretch => 1.0, :intonation => d(:scatter => 0.8),
        # optional hybrid layer (Iowa MIS, unrestricted): the real hammer transient; off unless use_sample_layers!(true)
        :sample_layer => d(:file => "piano_c4_mf.wav", :root_midi => 60.0, :length => 0.05, :fade => 0.03, :gain_db => -3.0),
        :bus => :keys, :ref_midi => 60.0, :mono => false),
    profiles=Dict(
        :soft => d(:tilt => -7.0, :noise => d(:level => -30.0, :t60 => 0.04, :hp => 40.0, :lp => 1500.0)),
        :staccato => d(:env => d(:release => 0.09)),
        :pedal => d(:env => d(:release => 3.5))),
    volume=0.9)

# The original spectral piano (fitted to the Iowa recordings) — on its own it sounds like an
# electric/digital piano, so that is what it is now.
const electric_piano = let ep = apply_fitted(_PIANO_CORE, "piano")
    # same fitted strings and hammer, but no soundboard or sympathetic strings
    p = copy(ep.params); delete!(p, :soundboard); delete!(p, :sympathetic)
    register!("electric_piano", Instrument("Electric Piano", ep.model; params=p, profiles=ep.profiles, volume=0.9,
                                           effects=ep.effects); fit_key="none")
end

const _GRAND = d(:t60 => 0.9, :mix => 0.38, :n => 240, :low_hz => 40.0, :high_hz => 7500.0, :t60_exp => 0.6, :seed => 31)
const _UPRIGHT = d(:t60 => 0.5, :mix => 0.45, :n => 180, :low_hz => 70.0, :high_hz => 5500.0, :t60_exp => 0.7,
                   :box_hz => 260.0, :box_db => 6.0, :seed => 37)

# Acoustic piano: the same strings driving a soundboard and case.
const piano = register!("piano", with(_PIANO_CORE;
    params=d(:soundboard => _GRAND, :sympathetic => d(:level_db => -24.0, :detune => 2.5, :t60_scale => 1.6, :build => 0.05)),
    profiles=Dict(:grand => d(:soundboard => _GRAND),
                  :pedal => d(:env => d(:release => 3.5), :sympathetic => d(:level_db => -14.0, :detune => 3.0, :t60_scale => 2.0, :build => 0.08)),
                  :upright => d(:soundboard => _UPRIGHT, :partial_t60 => 9.0, :tilt => -4.5,
                                :noise => d(:level => -18.0, :t60 => 0.05, :hp => 60.0, :lp => 2500.0, :attack => 0.0008))),
    normalize=true))

const harpsichord = register!("harpsichord", Instrument("Harpsichord", PluckModel();
    params=d(
        # quill plucks very near the string's end → bright, thin; long ringing strings on a soundboard
        :t60 => 4.0, :t60_ref_hz => 220.0, :t60_exp => 0.8, :brightness => 0.97, :pluck_pos => 0.06,
        :pick_lp => 14000.0, :pick_noise => 0.35, :mute_t60 => 0.1, :stiffness => 0.05,
        :polarization => (0.5, 0.3, 0.6),
        :body => [(170.0, 60.0, 0.0), (420.0, 120.0, -2.0), (1100.0, 300.0, -4.0), (3000.0, 1500.0, -8.0)], :body_mix => 0.4,
        :thump => d(:level => -20.0, :lp => 2500.0, :t60 => 0.02),        # jack and quill
        :env => d(:attack => 0.0003, :release => 0.12),
        :intonation => d(:scatter => 1.5), :bus => :keys, :ref_midi => 60.0, :pan => 0.1,
        :vel_amount => 0.15),          # a harpsichord barely gets louder when struck harder
    profiles=Dict(:lute => d(:pluck_pos => 0.12, :brightness => 0.85, :t60 => 1.5, :pick_lp => 5000.0)),   # buff stop
    volume=0.7))

const organ = register!("organ", Instrument("Organ", AdditiveModel();
    params=d(
        # tonewheel drawbars 16', 5⅓', 8', 4', 2⅔', 2' (88 8600 000) with slight leakage
        :partials => [(0.5, 0.0), (1.5, 0.0), (1.0, 0.0), (2.0, -4.0), (3.0, -9.0), (4.0, -12.0), (6.0, -40.0), (8.0, -42.0)],
        :noise => d(:level => -26.0, :t60 => 0.008, :hp => 1500.0, :lp => 9000.0),     # key click
        :sustain_noise => d(:level => -60.0, :hp => 1500.0, :lp => 8000.0),             # tonewheel leakage hiss
        :env => d(:attack => 0.004, :release => 0.03, :release_curve => :exp),
        :intonation => d(:scatter => 0.7),
        :bus => :keys, :ref_midi => 60.0, :pan => -0.2),
    profiles=Dict(
        :full => d(:partials => [(0.5, 0.0), (1.5, 0.0), (1.0, 0.0), (2.0, 0.0), (3.0, 0.0), (4.0, 0.0), (5.0, 0.0), (6.0, 0.0), (8.0, 0.0)]),
        :jazz => d(:partials => [(0.5, 0.0), (1.5, 0.0), (1.0, 0.0), (3.0, -9.0)]),
        # mellow flutes 00 853 0000: 8′, 4′, 2⅔′ (≈ 3 dB per drawbar step)
        :flute => d(:partials => [(1.0, 0.0), (2.0, -9.0), (3.0, -15.0)]),
        :percussion => d(:partials => [(0.5, 0.0, Inf), (1.5, 0.0, Inf), (1.0, 0.0, Inf), (3.0, 2.0, 0.08)],
                         :partial_t60 => 4.0)),
    effects=[Rotary(rate=0.83, depth=0.25, mix=0.6)], volume=0.8))

const bells = register!("bells", Instrument("Tubular Bells", AdditiveModel();
    params=d(
        # free-free bar modes (∝ (2n+1)²) plus the "hum"; (ratio, dB, relative T60)
        :partials => [(0.5, -10.0, 1.2), (1.0, 0.0, 1.0), (2.0, -6.0, 0.8), (2.76, -3.0, 0.6),
                      (5.40, -8.0, 0.35), (8.93, -14.0, 0.2), (13.34, -20.0, 0.12), (18.64, -28.0, 0.08)],
        :partial_t60 => 9.0, :t60_ref_hz => 523.25, :t60_exp => 0.5,
        :noise => d(:level => -16.0, :t60 => 0.012, :hp => 2000.0, :lp => 12000.0),
        :env => d(:attack => 0.0005, :release => 1.2), :gate_mode => :one_shot, :intonation => d(:scatter => 2.0),
        :bus => :keys, :ref_midi => 72.0, :pan => 0.2),
    profiles=Dict(:damped => d(:gate_mode => :gated, :env => d(:release => 0.15))),
    volume=0.7))

# =====================================================================
# Guitars & bass
# =====================================================================
const _GUITAR_BODY = [(98.0, 22.0, 0.0), (204.0, 40.0, -1.0), (390.0, 90.0, -5.0), (720.0, 220.0, -9.0),
                      (2600.0, 2400.0, -12.0)]

const acoustic_guitar = register!("acoustic_guitar", Instrument("Acoustic Guitar", PluckModel();
    params=d(
        :t60 => 5.0, :t60_ref_hz => 110.0, :t60_exp => 0.75, :brightness => 0.86, :pluck_pos => 0.17,
        :pick_lp => 8000.0, :pick_noise => 0.45, :mute_t60 => 0.07,
        :body => _GUITAR_BODY, :body_mix => 0.5, :stiffness => 0.12, :polarization => (0.7, 0.35, 0.45),
        :sample_layer => d(:file => "guitar_f3_mf.wav", :root_midi => 53.0, :length => 0.03, :fade => 0.02, :gain_db => -6.0),
        :intonation => d(:scatter => 3.0, :glide => (9.0, 0.09), :drift => (1.0, 0.4)),
        :env => d(:attack => 0.0004, :release => 0.09),
        :bus => :guitars, :ref_midi => 52.0, :pan => -0.25),
    profiles=Dict(
        :palm_mute => d(:t60 => 0.22, :brightness => 0.62, :pick_lp => 2500.0, :mute_t60 => 0.05),
        :harmonic => d(:harmonic => 2, :t60 => 6.0, :pick_lp => 9000.0),
        :fingerstyle => d(:pick_lp => 3200.0, :pick_noise => 0.15, :pluck_pos => 0.22)),
    volume=0.75))

const _ELECTRIC_PROFILES = Dict(
    :palm_mute => d(:t60 => 0.18, :brightness => 0.6, :pick_lp => 3000.0, :mute_t60 => 0.04),
    :harmonic => d(:harmonic => 2, :t60 => 7.0),
    :pinch => d(:pinch => 5, :pick_lp => 12000.0, :pluck_pos => 0.09),
    :neck_pickup => d(:pickup_pos => 0.25, :pickup_hz => 3000.0, :pickup_q => 1.0))

const electric_guitar = register!("electric_guitar", Instrument("Electric Guitar (Clean)", PluckModel();
    params=d(
        :t60 => 7.0, :t60_ref_hz => 110.0, :t60_exp => 0.6, :brightness => 0.9, :pluck_pos => 0.14,
        :pick_lp => 9000.0, :pick_noise => 0.5, :mute_t60 => 0.06,
        :pickup_pos => 0.12, :pickup_hz => 4200.0, :pickup_q => 1.7, :stiffness => 0.15, :polarization => (0.7, 0.35, 0.45),
        :intonation => d(:scatter => 3.0, :glide => (10.0, 0.08), :drift => (1.0, 0.4)),
        :env => d(:attack => 0.0004, :release => 0.08),
        :bus => :guitars, :ref_midi => 52.0, :pan => 0.25),
    profiles=_ELECTRIC_PROFILES,
    effects=[Drive(gain_db=6.0, tone=7500.0, tight=80.0, asym=0.05), Cabinet(:open_1x12)],
    volume=0.7))

const distorted_guitar = register!("distorted_guitar", Instrument("Electric Guitar (Distorted)", PluckModel();
    params=d(
        :t60 => 7.0, :t60_ref_hz => 110.0, :t60_exp => 0.6, :brightness => 0.9, :pluck_pos => 0.11,
        :pick_lp => 9000.0, :pick_noise => 0.55, :mute_t60 => 0.05,
        :pickup_pos => 0.08, :pickup_hz => 3600.0, :pickup_q => 1.4, :stiffness => 0.15, :polarization => (0.7, 0.35, 0.45),
        :intonation => d(:scatter => 3.5, :glide => (12.0, 0.08), :drift => (1.2, 0.4)),
        :double => d(:cents => 6.0, :delay => 0.014, :spread => 0.55, :level => 0.85),
        :env => d(:attack => 0.0004, :release => 0.06),
        :mono => true, :bus => :guitars, :ref_midi => 52.0, :pan => -0.35) |>
        # same strings as the clean guitar (fitted to its recordings); pickups and amp are its own
        p -> merge(p, fitted_subset("electric_guitar", (:t60, :t60_exp, :brightness, :stiffness, :polarization))),
    profiles=_ELECTRIC_PROFILES,
    effects=[Drive(gain_db=32.0, tone=5200.0, tight=130.0, asym=0.2), Cabinet(:closed_4x12)],
    volume=0.65))

const electric_bass = register!("electric_bass", Instrument("Electric Bass", PluckModel();
    params=d(
        :t60 => 4.0, :t60_ref_hz => 41.2, :t60_exp => 0.45, :brightness => 0.8, :pluck_pos => 0.13,
        :pick_lp => 2600.0, :pick_noise => 0.3, :mute_t60 => 0.05,
        :pickup_pos => 0.17, :pickup_hz => 2600.0, :pickup_q => 0.9, :stiffness => 0.25, :polarization => (0.7, 0.35, 0.45),
        :intonation => d(:scatter => 3.0, :glide => (12.0, 0.12), :drift => (1.0, 0.3)),
        :env => d(:attack => 0.0006, :release => 0.07),
        :bus => :bass, :ref_midi => 40.0),
    profiles=Dict(
        :picked => d(:pick_lp => 7000.0, :pick_noise => 0.6, :pluck_pos => 0.09),
        :slap => d(:pick_lp => 9000.0, :pluck_pos => 0.05, :brightness => 0.9,
                   :thump => d(:level => -2.0, :lp => 500.0, :t60 => 0.03), :fret_noise => -16.0),
        :pop => d(:pick_lp => 12000.0, :pluck_pos => 0.04, :brightness => 0.92, :fret_noise => -10.0),
        :palm_mute => d(:t60 => 0.3, :brightness => 0.6, :pick_lp => 1500.0),
        :harmonic => d(:harmonic => 2, :t60 => 5.0)),
    effects=[EQ([(:lowshelf, 90.0, 0.7, 2.0), (:peak, 800.0, 1.0, 1.5), (:lowpass, 6000.0, 0.7, 0.0)])],
    volume=0.85))

# =====================================================================
# Strings (bowed)
# =====================================================================
const _VIOLIN_BODY = [(280.0, 60.0, 0.0), (460.0, 80.0, 2.0), (550.0, 100.0, 3.0), (1000.0, 300.0, -6.0),
                      (2600.0, 1300.0, 4.0), (4800.0, 1600.0, -8.0)]
const _CELLO_BODY = [(98.0, 30.0, 0.0), (195.0, 50.0, 2.0), (230.0, 60.0, 2.5), (410.0, 160.0, -2.0),
                     (1500.0, 900.0, 2.0), (3200.0, 1500.0, -9.0)]

function _bowed(name, key, body, ref, vib; pan=0.0, vol=0.8)
    pizz = d(:model => :pluck, :t60 => 0.9, :t60_ref_hz => midi_to_hz(ref), :t60_exp => 0.6, :brightness => 0.7,
             :pluck_pos => 0.28, :pick_lp => 3000.0, :pick_noise => 0.2, :body => body, :body_mix => 0.7,
             :gate_mode => :one_shot, :env => d(:attack => 0.0008, :release => 0.15, :sustain_t60 => [1.6],
                                                 :pitch_exp => 0.5, :ref_hz => midi_to_hz(ref)),
             :vibrato => Dict(:depth => 0.0))
    return register!(key, Instrument(name, SourceFilterModel();
        params=d(
            :source => :saw, :bow_pos => 0.11, :tilt => -4.0, :vel_tilt => 4.0, :max_hz => 14000.0,
            :formants => body, :formant_floor_db => -26.0,
            :harm_attack => (0.008, 0.04), :jitter => 0.0018, :shimmer => 0.035,
            # dense, irregular body resonances (harmonics flicker under vibrato) + stick–slip scrape
            :body_detail => d(:n => 110, :fmin => body[1][1] * 0.7, :fmax => 7000.0, :q => (30.0, 80.0), :depth_db => 9.0, :seed => 23),
            :pulse_noise => d(:level => -26.0, :width => 0.05, :hp => 1200.0, :lp => 9000.0),
            :sustain_noise => d(:level => -34.0, :hp => 1800.0, :lp => 9000.0),
            :noise => d(:level => -26.0, :t60 => 0.05, :hp => 1000.0, :lp => 6000.0, :attack => 0.01),
            :vibrato => vib, :intonation => d(:scatter => 5.0, :drift => (3.0, 0.5)),
            :env => d(:attack => 0.06, :decay => 0.12, :sustain => 0.88, :release => 0.22),
            :mono => false, :bus => :strings, :ref_midi => ref, :pan => pan),
        profiles=Dict(
            :pizzicato => pizz,
            :tremolo => d(:vibrato => Vibrato(rate=5.5, depth=10.0, amp_rate=13.0, amp_depth=7.0, delay=0.0, fade=0.05),
                          :sustain_noise => d(:level => -28.0, :hp => 1500.0, :lp => 9000.0)),
            :spiccato => d(:env => d(:attack => 0.008, :decay => 0.07, :sustain => 0.15, :release => 0.06),
                           :noise => d(:level => -18.0, :t60 => 0.03, :hp => 1500.0, :lp => 7000.0)),
            :sul_ponticello => d(:bow_pos => 0.035, :tilt => -2.0, :sustain_noise => d(:level => -26.0, :hp => 2500.0, :lp => 12000.0)),
            :legato => d(:env => d(:attack => 0.14, :decay => 0.0, :sustain => 1.0, :release => 0.3),
                         :harm_attack => (0.05, 0.2), :mono => true, :legato_time => 0.06),
            # bowed-string digital waveguide (stick–slip bow junction) through the same body
            :waveguide => d(:model => :waveguide, :kind => :bowed, :pressure => 0.55, :bow_pos => 0.127, :bow_slope => 3.0,
                            :loss => 0.995, :brightness => 0.8, :body => body, :body_mix => 0.7,
                            :env => d(:attack => 0.02, :decay => 0.0, :sustain => 1.0, :release => 0.15))),
        volume=vol))
end

const violin = _bowed("Violin", "violin", _VIOLIN_BODY, 69.0, Vibrato(rate=5.8, depth=18.0, delay=0.18, fade=0.3, drift=0.35);
                      pan=-0.3)
const cello = _bowed("Cello", "cello", _CELLO_BODY, 48.0, Vibrato(rate=5.3, depth=20.0, delay=0.2, fade=0.35, drift=0.35);
                     pan=0.3)

# =====================================================================
# Brass
# =====================================================================
const _MUTES = Dict(
    :straight => d(:mute_eq => [(:highpass, 900.0, 0.8, 0.0), (:peak, 1800.0, 2.0, 8.0), (:lowpass, 7000.0, 0.7, 0.0)]),
    :cup => d(:mute_eq => [(:lowpass, 1000.0, 0.7, 0.0), (:highshelf, 2500.0, 0.7, -10.0), (:peak, 800.0, 1.5, 4.0)]),
    :harmon => d(:mute_eq => [(:highpass, 1200.0, 1.0, 0.0), (:peak, 1900.0, 4.0, 14.0), (:lowpass, 5000.0, 1.0, 0.0)]),
    :harmon_closed => d(:mute_eq => [(:highpass, 600.0, 1.0, 0.0), (:peak, 850.0, 3.0, 10.0), (:lowpass, 1200.0, 1.2, 0.0), (:highshelf, 2500.0, 0.7, -10.0)]),
)

const trumpet = register!("trumpet", Instrument("Trumpet", SourceFilterModel();
    params=d(
        :source => :brass, :cutoff_harm => 9.0, :vel_cutoff => 1.3, :tilt => -1.5,
        :eq => [(:highpass, 480.0, 0.7, 0.0), (:peak, 1300.0, 0.8, 4.0), (:lowpass, 6500.0, 0.7, 0.0)],
        :mute_eq => [],
        :harm_attack => (0.012, 0.35), :scoop => (28.0, 0.025), :jitter => 0.001, :shimmer => 0.012,
        :sustain_noise => d(:level => -42.0, :hp => 800.0, :lp => 6000.0),
        :noise => d(:level => -30.0, :t60 => 0.02, :hp => 500.0, :lp => 4000.0),
        :vibrato => Vibrato(rate=5.5, depth=8.0, delay=0.35, fade=0.4, drift=0.3),
        :env => d(:attack => 0.018, :decay => 0.09, :sustain => 0.85, :release => 0.08),
        :intonation => d(:scatter => 4.0, :drift => (2.5, 0.5)), :mono => true, :bus => :brass, :ref_midi => 67.0, :pan => 0.15),
    profiles=_MUTES, volume=0.8))

const trombone = register!("trombone", Instrument("Trombone", SourceFilterModel();
    params=d(
        :source => :brass, :cutoff_harm => 7.0, :vel_cutoff => 1.3, :tilt => -2.0,
        :eq => [(:highpass, 230.0, 0.7, 0.0), (:peak, 580.0, 0.9, 3.0), (:lowpass, 4200.0, 0.7, 0.0)],
        :mute_eq => [],
        :harm_attack => (0.018, 0.35), :scoop => (20.0, 0.03), :jitter => 0.001, :shimmer => 0.012,
        :sustain_noise => d(:level => -42.0, :hp => 400.0, :lp => 4000.0),
        :noise => d(:level => -30.0, :t60 => 0.02, :hp => 300.0, :lp => 3000.0),
        :vibrato => Vibrato(rate=5.0, depth=6.0, delay=0.4, fade=0.4, drift=0.3),
        :env => d(:attack => 0.025, :decay => 0.09, :sustain => 0.85, :release => 0.1),
        :intonation => d(:scatter => 5.0, :drift => (3.0, 0.5)),
        :mono => true, :legato_time => 0.07, :bus => :brass, :ref_midi => 53.0, :pan => -0.1),
    profiles=Dict(
        :straight => d(:mute_eq => [(:highpass, 500.0, 0.8, 0.0), (:peak, 1200.0, 2.0, 7.0), (:lowpass, 5000.0, 0.7, 0.0)]),
        :cup => d(:mute_eq => [(:lowpass, 1100.0, 0.8, 0.0), (:peak, 600.0, 1.5, 4.0)]),
        :harmon => d(:mute_eq => [(:highpass, 800.0, 1.0, 0.0), (:peak, 1400.0, 4.0, 12.0), (:lowpass, 4000.0, 1.0, 0.0)]),
        :plunger_closed => d(:mute_eq => [(:highpass, 300.0, 1.0, 0.0), (:peak, 500.0, 3.0, 8.0), (:lowpass, 1200.0, 1.2, 0.0)]),
        :plunger_open => d(:mute_eq => [(:peak, 1000.0, 2.0, 4.0)])),
    volume=0.8))

const french_horn = register!("french_horn", Instrument("French Horn", SourceFilterModel();
    params=d(
        :source => :brass, :cutoff_harm => 5.0, :vel_cutoff => 1.5, :tilt => -2.0,
        # conical bore + wide bell with the player's hand in it: dark, round tone
        :eq => [(:highpass, 70.0, 0.7, 0.0), (:peak, 450.0, 0.9, 4.0), (:lowpass, 2400.0, 0.7, 0.0)],
        :mute_eq => [],
        :harm_attack => (0.03, 0.4), :scoop => (15.0, 0.04), :jitter => 0.001, :shimmer => 0.012,
        :sustain_noise => d(:level => -46.0, :hp => 300.0, :lp => 3000.0),
        :noise => d(:level => -32.0, :t60 => 0.025, :hp => 300.0, :lp => 2500.0),
        :env => d(:attack => 0.04, :decay => 0.1, :sustain => 0.9, :release => 0.15),
        :intonation => d(:scatter => 5.0, :drift => (3.0, 0.5)), :mono => true, :bus => :brass, :ref_midi => 60.0, :pan => -0.2),
    profiles=Dict(
        # hand-stopped: brassy, nasal, buzzy
        :stopped => d(:mute_eq => [(:highpass, 600.0, 0.8, 0.0), (:peak, 2800.0, 2.0, 12.0), (:lowpass, 6000.0, 0.7, 0.0)],
                      :cutoff_harm => 12.0, :eq => [(:highpass, 70.0, 0.7, 0.0), (:peak, 450.0, 0.9, 2.0), (:lowpass, 7000.0, 0.7, 0.0)]),
        :straight => d(:mute_eq => [(:highpass, 400.0, 0.8, 0.0), (:peak, 1600.0, 2.0, 6.0), (:lowpass, 4000.0, 0.7, 0.0)])),
    volume=0.8))

const tuba = register!("tuba", Instrument("Tuba", SourceFilterModel();
    params=d(
        :source => :brass, :cutoff_harm => 5.5, :vel_cutoff => 1.2, :tilt => -3.0,
        :eq => [(:highpass, 35.0, 0.7, 0.0), (:peak, 230.0, 1.0, 3.0), (:lowpass, 1900.0, 0.7, 0.0)],
        :mute_eq => [],
        :harm_attack => (0.03, 0.3), :scoop => (15.0, 0.04), :jitter => 0.001, :shimmer => 0.01,
        :sustain_noise => d(:level => -44.0, :hp => 200.0, :lp => 2000.0),
        :env => d(:attack => 0.035, :decay => 0.1, :sustain => 0.9, :release => 0.12),
        :intonation => d(:scatter => 4.0, :drift => (2.5, 0.5)), :mono => true, :bus => :brass, :ref_midi => 36.0),
    profiles=Dict(:straight => d(:mute_eq => [(:highpass, 300.0, 0.8, 0.0), (:peak, 700.0, 2.0, 6.0), (:lowpass, 2500.0, 0.7, 0.0)])),
    volume=0.85))

# =====================================================================
# Woodwinds
# =====================================================================
const flute = register!("flute", Instrument("Flute", SourceFilterModel();
    params=d(
        :source => :flute, :tilt => -15.0, :second_db => -5.0, :vel_tilt => 5.0,
        :harm_attack => (0.03, 0.45), :jitter => 0.0012, :shimmer => 0.03,
        :sustain_noise => d(:level => -26.0, :hp => 400.0, :lp => 9000.0, :track_pitch => true, :q => 6.0),
        :noise => d(:level => -16.0, :t60 => 0.035, :hp => 1500.0, :lp => 7000.0, :attack => 0.006),  # chiff
        :vibrato => Vibrato(rate=5.0, depth=10.0, amp_depth=1.6, delay=0.2, fade=0.35, drift=0.35),
        :env => d(:attack => 0.05, :decay => 0.05, :sustain => 0.92, :release => 0.12),
        :intonation => d(:scatter => 4.0, :drift => (3.0, 0.4)), :mono => true, :bus => :winds, :ref_midi => 76.0, :pan => 0.25),
    profiles=Dict(
        # jet-driven flute digital waveguide
        :waveguide => d(:model => :waveguide, :kind => :flute, :pressure => 1.1, :jet_ratio => 0.32, :breath_noise => 0.1,
                        :lp_hz => 4000.0, :tone_hz => 5000.0, :env => d(:attack => 0.03, :decay => 0.0, :sustain => 1.0, :release => 0.1)),
        :breathy => d(:sustain_noise => d(:level => -17.0, :hp => 300.0, :lp => 9000.0, :track_pitch => true, :q => 4.0)),
        :flutter => d(:vibrato => Vibrato(rate=5.0, depth=12.0, amp_rate=22.0, amp_depth=6.0, delay=0.0, fade=0.05))),
    volume=0.75))

const clarinet = register!("clarinet", Instrument("Clarinet", SourceFilterModel();
    params=d(
        :source => :reed_odd, :tilt => -5.5, :even_cut_hz => 1600.0, :even_db => -26.0, :vel_tilt => 5.0,
        :eq => [(:lowpass, 5500.0, 0.7, 0.0), (:peak, 1400.0, 1.2, 2.0)],
        :harm_attack => (0.015, 0.2), :jitter => 0.0008, :shimmer => 0.012,
        :sustain_noise => d(:level => -40.0, :hp => 1500.0, :lp => 7000.0),
        :noise => d(:level => -30.0, :t60 => 0.015, :hp => 800.0, :lp => 5000.0),
        :env => d(:attack => 0.03, :decay => 0.05, :sustain => 0.95, :release => 0.1),
        :intonation => d(:scatter => 4.0, :drift => (3.0, 0.4)), :mono => true, :bus => :winds, :ref_midi => 62.0, :pan => -0.25),
    profiles=Dict(
        # cylindrical-bore + reed digital waveguide
        :waveguide => d(:model => :waveguide, :kind => :clarinet, :pressure => 0.4, :reed_offset => 0.7, :reed_slope => -0.3,
                        :breath_noise => 0.04, :loss => 0.95, :brightness => 0.5,
                        :env => d(:attack => 0.02, :decay => 0.0, :sustain => 1.0, :release => 0.08))),
    volume=0.75))

const saxophone = register!("saxophone", Instrument("Alto Saxophone", SourceFilterModel();
    params=d(
        :source => :conical, :cutoff_harm => 12.0, :vel_cutoff => 1.4, :tilt => -2.5,
        :formants => [(520.0, 260.0, 0.0), (1500.0, 500.0, -3.0), (2900.0, 900.0, -9.0)], :formant_floor_db => -24.0,
        :harm_attack => (0.012, 0.25), :scoop => (35.0, 0.04), :jitter => 0.002, :shimmer => 0.025,
        :sustain_noise => d(:level => -34.0, :hp => 2000.0, :lp => 9000.0),
        # the brassy reed buzz: a conical-bore reed waveguide layered under the spectral tone,
        # plus noise bursts at each reed closure
        :layers => [d(:model => :waveguide, :kind => :sax, :mix => 0.35, :pressure => 0.75, :reed_pos => 0.2,
                      :breath_noise => 0.15, :env => d(:attack => 0.02, :release => 0.08))],
        :pulse_noise => d(:level => -28.0, :width => 0.04, :hp => 1500.0, :lp => 9000.0),
        :noise => d(:level => -26.0, :t60 => 0.02, :hp => 800.0, :lp => 6000.0),
        :vibrato => Vibrato(rate=5.2, depth=22.0, delay=0.3, fade=0.35, drift=0.4),
        :env => d(:attack => 0.02, :decay => 0.08, :sustain => 0.88, :release => 0.09),
        :intonation => d(:scatter => 4.0, :drift => (3.0, 0.4)), :mono => true, :bus => :winds, :ref_midi => 66.0, :pan => -0.15),
    profiles=Dict(
        :subtone => d(:cutoff_harm => 4.0, :sustain_noise => d(:level => -24.0, :hp => 600.0, :lp => 5000.0)),
        :waveguide => d(:model => :waveguide, :kind => :sax, :pressure => 0.75, :reed_pos => 0.2, :breath_noise => 0.15,
                        :layers => [], :env => d(:attack => 0.02, :decay => 0.0, :sustain => 1.0, :release => 0.08)),
        :growl => d(:vibrato => Vibrato(rate=5.0, depth=15.0, amp_rate=31.0, amp_depth=5.0, delay=0.0, fade=0.02),
                    :sustain_noise => d(:level => -24.0, :hp => 1000.0, :lp => 8000.0))),
    volume=0.75))

function _double_reed(name, key, ref, formants, pan; cutoff=14.0, tilt=-2.0, hp=250.0)
    return register!(key, Instrument(name, SourceFilterModel();
        params=d(
            :source => :conical, :cutoff_harm => cutoff, :vel_cutoff => 1.3, :tilt => tilt,
            :formants => formants, :formant_floor_db => -26.0,
            :eq => [(:highpass, hp, 0.7, 0.0)],
            :harm_attack => (0.012, 0.15), :jitter => 0.0015, :shimmer => 0.02,
            :sustain_noise => d(:level => -42.0, :hp => 1500.0, :lp => 8000.0),
            :pulse_noise => d(:level => -30.0, :width => 0.04, :hp => 1200.0, :lp => 8000.0),   # double-reed buzz
            :noise => d(:level => -28.0, :t60 => 0.02, :hp => 800.0, :lp => 5000.0),
            :vibrato => Vibrato(rate=5.3, depth=12.0, delay=0.3, fade=0.35, drift=0.35),
            :env => d(:attack => 0.025, :decay => 0.06, :sustain => 0.92, :release => 0.09),
            :intonation => d(:scatter => 4.0, :drift => (3.0, 0.4)), :mono => true, :bus => :winds, :ref_midi => ref, :pan => pan),
        volume=0.75))
end
# nasal oboe formants (~1.1 and 2.9 kHz); bassoon's low formants (~440 Hz and 1.2 kHz)
const oboe = _double_reed("Oboe", "oboe", 69.0, [(1100.0, 300.0, 0.0), (1650.0, 400.0, -3.0), (2900.0, 700.0, -8.0)], 0.1)
const bassoon = _double_reed("Bassoon", "bassoon", 50.0, [(440.0, 150.0, 0.0), (1150.0, 300.0, -6.0), (2500.0, 600.0, -14.0)], 0.2;
                             cutoff=10.0, tilt=-3.0, hp=45.0)

# =====================================================================
# Voices (SATB) — formant tables (Hz, bandwidth Hz, dB) for the 5 Latin vowels
# =====================================================================
const VOWEL_FORMANTS = Dict{Symbol,Dict{Symbol,Vector{NTuple{3,Float64}}}}(
    :soprano => Dict(
        :A => [(800.0, 80.0, 0.0), (1150.0, 90.0, -6.0), (2900.0, 120.0, -32.0), (3900.0, 130.0, -20.0), (4950.0, 140.0, -50.0)],
        :E => [(350.0, 60.0, 0.0), (2000.0, 100.0, -20.0), (2800.0, 120.0, -15.0), (3600.0, 150.0, -40.0), (4950.0, 200.0, -56.0)],
        :I => [(270.0, 60.0, 0.0), (2140.0, 90.0, -12.0), (2950.0, 100.0, -26.0), (3900.0, 120.0, -26.0), (4950.0, 120.0, -44.0)],
        :O => [(450.0, 70.0, 0.0), (800.0, 80.0, -11.0), (2830.0, 100.0, -22.0), (3800.0, 130.0, -22.0), (4950.0, 135.0, -50.0)],
        :U => [(325.0, 50.0, 0.0), (700.0, 60.0, -16.0), (2700.0, 170.0, -35.0), (3800.0, 180.0, -40.0), (4950.0, 200.0, -60.0)]),
    :alto => Dict(
        :A => [(800.0, 80.0, 0.0), (1150.0, 90.0, -4.0), (2800.0, 120.0, -20.0), (3500.0, 130.0, -36.0), (4950.0, 140.0, -60.0)],
        :E => [(400.0, 60.0, 0.0), (1600.0, 80.0, -24.0), (2700.0, 120.0, -30.0), (3300.0, 150.0, -35.0), (4950.0, 200.0, -60.0)],
        :I => [(350.0, 50.0, 0.0), (1700.0, 100.0, -20.0), (2700.0, 120.0, -30.0), (3700.0, 150.0, -36.0), (4950.0, 200.0, -60.0)],
        :O => [(450.0, 70.0, 0.0), (800.0, 80.0, -9.0), (2830.0, 100.0, -16.0), (3500.0, 130.0, -28.0), (4950.0, 135.0, -55.0)],
        :U => [(325.0, 50.0, 0.0), (700.0, 60.0, -12.0), (2530.0, 170.0, -30.0), (3500.0, 180.0, -40.0), (4950.0, 200.0, -64.0)]),
    :tenor => Dict(
        :A => [(650.0, 80.0, 0.0), (1080.0, 90.0, -6.0), (2650.0, 120.0, -7.0), (2900.0, 130.0, -8.0), (3250.0, 140.0, -22.0)],
        :E => [(400.0, 70.0, 0.0), (1700.0, 80.0, -14.0), (2600.0, 100.0, -12.0), (3200.0, 120.0, -14.0), (3580.0, 120.0, -20.0)],
        :I => [(290.0, 40.0, 0.0), (1870.0, 90.0, -15.0), (2800.0, 100.0, -18.0), (3250.0, 120.0, -20.0), (3540.0, 120.0, -30.0)],
        :O => [(400.0, 40.0, 0.0), (800.0, 80.0, -10.0), (2600.0, 100.0, -12.0), (2800.0, 120.0, -12.0), (3000.0, 120.0, -26.0)],
        :U => [(350.0, 40.0, 0.0), (600.0, 60.0, -20.0), (2700.0, 100.0, -17.0), (2900.0, 120.0, -14.0), (3300.0, 120.0, -26.0)]),
    :bass => Dict(
        :A => [(600.0, 60.0, 0.0), (1040.0, 70.0, -7.0), (2250.0, 110.0, -9.0), (2450.0, 120.0, -9.0), (2750.0, 130.0, -20.0)],
        :E => [(400.0, 40.0, 0.0), (1620.0, 80.0, -12.0), (2400.0, 100.0, -9.0), (2800.0, 120.0, -12.0), (3100.0, 120.0, -18.0)],
        :I => [(250.0, 60.0, 0.0), (1750.0, 90.0, -30.0), (2600.0, 100.0, -16.0), (3050.0, 120.0, -22.0), (3340.0, 120.0, -28.0)],
        :O => [(400.0, 40.0, 0.0), (750.0, 80.0, -11.0), (2400.0, 100.0, -21.0), (2600.0, 120.0, -20.0), (2900.0, 120.0, -40.0)],
        :U => [(350.0, 40.0, 0.0), (600.0, 80.0, -20.0), (2400.0, 100.0, -32.0), (2675.0, 120.0, -28.0), (2950.0, 120.0, -36.0)]),
)

function _voice(name, key, part::Symbol, ref, pan; tracking=false, vib_depth=30.0, tilt=-6.0, fscale=1.0)
    vf = VOWEL_FORMANTS[part]
    profiles = Dict{Symbol,Params}(v => d(:formants => vf[v]) for v in (:A, :E, :I, :O, :U))
    return register!(key, Instrument(name, SourceFilterModel();
        params=d(
            :source => :glottal, :tilt => tilt, :vel_tilt => 6.0, :formants => vf[:A], :formant_floor_db => -42.0,
            :formant_mode => :cascade,                       # Klatt-style vocal tract: real vowel spectra
            :formant_scale => fscale,                        # consonant formant targets (lyrics) relative to a male tract
            :pulse_noise => d(:level => -28.0, :width => 0.08, :hp => 400.0, :lp => 8000.0),   # breath at each glottal pulse
            :formant_tracking => tracking, :max_hz => 11000.0,
            :harm_attack => (0.02, 0.05), :scoop => (22.0, 0.06), :jitter => 0.003, :shimmer => 0.045,
            :sustain_noise => d(:level => -30.0, :hp => 300.0, :lp => 9000.0, :through_formants => true),
            :vibrato => Vibrato(rate=5.6, depth=vib_depth, delay=0.3, fade=0.45, drift=0.4),
            :env => d(:attack => 0.07, :decay => 0.1, :sustain => 0.92, :release => 0.18),
            :intonation => d(:scatter => 6.0, :drift => (4.0, 0.6)), :mono => true, :legato_time => 0.07, :bus => :vocals, :ref_midi => ref, :pan => pan),
        profiles=profiles, volume=0.75))
end

# trained higher voices have a brighter (less steeply falling) glottal source
const soprano = _voice("Soprano", "soprano", :soprano, 72.0, -0.3; tracking=true, vib_depth=35.0, tilt=-2.5, fscale=1.17)
const alto = _voice("Alto", "alto", :alto, 65.0, -0.1; tracking=true, vib_depth=30.0, tilt=-3.5, fscale=1.1)
const tenor = _voice("Tenor", "tenor", :tenor, 57.0, 0.1; vib_depth=30.0, tilt=-5.0)
const bass_voice = _voice("Bass (Voice)", "bass_voice", :bass, 48.0, 0.3; vib_depth=28.0, tilt=-6.0, fscale=0.94)

# =====================================================================
# Synths
# =====================================================================
const synth_lead = register!("synth_lead", Instrument("Synth Lead", SynthModel_VA();
    params=d(:oscs => [(:saw, 0.0, 0.0, 0), (:square, -6.0, 7.0, 0)], :cutoff => 3200.0, :q => 1.3,
             :fenv => (2.5, 0.004, 0.25), :key_track => 0.6, :vel_cutoff => 1.0,
             :vibrato => Vibrato(rate=5.5, depth=15.0, delay=0.3, fade=0.3),
             :env => d(:attack => 0.006, :decay => 0.2, :sustain => 0.8, :release => 0.15),
             :intonation => d(:drift => (1.5, 0.2)), :mono => true, :legato_time => 0.05, :bus => :synths, :ref_midi => 72.0),
    volume=0.7))

const synth_pad = register!("synth_pad", Instrument("Synth Pad", SynthModel_VA();
    params=d(:oscs => [(:saw, 0.0, -8.0, 0), (:saw, 0.0, 8.0, 0), (:triangle, -6.0, 0.0, 1)], :unison => 3, :spread => 18.0,
             :cutoff => 1800.0, :q => 0.7, :fenv => (1.0, 0.6, 1.5), :key_track => 0.4,
             :env => d(:attack => 0.8, :decay => 0.5, :sustain => 0.85, :release => 1.0, :attack_curve => :linear),
             :intonation => d(:drift => (2.0, 0.15)), :bus => :synths, :ref_midi => 60.0),
    volume=0.6))

const synth_bass = register!("synth_bass", Instrument("Synth Bass", SynthModel_VA();
    params=d(:oscs => [(:square, 0.0, 0.0, 0), (:saw, -4.0, 0.0, 0)], :sub_db => -3.0, :cutoff => 600.0, :q => 1.4,
             :fenv => (2.5, 0.003, 0.18), :key_track => 0.3, :drive => 0.3,
             :env => d(:attack => 0.003, :decay => 0.25, :sustain => 0.7, :release => 0.06),
             :intonation => d(:drift => (1.0, 0.2)), :mono => true, :bus => :bass, :ref_midi => 40.0),
    volume=0.7))

# =====================================================================
# Drum kit
# =====================================================================
const _BESSEL = [1.0, 1.594, 2.136, 2.296, 2.653, 2.918, 3.156, 3.501]
_membrane(t60, levels) = [(_BESSEL[i], levels[i], t60 * (1.0 - 0.08(i - 1))) for i in eachindex(levels)]
const _ONE_SHOT = d(:gate_mode => :one_shot, :env => d(:attack => 0.0003, :release => 0.03), :bus => :drums)

const kick_drum = register!("kick_drum", Instrument("Kick Drum", DrumModel();
    params=merge(_ONE_SHOT, d(
        :tune_hz => 52.0, :modes => [(1.0, 0.0, 0.42), (1.6, -16.0, 0.12), (2.28, -22.0, 0.07)],
        :sample_layer => d(:file => "kick.wav", :length => 0.02, :fade => 0.01, :gain_db => -4.0),       # CC0 beater click
        :sweep => (2.4, 0.022), :mode_vel => 2.0,
        :click => d(:level => -12.0, :hp => 1800.0, :lp => 8000.0, :t60 => 0.005),
        :noise => [d(:level => -26.0, :hp => 50.0, :lp => 800.0, :t60 => 0.045)],
        :ref_midi => 36.0, :pan => 0.0)),
    percussion=true, volume=1.0))

const snare_drum = register!("snare_drum", Instrument("Snare Drum", DrumModel();
    params=merge(_ONE_SHOT, d(
        :tune_hz => 190.0, :modes => _membrane(0.2, [0.0, -5.0, -8.0, -9.0, -11.0, -14.0]),
        :sample_layer => d(:file => "snare.wav", :length => 0.025, :fade => 0.015, :gain_db => -4.0),     # CC0 stick attack
        :sweep => (0.22, 0.012), :mode_vel => 3.0,
        :click => d(:level => -10.0, :hp => 2000.0, :lp => 10000.0, :t60 => 0.004),
        :noise => [d(:level => -1.0, :hp => 1700.0, :lp => 10000.0, :peaks => [(4500.0, 1.0, 3.0), (7200.0, 1.5, 2.0)],
                     :t60 => 0.24, :attack => 0.0012),
                   d(:level => -14.0, :hp => 150.0, :lp => 900.0, :t60 => 0.06)],
        :ref_midi => 38.0, :pan => 0.05)),
    profiles=Dict(
        :rimshot => d(:click => d(:level => 0.0, :hp => 1500.0, :lp => 12000.0, :t60 => 0.006), :tune_hz => 235.0,
                      :modes => _membrane(0.12, [0.0, -2.0, -4.0, -5.0, -6.0, -8.0]), :sweep => (0.15, 0.008),
                      :noise => [d(:level => 0.0, :hp => 1700.0, :lp => 11000.0, :peaks => [(4500.0, 1.0, 3.0)], :t60 => 0.26),
                                 d(:level => -6.0, :hp => 700.0, :lp => 2500.0, :peaks => [(950.0, 4.0, 8.0)], :t60 => 0.09)]),
        :cross_stick => d(:modes => _membrane(0.05, [-14.0, -20.0, -24.0, -26.0, -28.0, -30.0]),
                          :click => d(:level => -4.0, :hp => 900.0, :lp => 5000.0, :t60 => 0.012),
                          :noise => [d(:level => 0.0, :hp => 900.0, :lp => 4500.0, :peaks => [(1750.0, 3.0, 9.0)], :t60 => 0.035)]),
        :snares_off => d(:modes => _membrane(0.17, [0.0, -4.0, -7.0, -8.0, -10.0, -12.0]), :tune_hz => 240.0, :sweep => (0.15, 0.008),
                         :noise => [d(:level => -16.0, :hp => 150.0, :lp => 1500.0, :t60 => 0.07)]),
        :ghost => d(:noise => [d(:level => -4.0, :hp => 2000.0, :lp => 9000.0, :t60 => 0.12),
                               d(:level => -16.0, :hp => 150.0, :lp => 900.0, :t60 => 0.04)])),
    percussion=true, volume=0.85))

const rimshot = register!("rimshot", default_profile(snare_drum, :rimshot; name="Rimshot"))

const _HAT = merge(_ONE_SHOT, d(
    :metal => d(:freqs => [205.3, 304.4, 369.6, 522.7, 540.0, 800.0] .* 1.9, :level => -7.0, :t60 => 0.06,
                :bp_hz => 9500.0, :bp_q => 0.9, :hp => 6500.0),
    :noise => [d(:level => -3.0, :hp => 6000.0, :lp => 15000.0, :peaks => [(8800.0, 1.0, 3.0)], :t60 => 0.05, :attack => 0.0004),
               d(:level => -16.0, :hp => 250.0, :lp => 2000.0, :peaks => [(450.0, 3.0, 6.0)], :t60 => 0.06, :attack => 0.0004)],   # stick "chick"
    :cloud => d(:n => 48, :fmin => 3200.0, :fmax => 16000.0, :t60 => 0.07, :t60_exp => 0.15, :tilt => 0.0, :level => -9.0, :seed => 11),
    :click => d(:level => -14.0, :hp => 4000.0, :lp => 12000.0, :t60 => 0.002),
    :choke_group => :hihat, :ref_midi => 42.0, :pan => 0.3))
_hat_t60(t) = d(:metal => merge(_HAT[:metal], d(:t60 => t)),
                :noise => [merge(_HAT[:noise][1], d(:t60 => 0.85t)), _HAT[:noise][2]],
                :cloud => merge(_HAT[:cloud], d(:t60 => 1.15t)))

const hihat_closed = register!("hihat_closed", Instrument("Hi-Hat (Closed)", DrumModel();
    params=_HAT,
    profiles=Dict(:open => _hat_t60(0.75), :half_open => _hat_t60(0.25),
                  :pedal => merge(_hat_t60(0.04), d(:click => d(:level => -6.0, :hp => 300.0, :lp => 3000.0, :t60 => 0.01)))),
    percussion=true, volume=0.42))
const hihat_open = register!("hihat_open", with(default_profile(hihat_closed, :open; name="Hi-Hat (Open)"); volume=hihat_closed.volume * 0.4))

"Inharmonic low/mid cymbal tones (Hz) that ring out under the shimmer, scaled by size."
_cymbal_tones(base) = [base * r for r in (1.0, 1.43, 1.97, 2.52, 3.11, 3.79, 4.62, 5.53, 6.71)]

function _cymbal(name, key; fmin, t60, n, level_noise, pan, tilt=1.0, seed=3, bell=nothing, vol=0.5, extra=d(), tone_base=300.0)
    p = merge(_ONE_SHOT, d(
        :cloud => d(:n => n, :fmin => fmin, :fmax => 16000.0, :t60 => t60, :t60_exp => 0.3, :tilt => tilt, :level => -2.0, :seed => seed),
        # the cymbal's ringing tones (sine partials, long decay) — what keeps it from sounding like hiss
        :metal => d(:freqs => _cymbal_tones(tone_base), :square => false, :level => -4.0, :t60 => 0.8t60),
        # the noise is only the initial wash of the strike
        :noise => [d(:level => level_noise, :hp => 3000.0, :lp => 14000.0, :t60 => 0.25t60, :attack => 0.004)],
        :click => d(:level => -12.0, :hp => 2500.0, :lp => 11000.0, :t60 => 0.006),
        :env => d(:attack => 0.0003, :release => 0.09), :ref_midi => 49.0, :pan => pan), extra)
    profiles = Dict{Symbol,Params}(:choke => d(:gate_mode => :gated, :env => d(:attack => 0.0003, :release => 0.07)))
    bell !== nothing && (profiles[:bell] = bell)
    return register!(key, Instrument(name, DrumModel(); params=p, profiles=profiles, percussion=true, volume=vol * 0.63))
end

const crash_cymbal = _cymbal("Crash Cymbal", "crash_cymbal"; fmin=380.0, t60=2.6, n=200, level_noise=-12.0, pan=-0.45, tone_base=290.0)
const ride_cymbal = _cymbal("Ride Cymbal", "ride_cymbal"; fmin=320.0, t60=3.8, n=160, level_noise=-22.0, pan=0.5, tilt=-1.0, seed=5,
    tone_base=410.0,
    bell=d(:metal => d(:freqs => [612.0, 1188.0, 1893.0, 2519.0, 3402.0], :square => false, :level => 2.0, :t60 => 2.2),
           :cloud => d(:n => 60, :fmin => 500.0, :fmax => 12000.0, :t60 => 2.5, :t60_exp => 0.4, :tilt => -2.0, :level => -16.0, :seed => 5),
           :noise => [d(:level => -32.0, :hp => 3000.0, :lp => 14000.0, :t60 => 0.5, :attack => 0.004)]),
    extra=d(:click => d(:level => -10.0, :hp => 3000.0, :lp => 9000.0, :t60 => 0.012)), vol=0.42)
const china_cymbal = _cymbal("China Cymbal", "china_cymbal"; fmin=300.0, t60=1.7, n=200, level_noise=-10.0, pan=-0.6, tilt=-0.5, seed=9,
    tone_base=245.0,
    extra=d(:noise => [d(:level => -10.0, :hp => 1500.0, :lp => 11000.0, :peaks => [(2800.0, 2.0, 6.0), (5200.0, 2.0, 4.0)], :t60 => 0.5, :attack => 0.003)]),
    vol=0.45)
const splash_cymbal = _cymbal("Splash Cymbal", "splash_cymbal"; fmin=900.0, t60=0.9, n=140, level_noise=-12.0, pan=0.35, seed=13, vol=0.42,
    tone_base=520.0)

function _tom(name, key, tune, t60, pan, ref)
    return register!(key, Instrument(name, DrumModel();
        params=merge(_ONE_SHOT, d(
            # fundamental + an air-cavity mode just above it (the hollow "boom") + membrane overtones
            :tune_hz => tune, :modes => vcat(_membrane(t60, [0.0, -6.0, -10.0, -12.0, -15.0]), [(1.27, -8.0, 0.7t60)]),
            :sweep => (0.32, 0.045),
            :mode_vel => 3.0, :click => d(:level => -16.0, :hp => 1500.0, :lp => 7000.0, :t60 => 0.005),
            :noise => [d(:level => -26.0, :hp => 100.0, :lp => 1500.0, :t60 => 0.05)],
            :ref_midi => ref, :pan => pan)),
        percussion=true, volume=0.75))
end
const tom_high = _tom("High Tom", "tom_high", 185.0, 0.8, -0.25, 50.0)
const tom_mid = _tom("Mid Tom", "tom_mid", 140.0, 1.0, 0.0, 47.0)
const tom_floor = _tom("Floor Tom", "tom_floor", 92.0, 1.4, 0.35, 43.0)

const tambourine = register!("tambourine", Instrument("Tambourine", DrumModel();
    params=merge(_ONE_SHOT, d(
        :noise => [d(:level => 0.0, :hp => 4000.0, :lp => 14000.0, :peaks => [(6200.0, 2.0, 4.0), (9300.0, 2.0, 3.0)],
                     :t60 => 0.2, :bursts => 3, :burst_gap => 0.011)],
        :cloud => d(:n => 36, :fmin => 2800.0, :fmax => 14000.0, :t60 => 0.28, :t60_exp => 0.1, :tilt => 0.0, :level => -6.0, :seed => 21),
        :modes => [(1.0, -18.0, 0.05)], :tune_hz => 420.0, :ref_midi => 54.0, :pan => 0.4)),
    percussion=true, volume=0.45))

const shaker = register!("shaker", Instrument("Shaker", DrumModel();
    params=merge(_ONE_SHOT, d(
        :noise => [d(:level => 0.0, :hp => 3500.0, :lp => 12000.0, :peaks => [(6500.0, 1.5, 3.0)], :t60 => 0.07, :attack => 0.018)],
        :ref_midi => 70.0, :pan => -0.35)),
    percussion=true, volume=0.4))

const cowbell = register!("cowbell", Instrument("Cowbell", DrumModel();
    params=merge(_ONE_SHOT, d(
        :tune_hz => 562.0, :modes => [(1.0, 0.0, 0.32), (1.505, -3.0, 0.25), (2.67, -10.0, 0.14), (3.08, -12.0, 0.12), (4.4, -20.0, 0.07)],
        :click => d(:level => -8.0, :hp => 1500.0, :lp => 8000.0, :t60 => 0.004),
        :ref_midi => 56.0, :pan => 0.2)),
    percussion=true, volume=0.5))

const clap = register!("clap", Instrument("Clap", DrumModel();
    params=merge(_ONE_SHOT, d(
        :noise => [d(:level => 0.0, :hp => 850.0, :lp => 5500.0, :peaks => [(1250.0, 1.5, 6.0)], :t60 => 0.13,
                     :bursts => 4, :burst_gap => 0.0095, :attack => 0.0006)],
        :ref_midi => 39.0, :pan => 0.0)),
    percussion=true, volume=0.6))

end # module Instruments
