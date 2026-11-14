# examples/generate_7_4_riffs.jl

using Pkg
Pkg.activate(joinpath(@__DIR__, ".."))
using SynthEngine, SynthEngine.Instruments
include(joinpath(@__DIR__, "7_4_song_beats.jl"))

# Setup Output Directory
out_dir = joinpath(@__DIR__, "output", "7_4_Riffs")
mkpath(out_dir)

println("Initializing 15 Indie Alt-Rock Riffs in 7/4 (Question/Conflict/Resolution)...")

tempo = TempoTrack([TempoChange(0.0, 125.0)])

# E Dorian / Minor Pentatonic scale reference:
# E3=52, G3=55, A3=57, Bb3=58 (Blue note), B3=59, D4=62, E4=64, G4=67

# Format: (beat_offset, midi_note, duration)
# Bar 1 (0-7): Question | Bar 2 (7-14): Conflict | Bar 3 (14-21): Resolution
riffs = [
    (name="01_The_Stutter_Funk", inst=electric_guitar, notes=[
        # Q: Punchy staccato rhythm
        (0.0, 52, 0.5), (0.75, 52, 0.25), (1.5, 55, 0.5), (2.0, 57, 0.5), (4.0, 59, 1.0), (5.5, 55, 0.5),
        # C: Same rhythm, higher register, introduces blue note
        (7.0, 57, 0.5), (7.75, 57, 0.25), (8.5, 62, 0.5), (9.0, 64, 0.5), (11.0, 58, 1.0), (12.5, 57, 0.5),
        # R: Fast descending blues run resolving to E3
        (14.0, 62, 0.5), (14.5, 59, 0.5), (15.0, 58, 0.5), (15.5, 57, 0.5), (16.0, 55, 0.5), (18.0, 52, 2.0)
    ]),

    (name="02_Octave_Jumper", inst=distorted_guitar, notes=[
        # Q: Leaping between low E and high E
        (0.0, 52, 0.5), (1.0, 64, 0.5), (2.0, 52, 0.5), (3.0, 64, 0.5), (4.0, 67, 1.0), (6.0, 62, 1.0),
        # C: Leaping to D and F natural (dissonance)
        (7.0, 52, 0.5), (8.0, 62, 0.5), (9.0, 52, 0.5), (10.0, 65, 0.5), (11.0, 58, 1.0), (13.0, 59, 1.0),
        # R: Chromatic walk down back to home
        (14.0, 64, 0.5), (15.0, 62, 0.5), (16.0, 59, 0.5), (17.0, 58, 0.5), (18.0, 52, 2.0)
    ]),

    (name="03_Pedal_Point_Drive", inst=distorted_guitar, notes=[
        # Q: Chugging low E under a moving melody
        (0.0, 52, 0.25), (0.5, 52, 0.25), (1.0, 59, 0.5), (2.0, 52, 0.25), (2.5, 52, 0.25), (3.0, 57, 0.5), (4.0, 62, 1.5),
        # C: Chugging shifts focus to A string (A3=57)
        (7.0, 57, 0.25), (7.5, 57, 0.25), (8.0, 64, 0.5), (9.0, 57, 0.25), (9.5, 57, 0.25), (10.0, 62, 0.5), (11.0, 67, 1.5),
        # R: Big heavy whole notes
        (14.0, 59, 1.0), (15.0, 55, 1.0), (16.0, 57, 1.0), (18.0, 52, 2.0)
    ]),

    (name="04_Math_Rock_Tapper", inst=electric_guitar, notes=[
        # Q: Fast 4ths and 5ths
        (0.0, 64, 0.25), (0.5, 59, 0.25), (1.0, 52, 0.25), (1.5, 57, 0.25), (2.0, 62, 0.25), (2.5, 55, 0.25), (4.0, 67, 1.0),
        # C: Chaotic ascending pattern
        (7.0, 55, 0.25), (7.5, 62, 0.25), (8.0, 59, 0.25), (8.5, 64, 0.25), (9.0, 67, 0.25), (9.5, 69, 0.25), (11.0, 58, 1.0),
        # R: Staccato breakdown
        (14.0, 52, 0.1), (14.5, 52, 0.1), (15.5, 55, 0.1), (16.5, 57, 0.1), (18.0, 52, 2.0)
    ]),

    (name="05_The_Slacker_Drawl", inst=distorted_guitar, notes=[
        # Q: Lazy, slightly behind the beat (implied by gaps)
        (0.5, 55, 1.0), (2.5, 57, 1.0), (4.5, 52, 1.5),
        # C: Reaches up lazily, bends the blue note
        (7.5, 62, 1.0), (9.5, 58, 1.0), (11.5, 57, 1.5),
        # R: Drops down heavy on the 1
        (14.0, 52, 2.0), (16.0, 55, 0.5), (16.5, 57, 0.5), (18.0, 52, 2.0)
    ]),

    (name="06_Syncopated_Walk", inst=electric_guitar, notes=[
        # Q: Walking up the scale on the off-beats
        (0.5, 52, 0.5), (1.5, 55, 0.5), (2.5, 57, 0.5), (3.5, 58, 0.5), (4.5, 59, 1.0),
        # C: Walking down the scale on the off-beats
        (7.5, 64, 0.5), (8.5, 62, 0.5), (9.5, 59, 0.5), (10.5, 58, 0.5), (11.5, 57, 1.0),
        # R: Landing hard on the beats
        (14.0, 55, 1.0), (15.0, 57, 1.0), (16.0, 59, 1.0), (18.0, 52, 2.0)
    ]),

    (name="07_The_Angular_PostPunk", inst=distorted_guitar, notes=[
        # Q: Stabbing dissonant intervals
        (0.0, 64, 0.5), (0.75, 58, 0.25), (2.0, 64, 0.5), (4.0, 52, 0.5), (4.75, 52, 0.25), (5.5, 55, 0.5),
        # C: Even more tense intervals
        (7.0, 67, 0.5), (7.75, 62, 0.25), (9.0, 67, 0.5), (11.0, 58, 0.5), (11.75, 58, 0.25), (12.5, 59, 0.5),
        # R: Aggressive chug to finish
        (14.0, 52, 0.5), (14.5, 52, 0.5), (15.0, 52, 0.5), (18.0, 52, 2.0)
    ]),

    (name="08_Garage_Fuzz_Anthem", inst=distorted_guitar, notes=[
        # Q: Big power chord feel (using arps to simulate weight)
        (0.0, 52, 1.0), (1.0, 59, 1.0), (2.0, 52, 1.0), (4.0, 55, 1.5), (5.5, 57, 1.0),
        # C: Pushing higher
        (7.0, 57, 1.0), (8.0, 64, 1.0), (9.0, 57, 1.0), (11.0, 62, 1.5), (12.5, 64, 1.0),
        # R: Big classic rock turnaround
        (14.0, 62, 0.5), (14.5, 59, 0.5), (15.0, 57, 0.5), (15.5, 55, 0.5), (18.0, 52, 2.0)
    ]),

    (name="09_The_Blue_Note_Bend", inst=electric_guitar, notes=[
        # Q: Heavy emphasis on the A# (58)
        (0.0, 52, 1.0), (1.5, 57, 0.5), (2.0, 58, 1.5), (4.0, 59, 1.0), (6.0, 55, 0.5),
        # C: Up an octave
        (7.0, 64, 1.0), (8.5, 69, 0.5), (9.0, 70, 1.5), (11.0, 71, 1.0), (13.0, 67, 0.5),
        # R: Triplet run down
        (14.0, 64, 0.33), (14.33, 62, 0.33), (14.66, 59, 0.33), (15.0, 58, 0.33), (15.33, 57, 0.33), (15.66, 55, 0.33), (18.0, 52, 2.0)
    ]),

    (name="10_Call_And_Echo", inst=electric_guitar, notes=[
        # Q: Quick phrase, then silence
        (0.0, 64, 0.25), (0.5, 62, 0.25), (1.0, 59, 0.5), (2.0, 57, 0.5), # Silent on the 4+3 shift
        # C: Echo phrase, slightly altered
        (7.0, 67, 0.25), (7.5, 64, 0.25), (8.0, 62, 0.5), (9.0, 59, 0.5), 
        # R: Final answer
        (14.0, 55, 0.5), (15.0, 57, 0.5), (18.0, 52, 2.0)
    ]),

    (name="11_Dance_Punk_Sixteenths", inst=distorted_guitar, notes=[
        # Q: Frantic 16th notes on the root
        (0.0, 52, 0.25), (0.25, 52, 0.25), (0.5, 64, 0.5), (1.0, 52, 0.25), (1.25, 52, 0.25), (1.5, 62, 0.5), (4.0, 59, 0.5), (4.5, 57, 0.5),
        # C: Frantic 16ths on the 4th (A)
        (7.0, 57, 0.25), (7.25, 57, 0.25), (7.5, 69, 0.5), (8.0, 57, 0.25), (8.25, 57, 0.25), (8.5, 67, 0.5), (11.0, 64, 0.5), (11.5, 62, 0.5),
        # R: Drop the beat
        (14.0, 59, 1.0), (15.0, 55, 1.0), (18.0, 52, 2.0)
    ]),

    (name="12_The_Funk_Chop", inst=electric_guitar, notes=[
        # Q: Extreme staccato
        (0.5, 55, 0.1), (1.0, 57, 0.1), (1.5, 59, 0.1), (4.0, 62, 0.1), (4.5, 64, 0.1),
        # C: Higher staccato
        (7.5, 67, 0.1), (8.0, 69, 0.1), (8.5, 71, 0.1), (11.0, 64, 0.1), (11.5, 62, 0.1),
        # R: Long sustained resolution
        (14.0, 59, 2.0), (18.0, 52, 2.0)
    ]),

    (name="13_Ascending_Chaos", inst=distorted_guitar, notes=[
        # Q: Builds up
        (0.0, 52, 0.5), (1.0, 55, 0.5), (2.0, 57, 0.5), (3.0, 58, 0.5), (4.0, 59, 1.0),
        # C: Keeps building up higher
        (7.0, 62, 0.5), (8.0, 64, 0.5), (9.0, 67, 0.5), (10.0, 69, 0.5), (11.0, 71, 1.0),
        # R: Falls off a cliff
        (14.0, 71, 0.5), (14.5, 64, 0.5), (15.0, 59, 0.5), (15.5, 55, 0.5), (18.0, 52, 2.0)
    ]),

    (name="14_Swampy_Groove", inst=electric_guitar, notes=[
        # Q: Low register, slow movement
        (0.0, 40, 1.0), (1.5, 43, 0.5), (2.5, 45, 1.0), (4.0, 46, 1.0), (5.5, 47, 0.5),
        # C: Up to the 4
        (7.0, 45, 1.0), (8.5, 48, 0.5), (9.5, 50, 1.0), (11.0, 52, 1.0), (12.5, 47, 0.5),
        # R: Walkdown
        (14.0, 47, 0.5), (15.0, 45, 0.5), (16.0, 43, 0.5), (18.0, 40, 2.0)
    ]),

    (name="15_The_Climactic_Anthem", inst=distorted_guitar, notes=[
        # Q: Long soaring notes
        (0.0, 64, 2.0), (2.0, 62, 2.0), (4.0, 59, 3.0),
        # C: Higher soaring notes
        (7.0, 67, 2.0), (9.0, 64, 2.0), (11.0, 69, 3.0),
        # R: Triumphant return
        (14.0, 71, 2.0), (16.0, 67, 1.0), (18.0, 64, 2.0)
    ])
]

# Generate Audio
for riff in riffs
    println("Compiling Riff: $(riff.name)...")
    
    # 1. Build the Guitar Phrase from the Notes array
    # Format: (beat_offset, ScoreNote(instrument, midi_pitch, duration, dynamic))
    score_notes = Tuple{Float64, SynthEngine.AbstractScoreElement}[]
    for n in riff.notes
        dynamic = n[1] % 1.0 == 0.0 ? 0.9 : 0.7
        push!(score_notes, (n[1], ScoreNote(riff.inst, n[2], n[3], dynamic)))
    end
    
    guitar_phrase = ScorePhrase(riff.inst, score_notes)
    
    # 2. Combine the Riff with the Verse Beat (#5 Funky Triplet)
    # The Verse Beat is exactly 3 bars long, matching our riff perfectly.
    song_comp = ScoreComposition([
        (0.0, verse_beat), 
        (0.0, guitar_phrase)
    ], [])
    
    # 3. Translate and Save
    rendered_audio = translate(song_comp, tempo)
    compile_song(rendered_audio, joinpath(out_dir, "$(riff.name).wav"))
end

println("\nAll 15 Indie Alt-Rock riffs generated successfully in examples/output/7_4_Riffs/")