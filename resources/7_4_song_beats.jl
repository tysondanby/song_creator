# resources/7_4_song_beats.jl
# Requires SynthEngine and resources/instruments.jl to be loaded first.

const T1 = 1/3
const T2 = 2/3

# --- Helper Builder Function ---
function _build_7_4_section(bars::Int, k_pat, s_pat, crash_pat, cymbal_type::Symbol, c_pat; add_fill::Bool=true)
    
    kick_seq = Tuple{Float64, ScoreNote}[]
    snare_seq = Tuple{Float64, ScoreNote}[]
    hat_c_seq = Tuple{Float64, ScoreNote}[]
    hat_o_seq = Tuple{Float64, ScoreNote}[]
    ride_seq = Tuple{Float64, ScoreNote}[]
    tom_h_seq = Tuple{Float64, ScoreNote}[]
    tom_f_seq = Tuple{Float64, ScoreNote}[]
    crash_seq = Tuple{Float64, ScoreNote}[]
    bass_seq = Tuple{Float64, ScoreNote}[]

    for bar in 0:(bars - 1)
        offset = bar * 7.0 
        
        # Crashes (Lowered from 0.9 to 0.4)
        for cr in crash_pat
            if bar == 0 || cr > 0.0
                push!(crash_seq, (offset + cr, ScoreNote(crash_cymbal, 0.0, 1.0, 0.4)))
            end
        end
        
        # Kick and Bass (Kick lowered to 0.6, Bass lowered to 0.6)
        for kb in k_pat
            push!(kick_seq, (offset + kb, ScoreNote(kick_drum, 34.0, 0.5, 0.6)))
            bass_midi = kb < 4.0 ? 40.0 : 38.0 
            push!(bass_seq, (offset + kb, ScoreNote(synth_bass, bass_midi, 0.5, 0.6))) 
        end
        
        # Snare (Lowered from 1.0 to 0.5, rolls lowered to 0.3)
        for sb in s_pat
            dyn = length(s_pat) > 4 ? 0.3 : 0.5
            push!(snare_seq, (offset + sb, ScoreNote(snare_drum, 0.0, 0.5, dyn)))
        end
        
        # Cymbals / Toms (All lowered significantly to sit in the background)
        for cb in c_pat
            if cymbal_type == :closed
                push!(hat_c_seq, (offset + cb, ScoreNote(hihat_closed, 0.0, 0.5, 0.25)))
            elseif cymbal_type == :open
                push!(hat_o_seq, (offset + cb, ScoreNote(hihat_open, 0.0, 0.5, 0.3)))
            elseif cymbal_type == :ride
                push!(ride_seq, (offset + cb, ScoreNote(ride_cymbal, 0.0, 0.5, 0.35)))
            elseif cymbal_type == :toms
                if cb % 2 == 0
                    push!(tom_f_seq, (offset + cb, ScoreNote(tom_floor, 0.0, 0.5, 0.45)))
                else
                    push!(tom_h_seq, (offset + cb, ScoreNote(tom_high, 0.0, 0.5, 0.45)))
                end
            end
        end
        
        # Standard 3rd Bar Fill (Dynamics lowered across the board)
        if add_fill && bar == 2 && bars == 3
            push!(snare_seq, (offset + 5.0, ScoreNote(snare_drum, 0.0, 0.5, 0.4)))
            push!(tom_h_seq, (offset + 5+T1, ScoreNote(tom_high, 0.0, 0.5, 0.45)))
            push!(tom_f_seq, (offset + 5+T2, ScoreNote(tom_floor, 0.0, 0.5, 0.5)))
            push!(snare_seq, (offset + 6.0, ScoreNote(snare_drum, 0.0, 0.5, 0.5)))
            push!(crash_seq, (offset + 6.9, ScoreNote(crash_cymbal, 0.0, 1.0, 0.4))) 
        end
    end

    # Group into ScoreComposition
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
    
    return ScoreComposition(phrases, [])
end


# =====================================================================
# --- The Chosen 7/4 Beats (Ready for Import) ---
# =====================================================================

# 1. Intro (#2: Tribal Toms)
intro_beat = _build_7_4_section(3, 
    [0.0, 2.0, 4.0, 6.0], [], [0.0], 
    :toms, collect(0.0:T1:6.0)
)

# 2. Verse (#5: Funky Triplet)
verse_beat = _build_7_4_section(3, 
    [0.0, 2+T1, 4.0, 6+T2], [1.0, 3.0, 5.0], [0.0], 
    :closed, [0.0, T2, 1.0, 2.0, 2+T2, 3.0, 4.0, 4+T2, 5.0, 6.0]
)

# 3. Pre-Chorus (#6: Stutter Kicks)
prechorus_beat = _build_7_4_section(3, 
    [0.0, 0.5, 1.0, 1.5, 4.0, 4.5], [2.0, 6.0], [0.0, 4.0], 
    :ride, collect(0.0:1.0:6.0)
)

# 4. Chorus (#7: Drive Triplets)
chorus_beat = _build_7_4_section(3, 
    [0.0, T2, 1+T1, 4.0, 4+T2], [2.0, 6.0], [0.0], 
    :closed, collect(0.0:T1:6.0)
)

# 5. Post-Chorus (#9: Syncopated Ride)
postchorus_beat = _build_7_4_section(3, 
    [0.0, T2, 4.0], [2.0, 4.0, 6.0], [0.0], 
    :ride, [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
)

# 6. Breakdown (#11: Ghost Hats)
breakdown_beat = _build_7_4_section(3, 
    [0.0], [5.0], [], 
    :closed, [0.0, 0.5, 1.0, 1.5, 4.0, 4.5]
)

# 7. Outro (#14: Drive Slammed)
outro_beat = _build_7_4_section(3, 
    [0.0, T2, 1+T1, 4.0, 4+T2], [2.0, 2.5, 3.0, 3.5, 6.0, 6.5], [0.0, 2.0, 4.0, 6.0], 
    :open, collect(0.0:0.5:6.5)
)

# 8. End (#18: The 7/4 Sting)
end_beat = _build_7_4_section(1, 
    [0.0, T2, 1+T1, 4.0], [4.0], [4.0], 
    :open, [0.0, T2, 1+T1]; 
    add_fill=false
)