# src/timing.jl
# Tempo maps (with accelerando/ritardando ramps), meters and bar:beat positions,
# score → seconds translation, and rhythm helpers (triplets, swing, humanize).

"Triplet-eighth offsets within a beat (1/3 and 2/3), as used by the 7/4 examples."
const T1 = 1 / 3
const T2 = 2 / 3

"""
    TempoChange(beat, bpm; ramp=false)

Tempo `bpm` from `beat` on. With `ramp=true` the tempo glides linearly (per beat) from
the previous change's bpm to this one, arriving exactly at `beat` (accelerando/ritardando).
"""
struct TempoChange
    beat::Float64
    bpm::Float64
    ramp::Bool
end
TempoChange(beat::Real, bpm::Real; ramp::Bool=false) = TempoChange(Float64(beat), Float64(bpm), ramp)

"Tempo map. Before the first change the tempo is 120 BPM (or the first change's tempo if it starts at beat 0)."
struct TempoTrack
    changes::Vector{TempoChange}
    function TempoTrack(changes::AbstractVector{TempoChange})
        c = sort(collect(changes), by=x -> x.beat)
        if isempty(c) || c[1].beat > 0
            pushfirst!(c, TempoChange(0.0, isempty(c) ? 120.0 : 120.0, false))
        end
        return new(c)
    end
end
TempoTrack(bpm::Real) = TempoTrack([TempoChange(0.0, bpm)])

"Seconds elapsed over `Δ` beats starting at tempo `a` and changing by `k` BPM per beat."
@inline function _seg_seconds(a::Float64, k::Float64, Δ::Float64)
    abs(k) < 1e-12 && return 60.0 * Δ / a
    return 60.0 / k * log((a + k * Δ) / a)
end

"Tempo (BPM) at a beat."
function bpm_at(beat::Real, track::TempoTrack)
    c = track.changes
    i = searchsortedlast(c, beat; by=x -> x isa TempoChange ? x.beat : x)
    i = max(i, 1)
    if i < length(c) && c[i + 1].ramp
        k = (c[i + 1].bpm - c[i].bpm) / (c[i + 1].beat - c[i].beat)
        return c[i].bpm + k * (beat - c[i].beat)
    end
    return c[i].bpm
end

"Absolute time (s) of a beat position under a tempo map (ramps integrated exactly)."
function beat_to_sec(target_beat::Real, track::TempoTrack)
    c = track.changes
    target = Float64(target_beat)
    sec = 0.0
    for i in eachindex(c)
        b0 = c[i].beat
        b0 >= target && break
        b1 = i < length(c) ? c[i + 1].beat : Inf
        Δ = min(target, b1) - b0
        k = (i < length(c) && c[i + 1].ramp) ? (c[i + 1].bpm - c[i].bpm) / (b1 - b0) : 0.0
        sec += _seg_seconds(c[i].bpm, k, Δ)
    end
    target < 0 && (sec = target * 60 / c[1].bpm)
    return sec
end

"Inverse of `beat_to_sec`: the beat position at time `sec`."
function sec_to_beat(sec::Real, track::TempoTrack)
    c = track.changes
    t = Float64(sec)
    t <= 0 && return t * c[1].bpm / 60
    acc = 0.0
    for i in eachindex(c)
        b0 = c[i].beat
        b1 = i < length(c) ? c[i + 1].beat : Inf
        k = (i < length(c) && c[i + 1].ramp) ? (c[i + 1].bpm - c[i].bpm) / (b1 - b0) : 0.0
        seg = isfinite(b1) ? _seg_seconds(c[i].bpm, k, b1 - b0) : Inf
        if acc + seg >= t
            τ = t - acc
            a = c[i].bpm
            return abs(k) < 1e-12 ? b0 + τ * a / 60 : b0 + a / k * (exp(k * τ / 60) - 1)
        end
        acc += seg
    end
    return c[end].beat
end

# ---------------------------------------------------------------------
# Meters and bar:beat positions
# ---------------------------------------------------------------------
"Time signature `num/den` starting at (1-based) `bar`."
struct MeterChange
    bar::Int
    num::Int
    den::Int
