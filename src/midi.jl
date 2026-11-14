# src/midi.jl
# Standard MIDI File (SMF) import/export, with General MIDI mappings to the library.

# ---------------------------------------------------------------------
# General MIDI mappings
# ---------------------------------------------------------------------
"GM program (0-based) → library preset."
function gm_program_preset(prog::Integer)
    prog in (4, 5) && return "electric_piano"
    prog == 6 && return "harpsichord"
    prog <= 7 && return "piano"
    8 <= prog <= 15 && return "bells"
    16 <= prog <= 23 && return "organ"
    prog in (24, 25) && return "acoustic_guitar"
    26 <= prog <= 28 && return "electric_guitar"
    29 <= prog <= 31 && return "distorted_guitar"
    prog in (38, 39) && return "synth_bass"
    32 <= prog <= 39 && return "electric_bass"
    prog in (40, 41, 44, 45, 48, 49, 50, 51) && return "violin"
    prog in (42, 43) && return "cello"
    52 <= prog <= 54 && return "soprano"
    prog == 57 && return "trombone"
    prog in (56, 59, 61, 62, 63) && return "trumpet"
    prog == 58 && return "tuba"
    prog == 60 && return "french_horn"
    64 <= prog <= 69 && return "saxophone"
    prog == 68 && return "oboe"
    prog == 70 && return "bassoon"
    prog == 71 && return "clarinet"
    72 <= prog <= 79 && return "flute"
    80 <= prog <= 87 && return "synth_lead"
    88 <= prog <= 103 && return "synth_pad"
    return "piano"
end

"GM program and articulation hints for a preset (for export)."
const PRESET_GM = Dict("piano" => 0, "electric_piano" => 4, "harpsichord" => 6, "french_horn" => 60, "oboe" => 68,
                       "bassoon" => 70, "bells" => 14, "organ" => 16, "acoustic_guitar" => 25, "electric_guitar" => 27,
                       "distorted_guitar" => 30, "electric_bass" => 33, "synth_bass" => 38, "violin" => 40, "cello" => 42,
                       "soprano" => 52, "alto" => 52, "tenor" => 52, "bass_voice" => 52, "trumpet" => 56, "trombone" => 57, "tuba" => 58,
                       "saxophone" => 65, "clarinet" => 71, "flute" => 73, "synth_lead" => 80, "synth_pad" => 88)

"GM drum note → (preset, profile)."
const GM_DRUMS = Dict{Int,Tuple{String,Union{Nothing,Symbol}}}(
    35 => ("kick_drum", nothing), 36 => ("kick_drum", nothing), 37 => ("snare_drum", :cross_stick),
    38 => ("snare_drum", nothing), 40 => ("snare_drum", :rimshot), 39 => ("clap", nothing),
    42 => ("hihat_closed", nothing), 44 => ("hihat_closed", :pedal), 46 => ("hihat_closed", :open),
    41 => ("tom_floor", nothing), 43 => ("tom_floor", nothing), 45 => ("tom_mid", nothing), 47 => ("tom_mid", nothing),
    48 => ("tom_high", nothing), 50 => ("tom_high", nothing), 49 => ("crash_cymbal", nothing), 57 => ("crash_cymbal", nothing),
    51 => ("ride_cymbal", nothing), 59 => ("ride_cymbal", nothing), 53 => ("ride_cymbal", :bell),
    52 => ("china_cymbal", nothing), 55 => ("splash_cymbal", nothing), 54 => ("tambourine", nothing),
    56 => ("cowbell", nothing), 69 => ("shaker", nothing), 70 => ("shaker", nothing), 82 => ("shaker", nothing),
)

"Preferred GM drum note for (preset, profile) on export."
function gm_drum_note(preset::AbstractString, profile)
    preset == "rimshot" && return 40
    preset == "hihat_open" && return 46
    for (k, (p, pr)) in sort(collect(GM_DRUMS), by=first)
        p == preset && pr == profile && return k
    end
    for (k, (p, _)) in sort(collect(GM_DRUMS), by=first)
        p == preset && return k
    end
    return 38
end

# ---------------------------------------------------------------------
# Low-level SMF reading
# ---------------------------------------------------------------------
function _read_vlq(io)
    v = 0
    while true
        b = Base.read(io, UInt8)
        v = (v << 7) | (b & 0x7f)
        b & 0x80 == 0 && return v
    end
