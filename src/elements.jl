# src/elements.jl
# Musical "elements" (rhythm, phrase, harmony, variation, connective, chorus, verse, song):
# self-describing JSON documents that compile to a `Project` and render with the engine.
# See docs/ELEMENTS.md. An element is a plain `Dict{String,Any}` (parsed JSON).
#
# A *library* resolves references: any `AbstractDict` id → element, or a function `id -> element|nothing`.

const ELEMENT_FORMAT = "synthengine-element"
const ELEMENT_VERSION = 1
const ELEMENT_KINDS = ("rhythm", "phrase", "harmony", "variation", "connective", "chorus", "verse", "song")
const KIND_DIRS = Dict("rhythm" => "rhythms", "phrase" => "phrases", "harmony" => "harmonies",
                       "variation" => "variations", "connective" => "connectives", "chorus" => "choruses",
                       "verse" => "verses", "song" => "songs")
const MAX_ELEMENT_NOTES = 2000
const MAX_REF_DEPTH = 6

# ---------------------------------------------------------------------
# Library & helpers
# ---------------------------------------------------------------------
_lib_get(lib::AbstractDict, id) = get(lib, id, nothing)
_lib_get(lib::Function, id) = lib(id)
_lib_get(::Nothing, id) = nothing

# embedded copies and their hashes don't change what an element *is*
_strip_embedded(x::AbstractDict) = Dict{String,Any}(string(k) => _strip_embedded(v) for (k, v) in x if k ∉ ("embedded", "content_hash"))
_strip_embedded(x::AbstractVector) = Any[_strip_embedded(v) for v in x]
_strip_embedded(x) = x

"Stable 64-bit FNV-1a hash (hex) of an element's `body` (stable across Julia versions)."
function content_hash(el::AbstractDict)
    h = 0xcbf29ce484222325
    for b in codeunits(JSON.json(_sorted(_strip_embedded(get(el, "body", Dict())))))
        h = (h ⊻ b) * 0x00000100000001b3
    end
    return string(h; base=16, pad=16)
end

function _levenshtein(a::AbstractString, b::AbstractString)
    a, b = collect(a), collect(b)
    prev = collect(0:length(b))
    for i in 1:length(a)
        cur = [i; zeros(Int, length(b))]
        for j in 1:length(b)
            cur[j+1] = min(prev[j+1] + 1, cur[j] + 1, prev[j] + (a[i] == b[j] ? 0 : 1))
        end
        prev = cur
    end
    return prev[end]
end

"Valid preset keys closest to `key`."
function nearest_presets(key::AbstractString; n::Int=3)
    ks = sort(collect(keys(Instruments.PRESETS)); by=k -> _levenshtein(lowercase(key), k))
    return ks[1:min(n, length(ks))]
end

is_preset(key) = key isa AbstractString && haskey(Instruments.PRESETS, key)
_is_percussion(key) = is_preset(key) && Instruments.PRESETS[key].is_percussion

_nowstamp() = string(Dates.format(Dates.now(Dates.UTC), "yyyy-mm-ddTHH:MM:SS"), "Z")
new_element_id(kind::AbstractString) = string(kind, "-", string(rand(UInt32); base=16, pad=8)[1:4])

default_timing(; bpm=120.0, num=4, den=4, length_beats=nothing) =
    Dict{String,Any}("tempo" => Any[Dict{String,Any}("beat" => 0.0, "bpm" => Float64(bpm), "ramp" => false)],
                     "meter" => Any[Dict{String,Any}("bar" => 1, "num" => num, "den" => den)],
                     "length_beats" => length_beats)

"""
    new_element(kind; name, id, body, timing, key, style_prompt, context) -> Dict

Build an element with the standard envelope.
"""
function new_element(kind::AbstractString; name="Untitled", id=nothing, body=Dict{String,Any}(), timing=default_timing(),
                     key=nothing, style_prompt="", context=Any[], generated_by=Dict{String,Any}())
    return Dict{String,Any}("format" => ELEMENT_FORMAT, "version" => ELEMENT_VERSION, "kind" => kind,
                            "id" => id === nothing ? new_element_id(kind) : id, "name" => name, "created" => _nowstamp(),
                            "style_prompt" => style_prompt, "generated_by" => generated_by, "context" => context,
                            "timing" => timing, "key" => key, "body" => body)