end

"""
    Meter(num, den)  /  Meter([MeterChange(1, 7, 4), MeterChange(9, 5, 4), …])

A meter map. Beats on the score timeline are quarter notes, so a 7/4 bar is 7 beats,
a 6/8 bar is 3 beats, a 5/4 bar is 5 beats.
"""
struct Meter
    changes::Vector{MeterChange}
    function Meter(ch::AbstractVector{MeterChange})
        c = sort(collect(ch), by=x -> x.bar)
        (isempty(c) || c[1].bar > 1) && pushfirst!(c, MeterChange(1, 4, 4))
        return new(c)
    end
end
Meter(num::Integer, den::Integer) = Meter([MeterChange(1, num, den)])

"Length of one bar in (quarter-note) beats."
bar_beats(num::Integer, den::Integer) = num * 4 / den
bar_beats(m::MeterChange) = bar_beats(m.num, m.den)

"The meter in force at a (1-based) bar."
function meter_at(meter::Meter, bar::Integer)
    i = searchsortedlast([c.bar for c in meter.changes], bar)
    return meter.changes[max(i, 1)]
end

"""
    barbeat(meter, bar, beat=1) -> beat position

Score position of bar `bar` (1-based), beat `beat` (1-based, counted in the meter's
denominator — eighths in 7/8; fractional allowed: 2.5 is the "and" of 2).
"""
function barbeat(meter::Meter, bar::Real, beat::Real=1)
    pos = 0.0
    b = 1
    ch = meter.changes
    ci = 1
    while b < floor(Int, bar)
        while ci < length(ch) && ch[ci + 1].bar <= b
            ci += 1
        end
        pos += bar_beats(ch[ci])
        b += 1
    end
    m = meter_at(meter, floor(Int, bar))
    frac_bar = bar - floor(bar)
    return pos + frac_bar * bar_beats(m) + (beat - 1) * 4 / m.den
end

"Inverse of `barbeat`: `(bar, beat)` (both 1-based) of a score position."
function position_of(meter::Meter, pos::Real)
    p = 0.0
    bar = 1
    while true
        m = meter_at(meter, bar)
        len = bar_beats(m)
        if pos < p + len - 1e-9
            return (bar, 1 + (pos - p) * m.den / 4)
        end
        p += len
        bar += 1
    end
end

"Total beats spanned by `nbars` bars starting at bar `from` (handles meter changes)."
bars_to_beats(meter::Meter, nbars::Integer; from::Integer=1) = barbeat(meter, from + nbars) - barbeat(meter, from)

"""
    sequence_sections(parts) -> (ScoreComposition, end_beat)

Lay score elements end to end: `parts = [(element, length_beats), …]`.
"""
function sequence_sections(parts::AbstractVector)
    els = Tuple{Float64,AbstractScoreElement}[]
    b = 0.0
    for (el, len) in parts
        push!(els, (b, el))
        b += Float64(len)
    end
    return ScoreComposition(els, Modulation[], 1.0), b
end

# ---------------------------------------------------------------------
# Score → seconds
# ---------------------------------------------------------------------
"Convert beat-domain breakpoints `[(beat, v), …]` (relative to `start`) to seconds."
_beats_to_secs(points, track, start) =
    [(beat_to_sec(start + p[1], track) - beat_to_sec(start, track), p[2]) for p in points]

"""
    translate(score, tempo_track, start_beat=0) -> time-domain element

Convert ScoreNote/ScorePhrase/ScoreComposition (beats) to Note/Phrase/Composition
(seconds) under a tempo map. Expression timing (bends, morphs, glides, vibrato
delay/fade/sync) is converted too.
"""
function translate(note::ScoreNote, track::TempoTrack, start_beat::Float64)
    s0 = beat_to_sec(start_beat, track)
    dur = beat_to_sec(start_beat + note.duration_beats, track) - s0
    spb = 60.0 / bpm_at(start_beat, track)
    vib = note.vibrato === nothing ? nothing : synced(beats_to_seconds(note.vibrato, spb), bpm_at(start_beat, track))
    bend = Bend(_beats_to_secs(note.bend, track, start_beat))
    morph = note.morph === nothing ? nothing : Morph(_beats_to_secs(note.morph, track, start_beat))
    glide = beat_to_sec(start_beat + note.glide, track) - s0
    return Note(note.instrument, note.midi, dur, note.dynamic, note.profile, morph, vib, bend, glide, note.legato, note.lyric)
