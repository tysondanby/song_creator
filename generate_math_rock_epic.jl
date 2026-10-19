# generate_math_rock_epic.jl

using Pkg
Pkg.activate(".")
include("src/SynthEngine.jl")
using .SynthEngine

include("resources/instruments.jl")

out_dir = "Output/Math_Rock_Epic"
mkpath(out_dir)

println("Assembling The 5-Minute Math Rock Epic...")

# =====================================================================
# --- Harmonic Mood Mapper ---
# =====================================================================
function apply_mood(notes, mood::Symbol)
    mapping = Dict{Int, Int}()
    if mood == :melancholy      mapping = Dict(0=>0, 3=>3, 5=>5, 7=>7, 8=>8, 10=>10)
    elseif mood == :darkened    mapping = Dict(0=>0, 2=>1, 3=>3, 5=>5, 7=>6, 8=>8, 10=>10)
    elseif mood == :brutal      mapping = Dict(0=>0, 2=>1, 3=>3, 5=>5, 7=>6, 8=>8, 10=>10)
    elseif mood == :suspenseful mapping = Dict(0=>0, 3=>3, 5=>6, 7=>7, 8=>8, 10=>11) 
    elseif mood == :fanfare     mapping = Dict(0=>0, 3=>4, 5=>5, 7=>7, 8=>9, 10=>11) 
    elseif mood == :triumphant  mapping = Dict(0=>0, 3=>4, 5=>5, 7=>7, 8=>9, 10=>10) 
    elseif mood == :ethereal    mapping = Dict(0=>0, 3=>4, 5=>6, 7=>7, 8=>9, 10=>11) 
    end

    new_notes = Tuple{Float64, Float64, Float64}[]
    for (t, midi, dur) in notes
        octave = floor(Int, (midi - 4) / 12)
        interval = round(Int, midi - (octave * 12 + 4))
        new_interval = haskey(mapping, interval) ? mapping[interval] : interval
        new_midi = (octave * 12 + 4) + new_interval
        push!(new_notes, (t, Float64(new_midi), dur))
    end
    return new_notes
end

# =====================================================================
# --- Riff Dictionary ---
# Contains the selected hardcoded riffs, formatted for 15-beat loops.
# =====================================================================
riffs = Dict(
    # VERSE: Verse 11 (Math Slap) - 5/4 Structure
    "verse" => (
        is_3_4 = false, mood = :brutal,
        hook=[(0.0, 40, 0.1), (0.5, 52, 0.1), (1.5, 43, 0.1), (2.0, 55, 0.1), (3.0, 45, 0.5), (4.0, 47, 1.0)],
        mod=[(5.0, 45, 0.1), (5.5, 57, 0.1), (6.5, 48, 0.1), (7.0, 60, 0.1), (8.0, 50, 0.5), (9.0, 52, 1.0)],
        setup=[(10.0, 47, 0.5), (11.0, 45, 0.5), (12.0, 43, 0.5), (13.0, 40, 1.0)]
    ),
    
    # PRE-CHORUS: Verse 14 (Rapid Fire Punk) - 5/4 Structure
    "prechorus" => (
        is_3_4 = false, mood = :suspenseful,
        hook=[(0.0, 52, 0.25), (0.25, 53, 0.25), (0.5, 58, 0.25), (0.75, 59, 0.25), (2.0, 60, 1.0), (4.0, 64, 1.0)],
        mod=[(6.0, 59, 0.25), (6.25, 60, 0.25), (6.5, 64, 0.25), (6.75, 65, 0.25), (8.0, 71, 1.0), (10.0, 74, 1.0)],
        setup=[(12.0, 52, 0.1), (12.5, 52, 0.1), (13.0, 52, 0.1), (13.5, 52, 0.1), (14.0, 52, 0.5)]
    ),

    # CHORUS: Chorus 15 (The Slammer) - 3/4 Structure
    "chorus" => (
        is_3_4 = true, mood = :triumphant,
        hook=[(0.0, 52, 1.5), (2.0, 55, 0.5), (3.0, 59, 1.5), (5.0, 58, 0.5)],
        mod=[(6.0, 59, 1.5), (8.0, 60, 0.5), (9.0, 64, 1.5), (11.0, 60, 0.5)],
        setup=[(12.0, 60, 0.5), (12.5, 59, 0.5), (13.5, 58, 0.5), (14.0, 53, 0.5)]
    ),

    # INTRO/OUTRO: Verse 8 (Dark Descent) - 5/4 Structure
    "intro" => (
        is_3_4 = false, mood = :darkened,
        hook=[(0.0, 64, 1.0), (1.5, 60, 0.5), (2.5, 59, 1.0), (4.0, 58, 1.0)],
        mod=[(5.0, 70, 1.0), (6.5, 65, 0.5), (7.5, 64, 1.0), (9.0, 63, 1.0)],
        setup=[(10.0, 60, 0.5), (11.0, 59, 0.5), (12.0, 58, 0.5), (13.0, 58, 0.5), (14.0, 53, 0.5)]
    ),

    # BREAKDOWN: Chorus 5 (Pedal Point Madness) - 3/4 Structure
    "breakdown" => (
        is_3_4 = true, mood = :brutal,
        hook=[(0.0, 52, 0.25), (0.5, 59, 0.25), (1.0, 52, 0.25), (1.5, 60, 0.25), (2.0, 52, 0.25), (2.5, 64, 0.25), (4.0, 53, 1.0)],
        mod=[(6.0, 58, 0.25), (6.5, 64, 0.25), (7.0, 58, 0.25), (7.5, 65, 0.25), (8.0, 58, 0.25), (8.5, 70, 0.25), (10.0, 60, 1.0)],
        setup=[(12.0, 52, 0.25), (12.5, 52, 0.25), (13.0, 52, 0.5), (14.0, 52, 0.5)]
    )
)

