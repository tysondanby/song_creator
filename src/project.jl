# src/project.jl
# The project file format shared by the GUI and Julia scripts.
#
# A project is a versioned, human-readable JSON document:
#   tempo/meter maps → instruments (library presets + overrides, or custom models)
#   → tracks (instrument, bus, pan, volume, mute/solo) → sections (named blocks of
#   clips; a clip is a list of notes for one track) → arrangement (sections placed on
#   the timeline) → mixer → mastering.
# Times inside sections/clips are in beats. Scripts can load a project, change it, and
# save it back; generator scripts can emit projects that open in the GUI.

const PROJECT_FORMAT = "synthengine-project"
const PROJECT_VERSION = 1

"""
    Project(doc::Dict)

A project document (the parsed JSON, as nested `Dict{String,Any}`/`Vector{Any}`).
Use the helper functions (`add_track!`, `add_section!`, `add_clip!`, `add_note!`,
`arrange!`) or edit `project.doc` directly; `save_project` writes it back.
"""
mutable struct Project
    doc::Dict{String,Any}
end

Base.getindex(p::Project, k::AbstractString) = p.doc[k]
Base.setindex!(p::Project, v, k::AbstractString) = (p.doc[k] = v)
project_dict(p::Project) = p.doc

"Create an empty project."
function new_project(; name::AbstractString="Untitled", bpm::Real=120, meter::Tuple=(4, 4), sample_rate::Integer=44100,
                     seed::Integer=1)
    return Project(Dict{String,Any}(
        "format" => PROJECT_FORMAT, "version" => PROJECT_VERSION, "name" => name,
        "sample_rate" => sample_rate, "seed" => seed,
        "tempo" => Any[Dict{String,Any}("beat" => 0.0, "bpm" => Float64(bpm), "ramp" => false)],
        "meter" => Any[Dict{String,Any}("bar" => 1, "num" => meter[1], "den" => meter[2])],
        "instruments" => Dict{String,Any}(),
        "tracks" => Any[],
        "sections" => Any[],
        "arrangement" => Any[],
        "mixer" => nothing,
        "master" => Dict{String,Any}("target_lufs" => -14.0, "ceiling_dbtp" => -1.0, "bits" => 24),
        "tuning" => Dict{String,Any}("system" => "equal", "a4" => 440.0, "root" => 0),
    ))
end

"Load a project from a JSON file (validates the format and upgrades old versions)."
function load_project(path::AbstractString)
    doc = JSON.parse(Base.read(path, String); dicttype=Dict{String,Any})
    return Project(_upgrade(doc))
end

"Parse a project from a JSON string."
parse_project(s::AbstractString) = Project(_upgrade(JSON.parse(s; dicttype=Dict{String,Any})))

function _upgrade(doc::AbstractDict)
    doc = Dict{String,Any}(doc)
    get(doc, "format", PROJECT_FORMAT) == PROJECT_FORMAT || throw(ArgumentError("Not a SynthEngine project"))
    v = get(doc, "version", 1)
    v > PROJECT_VERSION && @warn "Project version $v is newer than this engine supports ($PROJECT_VERSION)"
    for (k, dflt) in (("tempo", Any[Dict("beat" => 0.0, "bpm" => 120.0, "ramp" => false)]),
                      ("meter", Any[Dict("bar" => 1, "num" => 4, "den" => 4)]), ("instruments", Dict{String,Any}()),
                      ("tracks", Any[]), ("sections", Any[]), ("arrangement", Any[]), ("mixer", nothing),
                      ("master", Dict("target_lufs" => -14.0, "ceiling_dbtp" => -1.0, "bits" => 24)),
                      ("sample_rate", 44100), ("seed", 1), ("name", "Untitled"),
                      ("tuning", Dict("system" => "equal", "a4" => 440.0, "root" => 0)))
        haskey(doc, k) || (doc[k] = dflt)
    end
    doc["format"] = PROJECT_FORMAT
    doc["version"] = PROJECT_VERSION
    return doc
end

"Write a project to a JSON file (pretty-printed, stable key order for clean diffs)."
function save_project(p::Project, path::AbstractString)
    mkpath(dirname(abspath(path)))
    open(path, "w") do io
        JSON.json(io, _sorted(p.doc); pretty=2)
    end
    return path
end
project_json(p::Project) = JSON.json(_sorted(p.doc))

_sorted(x::AbstractDict) = (ks = sort(collect(keys(x)), by=string); JSON.Object{String,Any}(string(k) => _sorted(x[k]) for k in ks))
_sorted(x::AbstractVector) = Any[_sorted(v) for v in x]
_sorted(x) = x

