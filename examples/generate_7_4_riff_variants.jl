# generate_7_4_riff_variants.jl

using Pkg
Pkg.activate(joinpath(@__DIR__, ".."))
using SynthEngine, SynthEngine.Instruments
include(joinpath(@__DIR__, "7_4_song_beats.jl"))

out_dir = joinpath(@__DIR__, "output", "7_4_Riffs_AB")
mkpath(out_dir)

println("Generating A (Open) and B (Closed) variations for the selected riffs...")

tempo = TempoTrack([TempoChange(0.0, 125.0)])

# Riffs map: (Name, Assigned Beat, Common Bars 1 & 2, Bar 3 Open (A), Bar 3 Closed (B))
riffs = [
    # ---------------------------------------------------------
    # VERSE RIFFS (Play over verse_beat)
    # ---------------------------------------------------------
    (
        name="Verse_8_Garage_Fuzz_Anthem",
        beat=verse_beat,
        bars_1_2=[
            (0.0, 52, 1.0), (1.0, 59, 1.0), (2.0, 52, 1.0), (4.0, 55, 1.5), (5.5, 57, 1.0),
            (7.0, 57, 1.0), (8.0, 64, 1.0), (9.0, 57, 1.0), (11.0, 62, 1.5), (12.5, 64, 1.0)
        ],
        bar_3_open=[ # A: Hangs on the B (59) and E octave (64)
            (14.0, 62, 0.5), (14.5, 59, 0.5), (15.0, 57, 0.5), (15.5, 64, 0.5), (18.0, 59, 2.0)
        ],
        bar_3_closed=[ # B: Standard classic rock turnaround to root E (52)
            (14.0, 62, 0.5), (14.5, 59, 0.5), (15.0, 57, 0.5), (15.5, 55, 0.5), (18.0, 52, 2.0)
        ]
    ),
    
    (
        name="Verse_6_Syncopated_Walk",
        beat=verse_beat,
        bars_1_2=[
            (0.5, 52, 0.5), (1.5, 55, 0.5), (2.5, 57, 0.5), (3.5, 58, 0.5), (4.5, 59, 1.0),
            (7.5, 64, 0.5), (8.5, 62, 0.5), (9.5, 59, 0.5), (10.5, 58, 0.5), (11.5, 57, 1.0)
        ],
        bar_3_open=[ # A: Walks up to the tense Blue Note (58) and hangs on B (59)
            (14.0, 55, 1.0), (15.0, 57, 1.0), (16.0, 58, 1.0), (18.0, 59, 2.0)
        ],
        bar_3_closed=[ # B: Standard hard landing on beats
            (14.0, 55, 1.0), (15.0, 57, 1.0), (16.0, 59, 1.0), (18.0, 52, 2.0)
        ]
    ),

    # ---------------------------------------------------------
    # PRE-CHORUS RIFF (Plays over prechorus_beat)
    # ---------------------------------------------------------
    (
        name="PreChorus_13_Ascending_Chaos",
        beat=prechorus_beat,
        bars_1_2=[
            (0.0, 52, 0.5), (1.0, 55, 0.5), (2.0, 57, 0.5), (3.0, 58, 0.5), (4.0, 59, 1.0),
            (7.0, 62, 0.5), (8.0, 64, 0.5), (9.0, 67, 0.5), (10.0, 69, 0.5), (11.0, 71, 1.0)
        ],
        bar_3_open=[ # A: Keeps ascending into the stratosphere (Ends on high E 76)
            (14.0, 71, 0.5), (14.5, 74, 0.5), (15.0, 76, 0.5), (15.5, 74, 0.5), (18.0, 76, 2.0)
        ],
        bar_3_closed=[ # B: Falls off a cliff back to low E
            (14.0, 71, 0.5), (14.5, 64, 0.5), (15.0, 59, 0.5), (15.5, 55, 0.5), (18.0, 52, 2.0)
        ]
    ),

    # ---------------------------------------------------------
    # CHORUS RIFFS (Play over chorus_beat)
    # ---------------------------------------------------------
    (
        name="Chorus_15_Climactic_Anthem",
        beat=chorus_beat,
        bars_1_2=[
            (0.0, 64, 2.0), (2.0, 62, 2.0), (4.0, 59, 3.0),
            (7.0, 67, 2.0), (9.0, 64, 2.0), (11.0, 69, 3.0)
        ],
        bar_3_open=[ # A: Hangs on a screaming high D5 (74) for maximum unresolved tension
            (14.0, 71, 2.0), (16.0, 76, 1.0), (18.0, 74, 2.0)
        ],
        bar_3_closed=[ # B: Triumphant return
            (14.0, 71, 2.0), (16.0, 67, 1.0), (18.0, 64, 2.0)
        ]
    ),
    
    (
        name="Chorus_11_Dance_Punk_Sixteenths",
        beat=chorus_beat,
        bars_1_2=[
            (0.0, 52, 0.25), (0.25, 52, 0.25), (0.5, 64, 0.5), (1.0, 52, 0.25), (1.25, 52, 0.25), (1.5, 62, 0.5), (4.0, 59, 0.5), (4.5, 57, 0.5),
            (7.0, 57, 0.25), (7.25, 57, 0.25), (7.5, 69, 0.5), (8.0, 57, 0.25), (8.25, 57, 0.25), (8.5, 67, 0.5), (11.0, 64, 0.5), (11.5, 62, 0.5)
        ],
        bar_3_open=[ # A: Frenetic stuttering on the V chord (B)
            (14.0, 59, 0.5), (14.5, 59, 0.5), (15.0, 62, 0.5), (15.5, 64, 0.5), (18.0, 59, 0.25), (18.25, 59, 0.25), (18.5, 59, 0.5)
        ],
        bar_3_closed=[ # B: Standard drop out
            (14.0, 59, 1.0), (15.0, 55, 1.0), (18.0, 52, 2.0)
        ]
    ),
    
    (
        name="Chorus_4_Math_Rock_Tapper",
        beat=chorus_beat,
        bars_1_2=[
            (0.0, 64, 0.25), (0.5, 59, 0.25), (1.0, 52, 0.25), (1.5, 57, 0.25), (2.0, 62, 0.25), (2.5, 55, 0.25), (4.0, 67, 1.0),
            (7.0, 55, 0.25), (7.5, 62, 0.25), (8.0, 59, 0.25), (8.5, 64, 0.25), (9.0, 67, 0.25), (9.5, 69, 0.25), (11.0, 58, 1.0)
        ],
        bar_3_open=[ # A: Rapid ascending taps to leave it floating
            (14.0, 64, 0.25), (14.5, 67, 0.25), (15.0, 69, 0.25), (15.5, 71, 0.25), (18.0, 74, 1.0)
        ],
        bar_3_closed=[ # B: Staccato root breakdown
            (14.0, 52, 0.1), (14.5, 52, 0.1), (15.5, 55, 0.1), (16.5, 57, 0.1), (18.0, 52, 2.0)
        ]
    )
]