end

# ---------------------------------------------------------------------
# Note groups (the raw note lists inside one element's body, without following refs)
# ---------------------------------------------------------------------
"(label, instrument, notes) triples for the notes directly stored in `el`."
function note_groups(el::AbstractDict)
    kind, body = get(el, "kind", ""), get(el, "body", Dict())
    out = Tuple{String,Any,Vector}[]
    add(label, inst, notes) = notes isa AbstractVector && push!(out, (label, inst, notes))
    if kind == "rhythm"
        for (i, l) in enumerate(get(body, "lanes", []))
            add("lanes[$i]", get(l, "instrument", nothing), get(l, "hits", []))
        end
    elseif kind == "phrase"
        add("notes", get(body, "instrument", nothing), get(body, "notes", []))
    elseif kind == "harmony"
        for (i, v) in enumerate(get(body, "voices", []))
            add("voices[$i]", get(v, "instrument", nothing), get(v, "notes", []))
        end
    elseif kind == "variation"
        res = get(body, "result", nothing)
        res isa AbstractDict && append!(out, note_groups(Dict("kind" => get(body, "result_kind", "phrase"), "body" => res)))
    elseif kind in ("connective", "chorus", "verse")
        for (i, t) in enumerate(get(body, "tracks", []))
            add("tracks[$i]", get(t, "instrument", nothing), get(t, "notes", []))
        end
    end
    return out
end

# ---------------------------------------------------------------------
# Validation & repair
# ---------------------------------------------------------------------
_num(x) = x isa Real && isfinite(x)
function _pitch_ok(p)
    p isa Real && return isfinite(p) && 0 <= p <= 127
    p isa Union{AbstractString,Symbol} || return false
    try
        m = to_midi(p)
        return 0 <= m <= 127
    catch
        return false
    end
end

"Beat length of an element (declared `timing.length_beats`, else the end of its last note)."
function element_length(el::AbstractDict)
    l = get(get(el, "timing", Dict()), "length_beats", nothing)
    _num(l) && l > 0 && return Float64(l)
    e = 0.0
    for (_, _, notes) in note_groups(el), n in notes
        n isa AbstractDict && _num(get(n, "t", nothing)) && _num(get(n, "d", nothing)) && (e = max(e, n["t"] + n["d"]))
    end
    return e
end