_newid(prefix, existing) = (i = length(existing) + 1; while any(e -> get(e, "id", "") == "$prefix$i", existing); i += 1; end; "$prefix$i")

# ---------------------------------------------------------------------
# Editing helpers
# ---------------------------------------------------------------------
"""
    add_instrument!(project, id, preset; params=nothing, profiles=nothing, volume=1.0)

Register an instrument (a library preset with optional parameter/profile overrides).
"""
function add_instrument!(p::Project, id::AbstractString, preset_key::AbstractString; params=nothing, profiles=nothing,
                         volume::Real=1.0, name=nothing)
    d = Dict{String,Any}("preset" => preset_key, "volume" => Float64(volume))
    name !== nothing && (d["name"] = name)
    params !== nothing && (d["params"] = encode_value(params))
    profiles !== nothing && (d["profiles"] = encode_value(profiles))
    p.doc["instruments"][id] = d
    return id
end

"""
    add_track!(project; name, instrument, bus=nothing, pan=nothing, volume=1.0, mono=nothing) -> track id

Add a track. `instrument` is an instrument id in the project or a library preset key
(registered automatically).
"""
function add_track!(p::Project; name::AbstractString, instrument::AbstractString, bus=nothing, pan=nothing,
                    volume::Real=1.0, mono=nothing, vibrato=nothing, id=nothing)
    haskey(p.doc["instruments"], instrument) || add_instrument!(p, instrument, instrument)
    tid = id === nothing ? _newid("t", p.doc["tracks"]) : id
    push!(p.doc["tracks"], Dict{String,Any}("id" => tid, "name" => name, "instrument" => instrument,
        "bus" => bus === nothing ? nothing : string(bus), "pan" => pan, "volume" => Float64(volume),
        "mute" => false, "solo" => false, "mono" => mono, "vibrato" => vibrato === nothing ? nothing : encode_value(vibrato)))
    return tid
end

"Add a section (a named block of clips, `length` in beats) → section id."
function add_section!(p::Project; name::AbstractString, length::Real, id=nothing, color=nothing)
    sid = id === nothing ? _newid("s", p.doc["sections"]) : id
    push!(p.doc["sections"], Dict{String,Any}("id" => sid, "name" => name, "length" => Float64(length),
                                              "color" => color, "clips" => Any[]))
    return sid
end

_find(v, id) = (i = findfirst(e -> e["id"] == id, v); i === nothing ? throw(KeyError(id)) : v[i])
section(p::Project, id) = _find(p.doc["sections"], id)
track(p::Project, id) = _find(p.doc["tracks"], id)

"Add (or get) the clip for `track` in `section` → clip Dict."
function add_clip!(p::Project, section_id::AbstractString, track_id::AbstractString; start::Real=0.0, switches=[])
    s = section(p, section_id)
    for c in s["clips"]
        c["track"] == track_id && Float64(c["start"]) == Float64(start) && return c
    end
    c = Dict{String,Any}("track" => track_id, "start" => Float64(start), "notes" => Any[],
                         "switches" => Any[Any[Float64(a), string(b)] for (a, b) in switches])
    push!(s["clips"], c)
    return c
end

"""
    add_note!(clip, beat, pitch, duration, velocity=0.8; profile, vibrato, bend, glide, legato, morph, lyric)

Append a note to a clip (times in beats, relative to the clip start).
"""
function add_note!(clip::AbstractDict, beat::Real, pitch, duration::Real, velocity::Real=0.8; profile=nothing,
                   vibrato=nothing, bend=nothing, glide::Real=0.0, legato::Bool=false, morph=nothing, lyric=nothing)
    n = Dict{String,Any}("t" => Float64(beat), "p" => to_midi(pitch), "d" => Float64(duration), "v" => Float64(velocity))
    profile !== nothing && (n["profile"] = string(profile))
    vibrato !== nothing && (n["vibrato"] = encode_value(vibrato))
    bend !== nothing && !isempty(bend) && (n["bend"] = Any[Any[Float64(a), Float64(b)] for (a, b) in bend])
    glide != 0 && (n["glide"] = Float64(glide))
    legato && (n["legato"] = true)
    morph !== nothing && (n["morph"] = Any[Any[Float64(a), string(b)] for (a, b) in morph])
    lyric !== nothing && !isempty(lyric) && (n["lyric"] = string(lyric))
    push!(clip["notes"], n)
    return n
end

"Place a section on the timeline at `start` (beats)."
function arrange!(p::Project, section_id::AbstractString, start::Real; transpose::Real=0, volume::Real=1.0)
    push!(p.doc["arrangement"], Dict{String,Any}("section" => section_id, "start" => Float64(start),
                                                 "transpose" => Float64(transpose), "volume" => Float64(volume)))
    return p