end

function translate(phrase::ScorePhrase, track::TempoTrack, phrase_start_beat::Float64)
    p0 = beat_to_sec(phrase_start_beat, track)
    seq = Tuple{Float64,Note}[]
    for (nb, note) in phrase.sequence
        ab = phrase_start_beat + nb
        push!(seq, (beat_to_sec(ab, track) - p0, translate(note, track, ab)))
    end
    sw = Tuple{Float64,Symbol}[(beat_to_sec(phrase_start_beat + b, track) - p0, s) for (b, s) in phrase.switches]
    vib = phrase.vibrato === nothing ? nothing :
          synced(beats_to_seconds(phrase.vibrato, 60 / bpm_at(phrase_start_beat, track)), bpm_at(phrase_start_beat, track))
    return Phrase(phrase.instrument, seq, phrase.volume, phrase.pan, phrase.mono, phrase.bus, vib, sw, phrase.effects)
end

function translate(comp::ScoreComposition, track::TempoTrack, comp_start_beat::Float64=0.0)
    c0 = beat_to_sec(comp_start_beat, track)
    els = Tuple{Float64,AbstractMusicalElement}[]
    for (eb, el) in comp.elements
        ab = comp_start_beat + eb
        push!(els, (beat_to_sec(ab, track) - c0, translate(el, track, ab)))
    end
    return Composition(els, comp.modulations, comp.volume)
end
translate(x::AbstractScoreElement, track::TempoTrack, start::Real) = translate(x, track, Float64(start))

# ---------------------------------------------------------------------
# Swing and humanization (seeded, reproducible)
# ---------------------------------------------------------------------
_retime(seq::Vector{Tuple{Float64,T}}, f) where {T} = Tuple{Float64,T}[(f(t, n), n) for (t, n) in seq]

"""
    swing(phrase; amount=0.15, grid=0.5, style=:classic)

Delay off-beat notes. `:classic` moves notes on the second half of each `2·grid` span
later by `amount·grid` (0.33 ≈ triplet swing). `:sine` is the examples' micro-swing:
offset `amount·sin(π·frac(t))` (downbeats unchanged, off-beats dragged most).
"""
function swing(phrase::Union{ScorePhrase,Phrase}; amount::Real=0.15, grid::Real=0.5, style::Symbol=:classic)
    f = if style == :classic
        (t, n) -> begin
            r = mod(t, 2grid)
            abs(r - grid) < 1e-6 ? t + amount * grid : t
        end
    else
        (t, n) -> t + amount * sin(π * mod(t, 1.0))
    end
    return _with_seq(phrase, _retime(phrase.sequence, f))
end

"""
    humanize(phrase; timing=0.01, velocity=0.05, seed=1)

Seeded random timing offsets (Gaussian, std `timing` in the phrase's time unit — beats
for ScorePhrase, seconds for Phrase) and velocity variation (std `velocity`).
"""
function humanize(phrase::Union{ScorePhrase,Phrase}; timing::Real=0.01, velocity::Real=0.05, seed::Integer=1)
    rng = Xoshiro(seed)
    seq = similar(phrase.sequence)
    for (i, (t, n)) in enumerate(phrase.sequence)
        nt = max(0.0, t + timing * randn(rng))
        nv = clamp(n.dynamic * (1 + velocity * randn(rng)), 0.01, 1.0)
        seq[i] = (nt, with(n; dynamic=nv))
    end
    return _with_seq(phrase, seq)
end

_with_seq(p::ScorePhrase, seq) = ScorePhrase(p.instrument, seq, p.volume, p.pan, p.mono, p.bus, p.vibrato, p.switches, p.effects)
_with_seq(p::Phrase, seq) = Phrase(p.instrument, seq, p.volume, p.pan, p.mono, p.bus, p.vibrato, p.switches, p.effects)
