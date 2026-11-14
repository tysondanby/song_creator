const SE = SynthEngine

@testset "Projects & MIDI (TODO #6 data layer)" begin
    function demo_project()
        p = new_project(name="Test", bpm=120, meter=(7, 4))
        SE.add_instrument!(p, "lead", "violin"; params=Dict(:bow_pos => 0.08), volume=0.8)
        t1 = add_track!(p; name="Lead", instrument="lead", pan=-0.2)
        t2 = add_track!(p; name="Drums", instrument="snare_drum")
        s = add_section!(p; name="Verse", length=7)
        c1 = add_clip!(p, s, t1)
        add_note!(c1, 0, :A4, 1.0, 0.8; vibrato=Vibrato(depth=20.0), bend=[(0.5, 0.0), (1.0, 100.0)])
        add_note!(c1, 1, :C5, 2.0, 0.7; profile=:spiccato, legato=true, glide=0.1)
        c2 = add_clip!(p, s, t2; switches=[(0.0, :rimshot)])
        for b in 0:6
            add_note!(c2, b, 38, 0.5, 0.9)
        end
        arrange!(p, s, 0.0)
        arrange!(p, s, 7.0; transpose=2)
        return p
    end

    @testset "build, save, load" begin
        p = demo_project()
        f = joinpath(TEST_OUT, "demo_project.json")
        save_project(p, f)
        q = load_project(f)
        @test SE.project_json(q) == SE.project_json(p)
        @test q["format"] == "synthengine-project" && q["version"] == 1
        @test occursin("\"name\": \"Test\"", read(f, String))   # human-readable, pretty-printed
        # scripts can modify and write back
        push!(q["tempo"], Dict{String,Any}("beat" => 7.0, "bpm" => 140.0, "ramp" => true))
        save_project(q, f)
        @test length(load_project(f)["tempo"]) == 2
    end

    @testset "project → score" begin
        p = demo_project()
        score, tempo, meter, mx, mst = project_to_score(p)
        @test length(score.elements) == 4                       # 2 clips × 2 placements
        lead = [e for e in score.elements if e[2].instrument.name == "Violin"]
        @test lead[2][1] == 7.0
        @test lead[2][2].sequence[1][2].midi == 71              # transposed +2
        dr = [e for e in score.elements if e[2].instrument.is_percussion]
        @test dr[2][2].sequence[1][2].midi == 38                # drums are not transposed
        @test lead[1][2].instrument.params[:bow_pos] == 0.08    # override applied
        @test lead[1][2].pan == -0.2
        @test lead[1][2].sequence[2][2].profile == :spiccato
        @test lead[1][2].sequence[2][2].legato
        @test lead[1][2].sequence[1][2].vibrato.depth == 20.0
        @test dr[1][2].switches == [(0.0, :rimshot)]
        @test barbeat(meter, 2) == 7.0
        # identical instrument definitions give the same object (render-cache friendly)
        s2, = project_to_score(p)
        @test s2.elements[1][2].instrument === score.elements[1][2].instrument
        # mute / solo
        p["tracks"][2]["mute"] = true
        @test length(project_to_score(p)[1].elements) == 2
        p["tracks"][2]["mute"] = false
        p["tracks"][1]["solo"] = true
        @test all(e -> e[2].instrument.name == "Violin", project_to_score(p)[1].elements)
        L, R = render_project(demo_project())
        @test length(L) > 7SR && maximum(abs, L) > 0.05
    end

    @testset "values round-trip through JSON" begin
        for fx in (Drive(gain_db=20.0), Cabinet(:open_1x12), EQ([(:peak, 1000.0, 1.0, 3.0)]), Reverb(t60=2.5), Gain(-3.0),
                   Compressor(ratio=6.0), Delay(time=0.3), Chorus(rate=1.1), Rotary(rate=2.0))
            back = SE.decode_value(SE.JSON.parse(SE.JSON.json(SE.encode_value(fx)); dicttype=Dict{String,Any}))
            @test back == fx
        end
        v = Vibrato(rate=6.0, depth=33.0, drift=0.5, sync=2.0)
        @test SE.decode_value(SE.encode_value(v)) == v
        @test SE.decode_value(SE.encode_value(Inf)) == Inf
        @test SE.decode_value(SE.encode_value(:saw)) == :saw
        # custom (non-preset) instruments serialise as model + params
        custom = Instrument("Pluck", PluckModel(); params=Dict(:t60 => 2.0, :brightness => 0.7))
        def = SE.instrument_def(custom)
        @test def["model"] == ":pluck"
        @test SE.instrument_from_def(SE.JSON.parse(SE.JSON.json(def); dicttype=Dict{String,Any})).params[:t60] == 2.0
    end

    @testset "score → project (generator scripts can emit GUI projects)" begin
        sc = ScoreComposition([
            (0.0, ScorePhrase(piano, [(0.0, ScoreNote(:C4, 1.0, 0.7)), (1.0, ScoreNote(:E4, 1.0, 0.7))])),
            (2.0, ScoreComposition([(0.0, ScorePhrase(kick_drum, [(0.0, ScoreNote(36, 0.5, 0.9)), (1.0, ScoreNote(36, 0.5, 0.9))]))],
                                   Modulation[], 0.5)),
        ])
        tempo = TempoTrack([TempoChange(0.0, 100.0), TempoChange(2.0, 140.0; ramp=true)])
        p = score_to_project(sc, tempo; name="Gen")
        @test length(p["tracks"]) == 2
        @test p["instruments"]["piano"]["preset"] == "piano"
        sc2, t2, = project_to_score(p)
        a = render_mono(translate(sc, tempo)); clear_render_cache!()
        b = render_mono(translate(sc2, t2))
        @test length(a) == length(b) && maximum(abs, a .- b) < 1e-9
        f = joinpath(TEST_OUT, "generated_project.json")
        save_project(p, f)
        @test load_project(f)["name"] == "Gen"
    end

    @testset "MIDI export → import" begin
        sc = ScoreComposition([
            (0.0, ScorePhrase(trumpet, [(0.0, ScoreNote(:G4, 1.0, 0.8)), (1.0, ScoreNote(67.5, 1.0, 0.6)), (2.0, ScoreNote(:C5, 2.0, 1.0))])),
            (0.0, ScorePhrase(snare_drum, [(b, ScoreNote(38, 0.25, 0.9; profile=(b == 1.0 ? :rimshot : nothing))) for b in 0.0:1.0:3.0])),
        ])
        tempo = TempoTrack([TempoChange(0.0, 110.0), TempoChange(4.0, 90.0)])
        meter = Meter([MeterChange(1, 4, 4), MeterChange(2, 7, 8)])
        f = joinpath(TEST_OUT, "roundtrip.mid")
        write_midi(f, sc, tempo; meter=meter)
        sc2, t2, m2 = read_midi(f)
        @test beat_to_sec(6.0, t2) ≈ beat_to_sec(6.0, tempo) rtol = 1e-4
        @test m2.changes[end].num == 7 && m2.changes[end].den == 8 && m2.changes[end].bar == 2
        tr = only(e for e in sc2.elements if e[2].instrument.name == "Trumpet")[2]
        @test [round(n.midi; digits=2) for (_, n) in tr.sequence] == [67.0, 67.5, 72.0]
        @test [t for (t, _) in tr.sequence] == [0.0, 1.0, 2.0]
        @test tr.sequence[3][2].duration_beats ≈ 2.0
        @test tr.sequence[2][2].dynamic ≈ 0.6 atol = 0.01
        sn = only(e for e in sc2.elements if e[2].instrument.name == "Snare Drum")[2]
        @test [n.profile for (_, n) in sn.sequence] == [nothing, :rimshot, nothing, nothing]
        # project-level helpers
        pm = SE.midi_to_project(f)
        @test length(pm["tracks"]) == 2
        f2 = joinpath(TEST_OUT, "roundtrip2.mid")
        SE.project_to_midi(pm, f2)
        @test length(read_midi(f2)[1].elements) == 2
    end
end

@testset "project instrument overrides refine presets" begin
    def = Dict{String,Any}("preset" => "trumpet", "params" => Dict("env" => Dict("attack" => 0.05)),
                           "profiles" => Dict("harmon" => Dict("scoop" => Any[10.0, 0.02])))
    inst = SynthEngine.instrument_from_def(def)
    @test inst.params[:env][:attack] == 0.05 && inst.params[:env][:release] == trumpet.params[:env][:release]
    h = profile_params(inst, :harmon)
    @test h[:scoop] == Any[10.0, 0.02] && h[:mute_eq] == profile_params(trumpet, :harmon)[:mute_eq]
end