end

function _write_vlq(io, v::Integer)
    bytes = UInt8[v & 0x7f]
    v >>= 7
    while v > 0
        pushfirst!(bytes, 0x80 | (v & 0x7f))
        v >>= 7
    end
    Base.write(io, bytes)
end

struct MidiEvent
    tick::Int
    kind::Symbol        # :on, :off, :program, :bend, :tempo, :timesig, :name
    channel::Int
    a::Int
    b::Int
    text::String
end

function _read_track(data::Vector{UInt8})
    io = IOBuffer(data)
    tick = 0
    status = 0x00
    evs = MidiEvent[]
    while !eof(io)
        tick += _read_vlq(io)
        b = Base.read(io, UInt8)
        if b == 0xff
            typ = Base.read(io, UInt8)
            len = _read_vlq(io)
            payload = Base.read(io, len)
            if typ == 0x51 && len == 3
                us = (Int(payload[1]) << 16) | (Int(payload[2]) << 8) | Int(payload[3])
                push!(evs, MidiEvent(tick, :tempo, 0, us, 0, ""))
            elseif typ == 0x58 && len >= 2
                push!(evs, MidiEvent(tick, :timesig, 0, payload[1], 2^Int(payload[2]), ""))
            elseif typ == 0x03
                push!(evs, MidiEvent(tick, :name, 0, 0, 0, String(copy(payload))))
            elseif typ == 0x05
                push!(evs, MidiEvent(tick, :lyric, 0, 0, 0, String(copy(payload))))
            elseif typ == 0x2f
                break
            end
            continue
        elseif b == 0xf0 || b == 0xf7
            len = _read_vlq(io)
            skip(io, len)
            continue
        end
        if b & 0x80 != 0
            status = b
            d1 = Base.read(io, UInt8)
        else
            d1 = b
        end
        hi = status & 0xf0
        ch = Int(status & 0x0f)
        if hi in (0x80, 0x90, 0xa0, 0xb0, 0xe0)
            d2 = Base.read(io, UInt8)
            if hi == 0x90 && d2 > 0
                push!(evs, MidiEvent(tick, :on, ch, d1, d2, ""))
            elseif hi == 0x80 || (hi == 0x90 && d2 == 0)
                push!(evs, MidiEvent(tick, :off, ch, d1, 0, ""))
            elseif hi == 0xe0
                push!(evs, MidiEvent(tick, :bend, ch, (Int(d2) << 7 | Int(d1)) - 8192, 0, ""))
            end
        elseif hi in (0xc0, 0xd0)
            hi == 0xc0 && push!(evs, MidiEvent(tick, :program, ch, d1, 0, ""))
        end
    end
    return evs
end