"""
    validate_element(el, lib=nothing) -> (ok::Bool, errors::Vector{String}, warnings::Vector{String})
"""
function validate_element(el::AbstractDict, lib=nothing; _visiting=String[], _depth=0)
    errs, warns = String[], String[]
    err(s) = push!(errs, s)
    get(el, "format", nothing) == ELEMENT_FORMAT || err("format must be \"$ELEMENT_FORMAT\"")
    kind = get(el, "kind", nothing)
    kind in ELEMENT_KINDS || (err("unknown kind $(repr(kind)); expected one of $(join(ELEMENT_KINDS, ", "))"); return (false, errs, warns))
    for f in ("id", "name", "timing", "body")
        haskey(el, f) || err("missing field \"$f\"")
    end
    (get(el, "body", nothing) isa AbstractDict) || (err("body must be an object"); return (false, errs, warns))
    timing = get(el, "timing", Dict())
    if timing isa AbstractDict
        isempty(get(timing, "tempo", [])) && err("timing.tempo must be a non-empty list")
        isempty(get(timing, "meter", [])) && err("timing.meter must be a non-empty list")
        for t in get(timing, "tempo", [])
            (t isa AbstractDict && _num(get(t, "bpm", nothing)) && 20 <= t["bpm"] <= 400) || err("tempo entries need bpm in 20–400")
        end
    end
    length_beats = element_length(el)
    total = 0
    for (label, inst, notes) in note_groups(el)
        if !is_preset(inst)
            msg = "$label: unknown instrument $(repr(inst))"
            inst isa AbstractString && (msg *= "; did you mean $(join(nearest_presets(inst), ", "))?")
            err(msg)
        elseif kind == "rhythm" && !_is_percussion(inst)
            err("$label: rhythm lanes must use percussion presets, not $(repr(inst))")
        elseif kind == "phrase" && _is_percussion(inst)
            err("$label: a phrase must use a pitched instrument; use a rhythm for percussion")
        end
        for (i, n) in enumerate(notes)
            total += 1
            n isa AbstractDict || (err("$label[$i]: note must be an object"); continue)
            _num(get(n, "t", nothing)) && n["t"] >= 0 || err("$label[$i]: t must be a number ≥ 0")
            _num(get(n, "d", nothing)) && n["d"] > 0 || err("$label[$i]: d must be a number > 0")
            _num(get(n, "v", 0.8)) && 0 <= get(n, "v", 0.8) <= 1 || err("$label[$i]: v must be in 0–1")
            (_is_percussion(inst) && !haskey(n, "p")) || _pitch_ok(get(n, "p", nothing)) || err("$label[$i]: pitch out of range or unparsable ($(repr(get(n, "p", nothing))))")
            length_beats > 0 && _num(get(n, "t", nothing)) && n["t"] >= length_beats && err("$label[$i]: starts at beat $(n["t"]) after the element ends ($length_beats)")
        end
    end
    if total == 0 && kind in ("rhythm", "phrase", "connective", "variation", "chorus", "verse") &&
       !(kind in ("chorus", "verse") && !isempty(get(el["body"], "layers", [])))
        err("element contains no playable notes")
    end
    total > MAX_ELEMENT_NOTES && err("too many notes ($total > $MAX_ELEMENT_NOTES)")
    # references
    body = el["body"]
    for r in _refs(el)
        id = get(r, "ref", get(r, "id", nothing))
        if id in _visiting || id == get(el, "id", nothing)
            err("reference cycle through \"$id\"")
            continue
        end
        sub = _lib_get(lib, id)
        if sub === nothing
            err("reference \"$id\" not found in the project")
        elseif _depth >= MAX_REF_DEPTH
            err("references nested deeper than $MAX_REF_DEPTH")
        else
            h = get(r, "content_hash", nothing)
            h !== nothing && h != content_hash(sub) && push!(warns, "referenced element \"$id\" changed since this was saved")
            ok, e2, w2 = validate_element(sub, lib; _visiting=[_visiting; string(get(el, "id", ""))], _depth=_depth + 1)
            ok || err("referenced element \"$id\" is invalid: $(first(e2))")
            append!(warns, w2)
        end
    end
    kind == "song" && isempty(get(body, "sections", [])) && err("song needs at least one section")
    kind == "harmony" && isempty(get(body, "voices", [])) && isempty(get(body, "progression", [])) && err("harmony needs a progression or voices")
    kind == "variation" && !(get(body, "result", nothing) isa AbstractDict) && err("variation needs a concrete \"result\" body")
    return (isempty(errs), errs, warns)
end

"References (dicts with `ref`) stored in an element body."
function _refs(el::AbstractDict)
    body = get(el, "body", Dict())
    out = Any[]   # holds the originals (a typed vector would convert, i.e. copy, narrower Dicts)
    get(el, "kind", "") == "song" && for s in get(body, "sections", []); s isa AbstractDict && push!(out, s); end
    for l in get(body, "layers", []); l isa AbstractDict && push!(out, l); end
    b = get(body, "base", nothing)
    b isa AbstractDict && push!(out, b)
    return out
end

