# src/score.jl
# Musical structures. Time-domain types (seconds): Note, Phrase, Composition.
# Score types (beats): ScoreNote, ScorePhrase, ScoreComposition — converted to the
# time domain with `translate(score, tempo_track)`.

abstract type AbstractMusicalElement end
abstract type AbstractScoreElement end
abstract type AbstractModulation end

const Bend = Vector{Tuple{Float64,Float64}}
const Morph = Vector{Tuple{Float64,Symbol}}

_bend(x::Nothing) = Bend()
_bend(x) = Bend([(Float64(p[1]), Float64(p[2])) for p in x])
_morph(x::Nothing) = nothing
_morph(x) = Morph([(Float64(p[1]), Symbol(p[2])) for p in x])
_sym(x::Nothing) = nothing
_sym(x) = Symbol(x)
_vib(x::Nothing) = nothing
_vib(x::Vibrato) = x
_vib(x::AbstractDict) = Vibrato(x)
_lyric(x::Nothing) = nothing
_lyric(x) = (s = strip(string(x)); isempty(s) ? nothing : String(s))

"""
    Note(instrument, pitch, duration, dynamic; profile, morph, vibrato, bend, glide, legato, lyric)
    Note(pitch, duration, dynamic; ...)        # instrument taken from the enclosing Phrase

A note in seconds.

- `pitch`: MIDI number or note name (`:E3`, `"Bb4"`).
- `dynamic`: velocity 0–1 (loudness *and* timbre).
- `profile`: articulation (`:muted`, `:palm_mute`, `:A`, …); `nothing` inherits the phrase's
  current keyswitch or the instrument default.
- `morph`: `[(time_s, profile), …]` — glide between profiles during the note.
- `vibrato`: `Vibrato(...)`, `NO_VIBRATO`, or `nothing` (inherit from phrase/instrument).
- `bend`: `[(time_s, cents), …]` pitch-bend breakpoints from the note onset.
- `glide`: portamento time (s) from the previous note's pitch.
- `legato`: connect to the previous note without re-attacking (mono instruments/phrases).
- `lyric`: the syllable sung on this note (voices), e.g. `"glo"`, `"ri"`, `"a"`; `"_"` continues
  the previous syllable's vowel (melisma). See `with_lyrics` and `parse_syllable`.
"""
struct Note <: AbstractMusicalElement
    instrument::Union{Nothing,Instrument}
    midi::Float64
    duration::Float64
    dynamic::Float64
    profile::Union{Nothing,Symbol}
    morph::Union{Nothing,Morph}
    vibrato::Union{Nothing,Vibrato}
    bend::Bend
    glide::Float64
    legato::Bool
    lyric::Union{Nothing,String}
end

function Note(inst::Union{Nothing,Instrument}, pitch, duration::Real, dynamic::Real=0.8;
              profile=nothing, morph=nothing, vibrato=nothing, bend=nothing, glide::Real=0.0, legato::Bool=false,
              lyric=nothing)
    return Note(inst, to_midi(pitch), Float64(duration), Float64(dynamic), _sym(profile), _morph(morph),
                _vib(vibrato), _bend(bend), Float64(glide), legato, _lyric(lyric))
end
Note(pitch::Union{Real,Symbol,AbstractString}, duration::Real, dynamic::Real=0.8; kw...) =
    Note(nothing, pitch, duration, dynamic; kw...)

"Copy of a note with some fields replaced."
function with(n::Note; instrument=n.instrument, midi=n.midi, duration=n.duration, dynamic=n.dynamic,
              profile=n.profile, morph=n.morph, vibrato=n.vibrato, bend=n.bend, glide=n.glide, legato=n.legato,
              lyric=n.lyric)
    return Note(instrument, Float64(midi), Float64(duration), Float64(dynamic), profile, morph, vibrato, bend,
                Float64(glide), legato, _lyric(lyric))
end

"""
    Phrase(instrument, sequence; volume=1.0, pan=nothing, mono=nothing, bus=nothing,
           vibrato=nothing, switches=[], effects=[])

A line of notes played by one instrument: `sequence = [(start_s, Note), …]`.

- Polyphonic by default (notes ring/overlap, chords work). `mono=true` cuts each note when
  the next begins (and enables legato); `nothing` uses the instrument's `:mono` default.
- `pan` −1 (left) … 1 (right); `bus` routes the phrase to a mixer bus (default: instrument's).
- `vibrato` applies to every note that doesn't set its own.
- `switches = [(time_s, profile), …]` — keyswitches: from each time on, notes without an
  explicit profile use that profile.
- `effects` — extra insert effects after the instrument's own chain.
"""
struct Phrase <: AbstractMusicalElement
    instrument::Instrument
    sequence::Vector{Tuple{Float64,Note}}
    volume::Float64
    pan::Union{Nothing,Float64}
    mono::Union{Nothing,Bool}
    bus::Union{Nothing,Symbol}
    vibrato::Union{Nothing,Vibrato}
    switches::Vector{Tuple{Float64,Symbol}}
    effects::Vector{AbstractEffect}
end

