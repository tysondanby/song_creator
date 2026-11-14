# src/theory.jl
# Scales, modes, chords, and the "mood" remapper used by the math-rock examples.

"Semitone steps of common scales/modes, relative to the root."
const SCALES = Dict{Symbol,Vector{Int}}(
    :major => [0, 2, 4, 5, 7, 9, 11], :ionian => [0, 2, 4, 5, 7, 9, 11],
    :dorian => [0, 2, 3, 5, 7, 9, 10], :phrygian => [0, 1, 3, 5, 7, 8, 10],
    :lydian => [0, 2, 4, 6, 7, 9, 11], :mixolydian => [0, 2, 4, 5, 7, 9, 10],
    :minor => [0, 2, 3, 5, 7, 8, 10], :aeolian => [0, 2, 3, 5, 7, 8, 10],
    :locrian => [0, 1, 3, 5, 6, 8, 10], :harmonic_minor => [0, 2, 3, 5, 7, 8, 11],
    :melodic_minor => [0, 2, 3, 5, 7, 9, 11],
    :minor_pentatonic => [0, 3, 5, 7, 10], :major_pentatonic => [0, 2, 4, 7, 9],
    :blues => [0, 3, 5, 6, 7, 10], :chromatic => collect(0:11),
)

"Chord qualities as semitone stacks above the root."
const CHORDS = Dict{Symbol,Vector{Int}}(
    :major => [0, 4, 7], :minor => [0, 3, 7], :dim => [0, 3, 6], :aug => [0, 4, 8],
    :sus2 => [0, 2, 7], :sus4 => [0, 5, 7], :power => [0, 7, 12],
    :maj7 => [0, 4, 7, 11], :min7 => [0, 3, 7, 10], :dom7 => [0, 4, 7, 10],
    :min7b5 => [0, 3, 6, 10], :dim7 => [0, 3, 6, 9], :add9 => [0, 4, 7, 14],
)

"""
    scale_notes(root, mode=:major; octaves=1) -> Vector{Float64}

MIDI numbers of a scale starting at `root` (number or note name), spanning `octaves`
octaves and ending on the root an octave(s) up.
"""
function scale_notes(root, mode::Symbol=:major; octaves::Int=1)
    r = to_midi(root)
    steps = SCALES[mode]
    out = Float64[]
    for o in 0:(octaves - 1), s in steps
        push!(out, r + 12o + s)
    end
    push!(out, r + 12octaves)
    return out
end

"MIDI numbers of a chord, e.g. `chord(:A3, :minor) == [57, 60, 64]`. `inversion` rotates the lowest notes up."
function chord(root, quality::Symbol=:major; inversion::Int=0)
    notes = [to_midi(root) + s for s in CHORDS[quality]]
    for _ in 1:inversion
        push!(notes, popfirst!(notes) + 12)
    end
    return notes
end

"""
Interval remappings that force a minor-pentatonic/aeolian riff into another mode.
Keys are semitones above the root; unlisted intervals pass through unchanged.
"""
const MOODS = Dict{Symbol,Dict{Int,Int}}(
    :melancholy  => Dict(0 => 0, 3 => 3, 5 => 5, 7 => 7, 8 => 8, 10 => 10),           # Aeolian
    :darkened    => Dict(0 => 0, 2 => 1, 3 => 3, 5 => 5, 7 => 6, 8 => 8, 10 => 10),  # Phrygian-ish
    :brutal      => Dict(0 => 0, 2 => 1, 3 => 3, 5 => 5, 7 => 6, 8 => 8, 10 => 10),  # Locrian (b2, b5)
    :suspenseful => Dict(0 => 0, 3 => 3, 5 => 6, 7 => 7, 8 => 8, 10 => 11),          # Harmonic minor + #4
    :fanfare     => Dict(0 => 0, 3 => 4, 5 => 5, 7 => 7, 8 => 9, 10 => 11),          # Ionian
    :triumphant  => Dict(0 => 0, 3 => 4, 5 => 5, 7 => 7, 8 => 9, 10 => 10),          # Mixolydian
    :ethereal    => Dict(0 => 0, 3 => 4, 5 => 6, 7 => 7, 8 => 9, 10 => 11),          # Lydian
)

"""
    apply_mood(notes, mood; root=4) -> Vector{Tuple{Float64,Float64,Float64}}

Remap `(time, pitch, duration)` tuples into the mode named by `mood` (see `MOODS`).
Intervals are measured from the nearest `root` pitch class below each note (default E).
Pitches may be MIDI numbers or note names.
"""
function apply_mood(notes, mood::Symbol; root::Integer=4)
    mapping = get(MOODS, mood, Dict{Int,Int}())
    out = Tuple{Float64,Float64,Float64}[]
    for (t, p, dur) in notes
        midi = to_midi(p)
        octave = floor(Int, (midi - root) / 12)
        base = octave * 12 + root
        interval = round(Int, midi - base)
        frac = midi - base - interval
        new_interval = get(mapping, interval, interval)
        push!(out, (Float64(t), Float64(base + new_interval + frac), Float64(dur)))
    end
    return out
end
