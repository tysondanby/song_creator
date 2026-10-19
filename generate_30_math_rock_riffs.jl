# generate_30_math_rock_riffs.jl

using Pkg
Pkg.activate(".")
include("src/SynthEngine.jl")
using .SynthEngine

include("resources/instruments.jl")

out_dir = "Output/Math_Rock_30_Varied"
mkpath(out_dir)

println("Initializing 30 Hardcoded Math Rock Tracks (Guitar/Bass Only, Multi-Mood)...")

tempo = TempoTrack([TempoChange(0.0, 135.0)])

# =====================================================================
# --- Harmonic Mood Mapper ---
# Mathematically forces standard minor pentatonic/aeolian notes 
# into specific musical modes based on the requested vibe.
# =====================================================================
function apply_mood(notes, mood::Symbol)
    # E=0, F=1, F#=2, G=3, G#=4, A=5, Bb=6, B=7, C=8, C#=9, D=10, D#=11
    # Base minor intervals used in our riffs: 0, 3, 5, 7, 8, 10
    mapping = Dict{Int, Int}()
    
    if mood == :melancholy      # Natural Minor (Aeolian)
        mapping = Dict(0=>0, 3=>3, 5=>5, 7=>7, 8=>8, 10=>10)
    elseif mood == :darkened    # Phrygian (Flat 2, minor)
        mapping = Dict(0=>0, 2=>1, 3=>3, 5=>5, 7=>6, 8=>8, 10=>10)
    elseif mood == :brutal      # Locrian (Flat 2, Flat 5)
        mapping = Dict(0=>0, 2=>1, 3=>3, 5=>5, 7=>6, 8=>8, 10=>10)
    elseif mood == :suspenseful # Harmonic Minor (Sharp 7, Sharp 4 for tension)
        mapping = Dict(0=>0, 3=>3, 5=>6, 7=>7, 8=>8, 10=>11) 
    elseif mood == :fanfare     # Major / Ionian (Major 3, Major 6, Major 7)
        mapping = Dict(0=>0, 3=>4, 5=>5, 7=>7, 8=>9, 10=>11) 
    elseif mood == :triumphant  # Mixolydian (Major 3, Flat 7)
        mapping = Dict(0=>0, 3=>4, 5=>5, 7=>7, 8=>9, 10=>10) 
    elseif mood == :ethereal    # Lydian (Major 3, Sharp 4, Major 7)
        mapping = Dict(0=>0, 3=>4, 5=>6, 7=>7, 8=>9, 10=>11) 
    end

    new_notes = Tuple{Float64, Float64, Float64}[]
    for (t, midi, dur) in notes
        # Find interval relative to the nearest E root below it
        octave = floor(Int, (midi - 4) / 12)
        interval = round(Int, midi - (octave * 12 + 4))
        
        # Shift the interval based on the mood dictionary
        new_interval = haskey(mapping, interval) ? mapping[interval] : interval
        new_midi = (octave * 12 + 4) + new_interval
        
        push!(new_notes, (t, Float64(new_midi), dur))
    end
    return new_notes
end


# =====================================================================
# --- 1. The 15 Chorus Melodies (3/4 Time) ---
# Structure: 15 beats total (Hook 6b, Mod 6b, Setup 3b)
# =====================================================================

