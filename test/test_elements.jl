using SynthEngine, Test
const SE = SynthEngine

@testset "Elements" begin
    tm(len) = SE.default_timing(; bpm=120, num=4, den=4, length_beats=len)
    rhythm = new_element("rhythm"; id="rhythm-aa", name="Beat", timing=tm(4.0), body=Dict{String,Any}("lanes" => Any[
        Dict("instrument" => "kick_drum", "hits" => Any[Dict("t" => 0.0, "d" => 0.25, "v" => 0.9), Dict("t" => 2.0, "d" => 0.25, "v" => 0.9)]),
        Dict("instrument" => "snare_drum", "hits" => Any[Dict("t" => 1.0, "d" => 0.25, "v" => 0.8), Dict("t" => 3.0, "d" => 0.25, "v" => 0.8)])]))
    phrase = new_element("phrase"; id="phrase-bb", name="Bass", timing=tm(4.0), key=Dict("root" => "E", "mode" => "aeolian"),
        body=Dict{String,Any}("instrument" => "electric_bass", "notes" => Any[
            Dict("t" => 0.0, "d" => 1.0, "p" => "E2", "v" => 0.8), Dict("t" => 1.0, "d" => 1.0, "p" => 40, "v" => 0.7),
            Dict("t" => 2.0, "d" => 2.0, "p" => "G2", "v" => 0.8)]))
    harmony = new_element("harmony"; id="harmony-cc", name="Chords", timing=tm(4.0),
        body=Dict{String,Any}("progression" => Any[Dict("t" => 0, "d" => 2, "chord" => "Em"), Dict("t" => 2, "d" => 2, "chord" => "C")]))
    variation = new_element("variation"; id="variation-dd", name="Bass var", timing=tm(4.0), body=Dict{String,Any}(
        "base" => Dict{String,Any}("ref" => "phrase-bb"), "transform" => "free", "result_kind" => "phrase",
        "result" => Dict("instrument" => "electric_bass", "notes" => Any[Dict("t" => 0.0, "d" => 0.5, "p" => "E2"), Dict("t" => 1.5, "d" => 0.5, "p" => "B2")])))
    connective = new_element("connective"; id="connective-ee", name="Fill", timing=tm(2.0), body=Dict{String,Any}(
        "role" => "fill", "tracks" => Any[Dict("instrument" => "snare_drum", "notes" => Any[Dict("t" => 0.0, "d" => 0.25), Dict("t" => 1.0, "d" => 0.25)])]))
    verse = new_element("verse"; id="verse-ff", name="Verse", timing=tm(4.0), body=Dict{String,Any}(
        "bars" => 1, "tracks" => Any[], "layers" => Any[Dict{String,Any}("ref" => "rhythm-aa"), Dict{String,Any}("ref" => "phrase-bb"), Dict{String,Any}("ref" => "harmony-cc", "transpose" => 0)]))
    chorus = new_element("chorus"; id="chorus-gg", name="Chorus", timing=tm(4.0), body=Dict{String,Any}(
        "bars" => 1, "tracks" => Any[], "layers" => Any[Dict{String,Any}("ref" => "rhythm-aa"), Dict{String,Any}("ref" => "variation-dd")]))
    song = new_element("song"; id="song-hh", name="Song", timing=tm(nothing), body=Dict{String,Any}("sections" => Any[
        Dict("label" => "Verse", "ref" => "verse-ff", "repeat" => 2), Dict{String,Any}("label" => "Fill", "ref" => "connective-ee"),
        Dict("label" => "Chorus", "ref" => "chorus-gg", "transpose" => 2)]))
    all_els = [rhythm, phrase, harmony, variation, connective, verse, chorus, song]
    lib = Dict(e["id"] => e for e in all_els)

    @testset "validate all kinds" begin
        for e in all_els
            ok, errs, _ = validate_element(e, lib)
            @test ok
            ok || @show e["kind"] errs
        end
    end

    @testset "save/load round trip" begin
        mktempdir() do d
            for e in all_els
                f = save_element(e, joinpath(d, e["id"] * ".json"))
                @test load_element(f) == SE.JSON.parse(SE.JSON.json(e); dicttype=Dict{String,Any})
            end
        end
    end

    @testset "validation errors" begin
        bad(f) = (e = deepcopy(phrase); f(e); validate_element(e, lib))
        ok, errs, _ = bad(e -> e["body"]["instrument"] = "electric_basss"); @test !ok; @test occursin("did you mean", errs[1]); @test occursin("electric_bass", errs[1])
        ok, errs, _ = bad(e -> e["body"]["instrument"] = "kick_drum"); @test !ok
        ok, errs, _ = bad(e -> e["body"]["notes"][1]["p"] = 200); @test !ok
        ok, errs, _ = bad(e -> e["body"]["notes"][1]["p"] = "H9"); @test !ok
        ok, errs, _ = bad(e -> e["body"]["notes"][1]["v"] = 1.5); @test !ok
        ok, errs, _ = bad(e -> e["body"]["notes"][1]["d"] = 0); @test !ok
        ok, errs, _ = bad(e -> e["body"]["notes"][3]["t"] = 9.0); @test !ok
        ok, errs, _ = bad(e -> e["kind"] = "banana"); @test !ok
        ok, errs, _ = bad(e -> delete!(e, "body")); @test !ok
        r = deepcopy(rhythm); r["body"]["lanes"][1]["instrument"] = "piano"
        @test !validate_element(r, lib)[1]
        v = deepcopy(verse); v["body"]["layers"][1]["ref"] = "nope"
        ok, errs, _ = validate_element(v, lib); @test !ok; @test any(occursin("not found", e) for e in errs)
    end

    @testset "cycles" begin
        a = deepcopy(verse); a["id"] = "verse-a"; a["body"]["layers"] = Any[Dict("ref" => "verse-b")]
        b = deepcopy(verse); b["id"] = "verse-b"; b["body"]["layers"] = Any[Dict("ref" => "verse-a")]
        l = Dict("verse-a" => a, "verse-b" => b)
        ok, errs, _ = validate_element(a, l); @test !ok; @test any(occursin("cycle", e) for e in errs)
        @test_throws ArgumentError compile_element(a, l)
    end

    @testset "repair" begin
        e = deepcopy(phrase)
        push!(e["body"]["notes"], Dict("t" => 1.0, "d" => 1.0, "p" => 500, "v" => 0.5), Dict("t" => 99.0, "d" => 1.0, "p" => 60),
              Dict("t" => 1.0, "d" => -1.0, "p" => 60), Dict("t" => 0.0, "d" => 1.0, "p" => 60, "v" => 7))
        delete!(e, "id"); delete!(e, "created")
        repair_element!(e)
        @test length(e["body"]["notes"]) == 4
        @test all(0 <= n["v"] <= 1 for n in e["body"]["notes"])
        @test validate_element(e, lib)[1]
        @test !isempty(e["id"])
    end

    @testset "hash & summary" begin
        @test content_hash(phrase) == content_hash(deepcopy(phrase))
        q = deepcopy(phrase); q["body"]["notes"][1]["p"] = "F2"
        @test content_hash(q) != content_hash(phrase)
        s = summarize_element(phrase; max_notes=2)
        @test s["truncated"] == true && length(s["parts"][1]["notes"]) == 2
    end

    @testset "chords" begin
        @test parse_chord("Em") == chord("E3", :minor)
        @test parse_chord("F#m7") == chord("F#3", :min7)
        @test parse_chord("Bb") == chord("Bb3", :major)
    end

    @testset "compile + render" begin
        sr = 44100
        L, R = render_project(compile_element(song, lib))
        # 2×4 + 2 + 4 = 14 beats @120 → 7 s (+ tail)
        @test 7.0 <= length(L) / sr <= 12.0
        @test maximum(abs, L) > 0.01
        # a single element renders too
        for e in (rhythm, phrase, harmony, connective, variation)
            l, _ = render_project(compile_element(e, lib))
            @test maximum(abs, l) > 0.001
        end
        mktempdir() do d
            element_to_midi(phrase, joinpath(d, "p.mid"), lib)
            @test filesize(joinpath(d, "p.mid")) > 20
        end
    end

    @testset "embedded == referenced" begin
        emb = embed_references(song, lib)
        # stale reference hash warns
        stale = deepcopy(emb); stale["body"]["sections"][1]["content_hash"] = "0"
        @test any(occursin("changed", w) for w in validate_element(stale, lib)[3])
        elib = embedded_library(emb)
        a, _ = render_project(compile_element(song, lib))
        b, _ = render_project(compile_element(emb, elib))
        @test length(a) == length(b) && maximum(abs.(a .- b)) < 1e-9   # threaded mixing differs only in float rounding
    end
end