"""
    repair_element!(el) -> el

Safe automatic fixes: fill envelope fields and timing, clamp velocities, drop unusable notes
(bad pitch/duration/time, past the end of the element), cap the note count.
"""
function repair_element!(el::AbstractDict)
    el["format"] = ELEMENT_FORMAT
    el["version"] = ELEMENT_VERSION
    kind = get(el, "kind", nothing)
    kind in ELEMENT_KINDS || return el
    (get(el, "id", "") isa AbstractString && !isempty(get(el, "id", ""))) || (el["id"] = new_element_id(kind))
    get(el, "name", nothing) isa AbstractString || (el["name"] = string(uppercasefirst(kind), " ", el["id"]))
    haskey(el, "created") || (el["created"] = _nowstamp())
    for (k, d) in (("style_prompt", ""), ("generated_by", Dict{String,Any}()), ("context", Any[]), ("key", nothing))
        haskey(el, k) || (el[k] = d)
    end
    get(el, "body", nothing) isa AbstractDict || (el["body"] = Dict{String,Any}())
    t = get(el, "timing", nothing)
    t isa AbstractDict || (t = el["timing"] = default_timing())
    isempty(get(t, "tempo", [])) && (t["tempo"] = default_timing()["tempo"])
    isempty(get(t, "meter", [])) && (t["meter"] = default_timing()["meter"])
    haskey(t, "length_beats") || (t["length_beats"] = nothing)
    len = get(t, "length_beats", nothing)
    for (_, inst, notes) in note_groups(el)
        keep = findall(notes) do n
            n isa AbstractDict && _num(get(n, "t", nothing)) && n["t"] >= 0 && _num(get(n, "d", nothing)) && n["d"] > 0 &&
                ((!haskey(n, "p") && _is_percussion(inst)) || _pitch_ok(get(n, "p", nothing))) && (!_num(len) || len <= 0 || n["t"] < len)
        end
        kept = notes[keep]
        for n in kept
            n["v"] = _num(get(n, "v", 0.8)) ? clamp(Float64(get(n, "v", 0.8)), 0.0, 1.0) : 0.8
        end
        empty!(notes); append!(notes, kept)
        length(notes) > MAX_ELEMENT_NOTES && resize!(notes, MAX_ELEMENT_NOTES)
    end
    _num(len) && len > 0 || (t["length_beats"] = let l = element_length(el); l > 0 ? l : nothing; end)
    return el
end

# ---------------------------------------------------------------------
# Summaries (compact text/JSON for LLM prompts)
# ---------------------------------------------------------------------
"""
    summarize_element(el; max_notes=400) -> Dict

Compact view of an element for prompts: envelope facts and notes as `[t, d, pitch, v]` arrays.
"""
function summarize_element(el::AbstractDict; max_notes::Int=400)
    s = Dict{String,Any}("id" => get(el, "id", nothing), "kind" => get(el, "kind", nothing), "name" => get(el, "name", nothing),
                         "timing" => get(el, "timing", nothing), "key" => get(el, "key", nothing),
                         "style_prompt" => get(el, "style_prompt", ""))
    groups = Any[]
    left = max_notes
    truncated = false
    for (label, inst, notes) in note_groups(el)
        take = notes[1:min(length(notes), left)]
        left -= length(take)
        length(take) < length(notes) && (truncated = true)
        push!(groups, Dict{String,Any}("part" => label, "instrument" => inst,
                                       "notes" => Any[Any[get(n, "t", 0), get(n, "d", 0), get(n, "p", nothing), get(n, "v", 0.8)] for n in take]))
    end
    s["parts"] = groups
    truncated && (s["truncated"] = true)
    b = get(el, "body", Dict())
    haskey(b, "progression") && (s["progression"] = b["progression"])
    haskey(b, "sections") && (s["sections"] = b["sections"])
    haskey(b, "layers") && (s["layers"] = b["layers"])
    haskey(b, "lyrics") && (s["lyrics"] = b["lyrics"])
    return s
end

# ---------------------------------------------------------------------
# Compile → Project
# ---------------------------------------------------------------------
struct _Track
    instrument::String
    profile::Union{Nothing,String}
    notes::Vector{Dict{String,Any}}
end

const _CHORD_SUFFIX = Dict("" => :major, "maj" => :major, "M" => :major, "m" => :minor, "min" => :minor, "-" => :minor,
                           "dim" => :dim, "aug" => :aug, "+" => :aug, "sus2" => :sus2, "sus4" => :sus4, "sus" => :sus4,
                           "5" => :power, "maj7" => :maj7, "M7" => :maj7, "m7" => :min7, "min7" => :min7, "7" => :dom7,
                           "m7b5" => :min7b5, "dim7" => :dim7, "add9" => :add9)

