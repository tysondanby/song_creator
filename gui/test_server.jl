# gui/test_server.jl — API smoke test for the GUI server (run in CI):
#   julia --project=gui gui/test_server.jl
using Test, HTTP
include(joinpath(@__DIR__, "server.jl"))

port = 18000 + rand(0:999)
server = start(; port=port)
base = "http://127.0.0.1:$port"
try
    @testset "GUI server" begin
        r = HTTP.get("$base/")
        @test r.status == 200 && occursin("SynthEngine", String(r.body))
        @test HTTP.get("$base/app.js").status == 200
        info = JSON.parse(String(HTTP.get("$base/api/presets").body))
        @test length(info["presets"]) == length(PRESETS)
        @test haskey(info["schema"], "pluck") && haskey(info, "default_mixer")
        a = JSON.parse(String(HTTP.post("$base/api/audition", [], JSON.json(Dict("instrument" => Dict("preset" => "piano"),
                                                                                    "pitch" => 60, "velocity" => 0.7))).body))
        @test length(a["wav"]) > 1000 && length(a["spectrum"]["f"]) > 50
        sung(l) = JSON.parse(String(HTTP.post("$base/api/audition", [], JSON.json(Dict("instrument" => Dict("preset" => "tenor"),
                                   "pitch" => 57, "velocity" => 0.8, "lyric" => l, "analyse" => false))).body))["wav"]
        @test sung("sa") != sung("a")                           # lyric syllables reach the renderer
        doc = JSON.parse(String(HTTP.get("$base/api/new?name=t").body))
        p = SE.Project(doc)
        t = add_track!(p; name="Bass", instrument="electric_bass")
        s = add_section!(p; name="A", length=4)
        c = add_clip!(p, s, t)
        add_note!(c, 0, :E2, 1.0, 0.8); add_note!(c, 2, :A2, 1.0, 0.8)
        arrange!(p, s, 0)
        body = SE.project_json(p)
        w = HTTP.post("$base/api/render?from=0&to=4", [], body)
        @test w.status == 200 && HTTP.header(w, "Content-Type") == "audio/wav" && length(w.body) > 44100
        @test HTTP.post("$base/api/project?name=ci_test", [], body).status == 200
        @test "ci_test" in JSON.parse(String(HTTP.get("$base/api/projects").body))["projects"]
        @test JSON.parse(String(HTTP.get("$base/api/project?name=ci_test").body))["tracks"][1]["name"] == "Bass"
        m = HTTP.post("$base/api/export/midi", [], body)
        @test String(m.body[1:4]) == "MThd"
        back = JSON.parse(String(HTTP.post("$base/api/import/midi?name=x", [], m.body).body))
        @test length(back["tracks"]) == 1
        @test HTTP.post("$base/api/render", [], "{not json"; status_exception=false).status == 500
        # streamed playback: consecutive windows (with pre-roll) tile into the full render
        demo = isfile(joinpath(PROJECTS, "demo.json")) ? read(joinpath(PROJECTS, "demo.json"), String) : body
        dp = SE.parse_project(demo)
        endb = SE.arrangement_end(dp)
        full = HTTP.post("$base/api/render?from=0&gain=0.5", [], demo)
        wav(r) = (io = IOBuffer(r.body); SE.WAV.wavread(io)[1])
        F = wav(full)
        parts = Matrix{Float64}[]
        b = 0.0
        while true
            last = b + 8 >= endb
            r = HTTP.post("$base/api/render?from=$b" * (last ? "" : "&to=$(b + 8)") * "&preroll=4&gain=0.5", [], demo)
            push!(parts, wav(r))
            (last || HTTP.header(r, "X-End") == "1") && break
            b += 8
        end
        G = vcat(parts...)
        m = min(size(F, 1), size(G, 1))
        @test abs(size(F, 1) - size(G, 1)) <= 2
        @test maximum(abs, F[1:m, :] .- G[1:m, :]) < 0.01      # seamless joins (16-bit, same gain)
    end
finally
    close(server)
    rm(joinpath(PROJECTS, "ci_test.json"); force=true)
end
