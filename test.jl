using .SynthEngine

# 1. Define Instruments
sine_wave(t, freq) = sin(2π * freq * t)

# A melodic synth instrument
synth = Instrument(
    "Synth",
    Oscillator(sine_wave, [Harmonic(2.0, 0.3), Harmonic(3.0, 0.1)], 0.0),
    Envelope(0.05, 0.2), # 50ms attack, 200ms decay
    false
)

# A percussion instrument (simulating a snare with high noise)
snare = Instrument(
    "Snare",
    Oscillator((t, f) -> 0.0, [], 0.8), # No base wave, just noise
    Envelope(0.01, 0.1),                # Sharp 10ms attack, 100ms decay
    true                                # is_percussion = true
)

# 2. Build Phrases
# Notice the overlap on the synth: the first note is 2.0s long, but the next starts at 1.0s.
# The engine will automatically truncate the first note to 1.0s.
melody = Phrase(synth, [
    (0.0, Note(synth, 440.0, 2.0, 0.8)), # A4
    (1.0, Note(synth, 523.25, 1.0, 0.8)),# C5
    (2.0, Note(synth, 659.25, 2.0, 0.8)) # E5
])

# Snare notes duration is passed as 5.0s, but because it is percussion, 
# it will be forced to 0.11s (attack + decay).
beat = Phrase(snare, [
    (0.5, Note(snare, 0.0, 5.0, 1.0)),
    (1.5, Note(snare, 0.0, 5.0, 1.0)),
    (2.5, Note(snare, 0.0, 5.0, 1.0))
])

# 3. Add Modulations
# A pitch drop effect that lowers the global frequency over time
pitch_drop = Modulation(:freq, t -> max(0.5, 1.0 - (t * 0.1)))

# 4. Compose and Compile
my_song = Composition(
    [(0.0, melody), (0.0, beat)], # Both start at 0.0s
    [pitch_drop]                  # Apply the pitch drop globally
)

compile_song(my_song, "output.wav")

# 1. Define your tempo map
# Starts at 120 BPM, then slows down drastically to 60 BPM at beat 4
tempo_track = TempoTrack([
    TempoChange(0.0, 120.0),
    TempoChange(4.0, 60.0)
])

# 2. Write the score in beats
# A quarter note is 1.0 beats, a half note is 2.0 beats, etc.
synth_score = ScorePhrase(synth, [
    (0.0, ScoreNote(synth, 440.0, 1.0, 0.8)), # Beat 0
    (1.0, ScoreNote(synth, 523.25, 1.0, 0.8)),# Beat 1
    (2.0, ScoreNote(synth, 659.25, 2.0, 0.8)),# Beat 2 (lasts until beat 4)
    (4.0, ScoreNote(synth, 880.0, 1.0, 0.8))  # Beat 4 (Now playing at 60 BPM, so this lasts 1 full second)
])

# Build the beat-based composition
score_comp = ScoreComposition([(0.0, synth_score)], [])

# 3. Translate to absolute seconds, then compile
time_comp = translate(score_comp, tempo_track)
compile_song(time_comp, "beat_synced_output.wav")