for riff in riffs
    # Generate A version (Open)
    println("Compiling Riff: $(riff.name)_A_Open...")
    notes_a = vcat(riff.bars_1_2, riff.bar_3_open)
    score_notes_a = Tuple{Float64, SynthEngine.AbstractScoreElement}[]
    for n in notes_a
        dynamic = n[1] % 1.0 == 0.0 ? 0.9 : 0.7
        push!(score_notes_a, (n[1], ScoreNote(distorted_guitar, n[2], n[3], dynamic)))
    end
    guitar_phrase_a = ScorePhrase(distorted_guitar, score_notes_a)
    
    song_comp_a = ScoreComposition([(0.0, riff.beat), (0.0, guitar_phrase_a)], [])
    compile_song(translate(song_comp_a, tempo), joinpath(out_dir, "$(riff.name)_A_Open.wav"))
    
    # Generate B version (Closed)
    println("Compiling Riff: $(riff.name)_B_Closed...")
    notes_b = vcat(riff.bars_1_2, riff.bar_3_closed)
    score_notes_b = Tuple{Float64, SynthEngine.AbstractScoreElement}[]
    for n in notes_b
        dynamic = n[1] % 1.0 == 0.0 ? 0.9 : 0.7
        push!(score_notes_b, (n[1], ScoreNote(distorted_guitar, n[2], n[3], dynamic)))
    end
    guitar_phrase_b = ScorePhrase(distorted_guitar, score_notes_b)
    
    song_comp_b = ScoreComposition([(0.0, riff.beat), (0.0, guitar_phrase_b)], [])
    compile_song(translate(song_comp_b, tempo), joinpath(out_dir, "$(riff.name)_B_Closed.wav"))
end

println("\nAll 12 (6 A/B pairs) Indie Alt-Rock riffs generated successfully in examples/output/7_4_Riffs_AB/")