# julia --project=gui gui/test_generation.jl      (live Haiku smoke test: SONGSTUDIO_LIVE=1)
using Test, SynthEngine
const SE = SynthEngine
include(joinpath(@__DIR__, "projectdir.jl"))
using .ProjectDir
include(joinpath(@__DIR__, "generation.jl"))

ex(kind, id) = SE.load_element(joinpath(@__DIR__, "..", "examples", "elements", SE.KIND_DIRS[kind], id * ".json"))
req_for(pf, kind, n, style, ctx_ids=String[]; model="mock") = begin
    lib = library_lookup(pf)
    ctx = Dict{String,Any}[lib(i) for i in ctx_ids]
    GenRequest(kind, n, style, ctx, Dict{String,String}(), Dict(i => pf.index[i] for i in ctx_ids), Dict{String,Any}(), model, "mock")
end

# a provider whose replies are scripted
mutable struct Scripted <: LLMProvider
    replies::Vector{Any}
    prompts::Vector{String}
end
scripted(r...) = Scripted(collect(Any, r), String[])
function complete(p::Scripted, system, user, schema)
    push!(p.prompts, system * "\n=====\n" * user)
    return LLMReply(popfirst!(p.replies), Dict{String,Any}("cost_usd" => 0.001, "input_tokens" => 10, "output_tokens" => 5))
end

good_phrase(name, p) = Dict("name" => name, "bpm" => 120, "meter" => [4, 4], "length_beats" => 4,
    "body" => Dict("instrument" => "electric_bass", "notes" => [Dict("t" => 0.0, "d" => 1.0, "p" => p, "v" => 0.8), Dict("t" => 2.0, "d" => 1.0, "p" => p + 7, "v" => 0.7)]))

@testset "generation" begin
    mktempdir() do tmp
        pf = open_folder(joinpath(tmp, "p"); create=true)
        for (k, i) in (("rhythm", "rhythm-groove"), ("phrase", "phrase-riff"), ("harmony", "harmony-pad"), ("connective", "connective-fill"))
            save_new_element!(pf, ex(k, i))
        end
        save_new_element!(pf, ex("variation", "variation-riff2"))
        save_new_element!(pf, ex("verse", "verse-1")); save_new_element!(pf, ex("chorus", "chorus-1"))
        lib = library_lookup(pf)

        @testset "prompt" begin
            sys = build_system_prompt("phrase", 3)
            @test occursin("electric_bass", sys) && occursin("[percussion]", sys) && occursin("exactly 3", sys)
            @test occursin("profiles:", sys)
            user = build_user_prompt("phrase", 3, "dark and sparse", [lib("rhythm-groove")]; roles=Dict("rhythm-groove" => "use this groove"))
            @test occursin("dark and sparse", user) && occursin("id=rhythm-groove", user) && occursin("use this groove", user)
            @test occursin("kick_drum", user)                      # compact notes included
            @test !occursin("ANTHROPIC", sys * user)
            big = SE.new_element("phrase"; id="big", body=Dict{String,Any}("instrument" => "piano",
                "notes" => Any[Dict("t" => i * 0.01, "d" => 0.01, "p" => 60, "v" => 0.5) for i in 1:1500]))
            @test get(SE.summarize_element(big), "truncated", false)
            sch = reply_schema("song", 4)
            @test sch["properties"]["candidates"]["minItems"] == 4 == sch["properties"]["candidates"]["maxItems"]
            @test all(k -> body_schema(k) isa AbstractDict, SE.ELEMENT_KINDS)
        end

        @testset "normalize compact-format output" begin
            b = Dict{String,Any}("base" => Dict("ref" => "phrase-riff"), "result_kind" => "phrase",
                                 "result" => Dict("parts" => [Dict("instrument" => "electric_bass", "notes" => [[0, 1, "E2", 0.9], [2, 1, "G2", 0.7]])]))
            normalize_body!("variation", b)
            @test b["result"]["instrument"] == "electric_bass" && b["result"]["notes"][2] == Dict("t" => 2, "d" => 1, "p" => "G2", "v" => 0.7)
            r = Dict{String,Any}("lanes" => [Dict("instrument" => "kick_drum", "hits" => [[0, 0.25, nothing, 0.9]])])
            normalize_body!("rhythm", r)
            @test r["lanes"][1]["hits"][1] == Dict("t" => 0, "d" => 0.25, "v" => 0.9)
        end

        @testset "parse" begin
            @test parse_model_json("```json\n{\"a\": 1}\n```")["a"] == 1
            @test parse_model_json("Here you go: {\"a\": 2} thanks")["a"] == 2
            @test_throws Exception parse_model_json("no json")
        end

        @testset "mock end to end, every kind, n=2..5" begin
            ctx = Dict("rhythm" => String[], "phrase" => ["rhythm-groove"], "harmony" => ["phrase-riff"], "variation" => ["phrase-riff"],
                       "connective" => ["phrase-riff"], "chorus" => ["rhythm-groove", "phrase-riff"], "verse" => ["rhythm-groove", "harmony-pad"],
                       "song" => ["verse-1", "chorus-1"])
            for (kind, n) in zip(SE.ELEMENT_KINDS, [2, 3, 4, 5, 2, 3, 2, 3])
                acc, dropped, usage = generate_elements(MockProvider(), req_for(pf, kind, n, "test style", ctx[kind]), lib)
                @test length(acc) == n
                @test all(a -> a[1]["kind"] == kind && SE.validate_element(a[1], lib)[1], acc)
                @test usage["calls"] == 1
            end
        end

        @testset "invalid dropped, top-up, retry" begin
            bad_instr = Dict("name" => "bad", "body" => Dict("instrument" => "electric_basss", "notes" => [Dict("t" => 0, "d" => 1, "p" => 40)]))
            bad_pitch = Dict("name" => "bad2", "length_beats" => 4, "body" => Dict("instrument" => "piano", "notes" => [Dict("t" => 0, "d" => 1, "p" => "Z9")]))
            p = scripted(Dict("candidates" => [good_phrase("one", 40), bad_instr, bad_pitch]),
                         Dict("candidates" => [good_phrase("two", 43)]))
            acc, dropped, usage = generate_elements(p, req_for(pf, "phrase", 3, "x"), lib)
            @test length(acc) == 2 && length(dropped) == 2 && usage["calls"] == 2
            @test occursin("electric_bass", join(dropped, " ") * p.prompts[2])      # feedback includes the fix hint
            @test usage["cost_usd"] ≈ 0.002

            # nothing valid twice → empty, still only 2 calls
            p2 = scripted(Dict("candidates" => [bad_instr]), Dict("candidates" => [bad_instr]))
            acc, _, usage = generate_elements(p2, req_for(pf, "phrase", 2, "x"), lib)
            @test isempty(acc) && usage["calls"] == 2

            # duplicates are dropped
            p3 = scripted(Dict("candidates" => [good_phrase("a", 40), good_phrase("b", 40)]), Dict("candidates" => [good_phrase("c", 45)]))
            acc, dropped, _ = generate_elements(p3, req_for(pf, "phrase", 2, "x"), lib)
            @test length(acc) == 2 && any(occursin("duplicate", d) for d in dropped)

            # malformed reply
            @test_throws ErrorException generate_elements(scripted(Dict("oops" => 1)), req_for(pf, "phrase", 2, "x"), lib)
        end

        @testset "context inheritance & provenance" begin
            p = scripted(Dict("candidates" => [Dict("name" => "inherits", "body" => Dict("instrument" => "electric_bass", "notes" => [Dict("t" => 0, "d" => 1, "p" => 40)]))]))
            acc, _, _ = generate_elements(p, req_for(pf, "phrase", 1, "match it", ["phrase-riff"]), lib)
            el = acc[1][1]
            @test el["timing"]["meter"][1]["num"] == 7                      # from the context
            @test el["context"][1]["id"] == "phrase-riff" && haskey(el["context"][1], "content_hash")
            @test el["generated_by"]["context_ids"] == ["phrase-riff"]
            @test el["style_prompt"] == "match it" && el["key"]["mode"] == "aeolian"
        end

        @testset "oversize prompt rejected" begin
            big = SE.new_element("phrase"; id="huge", body=Dict{String,Any}("instrument" => "piano", "notes" => Any[Dict("t" => 0.0, "d" => 1.0, "p" => 60)]))
            req = req_for(pf, "phrase", 2, "x" ^ 300_000)
            @test_throws ArgumentError generate_elements(MockProvider(), req, lib)
        end

        @testset "job: render previews" begin
            job = start_job!(pf, MockProvider(), req_for(pf, "rhythm", 2, "go"))
            t0 = time()
            while job.state ∉ ("done", "error", "cancelled") && time() - t0 < 300
                sleep(0.2)
            end
            st = job_status(job)
            @test st["state"] == "done"
            @test length(st["candidates"]) == 2
            for c in st["candidates"]
                f = joinpath(pf.root, ".cache", "previews", c["id"] * ".wav")
                @test isfile(f) && filesize(f) > 10_000 && read(f, 4) == b"RIFF"
                @test c["duration_s"] > 0.5 && c["valid"]
            end
            # nothing is written to the project until saved
            @test isempty([x for x in scan_library!(pf) if startswith(x["name"], "Mock rhythm")])
            @test get_job(job.id) === job
        end

        @testset "settings → provider" begin
            @test provider_from_settings(Dict("provider" => "claude_cli", "model" => "haiku")) isa ClaudeCLI
            @test provider_from_settings(Dict("provider" => "local_llm", "local_model" => "x")) isa LocalLLM
            withenv("SONGSTUDIO_MOCK" => "1") do
                @test provider_from_settings(Dict()) isa MockProvider
            end
        end
    end
