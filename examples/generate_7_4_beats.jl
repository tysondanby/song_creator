# generate_7_4_beats.jl

using Pkg
Pkg.activate(joinpath(@__DIR__, ".."))
using SynthEngine, SynthEngine.Instruments

# Setup Output Directory
out_dir = joinpath(@__DIR__, "output", "7_4_Rock")
mkpath(out_dir)

println("Initializing 15 alternate 7/4 rock beats (4+3 phrasing)...")

# Triplet offsets T1 = 1/3 and T2 = 2/3 come from SynthEngine.

# 15 distinct patterns for a 7/4 bar (beats 0 to 6)
# 4+3 phrasing means the "1" is at beat 0.0, and the "5" is at beat 4.0.
patterns = [
    # 1: Solid 4+3 Rock (Straight eighths on the beat)
    (name="01_Basic_Rock", bpm=110, 
     k=[0.0, 2.0, 4.0, 5.0], s=[1.0, 3.0, 6.0], 
     cymbal=:closed, c_rhythm=collect(0.0:1.0:6.0)),

    # 2: Shuffle 4+3 (Heavy triplet shuffle on the hi-hat)
    (name="02_Shuffle", bpm=105, 
     k=[0.0, 3+T2, 4.0, 5+T2], s=[2.0, 6.0], 
     cymbal=:closed, c_rhythm=[0.0, T2, 1.0, 1+T2, 2.0, 2+T2, 3.0, 3+T2, 4.0, 4+T2, 5.0, 5+T2, 6.0, 6+T2]),

    # 3: Syncopated Triplet (Kick delays by a triplet eighth)
    (name="03_Syncopated_Triplet", bpm=115, 
     k=[0.0, 1+T2, 4.0], s=[2.0, 5+T2], 
     cymbal=:ride, c_rhythm=collect(0.0:1.0:6.0)),

    # 4: Heavy 4+3 Triplet (Aggressive kicks, open hats)
    (name="04_Heavy_Triplet", bpm=100, 
     k=[0.0, 1.0, 4.0, 4+T2], s=[2.0, 3.0, 5.0, 6.0], 
     cymbal=:open, c_rhythm=collect(0.0:1.0:6.0)),

    # 5: Funky Triplet (Ghost notes implied by empty spaces)
    (name="05_Funky_Triplet", bpm=120, 
     k=[0.0, 2+T1, 4.0, 6+T2], s=[1.0, 3.0, 5.0], 
     cymbal=:closed, c_rhythm=[0.0, T2, 1.0, 2.0, 2+T2, 3.0, 4.0, 4+T2, 5.0, 6.0]),

    # 6: Displaced Snare (Snare falls on triplets)
    (name="06_Displaced_Snare", bpm=112, 
     k=[0.0, 2.0, 4.0], s=[1+T1, 3.0, 5+T1], 
     cymbal=:closed, c_rhythm=collect(0.0:1.0:6.0)),

    # 7: Driving Triplets (Constant triplet drive on closed hats)
    (name="07_Drive", bpm=130, 
     k=[0.0, T2, 1+T1, 4.0, 4+T2], s=[2.0, 6.0], 
     cymbal=:closed, c_rhythm=collect(0.0:T1:6.0)),

    # 8: Half-time Drag (Snares on 3 and 6 feel massive)
    (name="08_Half_Time", bpm=125, 
     k=[0.0, 1+T1, 4.0], s=[3.0, 6.0], 
     cymbal=:ride, c_rhythm=[0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0]),

    # 9: Slow Bluesy 7 (Swinging ride cymbal)
    (name="09_Bluesy_7", bpm=100, 
     k=[0.0, 2.0, 4.0, 5+T1], s=[3.0, 6.0], 
     cymbal=:ride, c_rhythm=[0.0, T2, 1.0, 1+T2, 2.0, 2+T2, 3.0, 3+T2, 4.0, 4+T2, 5.0, 5+T2, 6.0, 6+T2]),

    # 10: Upbeat Syncopation (Snare jumps early)
    (name="10_Upbeat_Sync", bpm=118, 
     k=[0.0, 3+T1, 4.0], s=[1+T2, 5.0], 
     cymbal=:closed, c_rhythm=[0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0]),

    # 11: Broken 4+3 (Stuttering kicks)
    (name="11_Broken_4_3", bpm=108, 
     k=[0.0, 1+T1, 2+T2, 4.0], s=[2.0, 5.0, 6.0], 
     cymbal=:closed, c_rhythm=collect(0.0:1.0:6.0)),

    # 12: Polyrhythmic Feel (3 vs 4 over the 7 beats)
    (name="12_Polyrhythm", bpm=122, 
     k=[0.0, 1+T2, 3+T1, 5.0], s=[6.0], 
     cymbal=:ride, c_rhythm=collect(0.0:1.0:6.0)),

    # 13: 7/4 Clave (Latin-inspired rock rhythm)
    (name="13_Clave", bpm=115, 
     k=[0.0, 1+T1, 2+T2, 4.0, 5+T1], s=[2.0, 6.0], 
     cymbal=:closed, c_rhythm=[0.0, 0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 4.5, 5.0, 5.5, 6.0, 6.5]),

    # 14: Tom Groove (Hats mapped to toms for a jungle/tribal feel)
    (name="14_Tom_Groove", bpm=110, 
     k=[0.0, 4.0], s=[2.0, 6.0], 
     cymbal=:toms, c_rhythm=[0.0, T2, 1.0, 1+T2, 3.0, 4.0, 4+T2, 5.0]),

    # 15: The Kitchen Sink (Busy syncopated groove)
    (name="15_Kitchen_Sink", bpm=128, 
     k=[0.0, T2, 4.0, 4+T2, 5+T1], s=[1.0, 2.0, 3+T2, 6.0], 
     cymbal=:open, c_rhythm=[0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0])
]