"MIDI notes of a chord symbol such as `\"Em\"`, `\"F#m7\"`, `\"Bb\"`, `\"Cmaj7\"` (root in `octave`)."
function parse_chord(sym::AbstractString; octave::Int=3)
    m = match(r"^\s*([A-Ga-g][#b]?)(.*?)\s*$", sym)
    m === nothing && throw(ArgumentError("Unrecognized chord: \"$sym\""))
    q = get(_CHORD_SUFFIX, String(m.captures[2]), nothing)
    q === nothing && throw(ArgumentError("Unknown chord quality in \"$sym\""))
    return chord(string(uppercase(m.captures[1][1]), m.captures[1][2:end], octave), q)
end

function _norm_notes(notes, inst::String, profile, transpose::Real, offset::Real)
    perc = _is_percussion(inst)
    out = Dict{String,Any}[]
    for n in notes
        d = Dict{String,Any}(String(k) => v for (k, v) in n)
        d["t"] = Float64(d["t"]) + offset
        d["d"] = Float64(d["d"])
        d["v"] = Float64(get(d, "v", 0.8))
        p = haskey(d, "p") ? to_midi(d["p"]) : 60.0
        d["p"] = perc ? p : p + transpose
        profile !== nothing && !haskey(d, "profile") && (d["profile"] = profile)
        push!(out, d)
    end
    return out
end

"Resolve an element to `(tracks, length_beats)`, following references."
function _element_tracks(el::AbstractDict, lib, transpose::Real, visiting::Vector{String}, depth::Int)
    id = string(get(el, "id", ""))
    id in visiting && throw(ArgumentError("reference cycle through \"$id\""))
    depth > MAX_REF_DEPTH && throw(ArgumentError("references nested deeper than $MAX_REF_DEPTH"))
    visiting = [visiting; id]
    kind, body = el["kind"], el["body"]
    tracks = _Track[]
    len = element_length(el)
    if kind == "song"
        throw(ArgumentError("a song can only be compiled at the top level (use compile_element)"))
    elseif kind == "harmony" && isempty(get(body, "voices", []))
        inst = string(get(body, "instrument", "piano"))
        notes = Dict{String,Any}[]
        for c in get(body, "progression", [])
            voicing = haskey(c, "voicing") ? c["voicing"] : parse_chord(c["chord"])
            for p in voicing
                push!(notes, Dict{String,Any}("t" => c["t"], "d" => c["d"], "p" => p, "v" => get(c, "v", 0.6)))
                len = max(len, c["t"] + c["d"])
            end
        end
        push!(tracks, _Track(inst, get(body, "profile", nothing), _norm_notes(notes, inst, nothing, transpose, 0.0)))
    elseif kind == "variation"
        res = Dict{String,Any}("kind" => get(body, "result_kind", "phrase"), "body" => body["result"],
                               "timing" => get(el, "timing", Dict()), "id" => id * "#result")
        return _element_tracks(res, lib, transpose, visiting, depth + 1)
    else
        for (label, inst, notes) in note_groups(el)
            group_body = kind == "phrase" ? body : nothing
            prof = group_body === nothing ? nothing : get(group_body, "profile", nothing)
            push!(tracks, _Track(string(inst), prof === nothing ? nothing : string(prof), _norm_notes(notes, string(inst), prof, transpose, 0.0)))
        end
    end
    for l in get(body, "layers", [])
        sub = _lib_get(lib, l["ref"])
        sub === nothing && throw(KeyError(l["ref"]))
        st, sl = _element_tracks(sub, lib, transpose + Float64(get(l, "transpose", 0.0)), visiting, depth + 1)
        off = Float64(get(l, "offset", 0.0))
        for t in st
            push!(tracks, _Track(t.instrument, t.profile, [merge(n, Dict("t" => n["t"] + off)) for n in t.notes]))
        end
        len = max(len, sl + off)
    end
    return tracks, len
end

