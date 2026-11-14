# examples/generate_7_4_section_beats.jl

using Pkg
Pkg.activate(joinpath(@__DIR__, ".."))
using SynthEngine, SynthEngine.Instruments

# Setup Output Directory
out_dir = joinpath(@__DIR__, "output", "7_4_Rock_Beat_Sections")
mkpath(out_dir)

println("Initializing 18 structural variants for 7/4 (4+3) track at 125 BPM...")

# Triplet offsets T1 = 1/3 and T2 = 2/3 come from SynthEngine.

# Unified tempo for the track
TRACK_BPM = 125

# 18 structural patterns for a 7/4 bar (beats 0 to 6)
patterns = [
    # --- INTRO (Building up to the Verse/Funky Triplet) ---
    (name="01_Intro_Minimal_Kick", bars=3, 
     k=[0.0, 4.0], s=[], crash=[0.0],
     cymbal=:closed, c_rhythm=[0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0]),
    
    (name="02_Intro_Tribal_Toms", bars=3, 
     k=[0.0, 2.0, 4.0, 6.0], s=[], crash=[0.0],
     cymbal=:toms, c_rhythm=collect(0.0:T1:6.0)), # Mirrors the Chorus 'Drive' pattern but on toms
    
    (name="03_Intro_Funky_Filtered", bars=3, 
     k=[0.0, 2+T1, 4.0], s=[5.0], crash=[0.0],
     cymbal=:closed, c_rhythm=[0.0, T2, 1.0, 2.0, 2+T2, 3.0, 4.0, 4+T2, 5.0, 6.0]),

    # --- PRE-CHORUS (Transitioning from Verse to Chorus) ---
    (name="04_PreChorus_Snare_Build", bars=3, 
     k=[0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0], 
     s=[4.0, 4+T1, 4+T2, 5.0, 5+T1, 5+T2, 6.0, 6+T1, 6+T2], # Massive snare triplet roll into the 4+3
     crash=[0.0], cymbal=:closed, c_rhythm=[0.0, 1.0, 2.0, 3.0]),
    
    (name="05_PreChorus_Driving_Open", bars=3, 
     k=[0.0, T2, 1+T1, 4.0, 4+T2], s=[2.0, 6.0], crash=[0.0],
     cymbal=:open, c_rhythm=collect(0.0:0.5:6.5)),
    
    (name="06_PreChorus_Stutter_Kicks", bars=3, 
     k=[0.0, 0.5, 1.0, 1.5, 4.0, 4.5], s=[2.0, 6.0], crash=[0.0, 4.0],
     cymbal=:ride, c_rhythm=collect(0.0:1.0:6.0)),

    # --- POST-CHORUS (Cooling down from Chorus Drive) ---
    (name="07_PostChorus_Half_Time", bars=3, 
     k=[0.0, 4.0], s=[3.0, 6.0], crash=[0.0],
     cymbal=:ride, c_rhythm=collect(0.0:1.0:6.0)),
    
    (name="08_PostChorus_Heavy_Crashes", bars=3, 
     k=[0.0, 1+T2, 4.0, 5+T2], s=[2.0, 6.0], crash=[0.0, 4.0],
     cymbal=:open, c_rhythm=[0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0]),
    
    (name="09_PostChorus_Syncopated_Ride", bars=3, 
     k=[0.0, T2, 4.0], s=[2.0, 4.0, 6.0], crash=[0.0],
     cymbal=:ride, c_rhythm=[0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0]),

    # --- BREAKDOWN (Minimal energy, sparse) ---
    (name="10_Breakdown_CrossStick", bars=3, 
     k=[0.0, 4.0], s=[], crash=[], # We'll use closed hat for rhythm
     cymbal=:closed, c_rhythm=[0.0, 4.0]),
    
    (name="11_Breakdown_Ghost_Hats", bars=3, 
     k=[0.0], s=[5.0], crash=[],
     cymbal=:closed, c_rhythm=[0.0, 0.5, 1.0, 1.5, 4.0, 4.5]),
    
    (name="12_Breakdown_Polyrhythm", bars=3, 
     k=[0.0, 1+T2, 3+T1, 5.0], s=[], crash=[0.0],
     cymbal=:ride, c_rhythm=[0.0, 4.0]),

    # --- OUTRO (Maximum energy climax) ---
    (name="13_Outro_Double_Kick_Triplets", bars=3, 
     k=[0.0, T1, T2, 1.0, 1+T1, 1+T2, 4.0, 4+T1, 4+T2, 5.0, 5+T1, 5+T2], 
     s=[2.0, 3.0, 6.0], crash=[0.0, 4.0],
     cymbal=:open, c_rhythm=collect(0.0:T1:6.0)),
    
    (name="14_Outro_Drive_Slammed", bars=3, 
     k=[0.0, T2, 1+T1, 4.0, 4+T2], 
     s=[2.0, 2.5, 3.0, 3.5, 6.0, 6.5], crash=[0.0, 2.0, 4.0, 6.0],
     cymbal=:open, c_rhythm=collect(0.0:0.5:6.5)),
    
    (name="15_Outro_Funky_Slammed", bars=3, 
     k=[0.0, 0.5, 2+T1, 4.0, 4.5, 6+T2], s=[1.0, 3.0, 5.0, 6.0], crash=[0.0, 4.0],
     cymbal=:ride, c_rhythm=collect(0.0:0.5:6.5)),

    # --- SONG END (1-bar final hits and fades) ---
    (name="16_End_Let_Ring", bars=1, 
     k=[0.0], s=[], crash=[0.0],
     cymbal=:closed, c_rhythm=[]),
    
    (name="17_End_Staccato_Hits", bars=1, 
     k=[0.0, 1.0, 2.0, 3.0, 4.0], s=[0.0, 1.0, 2.0, 3.0, 4.0], crash=[0.0, 4.0],
     cymbal=:closed, c_rhythm=[]),
    
    (name="18_End_The_7_4_Sting", bars=1, 
     k=[0.0, T2, 1+T1, 4.0], s=[4.0], crash=[4.0],
     cymbal=:open, c_rhythm=[0.0, T2, 1+T1])
]