end

"Append sections end-to-end after the current arrangement end."
function arrange_sequence!(p::Project, section_ids::AbstractVector)
    b = arrangement_end(p)
    for sid in section_ids
        arrange!(p, sid, b)
        b += Float64(section(p, sid)["length"])
    end
    return p
end

arrangement_end(p::Project) = isempty(p.doc["arrangement"]) ? 0.0 :
    maximum(Float64(e["start"]) + Float64(section(p, e["section"])["length"]) for e in p.doc["arrangement"])

# ---------------------------------------------------------------------
# Instruments ⇄ JSON
# ---------------------------------------------------------------------
const _INSTRUMENT_CACHE = Dict{UInt64,Instrument}()
const _INSTRUMENT_LOCK = ReentrantLock()

"""
Build (and cache, so identical definitions reuse the same object → render-cache hits)
an Instrument from a project instrument definition.
"""
function instrument_from_def(def::AbstractDict)
    key = hash(JSON.json(_sorted(def)))
    lock(_INSTRUMENT_LOCK) do
        get!(_INSTRUMENT_CACHE, key) do
            _build_instrument(def)
        end
    end
end

function _build_instrument(def::AbstractDict)
    vol = Float64(get(def, "volume", 1.0))
    params = decode_params(get(def, "params", nothing))
    profiles = get(def, "profiles", nothing)
    profs = profiles === nothing ? nothing : Dict{Symbol,Params}(Symbol(k) => decode_params(v) for (k, v) in profiles)
    effects = haskey(def, "effects") ? AbstractEffect[decode_value(e) for e in def["effects"]] : nothing
    if haskey(def, "preset") && def["preset"] !== nothing
        base = Instruments.preset(def["preset"])
        # profile overrides refine the preset's profile (keys not mentioned keep their values)
        profs = profs === nothing ? nothing :
                Dict{Symbol,Params}(k => merge_params(get(base.profiles, k, Params()), v) for (k, v) in profs)
        inst = with(base; name=get(def, "name", base.name), params=params, profiles=profs,
                    volume=base.volume * vol, effects=effects === nothing ? base.effects : effects)
        return inst
    end
    model = MODEL_NAMES[Symbol(decode_value(def["model"]))]()
    return Instrument(get(def, "name", "Custom"), model; params=something(params, Params()),
                      profiles=something(profs, Dict{Symbol,Params}()), volume=vol,
                      effects=something(effects, AbstractEffect[]), percussion=get(def, "percussion", false))
end

"Serialise an Instrument to a project definition (preset + overrides when possible)."
function instrument_def(inst::Instrument)
    inst.model isa LegacyModel && throw(ArgumentError("Legacy Oscillator instruments can't be saved in projects"))
    if !isempty(inst.preset) && haskey(Instruments.PRESETS, inst.preset)
        base = Instruments.PRESETS[inst.preset]
        d = Dict{String,Any}("preset" => inst.preset, "volume" => inst.volume / base.volume)
        inst.name != base.name && (d["name"] = inst.name)
        diff = Dict{Symbol,Any}(k => v for (k, v) in inst.params if !haskey(base.params, k) || base.params[k] != v)
        isempty(diff) || (d["params"] = encode_value(diff))
        pd = Dict{Symbol,Any}(k => v for (k, v) in inst.profiles if !haskey(base.profiles, k) || base.profiles[k] != v)
        isempty(pd) || (d["profiles"] = encode_value(pd))
        return d
    end
    return Dict{String,Any}("model" => encode_value(inst.model), "name" => inst.name, "volume" => inst.volume,
                            "params" => encode_value(inst.params), "profiles" => encode_value(inst.profiles),
                            "effects" => encode_value(inst.effects), "percussion" => inst.is_percussion)
end

# ---------------------------------------------------------------------
# Mixer / mastering ⇄ JSON
# ---------------------------------------------------------------------
function mixer_from_doc(x)
    x === nothing && return default_mixer()
    buses = Bus[]
    for b in x["buses"]
        push!(buses, Bus(Symbol(b["name"]); gain_db=get(b, "gain_db", 0.0), pan=get(b, "pan", 0.0),
                         effects=AbstractEffect[decode_value(e) for e in get(b, "effects", [])],
                         sends=Dict{Symbol,Float64}(Symbol(k) => Float64(v) for (k, v) in get(b, "sends", Dict())),
                         output=Symbol(get(b, "output", "master"))))
    end
    return Mixer(buses; master_effects=AbstractEffect[decode_value(e) for e in get(x, "master_effects", [])])
