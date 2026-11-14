# examples/basic_demo.jl
# A tour of the core API: custom instruments (old Oscillator style and a model-based
# one), phrases in seconds, composition-level modulation, and scores in beats with a
# tempo ramp. Run: julia --project=. examples/basic_demo.jl

using Pkg
Pkg.activate(joinpath(@__DIR__, ".."))
using SynthEngine, SynthEngine.Instruments

out_dir = joinpath(@__DIR__, "output")
mkpath(out_dir)

# 1. Instruments -------------------------------------------------------------
# The original Oscillator/Envelope API still works (now band-limited and phase-correct).
synth = Instrument("Synth",
    Oscillator(sine_wave, [Harmonic(2.0, 0.3), Harmonic(3.0, 0.1)], 0.0),
    Envelope(0.05, 0.2),   # 50 ms attack, 200 ms release
    false)

# Percussion via the legacy API: noise only, one-shot.
legacy_snare = Instrument("Snare", Oscillator((t, f) -> 0.0, Harmonic[], 0.8), Envelope(0.01, 0.1), true)

# 2. Phrases (seconds) -------------------------------------------------------
# Pitches are MIDI numbers or note names — not Hz. Phrases are polyphonic by default;
# `mono=true` restores "a new note cuts the previous one".
melody = Phrase(synth, [
    (0.0, Note(synth, :A4, 2.0, 0.8)),
    (1.0, Note(synth, :C5, 1.0, 0.8)),
    (2.0, Note(synth, :E5, 2.0, 0.8)),
]; mono=true)

beat = Phrase(legacy_snare, [(t, Note(legacy_snare, 0, 0.1, 1.0)) for t in (0.5, 1.5, 2.5)])

# 3. Modulation: `t` is seconds since the start of the Composition that owns it.
pitch_drop = Modulation(:freq, t -> max(0.5, 1.0 - t * 0.1))
compile_song(Composition([(0.0, melody), (0.0, beat)], [pitch_drop]), joinpath(out_dir, "output.wav"))

# 4. Scores in beats, with a tempo ramp (ritardando from beat 2 to beat 4) ------
tempo = TempoTrack([TempoChange(0.0, 120.0), TempoChange(2.0, 120.0), TempoChange(4.0, 60.0; ramp=true)])
score = ScorePhrase(violin, [
    (0.0, ScoreNote(:A4, 1.0, 0.7)),
    (1.0, ScoreNote(:C5, 1.0, 0.7)),
    (2.0, ScoreNote(:E5, 2.0, 0.8; bend=[(1.5, 0.0), (2.0, -100.0)])),   # falls a semitone at the end
    (4.0, ScoreNote(:A5, 2.0, 0.9; vibrato=Vibrato(rate=6.0, depth=30.0, delay=0.25))),
])
compile_song(translate(ScoreComposition([(0.0, score)]), tempo), joinpath(out_dir, "beat_synced_output.wav"))