# =====================================================================
# --- Section Builder ---
# Loops a specific riff N times, mapping the rhythm section to it.
# =====================================================================
function build_section(riff_key::String, repeats::Int, modulations=Modulation[])
    riff = riffs[riff_key]
    
    guitar_seq = Tuple{Float64, ScoreNote}[]
    bass_seq   = Tuple{Float64, ScoreNote}[]
    kick_seq   = Tuple{Float64, ScoreNote}[]
    snare_seq  = Tuple{Float64, ScoreNote}[]
    hihat_seq  = Tuple{Float64, ScoreNote}[]
    crash_seq  = Tuple{Float64, ScoreNote}[]
    
    mapped_hook = apply_mood(riff.hook, riff.mood)
    mapped_mod = apply_mood(riff.mod, riff.mood)
    mapped_setup = apply_mood(riff.setup, riff.mood)
    base_melody = vcat(mapped_hook, mapped_mod, mapped_setup)
    
    base_snare_beats = riff.is_3_4 ? [1.0, 4.0, 7.0, 10.0, 13.0] : [1.0, 3.0, 6.0, 8.0, 11.0, 13.0]
    
    for r in 0:(repeats - 1)
        offset = r * 15.0
        
        # Build Melody & Bass
        for (t, midi, dur) in base_melody
            abs_t = offset + t
            dynamic = t % 1.0 == 0.0 ? 0.9 : 0.75
            
            push!(guitar_seq, (abs_t, ScoreNote(distorted_guitar, midi, dur, dynamic)))
            
            bass_midi = midi - 24
            if bass_midi < 36 bass_midi += 12 end 
            push!(bass_seq, (abs_t, ScoreNote(synth_bass, bass_midi, dur, 0.85)))
            
            # Kick exactly on melody unless snare
            is_snare = any(sb -> abs(t - sb) < 0.01, base_snare_beats)
            if !is_snare
                push!(kick_seq, (abs_t, ScoreNote(kick_drum, 34.0, 0.5, 0.9)))
            end
        end
        
        # Build Rhythm 
        for sb in base_snare_beats
            push!(snare_seq, (offset + sb, ScoreNote(snare_drum, 0.0, 0.5, 0.9)))
            if sb + 0.75 < 15.0
                push!(snare_seq, (offset + sb + 0.75, ScoreNote(snare_drum, 0.0, 0.5, 0.4))) 
            end
        end
        
        for ht in 0.0:0.5:14.5
            push!(hihat_seq, (offset + ht, ScoreNote(hihat_closed, 0.0, 0.5, 0.5)))
        end
        
        push!(crash_seq, (offset + 0.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.7)))
        if riff.is_3_4
            push!(crash_seq, (offset + 6.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.6)))
            push!(crash_seq, (offset + 12.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.6)))
        else
            push!(crash_seq, (offset + 5.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.6)))
            push!(crash_seq, (offset + 10.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.6)))
        end
    end
    
    elements = [
        (0.0, ScorePhrase(distorted_guitar, guitar_seq, 1.0)),
        (0.0, ScoreComposition([
            (0.0, ScorePhrase(synth_bass, bass_seq)),
            (0.0, ScorePhrase(kick_drum, kick_seq)),
            (0.0, ScorePhrase(snare_drum, snare_seq)),
            (0.0, ScorePhrase(hihat_closed, hihat_seq)),
            (0.0, ScorePhrase(crash_cymbal, crash_seq))
        ], [], 0.85))
    ]
    
    return ScoreComposition(elements, modulations, 1.0)