"""
    read_midi(path; drums_channel=10) -> (score::ScoreComposition, tempo::TempoTrack, meter::Meter)

Import a Standard MIDI File. Tempo and time-signature maps are preserved; every
(track, channel) becomes a phrase on the GM-mapped library instrument (channel 10 drum
notes map to the kit, with articulations such as rimshot/open hi-hat as profiles).
Pitch-bend events become per-note bends.
"""
function read_midi(path::AbstractString; drums_channel::Integer=10)
    data = Base.read(path)
    io = IOBuffer(data)
    String(Base.read(io, 4)) == "MThd" || throw(ArgumentError("Not a MIDI file"))
    hlen = ntoh(Base.read(io, UInt32))
    fmt = Int(ntoh(Base.read(io, UInt16)))
    ntrk = Int(ntoh(Base.read(io, UInt16)))
    div = Int(ntoh(Base.read(io, UInt16)))
    skip(io, hlen - 6)
    div & 0x8000 != 0 && throw(ArgumentError("SMPTE time division is not supported"))
    ppq = div
    tracks = Vector{Vector{MidiEvent}}()
    names = String[]
    while !eof(io) && length(tracks) < ntrk
        id = String(Base.read(io, 4))
        len = Int(ntoh(Base.read(io, UInt32)))
        chunk = Base.read(io, len)
        id == "MTrk" || continue
        evs = _read_track(chunk)
        push!(tracks, evs)
        nm = findfirst(e -> e.kind == :name, evs)
        push!(names, nm === nothing ? "Track $(length(tracks))" : evs[nm].text)
    end
    # tempo / meter maps (from any track)
    changes = TempoChange[]
    meters = MeterChange[]
    allmeta = sort([e for t in tracks for e in t if e.kind in (:tempo, :timesig)], by=e -> e.tick)
    for e in allmeta
        if e.kind == :tempo
            push!(changes, TempoChange(e.tick / ppq, 60e6 / e.a))
        end
    end
    tempo = TempoTrack(isempty(changes) ? [TempoChange(0.0, 120.0)] : changes)
    # meter changes → bars (walk the bar grid)
    ts = [(e.tick / ppq, e.a, e.b) for e in allmeta if e.kind == :timesig]
    if isempty(ts)
        meter = Meter(4, 4)
    else
        bar = 1; pos = 0.0; cur = (4, 4)
        for (beat, num, den) in ts
            while pos + bar_beats(cur...) <= beat + 1e-6
                pos += bar_beats(cur...); bar += 1
            end
            push!(meters, MeterChange(bar, num, den))
            cur = (num, den)
        end
        meter = Meter(meters)
    end
    els = Tuple{Float64,AbstractScoreElement}[]
    for (ti, evs) in enumerate(tracks)
        program = Dict{Int,Int}()
        bendv = Dict{Int,Float64}()
        open_notes = Dict{Tuple{Int,Int},Vector{Tuple{Float64,Int,Float64,Any}}}()
        notes = Dict{Tuple{Int,String,Any},Vector{Tuple{Float64,ScoreNote}}}()
        # lyric meta events attach to the note that starts on the same tick (karaoke convention)
        lyrics = Dict(e.tick => strip(e.text) for e in evs if e.kind == :lyric && !isempty(strip(e.text)))
        for e in evs
            beat = e.tick / ppq
            if e.kind == :program
                program[e.channel] = e.a
            elseif e.kind == :bend
                bendv[e.channel] = e.a / 8192 * 2.0          # ±2 semitones
            elseif e.kind == :on
                push!(get!(open_notes, (e.channel, e.a), Tuple{Float64,Int,Float64,Any}[]),
                      (beat, e.b, get(bendv, e.channel, 0.0), pop!(lyrics, e.tick, nothing)))
            elseif e.kind == :off
                stack = get(open_notes, (e.channel, e.a), nothing)
                (stack === nothing || isempty(stack)) && continue
                st, vel, bnd, lyr = popfirst!(stack)
                dur = max(beat - st, 1 / 64)
                if e.channel + 1 == drums_channel
                    pr, prof = get(GM_DRUMS, e.a, ("snare_drum", nothing))
                    sn = ScoreNote(nothing, 0.0, dur, vel / 127; profile=prof)
                    push!(get!(notes, (e.channel, pr, nothing), Tuple{Float64,ScoreNote}[]), (st, sn))
                else
                    pr = gm_program_preset(get(program, e.channel, 0))
                    sn = ScoreNote(nothing, e.a + bnd, dur, vel / 127; lyric=lyr)
                    push!(get!(notes, (e.channel, pr, nothing), Tuple{Float64,ScoreNote}[]), (st, sn))
                end
            end
        end
        for ((ch, pr, _), seq) in sort(collect(notes), by=x -> (x[1][1], x[1][2]))
            sort!(seq, by=first)
            inst = Instruments.preset(pr)
            push!(els, (0.0, ScorePhrase(inst, seq; mono=inst.is_percussion ? nothing : false)))
        end
    end
    return ScoreComposition(els, Modulation[], 1.0), tempo, meter
end

# ---------------------------------------------------------------------
# Writing
# ---------------------------------------------------------------------
function _track_chunk(events::Vector{Tuple{Int,Vector{UInt8}}})
    sort!(events, by=first, alg=Base.Sort.DEFAULT_STABLE)
    io = IOBuffer()
    last = 0
    for (tick, bytes) in events
        _write_vlq(io, tick - last)
        Base.write(io, bytes)
        last = tick
    end
    _write_vlq(io, 0)
    Base.write(io, UInt8[0xff, 0x2f, 0x00])
    return take!(io)
end

_meta(typ::UInt8, payload::Vector{UInt8}) = (io = IOBuffer(); Base.write(io, 0xff, typ); _write_vlq(io, length(payload)); Base.write(io, payload); take!(io))