# Generate the 18 variants
for p in patterns
    println("Generating: $(p.name)...")
    
    tempo = TempoTrack([TempoChange(0.0, TRACK_BPM)])
    
    kick_seq = Tuple{Float64, ScoreNote}[]
    snare_seq = Tuple{Float64, ScoreNote}[]
    hat_c_seq = Tuple{Float64, ScoreNote}[]
    hat_o_seq = Tuple{Float64, ScoreNote}[]
    ride_seq = Tuple{Float64, ScoreNote}[]
    tom_h_seq = Tuple{Float64, ScoreNote}[]
    tom_f_seq = Tuple{Float64, ScoreNote}[]
    crash_seq = Tuple{Float64, ScoreNote}[]
    bass_seq = Tuple{Float64, ScoreNote}[]
    
    for bar in 0:(p.bars - 1)
        offset = bar * 7.0 
        
        # Apply Crashes
        for cr in p.crash
            if bar == 0 || cr > 0.0 # Don't re-crash the downbeat of bar 2/3 unless specified
                push!(crash_seq, (offset + cr, ScoreNote(crash_cymbal, 0.0, 1.0, 0.9)))
            end
        end
        
        # Apply Kick and Bass
        for kb in p.k
            push!(kick_seq, (offset + kb, ScoreNote(kick_drum, 34.0, 0.5, 1.0)))
            bass_midi = kb < 4.0 ? 40.0 : 38.0 
            push!(bass_seq, (offset + kb, ScoreNote(synth_bass, bass_midi, 0.5, 0.8))) 
        end
        
        # Apply Snare
        for sb in p.s
            # Slightly lower dynamic for the dense snare rolls to sound realistic
            dyn = length(p.s) > 4 ? 0.7 : 1.0
            push!(snare_seq, (offset + sb, ScoreNote(snare_drum, 0.0, 0.5, dyn)))
        end
        
        # Apply Cymbals / Toms
        for cb in p.c_rhythm
            if p.cymbal == :closed
                push!(hat_c_seq, (offset + cb, ScoreNote(hihat_closed, 0.0, 0.5, 0.5)))
            elseif p.cymbal == :open
                push!(hat_o_seq, (offset + cb, ScoreNote(hihat_open, 0.0, 0.5, 0.6)))
            elseif p.cymbal == :ride
                push!(ride_seq, (offset + cb, ScoreNote(ride_cymbal, 0.0, 0.5, 0.7)))
            elseif p.cymbal == :toms
                if cb % 2 == 0
                    push!(tom_f_seq, (offset + cb, ScoreNote(tom_floor, 0.0, 0.5, 0.8)))
                else
                    push!(tom_h_seq, (offset + cb, ScoreNote(tom_high, 0.0, 0.5, 0.8)))
                end
            end
        end
        
        # 3rd Bar Fill (Only for 3-bar phrases)
        if bar == 2 && p.bars == 3
            # A heavy tom/snare fill ending on beat 6
            push!(snare_seq, (offset + 5.0, ScoreNote(snare_drum, 0.0, 0.5, 0.8)))
            push!(tom_h_seq, (offset + 5+T1, ScoreNote(tom_high, 0.0, 0.5, 0.9)))
            push!(tom_f_seq, (offset + 5+T2, ScoreNote(tom_floor, 0.0, 0.5, 1.0)))
            push!(snare_seq, (offset + 6.0, ScoreNote(snare_drum, 0.0, 0.5, 1.0)))
            push!(crash_seq, (offset + 6.9, ScoreNote(crash_cymbal, 0.0, 1.0, 0.8))) 
        end
    end
    
    # Group all active phrases into the Composition
    phrases = Tuple{Float64, SynthEngine.AbstractScoreElement}[]
    
    if !isempty(kick_seq) push!(phrases, (0.0, ScorePhrase(kick_drum, kick_seq))) end
    if !isempty(snare_seq) push!(phrases, (0.0, ScorePhrase(snare_drum, snare_seq))) end
    if !isempty(hat_c_seq) push!(phrases, (0.0, ScorePhrase(hihat_closed, hat_c_seq))) end
    if !isempty(hat_o_seq) push!(phrases, (0.0, ScorePhrase(hihat_open, hat_o_seq))) end
    if !isempty(ride_seq) push!(phrases, (0.0, ScorePhrase(ride_cymbal, ride_seq))) end
    if !isempty(tom_h_seq) push!(phrases, (0.0, ScorePhrase(tom_high, tom_h_seq))) end
    if !isempty(tom_f_seq) push!(phrases, (0.0, ScorePhrase(tom_floor, tom_f_seq))) end
    if !isempty(crash_seq) push!(phrases, (0.0, ScorePhrase(crash_cymbal, crash_seq))) end
    if !isempty(bass_seq) push!(phrases, (0.0, ScorePhrase(synth_bass, bass_seq))) end 
    
    score = ScoreComposition(phrases, [])
    
    rendered_audio = translate(score, tempo)
    filename = joinpath(out_dir, "$(p.name).wav")
    compile_song(rendered_audio, filename)
end

println("\nAll 18 structural variants generated successfully in examples/output/7_4_Rock_Beat_Sections/")