end

# =====================================================================
# --- Master Song Assembly & Tempo Map ---
# =====================================================================

base_bpm = 115.0 # Slightly slower base so the 30% choruses don't become pure noise
t_intro = base_bpm * 1.15   # 132 BPM
t_verse = base_bpm * 1.20   # 138 BPM
t_pre   = base_bpm * 1.25   # 143 BPM
t_cho   = base_bpm * 1.30   # 149 BPM

# Dynamic Modulations
verse_strain = [Modulation(:freq, t -> 1.0 + 0.002 * sin(2π * 6.0 * t))]
break_build  = [Modulation(:dynamic, t -> 0.5 + 0.5 * min(1.0, t / 40.0))]

# Sequence: (Section Key, Repeats, BPM, Modulations)
# Each repeat is 15 beats. Target is ~5.5 minutes.
sequence = [
    ("intro",     4, t_intro, Modulation[]),      # 60 beats
    ("verse",     6, t_verse, Modulation[]),      # 90 beats
    ("prechorus", 4, t_pre,   Modulation[]),      # 60 beats
    ("chorus",    8, t_cho,   Modulation[]),      # 120 beats
    ("intro",     2, t_intro, Modulation[]),      # 30 beats (Post-chorus breather)
    
    ("verse",     6, t_verse, verse_strain),      # 90 beats
    ("prechorus", 4, t_pre,   Modulation[]),      # 60 beats
    ("chorus",    8, t_cho,   Modulation[]),      # 120 beats
    
    ("breakdown", 6, t_intro, break_build),       # 90 beats
    ("prechorus", 2, t_pre,   Modulation[]),      # 30 beats (Tense build)
    ("chorus",    8, t_cho,   Modulation[]),      # 120 beats
    
    ("intro",     4, t_intro, Modulation[])       # 60 beats (Outro)
]

master_elements = Tuple{Float64, SynthEngine.AbstractScoreElement}[]
tempo_changes = TempoChange[]
current_beat = 0.0

for (key, reps, bpm, mods) in sequence
    push!(tempo_changes, TempoChange(current_beat, bpm))
    section_comp = build_section(key, reps, mods)
    push!(master_elements, (current_beat, section_comp))
    global current_beat += (reps * 15.0)
end

# Final Sting
push!(master_elements, (current_beat, ScorePhrase(distorted_guitar, [(0.0, ScoreNote(distorted_guitar, 52, 2.0, 1.0))])))

master_tempo = TempoTrack(tempo_changes)
master_song = ScoreComposition(master_elements, [], 1.0)

# =====================================================================
# --- Render & Export ---
# =====================================================================

println("Translating Beats to Absolute Seconds...")
rendered_audio = translate(master_song, master_tempo)

println("Rendering Audio Waveforms (This is a 5+ minute song, it may take 20-40 seconds)...")
compile_song(rendered_audio, joinpath(out_dir, "Math_Rock_Epic_Full.wav"))