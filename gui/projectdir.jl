# gui/projectdir.jl — the Song Studio project folder: layout, element library, settings.
#
#   <folder>/project.songstudio.json   manifest
#   <folder>/{rhythms,phrases,harmonies,variations,connectives,choruses,verses,songs}/<slug>.json
#   <folder>/imports/                  context elements uploaded from elsewhere
#   <folder>/audio/                    rendered WAVs of saved elements
#   <folder>/.cache/previews/          candidate previews (disposable)
module ProjectDir

using SynthEngine
const SE = SynthEngine
const JSON = SE.JSON

export ProjectFolder, open_folder, slugify, safe_path, scan_library!, library_lookup, get_element, save_new_element!,
       import_element!, delete_element!, rename_element!, used_by, list_dir, load_settings, save_settings, clear_previews!,
       MANIFEST

const MANIFEST = "project.songstudio.json"
const MAX_IMPORT_BYTES = 5_000_000

mutable struct ProjectFolder
    root::String
    name::String
    index::Dict{String,Any}      # id => (relative path) — rebuilt by scan_library!
    lock::ReentrantLock
end

"Lower-case file-name slug `[a-z0-9_-]` (never empty)."
function slugify(s::AbstractString)
    t = replace(lowercase(strip(String(s))), r"[^a-z0-9]+" => "-")
    t = strip(t, '-')
    return isempty(t) ? "untitled" : first(t, 60)
end

"""
    safe_path(pf, rel) -> absolute path

Resolve `rel` inside the project folder; throws if it escapes the folder (path traversal).
"""
function safe_path(pf::ProjectFolder, rel::AbstractString)
    isabspath(rel) && throw(ArgumentError("absolute paths are not allowed: $rel"))
    full = normpath(joinpath(pf.root, rel))
    (full == pf.root || startswith(full, pf.root * "/")) || throw(ArgumentError("path escapes the project folder: $rel"))
    return full
end

"""
    open_folder(path; create=false) -> ProjectFolder

Open a project folder. With `create=true` the folder (and layout) is created if needed.
An existing non-empty folder without a manifest is refused unless `create=true`.
"""
function open_folder(path::AbstractString; create::Bool=false, name=nothing)
    root = normpath(abspath(expanduser(path)))
    manifest = joinpath(root, MANIFEST)
    if !isfile(manifest)
        create || throw(ArgumentError("not a Song Studio project folder: $root (choose “create”)"))
        isfile(root) && throw(ArgumentError("$root is a file"))
        mkpath(root)
        open(manifest, "w") do io
            JSON.json(io, Dict("format" => "songstudio-project", "version" => 1, "name" => something(name, basename(root)),
                               "created" => SE._nowstamp()); pretty=2)
        end
    end
    for d in values(SE.KIND_DIRS)
        mkpath(joinpath(root, d))
    end
    foreach(d -> mkpath(joinpath(root, d)), ("imports", "audio", ".cache/previews"))
    m = JSON.parse(read(manifest, String); dicttype=Dict{String,Any})
    pf = ProjectFolder(root, string(get(m, "name", basename(root))), Dict{String,Any}(), ReentrantLock())
    scan_library!(pf)
    return pf
end

_element_files(pf) = [joinpath(pf.root, d, f) for d in [collect(values(SE.KIND_DIRS)); "imports"] if isdir(joinpath(pf.root, d))
                      for f in sort(readdir(joinpath(pf.root, d))) if endswith(f, ".json")]

