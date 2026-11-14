# End-to-end API test of Song Studio with the mock provider:
#   SONGSTUDIO_MOCK=1 julia --project=gui -t auto gui/test_songstudio.jl
ENV["SONGSTUDIO_MOCK"] = "1"
ENV["XDG_CONFIG_HOME"] = mktempdir()
using Test, HTTP
include(joinpath(@__DIR__, "server.jl"))

port = 19000 + rand(0:999)
server = start(; port=port)
base = "http://127.0.0.1:$port"
get_json(path) = (r = HTTP.get(base * path; status_exception=false); (r.status, JSON.parse(String(r.body); dicttype=Dict{String,Any})))
post_json(path, body) = (r = HTTP.post(base * path, [], body isa AbstractString ? body : JSON.json(body); status_exception=false);
                         (r.status, try JSON.parse(String(r.body); dicttype=Dict{String,Any}) catch; nothing end))
function run_job(kind, n, style, ctx=String[]; roles=Dict())
    st, j = post_json("/api/ss/generate", Dict("kind" => kind, "n" => n, "style" => style, "context_ids" => ctx, "roles" => roles))
    st == 200 || return st, j
    t0 = time()
    while time() - t0 < 300
        _, s = get_json("/api/ss/generate/status?job=" * j["job"])
        s["state"] in ("done", "error", "cancelled") && return 200, merge(s, Dict("job" => j["job"]))
        sleep(0.3)
    end
    error("job timed out")
end
wavinfo(bytes) = (String(bytes[1:4]) == "RIFF", length(bytes))

