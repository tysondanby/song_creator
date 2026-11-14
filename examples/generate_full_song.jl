# generate_full_song.jl

using Pkg
Pkg.activate(joinpath(@__DIR__, ".."))
using SynthEngine, SynthEngine.Instruments
include(joinpath(@__DIR__, "7_4_song_beats.jl"))

out_dir = joinpath(@__DIR__, "output", "Full_Song")
mkpath(out_dir)

println("Assembling The 5-Minute 7/4 Epic...")

# =====================================================================
# --- 1. Riff Factory (library swing + humanize) ---
# =====================================================================
function get_riff(name::String)
    data = Dict(
        "4_base"  => [(0.0, 64, 0.25), (0.5, 59, 0.25), (1.0, 52, 0.25), (1.5, 57, 0.25), (2.0, 62, 0.25), (2.5, 55, 0.25), (4.0, 67, 1.0), (7.0, 55, 0.25), (7.5, 62, 0.25), (8.0, 59, 0.25), (8.5, 64, 0.25), (9.0, 67, 0.25), (9.5, 69, 0.25), (11.0, 58, 1.0)],
        "4a"      => [(14.0, 64, 0.25), (14.5, 67, 0.25), (15.0, 69, 0.25), (15.5, 71, 0.25), (18.0, 74, 1.0)],
        "4b"      => [(14.0, 52, 0.1), (14.5, 52, 0.1), (15.5, 55, 0.1), (16.5, 57, 0.1), (18.0, 52, 2.0)],

        "6_base"  => [(0.5, 52, 0.5), (1.5, 55, 0.5), (2.5, 57, 0.5), (3.5, 58, 0.5), (4.5, 59, 1.0), (7.5, 64, 0.5), (8.5, 62, 0.5), (9.5, 59, 0.5), (10.5, 58, 0.5), (11.5, 57, 1.0)],
        "6a"      => [(14.0, 55, 1.0), (15.0, 57, 1.0), (16.0, 58, 1.0), (18.0, 59, 2.0)],
        "6b"      => [(14.0, 55, 1.0), (15.0, 57, 1.0), (16.0, 59, 1.0), (18.0, 52, 2.0)],

        "8_base"  => [(0.0, 52, 1.0), (1.0, 59, 1.0), (2.0, 52, 1.0), (4.0, 55, 1.5), (5.5, 57, 1.0), (7.0, 57, 1.0), (8.0, 64, 1.0), (9.0, 57, 1.0), (11.0, 62, 1.5), (12.5, 64, 1.0)],
        "8a"      => [(14.0, 62, 0.5), (14.5, 59, 0.5), (15.0, 57, 0.5), (15.5, 64, 0.5), (18.0, 59, 2.0)],
        "8b"      => [(14.0, 62, 0.5), (14.5, 59, 0.5), (15.0, 57, 0.5), (15.5, 55, 0.5), (18.0, 52, 2.0)],

        "11_base" => [(0.0, 52, 0.25), (0.25, 52, 0.25), (0.5, 64, 0.5), (1.0, 52, 0.25), (1.25, 52, 0.25), (1.5, 62, 0.5), (4.0, 59, 0.5), (4.5, 57, 0.5), (7.0, 57, 0.25), (7.25, 57, 0.25), (7.5, 69, 0.5), (8.0, 57, 0.25), (8.25, 57, 0.25), (8.5, 67, 0.5), (11.0, 64, 0.5), (11.5, 62, 0.5)],
        "11a"     => [(14.0, 59, 0.5), (14.5, 59, 0.5), (15.0, 62, 0.5), (15.5, 64, 0.5), (18.0, 59, 0.25), (18.25, 59, 0.25), (18.5, 59, 0.5)],
        "11b"     => [(14.0, 59, 1.0), (15.0, 55, 1.0), (18.0, 52, 2.0)],

        "13_base" => [(0.0, 52, 0.5), (1.0, 55, 0.5), (2.0, 57, 0.5), (3.0, 58, 0.5), (4.0, 59, 1.0), (7.0, 62, 0.5), (8.0, 64, 0.5), (9.0, 67, 0.5), (10.0, 69, 0.5), (11.0, 71, 1.0)],
        "13a"     => [(14.0, 71, 0.5), (14.5, 74, 0.5), (15.0, 76, 0.5), (15.5, 74, 0.5), (18.0, 76, 2.0)],
        "13b"     => [(14.0, 71, 0.5), (14.5, 64, 0.5), (15.0, 59, 0.5), (15.5, 55, 0.5), (18.0, 52, 2.0)],

        "15_base" => [(0.0, 64, 2.0), (2.0, 62, 2.0), (4.0, 59, 3.0), (7.0, 67, 2.0), (9.0, 64, 2.0), (11.0, 69, 3.0)],
        "15a"     => [(14.0, 71, 2.0), (16.0, 76, 1.0), (18.0, 74, 2.0)],
        "15b"     => [(14.0, 71, 2.0), (16.0, 67, 1.0), (18.0, 64, 2.0)]
    )

    id = replace(name, r"[ab]" => "")
    suffix = replace(name, r"[0-9]" => "")
    notes_to_play = vcat(data["$(id)_base"], data["$(id)$suffix"])
    
    # Notes on their written beats, accents on the downbeats
    seq = [(Float64(n[1]), ScoreNote(distorted_guitar, n[2], n[3], n[1] % 1.0 == 0.0 ? 0.9 : 0.7)) for n in notes_to_play]
    phrase = ScorePhrase(distorted_guitar, seq)

    # 1. Eighth-note micro swing (library): off-beats drag by up to 0.12 beats
    phrase = swing(phrase; amount=0.12, style=:sine)

    # 2. Quarter-note phrase swing: inside runs of quarter/half-note hits, every second
    #    hit leans 0.07 beats late (specific to this song's feel)
    written = [n[1] for n in notes_to_play]
    run_count = 0
    retimed = similar(phrase.sequence)
    for (i, (t, sn)) in enumerate(phrase.sequence)
        if i > 1 && (written[i] - written[i-1]) in (1.0, 2.0)
            run_count += 1
        else
            run_count = 0
        end
        drag = (written[i] % 1.0 == 0.0 && run_count % 2 == 1) ? 0.07 : 0.0
        retimed[i] = (t + drag, sn)
    end
    phrase = ScorePhrase(distorted_guitar, retimed)

    # 3. A little seeded human timing/velocity variation
    return humanize(phrase; timing=0.005, velocity=0.04, seed=hash(name))
