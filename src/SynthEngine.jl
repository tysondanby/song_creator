# src/SynthEngine.jl

"""
SynthEngine — a synthesis engine and composition toolkit.

Instruments (`SynthEngine.Instruments`) are built from physically-motivated synthesis
models with profiles (articulations); notes carry velocity, vibrato, bends, glides, and
legato; scores are written in beats with tempo ramps and meters; songs are mixed on
buses and mastered to a loudness target.
"""
module SynthEngine

using Random
using LinearAlgebra
using Printf
using FFTW
using WAV
using JSON
using Dates
import DSP

# --- core types & helpers
export to_midi, midi_to_hz, hz_to_midi, midi_to_name, cents_to_ratio, ratio_to_cents, db_to_amp, amp_to_db
export SCALES, CHORDS, MOODS, scale_notes, chord, apply_mood
export Envelope, LINEAR, EXPONENTIAL, envelope_level, render_envelope, envelope_length, t60_to_rate
export Vibrato, NO_VIBRATO, bend_up
export Tuning, tuned_midi, tuned_hz, tuning_cents
export SynthModel, Instrument, with, default_profile, profile_params, profile_names, envelope_from
export AdditiveModel, PluckModel, DrumModel, SourceFilterModel, SynthModel_VA, WaveguideModel, LegacyModel
export Harmonic, Oscillator, sine_wave, square_wave, triangle_wave, sawtooth_wave, noise_wave
export Formant, Biquad, use_sample_layers!
# --- score
export Note, Phrase, Modulation, Composition, Song, AbstractMusicalElement, AbstractScoreElement
export ScoreNote, ScorePhrase, ScoreComposition, translate
export parse_syllable, split_lyrics, with_lyrics, Syllable, CONSONANTS, VOWEL_SYMS
export TempoTrack, TempoChange, beat_to_sec, sec_to_beat, bpm_at
export Meter, MeterChange, barbeat, position_of, bars_to_beats, bar_beats, sequence_sections
export T1, T2, swing, humanize
# --- rendering, effects, mixing, mastering
export render, render_stems, render_note, compile_song, clear_render_cache!
export AbstractEffect, Gain, EQ, Drive, Cabinet, Compressor, Delay, Chorus, Rotary, Reverb, ConvolutionReverb
export Bus, Mixer, default_mixer, dry_mixer, mix
export Mastering, master, integrated_loudness, true_peak_db, write_wav
# --- analysis
export average_spectrum, stft_mag, detect_pitch, spectral_centroid, rms_envelope, partial_amps,
       partial_t60, max_discontinuity, bandlimit, band_energies, fingerprint, fingerprint_distance, log_spectral_distance,
       reference_features, feature_distance
# --- projects & MIDI
export Project, new_project, load_project, save_project, add_track!, add_section!, add_clip!, add_note!,
       arrange!, project_to_score, render_project, score_to_project, project_dict
export read_midi, write_midi
# --- elements (AI-generatable musical building blocks)
export ELEMENT_KINDS, KIND_DIRS, new_element, validate_element, repair_element!, compile_element, render_element,
       summarize_element, element_to_midi, load_element, save_element, content_hash, embed_references, embedded_library,
       parse_chord, nearest_presets, element_length

include("pitch.jl")
include("theory.jl")
include("dsp/filters.jl")
include("dsp/oscillators.jl")
include("dsp/noise.jl")
include("dsp/delay.jl")
include("envelope.jl")
include("params.jl")
include("expression.jl")
include("instrument.jl")
include("models/sample_layer.jl")
include("models/additive.jl")
include("models/pluck.jl")
include("models/percussion.jl")
include("models/sourcefilter.jl")
include("models/waveguide.jl")
include("models/synth.jl")
include("effects.jl")
include("score.jl")
include("timing.jl")
include("tuning.jl")
include("lyrics.jl")
include("render.jl")
include("mixer.jl")
include("master.jl")
include("analysis.jl")
include("serialize.jl")
include("instruments/library.jl")
include("project.jl")
include("midi.jl")
include("elements.jl")

end # module