"""
    write_midi(path, score, tempo; meter=Meter(4,4), ppq=480)

Export a ScoreComposition as a type-1 Standard MIDI File: a conductor track (tempo map
— ramps approximated in 1/8-beat steps — and meters), then one track per instrument
(GM program; drums on channel 10). Microtonal pitches and bends become pitch-bend events.
"""
function write_midi(path::AbstractString, score::AbstractScoreElement, tempo::TempoTrack; meter::Meter=Meter(4, 4),
                    ppq::Integer=480)
    phrases = _flatten_score!(Any[], score, 0.0, 1.0)
    tk(b) = round(Int, b * ppq)
    # conductor track
    cond = Tuple{Int,Vector{UInt8}}[]
    tc = tempo.changes
    for (i, c) in enumerate(tc)
        if i < length(tc) && tc[i + 1].ramp
            b = c.beat
            while b < tc[i + 1].beat - 1e-9
                us = round(Int, 60e6 / bpm_at(b, tempo))
                push!(cond, (tk(b), _meta(0x51, UInt8[(us >> 16) & 0xff, (us >> 8) & 0xff, us & 0xff])))
                b += 0.125
            end
        else
            us = round(Int, 60e6 / c.bpm)
            push!(cond, (tk(c.beat), _meta(0x51, UInt8[(us >> 16) & 0xff, (us >> 8) & 0xff, us & 0xff])))
        end
    end
    for m in meter.changes
        push!(cond, (tk(barbeat(meter, m.bar)), _meta(0x58, UInt8[m.num, round(Int, log2(m.den)), 24, 8])))
    end
    chunks = [_track_chunk(cond)]
    # group phrases by instrument
    groups = Dict{UInt,Vector{Any}}()
    order = UInt[]
    for x in phrases
        id = objectid(x[2].instrument)
        haskey(groups, id) || push!(order, id)
        push!(get!(groups, id, Any[]), x)
    end
    ch_next = 0
    for id in order
        grp = groups[id]
        inst = grp[1][2].instrument
        drums = inst.is_percussion
        ch = drums ? 9 : ch_next
        if !drums
            ch_next += 1
            ch_next == 9 && (ch_next += 1)
            ch_next > 15 && (ch_next = 0)
        end
        evs = Tuple{Int,Vector{UInt8}}[]
        push!(evs, (0, _meta(0x03, Vector{UInt8}(codeunits(inst.name)))))
        drums || push!(evs, (0, UInt8[0xc0 | ch, get(PRESET_GM, inst.preset, 0)]))
        for (st, ph, vol) in grp
            for (b, n) in ph.sequence
                key = drums ? gm_drum_note(inst.preset, n.profile) : round(Int, n.midi)
                vel = clamp(round(Int, n.dynamic * vol * ph.volume * 127), 1, 127)
                t0 = tk(st + b)
                t1 = max(t0 + 1, tk(st + b + n.duration_beats))
                if !drums
                    frac = n.midi - key
                    bendv = clamp(round(Int, 8192 + frac / 2 * 8192), 0, 16383)
                    push!(evs, (t0, UInt8[0xe0 | ch, bendv & 0x7f, (bendv >> 7) & 0x7f]))
                end
                n.lyric !== nothing && push!(evs, (t0, _meta(0x05, Vector{UInt8}(codeunits(n.lyric)))))
                push!(evs, (t0, UInt8[0x90 | ch, clamp(key, 0, 127), vel]))
                push!(evs, (t1, UInt8[0x80 | ch, clamp(key, 0, 127), 0]))
            end
        end
        push!(chunks, _track_chunk(evs))
    end
    mkpath(dirname(abspath(path)))
    open(path, "w") do io
        Base.write(io, b"MThd", hton(UInt32(6)), hton(UInt16(1)), hton(UInt16(length(chunks))), hton(UInt16(ppq)))
        for c in chunks
            Base.write(io, b"MTrk", hton(UInt32(length(c))), c)
        end
    end
    return path
end

"Import a MIDI file as a Project (for the GUI)."
function midi_to_project(path::AbstractString; name=splitext(basename(path))[1])
    score, tempo, meter = read_midi(path)
    return score_to_project(score, tempo; name=name, meter=meter)
end

"Export a Project as a MIDI file."
function project_to_midi(p::Project, path::AbstractString)
    score, tempo, meter, _, _ = project_to_score(p)
    return write_midi(path, score, tempo; meter=meter)
end