tmp = mktempdir()
try
    @testset "Song Studio API" begin
        @testset "state & folder" begin
            st, s = get_json("/api/ss/state")
            @test st == 200 && s["folder"] === nothing && s["mock"] && length(s["kinds"]) == 8 && s["settings"]["n_outputs"] == 3
            @test post_json("/api/ss/generate", Dict("kind" => "rhythm", "style" => "x"))[1] == 400      # no folder yet
            root = joinpath(tmp, "my song")
            @test post_json("/api/ss/folder/open", Dict("path" => root))[1] == 400                      # not a project, no create
            st, o = post_json("/api/ss/folder/open", Dict("path" => root, "create" => true))
            @test st == 200 && o["folder"]["name"] == "my song" && isempty(o["library"])
            _, b = get_json("/api/ss/browse?path=" * HTTP.escapeuri(tmp))
            @test "my song" in b["dirs"]
            @test get_json("/api/ss/state")[2]["settings"]["last_folder"] == root
            @test post_json("/api/ss/settings", Dict("n_outputs" => 99))[2]["n_outputs"] == 5
            @test post_json("/api/ss/settings", Dict("n_outputs" => 3))[2]["n_outputs"] == 3
            @test post_json("/api/ss/test_llm", Dict())[2]["ok"]
        end

        saved_ids = Dict{String,String}()
        function gen_and_save(kind, n, style, ctx=String[]; pick=1:2, names=nothing)
            st, r = run_job(kind, n, style, ctx)
            @test st == 200 && r["state"] == "done"
            @test length(r["candidates"]) == n
            for c in r["candidates"]
                rr = HTTP.get(base * c["audio"]; status_exception=false)
                @test rr.status == 200 && wavinfo(rr.body)[1] && length(rr.body) > 5000
                @test c["duration_s"] > 0.3
            end
            # range request
            rr = HTTP.get(base * r["candidates"][1]["audio"], ["Range" => "bytes=0-99"]; status_exception=false)
            @test rr.status == 206 && length(rr.body) == 100
            _, lib0 = get_json("/api/ss/library")
            before = length(lib0["library"])
            out = String[]
            for (k, i) in enumerate(pick)
                nm = names === nothing ? "$kind $k" : names[k]
                st, sv = post_json("/api/ss/save", Dict("job" => r["job"], "candidate_id" => r["candidates"][i]["id"], "name" => nm, "render_audio" => k == 1))
                @test st == 200 && sv["saved"]["name"] == nm && sv["saved"]["kind"] == kind
                push!(out, sv["saved"]["id"])
            end
            _, lib1 = get_json("/api/ss/library")
            @test length(lib1["library"]) == before + length(pick)             # only the chosen ones were written
            return out, r
        end

        @testset "rhythm × 3, save 2 (names)" begin
            ids, r = gen_and_save("rhythm", 3, "tight funk groove"; pick=[1, 3], names=["Funk A", "Funk B!"])
            saved_ids["rhythm"] = ids[1]
            root = get_json("/api/ss/state")[2]["folder"]["root"]
            @test isfile(joinpath(root, "rhythms", "funk-a.json")) && isfile(joinpath(root, "rhythms", "funk-b.json"))
            @test isfile(joinpath(root, "audio", ids[1] * ".wav"))
            el = SE.load_element(joinpath(root, "rhythms", "funk-a.json"))
            @test el["style_prompt"] == "tight funk groove" && el["generated_by"]["provider"] == "mock"
        end

        @testset "phrase with rhythm context, then harmony, verse, chorus, song" begin
            ids, _ = gen_and_save("phrase", 2, "bass line like the groove", [saved_ids["rhythm"]]; pick=[2])
            saved_ids["phrase"] = ids[1]
            el = get_json("/api/ss/element?id=" * ids[1])[2]
            @test el["context"][1]["id"] == saved_ids["rhythm"] && haskey(el["context"][1], "content_hash")
            ids, _ = gen_and_save("harmony", 2, "moody"; pick=[1]); saved_ids["harmony"] = ids[1]
            ids, _ = gen_and_save("variation", 2, "answer it", [saved_ids["phrase"]]; pick=[1]); saved_ids["variation"] = ids[1]
            ids, _ = gen_and_save("connective", 2, "short fill", [saved_ids["rhythm"]]; pick=[1]); saved_ids["connective"] = ids[1]
            ids, _ = gen_and_save("verse", 2, "quiet", [saved_ids["rhythm"], saved_ids["phrase"], saved_ids["harmony"]]; pick=[1]); saved_ids["verse"] = ids[1]
            ids, _ = gen_and_save("chorus", 2, "big", [saved_ids["rhythm"], saved_ids["variation"]]; pick=[2]); saved_ids["chorus"] = ids[1]
            ids, _ = gen_and_save("song", 2, "verse chorus", [saved_ids["verse"], saved_ids["chorus"]]; pick=[1]); saved_ids["song"] = ids[1]
            # saved song renders on its own
            r = HTTP.get(base * "/api/ss/element/audio?id=" * saved_ids["song"]; status_exception=false)
            @test r.status == 200 && wavinfo(r.body)[1] && length(r.body) > 20000
        end

        @testset "validation of requests" begin
            @test post_json("/api/ss/generate", Dict("kind" => "banana", "style" => "x"))[1] == 400
            @test post_json("/api/ss/generate", Dict("kind" => "rhythm", "style" => "  "))[1] == 400
            @test post_json("/api/ss/generate", Dict("kind" => "song", "style" => "x"))[1] == 400      # needs context
            @test post_json("/api/ss/generate", Dict("kind" => "variation", "style" => "x"))[1] == 400
            @test post_json("/api/ss/generate", Dict("kind" => "phrase", "style" => "x", "context_ids" => ["nope"]))[1] == 400
            @test post_json("/api/ss/save", Dict("job" => "zzz", "candidate_id" => "a", "name" => "n"))[1] == 404
            @test get_json("/api/ss/preview?id=../../etc/passwd")[1] == 400
            @test HTTP.get(base * "/api/ss/preview?id=nothere"; status_exception=false).status == 404
        end

        @testset "context upload" begin
            txt = read(joinpath(@__DIR__, "..", "examples", "elements", "phrases", "phrase-riff.json"), String)
            st, u = post_json("/api/ss/context/upload", txt)
            @test st == 200 && u["id"] == "phrase-riff" && u["kind"] == "phrase"
            @test post_json("/api/ss/context/upload", "{\"nope\":1}")[1] == 400
            @test post_json("/api/ss/context/upload", "garbage")[1] == 400
            st, r = run_job("harmony", 2, "under the uploaded riff", ["phrase-riff"])
            @test st == 200 && r["state"] == "done"
        end

        @testset "library management" begin
            _, lib = get_json("/api/ss/library")
            @test length(lib["library"]) >= 9
            # delete a referenced element needs force
            st, d = post_json("/api/ss/element/delete", Dict("id" => saved_ids["phrase"]))
            @test st == 409 && d["needs_force"]
            st, _ = post_json("/api/ss/element/rename", Dict("id" => saved_ids["phrase"], "name" => "Renamed riff"))
            @test st == 200
            @test get_json("/api/ss/element?id=" * saved_ids["phrase"])[2]["name"] == "Renamed riff"
            st, p = post_json("/api/ss/element/to_studio", Dict("id" => saved_ids["song"]))
            @test st == 200 && isfile(joinpath(PROJECTS, p["project"] * ".json"))
            rm(joinpath(PROJECTS, p["project"] * ".json"); force=true)
            st, d = post_json("/api/ss/element/delete", Dict("id" => saved_ids["song"]))
            @test st == 200 && d["deleted"] == saved_ids["song"]
        end

        @testset "reopen folder lists everything" begin
            root = get_json("/api/ss/state")[2]["folder"]["root"]
            st, o = post_json("/api/ss/folder/open", Dict("path" => root))
            @test st == 200 && length(o["library"]) >= 8
            @test any(x -> x["name"] == "Funk A", o["library"])
        end

        @testset "cancel" begin
            st, j = post_json("/api/ss/generate", Dict("kind" => "rhythm", "n" => 2, "style" => "x"))
            @test post_json("/api/ss/generate/cancel", Dict("job" => j["job"]))[1] == 200
        end
    end
finally
    close(server)
end