function Phrase(inst::Instrument, seq::AbstractVector, volume::Real=1.0; pan=nothing, mono=nothing, bus=nothing,
                vibrato=nothing, switches=[], effects=AbstractEffect[])
    s = Tuple{Float64,Note}[(Float64(t), n) for (t, n) in seq]
    return Phrase(inst, s, Float64(volume), pan === nothing ? nothing : Float64(pan), mono, _sym(bus), _vib(vibrato),
                  Tuple{Float64,Symbol}[(Float64(a), Symbol(b)) for (a, b) in switches], AbstractEffect[effects...])
end

"""
    Modulation(target, transform)

Time-varying multiplier applied to everything inside a Composition. `target` is
`:dynamic` (volume) or `:freq` (pitch ratio); `transform(t)` receives seconds since the
start of the Composition that owns the modulation (not since each note).
"""
struct Modulation <: AbstractModulation
    target::Symbol
    transform::Function
end

"""
    Composition(elements, modulations=[], volume=1.0)

Elements placed in time: `elements = [(start_s, Note/Phrase/Composition), …]`.
"""
struct Composition <: AbstractMusicalElement
    elements::Vector{Tuple{Float64,AbstractMusicalElement}}
    modulations::Vector{Modulation}
    volume::Float64
end
Composition(e::AbstractVector, m::AbstractVector=Modulation[], v::Real=1.0) =
    Composition(Tuple{Float64,AbstractMusicalElement}[(Float64(t), x) for (t, x) in e], Modulation[m...], Float64(v))

"A whole song is just a top-level Composition."
const Song = Composition

# ---------------------------------------------------------------------
# Beat-domain (score) types
# ---------------------------------------------------------------------
"""
    ScoreNote(instrument, pitch, duration_beats, dynamic; kwargs...)
    ScoreNote(pitch, duration_beats, dynamic; kwargs...)

Like `Note`, but durations — and the times in `morph`, `bend`, `glide`, and vibrato
`delay`/`fade` — are in beats. Vibrato `sync` (cycles per beat) is resolved against the tempo.
"""
struct ScoreNote <: AbstractScoreElement
    instrument::Union{Nothing,Instrument}
    midi::Float64
    duration_beats::Float64
    dynamic::Float64
    profile::Union{Nothing,Symbol}
    morph::Union{Nothing,Morph}
    vibrato::Union{Nothing,Vibrato}
    bend::Bend
    glide::Float64
    legato::Bool
    lyric::Union{Nothing,String}
end

function ScoreNote(inst::Union{Nothing,Instrument}, pitch, duration_beats::Real, dynamic::Real=0.8;
                   profile=nothing, morph=nothing, vibrato=nothing, bend=nothing, glide::Real=0.0, legato::Bool=false,
                   lyric=nothing)
    return ScoreNote(inst, to_midi(pitch), Float64(duration_beats), Float64(dynamic), _sym(profile), _morph(morph),
                     _vib(vibrato), _bend(bend), Float64(glide), legato, _lyric(lyric))
end
ScoreNote(pitch::Union{Real,Symbol,AbstractString}, duration_beats::Real, dynamic::Real=0.8; kw...) =
    ScoreNote(nothing, pitch, duration_beats, dynamic; kw...)

function with(n::ScoreNote; instrument=n.instrument, midi=n.midi, duration_beats=n.duration_beats, dynamic=n.dynamic,
              profile=n.profile, morph=n.morph, vibrato=n.vibrato, bend=n.bend, glide=n.glide, legato=n.legato,
              lyric=n.lyric)
    return ScoreNote(instrument, Float64(midi), Float64(duration_beats), Float64(dynamic), profile, morph, vibrato,
                     bend, Float64(glide), legato, _lyric(lyric))
end

"Beat-domain phrase: `sequence = [(start_beat, ScoreNote), …]`; `switches` times in beats."
struct ScorePhrase <: AbstractScoreElement
    instrument::Instrument
    sequence::Vector{Tuple{Float64,ScoreNote}}
    volume::Float64
    pan::Union{Nothing,Float64}
    mono::Union{Nothing,Bool}
    bus::Union{Nothing,Symbol}
    vibrato::Union{Nothing,Vibrato}
    switches::Vector{Tuple{Float64,Symbol}}
    effects::Vector{AbstractEffect}
end

function ScorePhrase(inst::Instrument, seq::AbstractVector, volume::Real=1.0; pan=nothing, mono=nothing, bus=nothing,
                     vibrato=nothing, switches=[], effects=AbstractEffect[])
    s = Tuple{Float64,ScoreNote}[(Float64(t), n) for (t, n) in seq]
    return ScorePhrase(inst, s, Float64(volume), pan === nothing ? nothing : Float64(pan), mono, _sym(bus), _vib(vibrato),
                       Tuple{Float64,Symbol}[(Float64(a), Symbol(b)) for (a, b) in switches], AbstractEffect[effects...])
end

"Beat-domain composition. Modulation functions still receive seconds."
struct ScoreComposition <: AbstractScoreElement
    elements::Vector{Tuple{Float64,AbstractScoreElement}}
    modulations::Vector{Modulation}
    volume::Float64
end
ScoreComposition(e::AbstractVector, m::AbstractVector=Modulation[], v::Real=1.0) =
    ScoreComposition(Tuple{Float64,AbstractScoreElement}[(Float64(t), x) for (t, x) in e], Modulation[m...], Float64(v))
