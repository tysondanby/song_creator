# Live quality battery for the generation prompt (costs a few cents; needs the `claude` CLI).
#   julia --project=gui -t auto gui/eval_generation.jl [runs=2]
using SynthEngine, Statistics
const SE = SynthEngine
include(joinpath(@__DIR__, "projectdir.jl")); using .ProjectDir
include(joinpath(@__DIR__, "generation.jl"))

smean(xs) = (v = collect(skipmissing(xs)); isempty(v) ? NaN : mean(v))
runs = length(ARGS) >= 1 ? parse(Int, ARGS[1]) : 2
ex(kind, id) = SE.load_element(joinpath(@__DIR__, "..", "examples", "elements", SE.KIND_DIRS[kind], id * ".json"))
battery = [
    ("rhythm", "relentless 7/4 groove, ghost-note snares, open hat on the last eighth", String[]),
    ("phrase", "a brooding bass line that locks with the kick", ["rhythm-groove"]),
    ("phrase", "a soaring violin melody, lyrical, with long notes", ["harmony-pad"]),
    ("harmony", "slow, bittersweet progression that lifts at the end", ["phrase-riff"]),
    ("variation", "same skeleton but syncopated and an octave higher", ["phrase-riff"]),
    ("connective", "two-bar snare fill that builds into the chorus", ["rhythm-groove"]),
    ("verse", "restrained: groove and bass first, chords enter in the second half", ["rhythm-groove", "phrase-riff", "harmony-pad"]),
    ("song", "verse, verse, fill, chorus; end on the chorus", ["verse-1", "chorus-1", "connective-fill"]),
]
mktempdir() do tmp
    pf = open_folder(joinpath(tmp, "p"); create=true)
    for (k, i) in (("rhythm", "rhythm-groove"), ("phrase", "phrase-riff"), ("harmony", "harmony-pad"), ("connective", "connective-fill"), ("variation", "variation-riff2"), ("verse", "verse-1"), ("chorus", "chorus-1"))
        save_new_element!(pf, ex(k, i))
    end
    lib = library_lookup(pf)
    in_scale(el) = begin
        k = get(el, "key", nothing); k isa AbstractDict || return missing
        root = try SE.to_midi(string(k["root"], 4)) % 12 catch; return missing end
        steps = get(SE.SCALES, Symbol(lowercase(string(get(k, "mode", "aeolian")))), nothing); steps === nothing && return missing
        pcs = Set((root .+ steps) .% 12)
        ps = [SE.to_midi(n["p"]) % 12 for (_, inst, notes) in SE.note_groups(el) if !SE._is_percussion(inst) for n in notes if haskey(n, "p")]
        isempty(ps) && return missing
        return mean(p in pcs for p in ps)
    end
    rows = []
    for (kind, style, ids) in battery, r in 1:runs
        ctx = Dict{String,Any}[lib(i) for i in ids]
        req = GenRequest(kind, 3, style, ctx, Dict{String,String}(), Dict(i => pf.index[i] for i in ids), Dict{String,Any}(), "haiku", "claude_cli")
        t = @elapsed (acc, dropped, usage) = try generate_elements(ClaudeCLI("haiku", 180.0), req, lib) catch e; (Tuple[], [sprint(showerror, e)], Dict("calls" => 0, "cost_usd" => 0.0)) end
        els = [a[1] for a in acc]
        bar_ok = [let m = el["timing"]["meter"][1], L = el["timing"]["length_beats"]; L === nothing ? missing : (bars = L / (m["num"] * 4 / m["den"]); abs(bars - round(bars)) < 1e-6) end for el in els]
        keyfrac = [in_scale(el) for el in els]
        push!(rows, (kind=kind, first_try=(length(acc) == 3 && usage["calls"] == 1), got=length(acc), calls=usage["calls"], secs=t, cost=usage["cost_usd"],
                     whole_bars=smean(bar_ok), in_key=smean(keyfrac), distinct=length(unique(SE.content_hash.(els))) == length(els), dropped=length(dropped)))
        @info "eval" kind r got = length(acc) calls = usage["calls"] secs = round(t; digits=1) dropped = unique(dropped)
    end
    println("\n| kind | runs | valid first try | avg valid/3 | avg secs | cost \$ | whole-bar length | in-key | distinct |")
    println("|---|---|---|---|---|---|---|---|---|")
    for kind in unique(r.kind for r in rows)
        R = filter(r -> r.kind == kind, rows)
        f(x) = isnan(x) ? "–" : string(round(x; digits=2))
        println("| $kind | $(length(R)) | $(round(100mean(r.first_try for r in R); digits=0))% | $(f(mean(r.got for r in R))) | $(f(mean(r.secs for r in R))) | $(f(sum(r.cost for r in R))) | $(f(mean(filter(!isnan, [r.whole_bars for r in R]); ))) | $(f(mean(filter(!isnan, [r.in_key for r in R])))) | $(round(100mean(r.distinct for r in R); digits=0))% |")
    end
    println("\nTOTAL valid-first-try: $(round(100mean(r.first_try for r in rows); digits=0))%   total cost: \$$(round(sum(r.cost for r in rows); digits=3))")
end