end

if get(ENV, "SONGSTUDIO_LIVE", "") == "1" && Sys.which("claude") !== nothing
    @testset "LIVE Haiku via claude CLI" begin
        mktempdir() do tmp
            pf = open_folder(joinpath(tmp, "p"); create=true)
            for (k, i) in (("rhythm", "rhythm-groove"), ("phrase", "phrase-riff"), ("harmony", "harmony-pad"), ("connective", "connective-fill"), ("variation", "variation-riff2"))
                save_new_element!(pf, ex(k, i))
            end
            save_new_element!(pf, ex("verse", "verse-1")); save_new_element!(pf, ex("chorus", "chorus-1"))
            lib = library_lookup(pf)
            ctx = Dict("rhythm" => String[], "phrase" => ["rhythm-groove"], "harmony" => ["phrase-riff"], "variation" => ["phrase-riff"],
                       "connective" => ["verse-1"], "chorus" => ["verse-1"], "verse" => ["rhythm-groove", "phrase-riff"], "song" => ["verse-1", "chorus-1"])
            total = 0.0
            for kind in SE.ELEMENT_KINDS
                t = @elapsed (acc, dropped, usage) = generate_elements(ClaudeCLI("haiku", 180.0), req_for(pf, kind, 2, "dark, driving, a bit unusual", ctx[kind]; model="haiku"), lib)
                total += usage["cost_usd"]
                @info "live $kind" valid = length(acc) dropped = dropped seconds = round(t; digits=1) cost = usage["cost_usd"]
                @test length(acc) >= 1
                for (el, _) in acc
                    L, _ = SE.render_project(SE.compile_element(el, lib)); @test maximum(abs, L) > 1e-4
                end
            end
            @info "total live cost" total
        end
    end
end