"Rescan the folder; returns the library listing (a vector of summaries, newest first)."
function scan_library!(pf::ProjectFolder)
    lock(pf.lock) do
        empty!(pf.index)
        items = Dict{String,Any}[]
        for f in _element_files(pf)
            el = try
                SE.load_element(f)
            catch
                continue
            end
            get(el, "format", nothing) == SE.ELEMENT_FORMAT && haskey(el, "id") || continue
            id = string(el["id"])
            haskey(pf.index, id) && continue
            rel = relpath(f, pf.root)
            pf.index[id] = rel
            push!(items, Dict{String,Any}("id" => id, "kind" => get(el, "kind", nothing), "name" => get(el, "name", id),
                                          "path" => rel, "created" => get(el, "created", ""), "imported" => startswith(rel, "imports/"),
                                          "length_beats" => get(get(el, "timing", Dict()), "length_beats", nothing),
                                          "tempo" => get(get(get(el, "timing", Dict()), "tempo", [Dict()])[1], "bpm", nothing),
                                          "key" => get(el, "key", nothing),
                                          "refs" => [string(get(r, "ref", "")) for r in SE._refs(el)],
                                          "has_audio" => isfile(joinpath(pf.root, "audio", slugify(string(get(el, "name", id))) * ".wav"))))
        end
        sort!(items; by=x -> string(x["created"]), rev=true)
        return items
    end
end

"A library function (id → element or nothing) backed by the folder."
function library_lookup(pf::ProjectFolder)
    return id -> begin
        rel = lock(() -> get(pf.index, string(id), nothing), pf.lock)
        rel === nothing ? nothing : try
            SE.load_element(joinpath(pf.root, rel))
        catch
            nothing
        end
    end
end

get_element(pf::ProjectFolder, id) = library_lookup(pf)(id)

function _unique_path(dir, slug)
    p = joinpath(dir, slug * ".json")
    i = 2
    while ispath(p)
        p = joinpath(dir, "$slug-$i.json")
        i += 1
    end
    return p
end

"""
    save_new_element!(pf, el; name=nothing, embed=false) -> relative path

Write a (validated) element into its kind folder. The element keeps its `id`; if that id already
exists in the project a fresh one is assigned. With `embed=true` referenced elements are copied inline.
"""
function save_new_element!(pf::ProjectFolder, el::AbstractDict; name=nothing, embed::Bool=false)
    el = SE.JSON.parse(SE.JSON.json(el); dicttype=Dict{String,Any})
    name === nothing || (el["name"] = String(name))
    kind = get(el, "kind", nothing)
    haskey(SE.KIND_DIRS, kind) || throw(ArgumentError("unknown element kind $(repr(kind))"))
    lib = library_lookup(pf)
    ok, errs, _ = SE.validate_element(el, lib)
    ok || throw(ArgumentError("element is invalid: " * join(errs, "; ")))
    lock(pf.lock) do
        haskey(pf.index, string(el["id"])) && (el["id"] = SE.new_element_id(kind))
        while haskey(pf.index, string(el["id"]))
            el["id"] = SE.new_element_id(kind)
        end
        # record content hashes of references so later edits can be flagged
        for r in SE._refs(el)
            sub = lib(get(r, "ref", nothing))
            sub === nothing || (r["content_hash"] = SE.content_hash(sub))
        end
        embed && (el = SE.embed_references(el, lib))
        path = _unique_path(joinpath(pf.root, SE.KIND_DIRS[kind]), slugify(string(el["name"])))
        SE.save_element(el, path)
        rel = relpath(path, pf.root)
        pf.index[string(el["id"])] = rel
        return rel
    end
end

"Copy an uploaded element into `imports/` (validated; embedded copies are kept). Returns its id."
function import_element!(pf::ProjectFolder, json_text::AbstractString)
    sizeof(json_text) > MAX_IMPORT_BYTES && throw(ArgumentError("file too large"))
    el = try
        JSON.parse(json_text; dicttype=Dict{String,Any})
    catch
        throw(ArgumentError("not valid JSON"))
    end
    el isa AbstractDict && get(el, "format", nothing) == SE.ELEMENT_FORMAT || throw(ArgumentError("not a synthengine-element file"))
    SE.repair_element!(el)
    lib = SE.embedded_library(el, library_lookup(pf))
    ok, errs, _ = SE.validate_element(el, lib)
    ok || throw(ArgumentError("element is invalid: " * join(errs, "; ")))
    existing = get_element(pf, el["id"])
    if existing !== nothing
        SE.content_hash(existing) == SE.content_hash(el) && return string(el["id"])   # same element already here
        el["id"] = SE.new_element_id(el["kind"])
    end
    lock(pf.lock) do
        path = _unique_path(joinpath(pf.root, "imports"), slugify(string(el["name"])))
        SE.save_element(el, path)
        pf.index[string(el["id"])] = relpath(path, pf.root)
    end
    return string(el["id"])