chorus_riffs = [
    (name="01_Tapping_Frenzy", mood=:fanfare,
     hook=[(0.0, 52, 0.25), (0.5, 64, 0.25), (1.0, 59, 0.5), (2.0, 52, 0.25), (2.5, 64, 0.25), (3.0, 59, 0.5), (4.5, 62, 0.5)],
     mod=[(6.0, 55, 0.25), (6.5, 67, 0.25), (7.0, 62, 0.5), (8.0, 55, 0.25), (8.5, 67, 0.25), (9.0, 62, 0.5), (10.5, 64, 0.5)],
     setup=[(12.0, 64, 0.25), (12.5, 62, 0.25), (13.0, 59, 0.25), (13.5, 57, 0.25), (14.0, 55, 0.5)]),

    (name="02_The_Stutter_Step", mood=:darkened,
     hook=[(0.0, 52, 0.15), (0.25, 52, 0.15), (0.75, 55, 0.5), (2.0, 57, 0.5), (3.0, 52, 0.15), (3.25, 52, 0.15), (3.75, 59, 1.0)],
     mod=[(6.0, 57, 0.15), (6.25, 57, 0.15), (6.75, 62, 0.5), (8.0, 64, 0.5), (9.0, 57, 0.15), (9.25, 57, 0.15), (9.75, 67, 1.0)],
     setup=[(12.0, 64, 0.5), (13.0, 62, 0.5), (14.0, 59, 0.5)]),

    (name="03_Octave_Displacement", mood=:suspenseful,
     hook=[(0.0, 52, 0.5), (1.0, 64, 0.5), (1.5, 52, 0.5), (2.5, 64, 0.5), (3.5, 67, 0.5), (4.5, 62, 1.0)],
     mod=[(6.0, 55, 0.5), (7.0, 67, 0.5), (7.5, 55, 0.5), (8.5, 67, 0.5), (9.5, 71, 0.5), (10.5, 69, 1.0)],
     setup=[(12.0, 64, 0.25), (12.25, 62, 0.25), (13.0, 59, 0.5), (14.0, 57, 0.5)]),

    (name="04_Syncopated_Chord_Stabs", mood=:triumphant,
     hook=[(0.5, 59, 0.5), (1.5, 59, 0.5), (2.5, 62, 0.5), (4.0, 64, 1.0)],
     mod=[(6.5, 64, 0.5), (7.5, 64, 0.5), (8.5, 67, 0.5), (10.0, 71, 1.0)],
     setup=[(12.5, 64, 0.5), (13.5, 62, 0.5), (14.5, 59, 0.5)]),

    (name="05_Pedal_Point_Madness", mood=:brutal,
     hook=[(0.0, 52, 0.25), (0.5, 59, 0.25), (1.0, 52, 0.25), (1.5, 62, 0.25), (2.0, 52, 0.25), (2.5, 64, 0.25), (4.0, 55, 1.0)],
     mod=[(6.0, 57, 0.25), (6.5, 64, 0.25), (7.0, 57, 0.25), (7.5, 67, 0.25), (8.0, 57, 0.25), (8.5, 69, 0.25), (10.0, 62, 1.0)],
     setup=[(12.0, 52, 0.25), (12.5, 52, 0.25), (13.0, 52, 0.5), (14.0, 52, 0.5)]),

    (name="06_The_Triplet_Illusion", mood=:ethereal,
     hook=[(0.0, 52, 0.5), (0.75, 55, 0.5), (1.5, 57, 0.5), (2.25, 59, 0.5), (3.0, 62, 0.5), (4.5, 64, 1.0)],
     mod=[(6.0, 57, 0.5), (6.75, 59, 0.5), (7.5, 62, 0.5), (8.25, 64, 0.5), (9.0, 67, 0.5), (10.5, 71, 1.0)],
     setup=[(12.0, 64, 0.5), (12.75, 62, 0.5), (13.5, 59, 0.5), (14.25, 57, 0.5)]),

    (name="07_Guttural_Chug", mood=:darkened,
     hook=[(0.0, 40, 1.0), (1.5, 43, 0.5), (2.5, 45, 0.5), (3.5, 47, 0.5), (4.5, 40, 1.0)],
     mod=[(6.0, 45, 1.0), (7.5, 48, 0.5), (8.5, 50, 0.5), (9.5, 52, 0.5), (10.5, 45, 1.0)],
     setup=[(12.0, 47, 0.5), (13.0, 45, 0.5), (14.0, 43, 0.5)]),

    (name="08_Cascading_Arpeggio", mood=:melancholy,
     hook=[(0.0, 64, 0.25), (0.25, 59, 0.25), (0.5, 55, 0.25), (0.75, 52, 0.25), (2.0, 57, 1.0), (4.0, 59, 1.0)],
     mod=[(6.0, 69, 0.25), (6.25, 64, 0.25), (6.5, 59, 0.25), (6.75, 55, 0.25), (8.0, 62, 1.0), (10.0, 64, 1.0)],
     setup=[(12.0, 64, 0.5), (13.0, 62, 0.5), (14.0, 59, 0.5)]),

    (name="09_Ghost_Note_Groove", mood=:fanfare,
     hook=[(0.5, 52, 0.25), (1.5, 55, 0.25), (2.5, 57, 0.25), (3.0, 59, 0.5), (4.5, 62, 1.0)],
     mod=[(6.5, 57, 0.25), (7.5, 59, 0.25), (8.5, 62, 0.25), (9.0, 64, 0.5), (10.5, 67, 1.0)],
     setup=[(12.0, 64, 0.25), (12.5, 64, 0.25), (13.5, 59, 0.5), (14.5, 55, 0.5)]),

    (name="10_Math_Metal_Machine", mood=:brutal,
     hook=[(0.0, 52, 0.1), (0.25, 52, 0.1), (0.5, 64, 0.5), (1.0, 52, 0.1), (1.5, 62, 0.5), (3.0, 59, 0.5), (4.0, 57, 1.0)],
     mod=[(6.0, 57, 0.1), (6.25, 57, 0.1), (6.5, 69, 0.5), (7.0, 57, 0.1), (7.5, 67, 0.5), (9.0, 64, 0.5), (10.0, 62, 1.0)],
     setup=[(12.0, 52, 0.25), (12.25, 52, 0.25), (12.5, 52, 0.5), (14.0, 55, 0.5)]),

    (name="11_Blue_Note_Bend", mood=:melancholy,
     hook=[(0.0, 52, 1.0), (1.5, 57, 0.5), (2.5, 58, 1.0), (4.0, 59, 1.0)],
     mod=[(6.0, 59, 1.0), (7.5, 62, 0.5), (8.5, 63, 1.0), (10.0, 64, 1.0)],
     setup=[(12.0, 62, 0.25), (12.5, 59, 0.25), (13.0, 58, 0.25), (13.5, 57, 0.25), (14.0, 55, 0.5)]),

    (name="12_The_Hesitation", mood=:suspenseful,
     hook=[(1.0, 59, 0.5), (2.0, 62, 0.5), (3.0, 64, 1.0), (5.0, 52, 0.5)],
     mod=[(7.0, 64, 0.5), (8.0, 67, 0.5), (9.0, 69, 1.0), (11.0, 57, 0.5)],
     setup=[(12.5, 64, 0.5), (13.5, 62, 0.5), (14.5, 59, 0.5)]),

    (name="13_Ascending_Hope", mood=:ethereal,
     hook=[(0.0, 52, 0.5), (1.0, 55, 0.5), (2.0, 59, 0.5), (3.0, 62, 0.5), (4.0, 64, 1.0)],
     mod=[(6.0, 59, 0.5), (7.0, 62, 0.5), (8.0, 64, 0.5), (9.0, 67, 0.5), (10.0, 71, 1.0)],
     setup=[(12.0, 67, 0.5), (13.0, 64, 0.5), (14.0, 62, 0.5)]),

    (name="14_Rapid_Fire_Punk", mood=:triumphant,
     hook=[(0.0, 52, 0.25), (0.25, 55, 0.25), (0.5, 57, 0.25), (0.75, 59, 0.25), (2.0, 62, 1.0), (4.0, 64, 1.0)],
     mod=[(6.0, 59, 0.25), (6.25, 62, 0.25), (6.5, 64, 0.25), (6.75, 67, 0.25), (8.0, 71, 1.0), (10.0, 74, 1.0)],
     setup=[(12.0, 52, 0.1), (12.5, 52, 0.1), (13.0, 52, 0.1), (13.5, 52, 0.1), (14.0, 52, 0.5)]),

    (name="15_The_Slammer", mood=:brutal,
     hook=[(0.0, 52, 1.5), (2.0, 55, 0.5), (3.0, 59, 1.5), (5.0, 57, 0.5)],
     mod=[(6.0, 59, 1.5), (8.0, 62, 0.5), (9.0, 64, 1.5), (11.0, 62, 0.5)],
     setup=[(12.0, 62, 0.5), (12.5, 59, 0.5), (13.5, 57, 0.5), (14.0, 55, 0.5)])
]

