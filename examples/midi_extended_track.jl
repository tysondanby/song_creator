# examples/midi_extended_track.jl
# A small pop progression built from custom (legacy Oscillator) instruments in beats.
using Pkg
Pkg.activate(joinpath(@__DIR__, ".."))
using SynthEngine

println("Building extended MIDI-based track...")

# sine_wave, square_wave, triangle_wave are provided (band-limited) by SynthEngine.
synth = Instrument("Synth", Oscillator(sine_wave, [Harmonic(2.0, 0.3), Harmonic(3.0, 0.1)], 0.0), Envelope(0.05, 0.2), false)
bass = Instrument("Bass", Oscillator(square_wave, [Harmonic(0.5, 0.5)], 0.0), Envelope(0.05, 0.2), false)
pad = Instrument("Pad", Oscillator(triangle_wave, [Harmonic(2.0, 0.1)], 0.0), Envelope(0.5, 1.0), false)
kick = Instrument("Kick", Oscillator(sine_wave, [Harmonic(2.0, 0.2)], 0.2), Envelope(0.01, 0.25), true)
snare = Instrument("Snare", Oscillator((t, f) -> 0.0, [], 1.5), Envelope(0.01, 0.15), true)
hihat = Instrument("HiHat", Oscillator((t, f) -> 0.0, [], 0.6), Envelope(0.005, 0.05), true)

tempo = TempoTrack([TempoChange(0.0, 120.0)]) 

kick_seq, snare_seq, hihat_seq = [], [], []

for measure_start in 0.0:4.0:12.0
    # Kick is tuned to around MIDI 34 (approx 58 Hz)
    push!(kick_seq, (measure_start + 0.0, ScoreNote(kick, 34.0, 1.0, 1.0)))
    push!(kick_seq, (measure_start + 1.5, ScoreNote(kick, 34.0, 1.0, 1.0)))
    push!(kick_seq, (measure_start + 2.5, ScoreNote(kick, 34.0, 1.0, 1.0)))
    
    # Snare and Hi-hat don't care about pitch since they are pure noise
    push!(snare_seq, (measure_start + 1.0, ScoreNote(snare, 0.0, 1.0, 1.0)))
    push!(snare_seq, (measure_start + 3.0, ScoreNote(snare, 0.0, 1.0, 1.0)))
    
    for beat in 0.0:0.5:3.5
        accent = beat % 1.0 == 0.0 ? 0.8 : 0.4
        push!(hihat_seq, (measure_start + beat, ScoreNote(hihat, 0.0, 0.5, accent)))
    end
end

drums = ScoreComposition([
    (0.0, ScorePhrase(kick, kick_seq)),
    (0.0, ScorePhrase(snare, snare_seq)),
    (0.0, ScorePhrase(hihat, hihat_seq))
], [])

bass_seq = []
# A2 (45), F2 (41), C3 (48), G2 (43)
roots = [(0.0, 45.0), (4.0, 41.0), (8.0, 48.0), (12.0, 43.0)]
for (time, midi) in roots
    for b in 0.0:0.5:3.5
        push!(bass_seq, (time + b, ScoreNote(bass, midi, 0.5, 0.5))) 
    end
end
bassline = ScorePhrase(bass, bass_seq)

chords = [
    (0.0,  [57.0, 60.0, 64.0]), # Am (A3, C4, E4)
    (4.0,  [53.0, 57.0, 60.0]), # F (F3, A3, C4)
    (8.0,  [60.0, 64.0, 67.0]), # C (C4, E4, G4)
    (12.0, [55.0, 59.0, 62.0])  # G (G3, B3, D4)
]

pad_voices = Tuple{Float64, AbstractScoreElement}[]
for voice in 1:3
    voice_seq = []
    for (time, chord) in chords
        push!(voice_seq, (time, ScoreNote(pad, chord[voice], 4.0, 0.3))) 
    end
    push!(pad_voices, (0.0, ScorePhrase(pad, voice_seq)))
end
pad_harmony = ScoreComposition(pad_voices, [])

# Lead Melody with some microtonal / jazzy bends!
melody_seq = [
    (0.0, ScoreNote(synth, 69.0, 1.0, 0.7)), # A4
    (1.0, ScoreNote(synth, 72.0, 0.5, 0.7)), # C5
    (1.5, ScoreNote(synth, 76.5, 2.5, 0.7)), # E5 + quarter sharp (jazzy bend!)
    
    (4.0, ScoreNote(synth, 72.0, 1.0, 0.7)), # C5
    (5.0, ScoreNote(synth, 76.0, 0.5, 0.7)), # E5
    (5.5, ScoreNote(synth, 79.0, 2.5, 0.7)), # G5
    
    (8.0, ScoreNote(synth, 76.0, 1.5, 0.7)), # E5
    (9.5, ScoreNote(synth, 72.0, 0.5, 0.7)), # C5
    (10.0, ScoreNote(synth, 75.5, 2.0, 0.7)),# Eb5 + quarter sharp (blue note!)
    
    (12.0, ScoreNote(synth, 74.0, 1.0, 0.7)),# D5
    (13.0, ScoreNote(synth, 79.0, 1.0, 0.7)),# G5
    (14.0, ScoreNote(synth, 74.0, 2.0, 0.7)) # D5
]
melody = ScorePhrase(synth, melody_seq)

main_song_score = ScoreComposition([
    (0.0, drums), 
    (0.0, bassline), 
    (0.0, pad_harmony), 
    (0.0, melody)
], [])

println("Translating beats to seconds...")
rendered_song = translate(main_song_score, tempo)

compile_song(rendered_song, joinpath(@__DIR__, "output", "midi_extended_track.wav"))