# Generate the 15 beats
for p in patterns
    println("Generating: $(p.name) @ $(p.bpm) BPM...")
    
    tempo = TempoTrack([TempoChange(0.0, Float64(p.bpm))])
    
    kick_seq = Tuple{Float64, ScoreNote}[]
    snare_seq = Tuple{Float64, ScoreNote}[]
    hat_c_seq = Tuple{Float64, ScoreNote}[]
    hat_o_seq = Tuple{Float64, ScoreNote}[]
    ride_seq = Tuple{Float64, ScoreNote}[]
    tom_h_seq = Tuple{Float64, ScoreNote}[]
    tom_f_seq = Tuple{Float64, ScoreNote}[]
    crash_seq = Tuple{Float64, ScoreNote}[]
    bass_seq = Tuple{Float64, ScoreNote}[]
    
    # 3 Bar Phrasing
    for bar in 0:2
        offset = bar * 7.0 # 7 beats per bar
        
        # Crash on the 1 of the very first bar
        if bar == 0
            push!(crash_seq, (offset + 0.0, ScoreNote(crash_cymbal, 0.0, 1.0, 0.8)))
        end
        
        # Apply Kick and Bass
        for kb in p.k
            push!(kick_seq, (offset + kb, ScoreNote(kick_drum, 34.0, 0.5, 1.0)))
            
            # Minimal Baseline: Locks exactly to the kick.
            # To highlight the 4+3 phrasing, it plays E2 (MIDI 40) on the 4-beat block,
            # and drops to D2 (MIDI 38) for the 3-beat block.
            bass_midi = kb < 4.0 ? 40.0 : 38.0 
            push!(bass_seq, (offset + kb, ScoreNote(synth_bass, bass_midi, 0.5, 0.8))) # Changed from bass to synth_bass
        end
        
        # Apply Snare
        for sb in p.s
            push!(snare_seq, (offset + sb, ScoreNote(snare_drum, 0.0, 0.5, 1.0)))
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
        
        # 3rd Bar Fill: Add a triplet snare run on beat 6
        if bar == 2
            push!(snare_seq, (offset + 6.0, ScoreNote(snare_drum, 0.0, 0.5, 0.8)))
            push!(snare_seq, (offset + 6+T1, ScoreNote(snare_drum, 0.0, 0.5, 0.9)))
            push!(snare_seq, (offset + 6+T2, ScoreNote(snare_drum, 0.0, 0.5, 1.0)))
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
    if !isempty(bass_seq) push!(phrases, (0.0, ScorePhrase(synth_bass, bass_seq))) end # Changed from bass to synth_bass
    
    score = ScoreComposition(phrases, [])
    
    # Compile
    rendered_audio = translate(score, tempo)
    filename = joinpath(out_dir, "$(p.name).wav")
    compile_song(rendered_audio, filename)
end

println("\nAll 15 rock beats generated successfully in examples/output/7_4_Rock/")