# =====================================================================
# --- 2. The 15 Verse Melodies (5/4 Time) ---
# Structure: 15 beats total (Hook 5b, Mod 5b, Setup 5b)
# =====================================================================

verse_riffs = [
    (name="01_The_5_4_Stroll", mood=:melancholy,
     hook=[(0.0, 52, 0.5), (1.0, 55, 0.5), (2.5, 57, 0.5), (3.5, 59, 1.0)],
     mod=[(5.0, 57, 0.5), (6.0, 59, 0.5), (7.5, 62, 0.5), (8.5, 64, 1.0)],
     setup=[(10.0, 62, 0.5), (11.0, 59, 0.5), (12.0, 57, 0.5), (13.0, 55, 0.5), (14.0, 52, 0.5)]),

    (name="02_Offbeat_Drive", mood=:suspenseful,
     hook=[(0.5, 59, 0.5), (1.5, 59, 0.5), (2.5, 57, 0.5), (3.5, 55, 0.5), (4.5, 52, 0.5)],
     mod=[(5.5, 64, 0.5), (6.5, 64, 0.5), (7.5, 62, 0.5), (8.5, 59, 0.5), (9.5, 57, 0.5)],
     setup=[(10.0, 52, 0.5), (11.0, 52, 0.5), (12.5, 55, 0.5), (13.5, 57, 0.5)]),

    (name="03_Poly_Pluck", mood=:ethereal,
     hook=[(0.0, 64, 0.25), (0.75, 59, 0.25), (1.5, 52, 0.25), (2.25, 57, 0.25), (3.0, 62, 0.5), (4.0, 55, 1.0)],
     mod=[(5.0, 69, 0.25), (5.75, 64, 0.25), (6.5, 57, 0.25), (7.25, 62, 0.25), (8.0, 67, 0.5), (9.0, 59, 1.0)],
     setup=[(10.0, 64, 0.25), (10.5, 62, 0.25), (11.5, 59, 0.5), (13.0, 55, 1.0)]),

    (name="04_Tension_Builder", mood=:darkened,
     hook=[(0.0, 52, 1.0), (1.5, 58, 1.0), (3.0, 59, 1.0), (4.5, 55, 0.5)],
     mod=[(5.0, 57, 1.0), (6.5, 63, 1.0), (8.0, 64, 1.0), (9.5, 59, 0.5)],
     setup=[(10.0, 62, 0.25), (10.25, 59, 0.25), (11.0, 57, 0.5), (12.0, 55, 0.5), (13.0, 52, 1.0)]),

    (name="05_The_Skip_Step", mood=:triumphant,
     hook=[(0.0, 52, 0.5), (1.5, 55, 0.5), (2.0, 57, 0.5), (3.5, 59, 1.0)],
     mod=[(5.0, 57, 0.5), (6.5, 59, 0.5), (7.0, 62, 0.5), (8.5, 64, 1.0)],
     setup=[(10.0, 64, 0.5), (11.5, 62, 0.5), (12.0, 59, 0.5), (13.5, 57, 1.0)]),

    (name="06_Fast_Falls", mood=:fanfare,
     hook=[(0.0, 64, 0.25), (0.25, 62, 0.25), (0.5, 59, 0.5), (1.5, 57, 0.5), (3.0, 55, 1.0), (4.0, 52, 1.0)],
     mod=[(5.0, 69, 0.25), (5.25, 67, 0.25), (5.5, 64, 0.5), (6.5, 62, 0.5), (8.0, 59, 1.0), (9.0, 57, 1.0)],
     setup=[(10.0, 64, 0.5), (11.0, 62, 0.5), (12.0, 59, 0.5), (13.0, 57, 0.5), (14.0, 55, 0.5)]),

    (name="07_The_Swing_Machine", mood=:triumphant,
     hook=[(0.0, 52, 0.5), (1.0, 52, 0.5), (1.75, 55, 0.25), (2.5, 57, 0.5), (4.0, 59, 1.0)],
     mod=[(5.0, 57, 0.5), (6.0, 57, 0.5), (6.75, 59, 0.25), (7.5, 62, 0.5), (9.0, 64, 1.0)],
     setup=[(10.0, 64, 0.5), (11.0, 62, 0.5), (11.75, 59, 0.25), (12.5, 57, 0.5), (14.0, 55, 1.0)]),

    (name="08_Dark_Descent", mood=:brutal,
     hook=[(0.0, 64, 1.0), (1.5, 62, 0.5), (2.5, 59, 1.0), (4.0, 58, 1.0)],
     mod=[(5.0, 69, 1.0), (6.5, 67, 0.5), (7.5, 64, 1.0), (9.0, 63, 1.0)],
     setup=[(10.0, 62, 0.5), (11.0, 59, 0.5), (12.0, 58, 0.5), (13.0, 57, 0.5), (14.0, 55, 0.5)]),

    (name="09_Chug_And_Leap", mood=:fanfare,
     hook=[(0.0, 52, 0.25), (0.25, 52, 0.25), (1.0, 64, 0.5), (2.0, 52, 0.25), (2.25, 52, 0.25), (3.0, 67, 0.5), (4.0, 62, 1.0)],
     mod=[(5.0, 57, 0.25), (5.25, 57, 0.25), (6.0, 69, 0.5), (7.0, 57, 0.25), (7.25, 57, 0.25), (8.0, 71, 0.5), (9.0, 67, 1.0)],
     setup=[(10.0, 64, 0.5), (11.0, 62, 0.5), (12.0, 59, 0.5), (13.0, 57, 0.5), (14.0, 55, 0.5)]),

    (name="10_The_Delay_Trick", mood=:ethereal,
     hook=[(0.5, 59, 0.5), (1.5, 62, 0.5), (2.5, 64, 0.5), (3.5, 57, 1.0)],
     mod=[(5.5, 64, 0.5), (6.5, 67, 0.5), (7.5, 69, 0.5), (8.5, 62, 1.0)],
     setup=[(10.5, 69, 0.5), (11.5, 67, 0.5), (12.5, 64, 0.5), (13.5, 62, 0.5)]),

    (name="11_Math_Slap", mood=:brutal,
     hook=[(0.0, 40, 0.1), (0.5, 52, 0.1), (1.5, 43, 0.1), (2.0, 55, 0.1), (3.0, 45, 0.5), (4.0, 47, 1.0)],
     mod=[(5.0, 45, 0.1), (5.5, 57, 0.1), (6.5, 48, 0.1), (7.0, 60, 0.1), (8.0, 50, 0.5), (9.0, 52, 1.0)],
     setup=[(10.0, 47, 0.5), (11.0, 45, 0.5), (12.0, 43, 0.5), (13.0, 40, 1.0)]),

    (name="12_Harmonic_Pinball", mood=:suspenseful,
     hook=[(0.0, 64, 0.25), (1.0, 52, 0.25), (2.0, 67, 0.25), (3.0, 55, 0.25), (4.0, 62, 1.0)],
     mod=[(5.0, 69, 0.25), (6.0, 57, 0.25), (7.0, 71, 0.25), (8.0, 59, 0.25), (9.0, 67, 1.0)],
     setup=[(10.0, 64, 0.25), (11.0, 62, 0.25), (12.0, 59, 0.25), (13.0, 57, 0.25), (14.0, 55, 0.5)]),

    (name="13_Soaring_Lead", mood=:melancholy,
     hook=[(0.0, 64, 1.5), (2.0, 62, 1.0), (3.5, 59, 1.5)],
     mod=[(5.0, 69, 1.5), (7.0, 67, 1.0), (8.5, 64, 1.5)],
     setup=[(10.0, 62, 0.5), (11.0, 59, 0.5), (12.0, 57, 0.5), (13.0, 55, 0.5), (14.0, 52, 1.0)]),

    (name="14_Rolling_Thunder", mood=:darkened,
     hook=[(0.0, 52, 0.25), (0.25, 55, 0.25), (0.5, 57, 0.25), (0.75, 59, 0.25), (1.0, 62, 1.0), (3.0, 59, 1.0)],
     mod=[(5.0, 57, 0.25), (5.25, 59, 0.25), (5.5, 62, 0.25), (5.75, 64, 0.25), (6.0, 67, 1.0), (8.0, 64, 1.0)],
     setup=[(10.0, 62, 0.25), (10.25, 59, 0.25), (11.0, 57, 0.5), (12.0, 55, 0.5), (13.0, 52, 1.0)]),

    (name="15_The_Final_Word", mood=:triumphant,
     hook=[(0.0, 59, 0.5), (1.5, 55, 0.5), (2.5, 57, 0.5), (4.0, 52, 1.0)],
     mod=[(5.0, 64, 0.5), (6.5, 59, 0.5), (7.5, 62, 0.5), (9.0, 57, 1.0)],
     setup=[(10.0, 52, 0.5), (10.5, 52, 0.5), (11.5, 55, 0.5), (13.0, 52, 1.0)])
]