end

"Ids of elements that reference `id`."
function used_by(pf::ProjectFolder, id::AbstractString)
    out = String[]
    for (other, rel) in lock(() -> copy(pf.index), pf.lock)
        el = try SE.load_element(joinpath(pf.root, rel)) catch; continue end
        any(string(get(r, "ref", "")) == id for r in SE._refs(el)) && push!(out, other)
    end
    return sort(out)
end

"Delete an element file; refuses if other elements reference it unless `force`."
function delete_element!(pf::ProjectFolder, id::AbstractString; force::Bool=false)
    rel = lock(() -> get(pf.index, id, nothing), pf.lock)
    rel === nothing && throw(KeyError(id))
    users = used_by(pf, id)
    isempty(users) || force || throw(ArgumentError("still used by: " * join(users, ", ")))
    rm(safe_path(pf, rel); force=true)
    lock(() -> delete!(pf.index, id), pf.lock)
    return users
end

"Change an element's display name (its id, and so every reference, stays the same)."
function rename_element!(pf::ProjectFolder, id::AbstractString, newname::AbstractString)
    rel = lock(() -> get(pf.index, id, nothing), pf.lock)
    rel === nothing && throw(KeyError(id))
    isempty(strip(newname)) && throw(ArgumentError("name cannot be empty"))
    path = safe_path(pf, rel)
    el = SE.load_element(path)
    el["name"] = String(strip(newname))
    SE.save_element(el, path)
    return el
end

"Remove cached candidate previews."
clear_previews!(pf::ProjectFolder) = (d = joinpath(pf.root, ".cache", "previews"); isdir(d) && foreach(f -> rm(joinpath(d, f); force=true), readdir(d)))

"Directory listing for the in-GUI folder browser."
function list_dir(path::AbstractString)
    p = normpath(abspath(expanduser(isempty(path) ? "~" : path)))
    isdir(p) || throw(ArgumentError("not a directory: $p"))
    dirs = String[]
    for f in sort(readdir(p))
        startswith(f, ".") && continue
        isdir(joinpath(p, f)) && push!(dirs, f)
    end
    return Dict{String,Any}("path" => p, "parent" => dirname(p), "dirs" => dirs, "is_project" => isfile(joinpath(p, MANIFEST)),
                            "writable" => (try; Base.Filesystem.iswritable(p); catch; false; end))
end

# --- settings (outside project folders; never contains project content) -----
settings_path() = joinpath(get(ENV, "XDG_CONFIG_HOME", joinpath(homedir(), ".config")), "songstudio", "settings.json")
const DEFAULT_SETTINGS = Dict{String,Any}("provider" => "claude_cli", "model" => "haiku", "effort" => "low", "base_url" => "http://localhost:11434/v1",
                                          "local_model" => "", "n_outputs" => 3, "last_folder" => "", "recent" => Any[])

function load_settings()
    s = copy(DEFAULT_SETTINGS)
    try
        isfile(settings_path()) && merge!(s, JSON.parse(read(settings_path(), String); dicttype=Dict{String,Any}))
    catch
    end
    return s
end

function save_settings(s::AbstractDict)
    mkpath(dirname(settings_path()))
    open(settings_path(), "w") do io
        JSON.json(io, Dict{String,Any}(string(k) => v for (k, v) in s if haskey(DEFAULT_SETTINGS, string(k))); pretty=2)
    end
    chmod(settings_path(), 0o600)
    return s
end

end # module