end

# =====================================================================
# --- 2. Section Builder ---
# =====================================================================
function build_section(beat_struct, riff_sequence, modulations)
    elements = Tuple{Float64, SynthEngine.AbstractScoreElement}[]
    for (i, riff_id) in enumerate(riff_sequence)
        beat_offset = (i - 1) * 21.0 
        push!(elements, (beat_offset, beat_struct))
        if riff_id != "no_melody"
            push!(elements, (beat_offset, get_riff(riff_id)))
        end
    end
    return ScoreComposition(elements, modulations, 1.0)
end

# =====================================================================
# --- 3. Song Structure Definition ---
# =====================================================================

phrases_intro       = ["no_melody", "6b", "no_melody"]
phrases_verse       = ["8a", "6a", "8a", "8b"]
phrases_prechorus   = ["13b"]
phrases_chorus      = ["15a", "11a", "15a", "11a", "4b"]
phrases_postchorus  = ["no_melody"]
phrases_breakdown   = ["no_melody", "4b", "4a"]
phrases_outro       = ["6b"]

energetic   = [Modulation(:dynamic, t -> 1.05)]
strained    = [Modulation(:freq, t -> 1.0 + 0.003 * sin(2π * 6.0 * t))] 
restrained  = [Modulation(:dynamic, t -> 0.75)]
tense_burst = [Modulation(:dynamic, t -> 1.0)]
climactic   = [Modulation(:dynamic, t -> 1.15)]
verse3_build = [Modulation(:dynamic, t -> 0.75 + 0.3 * min(1.0, t / 40.0))] 
break_build  = [Modulation(:dynamic, t -> 0.5 + 0.5 * min(1.0, t / 30.0))]