# =====================================================================
# --- 3. The Track Assembler ---
# Remaps the harmony, maps the rhythm section exactly to the melody, 
# and compiles the heavy guitar/bass mix.
# =====================================================================

function assemble_math_rock_track(name::String, riff_data, is_3_4::Bool)
    total_beats = 15.0
    score_elements = Tuple{Float64, SynthEngine.AbstractScoreElement}[]
    
    guitar_seq = Tuple{Float64, ScoreNote}[]
    bass_seq   = Tuple{Float64, ScoreNote}[]
    kick_seq   = Tuple{Float64, ScoreNote}[]
    snare_seq  = Tuple{Float64, ScoreNote}[]
    hihat_seq  = Tuple{Float64, ScoreNote}[]
    crash_seq  = Tuple{Float64, ScoreNote}[]
    
    snare_beats = is_3_4 ? [1.0, 4.0, 7.0, 10.0, 13.0] : [1.0, 3.0, 6.0, 8.0, 11.0, 13.0]
    
    # Apply harmonic mode mathematically based on the vibe requested
    mapped_hook = apply_mood(riff_data.hook, riff_data.mood)
    mapped_mod = apply_mood(riff_data.mod, riff_data.mood)
    mapped_setup = apply_mood(riff_data.setup, riff_data.mood)
    
    full_melody = vcat(mapped_hook, mapped_mod, mapped_setup)
    
    for (t, midi, dur) in full_melody
        dynamic = t % 1.0 == 0.0 ? 0.9 : 0.75
        
        # 1. Main Guitar Melody
        push!(guitar_seq, (t, ScoreNote(distorted_guitar, midi, dur, dynamic)))
        
        # 2. Aggressive Synth Bass driving EXACTLY with the melody
        bass_midi = midi - 24
        if bass_midi < 36 bass_midi += 12 end 
        push!(bass_seq, (t, ScoreNote(synth_bass, bass_midi, dur, 0.85)))
        
        # 3. Kick Drum locked EXACTLY to the melody
        is_snare_hit = any(sb -> abs(t - sb) < 0.01, snare_beats)
        if !is_snare_hit
            push!(kick_seq, (t, ScoreNote(kick_drum, 34.0, 0.5, 0.9)))
        end
    end
    
    # 4. Breakbeat Snares & Ghost Notes
    for sb in snare_beats
        push!(snare_seq, (sb, ScoreNote(snare_drum, 0.0, 0.5, 0.9)))
        if sb + 0.75 < total_beats
            push!(snare_seq, (sb + 0.75, ScoreNote(snare_drum, 0.0, 0.5, 0.4))) 
        end
    end
    
    # 5. Hi-hat driving 8ths
    for ht in 0.0:0.5:(total_beats - 0.5)
        push!(hihat_seq, (ht, ScoreNote(hihat_closed, 0.0, 0.5, 0.5)))
    end
    
    # 6. Crashes on phrase downbeats
    push!(crash_seq, (0.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.7)))
    if is_3_4
        push!(crash_seq, (6.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.6)))
        push!(crash_seq, (12.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.6)))
    else
        push!(crash_seq, (5.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.6)))
        push!(crash_seq, (10.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.6)))
    end
    
    # Compile the mix (Piano and Violin removed)
    push!(score_elements, (0.0, ScorePhrase(distorted_guitar, guitar_seq, 1.0)))
    
    # Rhythm Section Bus
    rhythm_elements = [
        (0.0, ScorePhrase(synth_bass, bass_seq)),
        (0.0, ScorePhrase(kick_drum, kick_seq)),
        (0.0, ScorePhrase(snare_drum, snare_seq)),
        (0.0, ScorePhrase(hihat_closed, hihat_seq)),
        (0.0, ScorePhrase(crash_cymbal, crash_seq))
    ]
    push!(score_elements, (0.0, ScoreComposition(rhythm_elements, [], 0.85)))
    
    comp = ScoreComposition(score_elements, [], 1.0)
    rendered = translate(comp, tempo)
    compile_song(rendered, joinpath(out_dir, "$name.wav"))
end

# =====================================================================
# --- 4. Render All 30 Tracks ---
# =====================================================================

println("\nCompiling Group 1: 15 Chorus Melodies (3/4 Time)...")
for (i, riff) in enumerate(chorus_riffs)
    # File name includes the assigned mood tag for easy sorting
    name = "3_4_Chorus_[$(riff.mood)]_" * riff.name
    assemble_math_rock_track(name, riff, true)
end

println("\nCompiling Group 2: 15 Verse Melodies (5/4 Time)...")
for (i, riff) in enumerate(verse_riffs)
    name = "5_4_Verse_[$(riff.mood)]_" * riff.name
    assemble_math_rock_track(name, riff, false)
end

println("\nAll 30 Mood-Mapped Math Rock Tracks compiled successfully to Output/Math_Rock_30_Varied/")