"""
    compile_element(el, lib=nothing) -> Project

Compile an element (resolving references through `lib`) into a project that `render_project`,
`save_project` and the GUI can use. Songs become one section per referenced element, arranged in order.
"""
function compile_element(el::AbstractDict, lib=nothing)
    ok, errs, _ = validate_element(el, lib)
    ok || throw(ArgumentError("invalid element: " * join(errs, "; ")))
    timing = el["timing"]
    p = new_project(; name=string(get(el, "name", "Element")))
    p.doc["tempo"] = Any[Dict{String,Any}("beat" => Float64(t["beat"]), "bpm" => Float64(t["bpm"]), "ramp" => Bool(get(t, "ramp", false)))
                         for t in timing["tempo"]]
    p.doc["meter"] = Any[Dict{String,Any}("bar" => Int(m["bar"]), "num" => Int(m["num"]), "den" => Int(m["den"])) for m in timing["meter"]]
    track_ids = Dict{String,String}()
    function place!(sid, tracks)
        for t in tracks
            tid = get!(track_ids, t.instrument) do
                add_track!(p; name=Instruments.PRESETS[t.instrument].name, instrument=t.instrument)
            end
            clip = add_clip!(p, sid, tid)
            for n in t.notes
                extra = Dict{String,Any}(k => v for (k, v) in n if k ∉ ("t", "d", "p", "v"))
                push!(clip["notes"], merge(Dict{String,Any}("t" => n["t"], "d" => n["d"], "p" => n["p"], "v" => n["v"]), extra))
            end
        end
    end
    if el["kind"] == "song"
        for (i, s) in enumerate(el["body"]["sections"])
            sub = _lib_get(lib, s["ref"])
            tracks, len = _element_tracks(sub, lib, 0.0, [string(el["id"])], 1)
            sid = add_section!(p; name=string(get(s, "label", "Section $i")), length=len)
            place!(sid, tracks)
            for _ in 1:Int(get(s, "repeat", 1))
                arrange!(p, sid, arrangement_end(p); transpose=Float64(get(s, "transpose", 0.0)))
            end
        end
    else
        tracks, len = _element_tracks(el, lib, 0.0, String[], 0)
        sid = add_section!(p; name=string(get(el, "name", "Section")), length=len)
        place!(sid, tracks)
        arrange!(p, sid, 0.0)
    end
    return p
end

"Render an element to a WAV file (returns the engine's report)."
render_element(el::AbstractDict, filename::AbstractString, lib=nothing; threads::Bool=true) =
    render_project(compile_element(el, lib), filename; threads=threads)

"Write an element as a Standard MIDI File."
function element_to_midi(el::AbstractDict, path::AbstractString, lib=nothing)
    p = compile_element(el, lib)
    score, tempo, meter, _, _ = project_to_score(p)
    return write_midi(path, score, tempo; meter=meter)
end

# ---------------------------------------------------------------------
# Files
# ---------------------------------------------------------------------
"Load an element from a JSON file (no validation; call `validate_element`)."
function load_element(path::AbstractString)
    return JSON.parse(Base.read(path, String); dicttype=Dict{String,Any})
end

"Save an element to a JSON file (pretty, stable key order)."
function save_element(el::AbstractDict, path::AbstractString)
    mkpath(dirname(abspath(path)))
    open(path, "w") do io
        JSON.json(io, _sorted(el); pretty=2)
    end
    return path
end

"""
    embed_references(el, lib) -> el

Return a copy of `el` whose references carry an inline `embedded` copy of the referenced element
(recursively), so the file can be moved on its own. `resolve_embedded` builds a library from them.
"""
function embed_references(el::AbstractDict, lib; _depth=0)
    out = JSON.parse(JSON.json(el); dicttype=Dict{String,Any})   # plain, fully-typed copy
    _depth > MAX_REF_DEPTH && return out
    for r in _refs(out)
        sub = _lib_get(lib, get(r, "ref", nothing))
        sub === nothing && continue
        r["content_hash"] = content_hash(sub)
        r["embedded"] = embed_references(sub, lib; _depth=_depth + 1)
    end
    return out
end

"A library (id → element) made from the `embedded` copies inside `el`, plus `base` if given."
function embedded_library(el::AbstractDict, base=nothing)
    lib = Dict{String,Any}()
    function walk(e)
        for r in _refs(e)
            sub = get(r, "embedded", nothing)
            sub isa AbstractDict || continue
            lib[string(sub["id"])] = sub
            walk(sub)
        end
    end
    walk(el)
    return id -> (haskey(lib, id) ? lib[id] : _lib_get(base, id))
end