end

function mixer_to_doc(mx::Mixer)
    Dict{String,Any}("buses" => Any[Dict{String,Any}("name" => string(b.name), "gain_db" => b.gain_db, "pan" => b.pan,
                                                    "effects" => encode_value(b.effects),
                                                    "sends" => Dict{String,Any}(string(k) => v for (k, v) in b.sends),
                                                    "output" => string(b.output))
                                    for b in sort(collect(values(mx.buses)), by=b -> string(b.name))],
                     "master_effects" => encode_value(mx.master_effects))
end

mastering_from_doc(x) = x === nothing ? Mastering() :
    Mastering(target_lufs=get(x, "target_lufs", -14.0), ceiling_dbtp=get(x, "ceiling_dbtp", -1.0),
              bits=get(x, "bits", 24), normalize=get(x, "normalize", true), limit=get(x, "limit", true))

tempo_from_doc(p::Project) = TempoTrack([TempoChange(Float64(t["beat"]), Float64(t["bpm"]); ramp=get(t, "ramp", false))
                                         for t in p.doc["tempo"]])
"Song tuning from the project (`{\"system\": \"just\", \"a4\": 442, \"root\": 2}` or with `\"cents\"` for custom)."
tuning_from_doc(p::Project) = (t = get(p.doc, "tuning", nothing); t === nothing ? EQUAL :
    Tuning(Symbol(get(t, "system", "equal")); a4=get(t, "a4", 440.0), root=get(t, "root", 0), cents=get(t, "cents", nothing)))

meter_from_doc(p::Project) = Meter([MeterChange(Int(m["bar"]), Int(m["num"]), Int(m["den"])) for m in p.doc["meter"]])

# ---------------------------------------------------------------------
# Project → score
# ---------------------------------------------------------------------
function _score_note(n::AbstractDict, transpose::Real, drums::Bool)
    vib = get(n, "vibrato", nothing)
    morph = get(n, "morph", nothing)
    return ScoreNote(nothing, Float64(n["p"]) + (drums ? 0.0 : transpose), Float64(n["d"]), Float64(get(n, "v", 0.8));
                     profile=get(n, "profile", nothing) === nothing ? nothing : Symbol(n["profile"]),
                     morph=morph === nothing ? nothing : [(Float64(a), Symbol(b)) for (a, b) in morph],
                     vibrato=vib === nothing ? nothing : decode_value(vib),
                     bend=[(Float64(a), Float64(b)) for (a, b) in get(n, "bend", [])],
                     glide=Float64(get(n, "glide", 0.0)), legato=Bool(get(n, "legato", false)),
                     lyric=get(n, "lyric", nothing))
end

"""
    project_to_score(project; sections=nothing) -> (score, tempo, meter, mixer, mastering)

Convert a project to a beat-domain ScoreComposition (one ScorePhrase per placed clip),
honouring mute/solo, per-placement transposition and volume.
"""
function project_to_score(p::Project; only_sections=nothing, range=nothing)
    tracks = Dict(t["id"] => t for t in p.doc["tracks"])
    anysolo = any(t -> get(t, "solo", false), p.doc["tracks"])
    insts = Dict{String,Instrument}(k => instrument_from_def(v) for (k, v) in p.doc["instruments"])
    secs = Dict(s["id"] => s for s in p.doc["sections"])
    els = Tuple{Float64,AbstractScoreElement}[]
    for e in p.doc["arrangement"]
        only_sections !== nothing && !(e["section"] in only_sections) && continue
        s = secs[e["section"]]
        st = Float64(e["start"])
        if range !== nothing
            (st + Float64(s["length"]) <= range[1] || st >= range[2]) && continue
        end
        for c in s["clips"]
            t = tracks[c["track"]]
            (get(t, "mute", false) || (anysolo && !get(t, "solo", false))) && continue
            isempty(c["notes"]) && continue
            inst = insts[t["instrument"]]
            notes = [(Float64(n["t"]), _score_note(n, get(e, "transpose", 0.0), inst.is_percussion)) for n in c["notes"]]
            vib = get(t, "vibrato", nothing)
            ph = ScorePhrase(inst, notes, Float64(get(t, "volume", 1.0)) * Float64(get(e, "volume", 1.0));
                             pan=get(t, "pan", nothing), mono=get(t, "mono", nothing),
                             bus=get(t, "bus", nothing) === nothing ? nothing : Symbol(t["bus"]),
                             vibrato=vib === nothing ? nothing : decode_value(vib),
                             switches=[(Float64(a), Symbol(b)) for (a, b) in get(c, "switches", [])])
            push!(els, (st + Float64(c["start"]), ph))
        end
    end
    score = ScoreComposition(els, Modulation[], 1.0)
    return score, tempo_from_doc(p), meter_from_doc(p), mixer_from_doc(p.doc["mixer"]), mastering_from_doc(p.doc["master"])