block_intro  = build_section(intro_beat, phrases_intro, [])
block_v1     = build_section(verse_beat, phrases_verse, energetic)
block_pre1   = build_section(prechorus_beat, phrases_prechorus, [])
block_cho1   = build_section(chorus_beat, phrases_chorus, [])
block_post1  = build_section(postchorus_beat, phrases_postchorus, [])

block_v2     = build_section(verse_beat, phrases_verse, strained)
block_pre2   = build_section(prechorus_beat, phrases_prechorus, [])
block_cho2   = build_section(chorus_beat, phrases_chorus, [])
block_post2  = build_section(postchorus_beat, phrases_postchorus, [])

block_v3     = build_section(verse_beat, phrases_verse, verse3_build)
block_pre3   = build_section(prechorus_beat, phrases_prechorus, restrained)
block_cho3   = build_section(chorus_beat, phrases_chorus, restrained)
block_post3  = build_section(postchorus_beat, phrases_postchorus, restrained)

block_break  = build_section(breakdown_beat, phrases_breakdown, break_build)
block_pre4   = build_section(prechorus_beat, phrases_prechorus, tense_burst)
block_cho4   = build_section(chorus_beat, phrases_chorus, climactic)
block_post4  = build_section(postchorus_beat, phrases_postchorus, [])
block_outro  = build_section(outro_beat, phrases_outro, [])

# =====================================================================
# --- 4. Master Timeline & Tempo Assembly ---
# =====================================================================

base_bpm = 125.0
t_other = base_bpm * 1.15   # 143.75 BPM
t_verse = base_bpm * 1.20   # 150.00 BPM
t_pre   = base_bpm * 1.25   # 156.25 BPM
t_cho   = base_bpm * 1.30   # 162.50 BPM

sequence = [
    (block_intro, length(phrases_intro), t_other),
    (block_v1, length(phrases_verse), t_verse),
    (block_pre1, length(phrases_prechorus), t_pre),
    (block_cho1, length(phrases_chorus), t_cho),
    (block_post1, length(phrases_postchorus), t_pre),
    
    (block_v2, length(phrases_verse), t_verse),
    (block_pre2, length(phrases_prechorus), t_pre),
    (block_cho2, length(phrases_chorus), t_cho),
    (block_post2, length(phrases_postchorus), t_pre),
    
    (block_v3, length(phrases_verse), t_verse),
    (block_pre3, length(phrases_prechorus), t_pre),
    (block_cho3, length(phrases_chorus), t_cho),
    (block_post3, length(phrases_postchorus), t_pre),
    
    (block_break, length(phrases_breakdown), t_other),
    (block_pre4, length(phrases_prechorus), t_pre),
    (block_cho4, length(phrases_chorus), t_cho),
    (block_post4, length(phrases_postchorus), t_pre),
    
    (block_outro, length(phrases_outro), t_other)
]

master_elements = Tuple{Float64, SynthEngine.AbstractScoreElement}[]
tempo_changes = TempoChange[]
current_beat = 0.0

for (block, num_phrases, bpm) in sequence
    push!(tempo_changes, TempoChange(current_beat, bpm))
    push!(master_elements, (current_beat, block))
    global current_beat += (num_phrases * 21.0)
end

push!(master_elements, (current_beat, end_beat))
master_tempo = TempoTrack(tempo_changes)
master_song = ScoreComposition(master_elements, [], 1.0)

# =====================================================================
# --- 5. Render & Export ---
# =====================================================================

println("Translating Beats to Absolute Seconds...")
rendered_audio = translate(master_song, master_tempo)

println("Rendering Audio Waveforms (This may take around 15 seconds)...")
compile_song(rendered_audio, joinpath(out_dir, "The_7_4_Epic.wav"))