end

"""
    render_project(project, filename=nothing; kwargs...) -> report or (L, R)

Render a project through its mixer and mastering. With a filename, writes a WAV and
returns the report; without, returns the mastered stereo buffers.
"""
function render_project(p::Project, filename::Union{Nothing,AbstractString}=nothing; threads::Bool=true, progress=nothing)
    score, tempo, _, mx, mst = project_to_score(p)
    song = translate(score, tempo)
    sr = Int(p.doc["sample_rate"])
    if filename !== nothing
        return compile_song(song, filename; sample_rate=sr, mixer=mx, mastering=mst, seed=Int(p.doc["seed"]), threads=threads,
                            tuning=tuning_from_doc(p), progress=progress)
    end
    stems = render_stems(song; sr=sr, seed=Int(p.doc["seed"]), threads=threads, tuning=tuning_from_doc(p), progress=progress)
    L, R = mix(stems, mx, sr)
    L, R, _ = master(L, R, sr, mst)
    return L, R
end

# ---------------------------------------------------------------------
# Score → project (lets generator scripts emit GUI projects)
# ---------------------------------------------------------------------
function _flatten_score!(out, el::ScoreComposition, start::Float64, vol::Float64)
    isempty(el.modulations) || @warn "Composition modulations (functions) can't be stored in a project; dropped"
    for (b, x) in el.elements
        _flatten_score!(out, x, start + b, vol * el.volume)
    end
    return out
end
_flatten_score!(out, ph::ScorePhrase, start::Float64, vol::Float64) = push!(out, (start, ph, vol))
_flatten_score!(out, n::ScoreNote, start::Float64, vol::Float64) =
    push!(out, (start, ScorePhrase(n.instrument, [(0.0, n)]), vol))

"""
    score_to_project(score, tempo; name="Imported", meter=Meter(4,4), mixer=nothing, section_name="Song")

Convert a ScoreComposition into a project: one track per (instrument, bus, pan), one
section containing every phrase as a clip, placed once on the timeline.
"""
function score_to_project(score::AbstractScoreElement, tempo::TempoTrack; name::AbstractString="Imported",
                          meter::Meter=Meter(4, 4), mixer::Union{Nothing,Mixer}=nothing, section_name::AbstractString="Song")
    p = new_project(name=name)
    p.doc["tempo"] = Any[Dict{String,Any}("beat" => c.beat, "bpm" => c.bpm, "ramp" => c.ramp) for c in tempo.changes]
    p.doc["meter"] = Any[Dict{String,Any}("bar" => m.bar, "num" => m.num, "den" => m.den) for m in meter.changes]
    mixer !== nothing && (p.doc["mixer"] = mixer_to_doc(mixer))
    phrases = _flatten_score!(Any[], score, 0.0, 1.0)
    isempty(phrases) && return p
    endb = 0.0
    inst_ids = Dict{UInt,String}()
    track_ids = Dict{Any,String}()
    for (st, ph, vol) in phrases
        for (b, n) in ph.sequence
            endb = max(endb, st + b + n.duration_beats)
        end
    end
    sid = add_section!(p; name=section_name, length=ceil(endb))
    for (st, ph, vol) in phrases
        inst = ph.instrument
        iid = get!(inst_ids, objectid(inst)) do
            base = isempty(inst.preset) ? lowercase(replace(inst.name, r"[^A-Za-z0-9]+" => "_")) : inst.preset
            id = base
            k = 2
            while haskey(p.doc["instruments"], id)
                id = "$(base)_$k"; k += 1
            end
            p.doc["instruments"][id] = instrument_def(inst)
            id
        end
        tkey = (iid, ph.bus, ph.pan, ph.mono, vol * ph.volume)
        tid = get!(track_ids, tkey) do
            add_track!(p; name=inst.name, instrument=iid, bus=ph.bus, pan=ph.pan, volume=vol * ph.volume, mono=ph.mono,
                       vibrato=ph.vibrato)
        end
        clip = add_clip!(p, sid, tid; start=st, switches=ph.switches)
        for (b, n) in ph.sequence
            add_note!(clip, b, n.midi, n.duration_beats, n.dynamic; profile=n.profile, vibrato=n.vibrato, bend=n.bend,
                      glide=n.glide, legato=n.legato, morph=n.morph, lyric=n.lyric)
        end
    end
    arrange!(p, sid, 0.0)
    return p
end
