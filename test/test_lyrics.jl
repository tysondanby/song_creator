# Lyrics (TODO #4, later item): consonants, syllables, and lyric text for the voices.

@testset "Lyrics: consonants, syllables, text" begin
    syl(s) = (x = parse_syllable(s); (x.onset, x.nucleus, x.coda))

    @testset "spelling → phonemes" begin
        @test syl("strings") == ([:s, :t, :r], [:I], [:ng, :s])
        @test syl("glo") == ([:g, :l], [:O], Symbol[])
        @test syl("a") == (Symbol[], [:A], Symbol[])
        @test syl("chair") == ([:ch], [:A, :I], [:r])           # diphthong glide
        @test syl("night") == ([:n], [:I], [:t])                # silent gh
        @test syl("love") == ([:l], [:O], [:v])                 # silent final e
        @test syl("ah") == (Symbol[], [:A], Symbol[])           # silent trailing h
        @test syl("qui") == ([:k, :w], [:I], Symbol[])
        @test syl("ce") == ([:ch], [:E], Symbol[])              # sung-Latin c before e/i
        @test syl("yes") == ([:y], [:E], [:s])
        @test syl("Thee!") == ([:th], [:I], Symbol[])           # case/punctuation ignored, ee → I
        @test syl("[d E ng k]") == ([:d], [:E], [:ng, :k])      # explicit phonemes
        @test all(c -> haskey(CONSONANTS, c), [:p, :b, :t, :d, :k, :g, :f, :v, :s, :z, :sh, :zh, :th, :dh, :h,
                                               :ch, :j, :m, :n, :ng, :l, :r, :w, :y])
        @test split_lyrics("Glo-ri-a in ex-cel-sis, _ De-o!") == ["Glo", "ri", "a", "in", "ex", "cel", "sis", "_", "De", "o"]
    end

    @testset "with_lyrics assigns syllables in time order (melisma with _)" begin
        ph = ScorePhrase(soprano, [(1.0, ScoreNote(:E5, 1.0)), (0.0, ScoreNote(:C5, 1.0)), (2.0, ScoreNote(:D5, 1.0))])
        lp = with_lyrics(ph, "A-men _")
        byt = Dict(t => n for (t, n) in lp.sequence)
        @test byt[0.0].lyric == "A" && byt[1.0].lyric == "men" && byt[2.0].lyric == "_" && byt[2.0].legato
    end

    render1(inst, lyr; m=57, d=0.8) = vec(render_mono(Phrase(inst, [(0.0, Note(m, d, 0.8; lyric=lyr))]))[:, 1])
    centroid(x, t0, d) = spectral_centroid(x[round(Int, t0 * SR)+1:round(Int, (t0 + d) * SR)], SR)
    function lowfrac(x, t0, d)
        f, db = average_spectrum(x, SR; t0=t0, dur=d, nfft=2048)
        p = 10 .^ (db ./ 10)
        return sum(p[f .< 500]) / sum(p)
    end
    rel(x, t0, d) = amp_to_db(rms_at(x, t0, d) / maximum(abs, x) + 1e-12)

    @testset "consonants are acoustically distinct" begin
        a, sa, sha, fa = render1(tenor, "a"), render1(tenor, "sa"), render1(tenor, "sha"), render1(tenor, "fa")
        # fricatives: noise with the right spectral centre (s > sh), f weak, then the vowel
        @test centroid(sa, 0.01, 0.05) > 6000
        @test 3000 < centroid(sha, 0.01, 0.05) < 5500
        @test rel(fa, 0.01, 0.05) < rel(sa, 0.01, 0.05) - 8
        @test centroid(sa, 0.4, 0.1) ≈ centroid(a, 0.4, 0.1) rtol = 0.05
        # stops: silent closure, then a burst; t brighter than p and k
        pa, ta, ka = render1(tenor, "pa"), render1(tenor, "ta"), render1(tenor, "ka")
        for x in (pa, ta, ka)
            @test rel(x, 0.005, 0.03) < -50
            @test rel(x, 0.05, 0.04) > -30
        end
        @test centroid(ta, 0.05, 0.03) > centroid(pa, 0.05, 0.03)
        @test centroid(ta, 0.05, 0.03) > centroid(ka, 0.05, 0.03)
        # voiced stop: a quiet voice bar instead of silence
        @test -50 < rel(render1(tenor, "ba"), 0.005, 0.03) < -25
        # nasals and liquids: low-frequency murmur, quieter than the vowel
        for l in ("ma", "na")
            x = render1(tenor, l)
            @test lowfrac(x, 0.01, 0.045) > 0.8
            @test rel(x, 0.01, 0.045) < rel(x, 0.4, 0.045) - 6
        end
        @test lowfrac(render1(tenor, "la"), 0.01, 0.045) > lowfrac(a, 0.4, 0.045) + 0.3
        # codas end the note: "as" ends in hiss, "am" in a murmur
        @test centroid(render1(tenor, "as"), 0.7, 0.08) > 5000
        @test lowfrac(render1(tenor, "am"), 0.71, 0.06) > 0.8
    end

    @testset "a lyric vowel sounds like the vowel profile" begin
        for v in ("a", "e", "i", "o", "u")
            x = render1(alto, v; m=65)
            y = vec(render_mono(Phrase(alto, [(0.0, Note(65, 0.8, 0.8; profile=Symbol(uppercase(v))))]))[:, 1])
            @test log_spectral_distance(x, y, SR; t0=0.3, dur=0.3) < 1.5
        end
        # a diphthong ends on its second vowel
        ai = render1(tenor, "ai"; d=1.2)
        f, db = average_spectrum(ai, SR; t0=1.08, dur=0.08, nfft=4096)
        @test log_spectral_distance(ai[round(Int, 1.0SR):end], render1(tenor, "i"; d=1.2)[round(Int, 1.0SR):end], SR; t0=0.0, dur=0.1) <
              log_spectral_distance(ai[round(Int, 1.0SR):end], render1(tenor, "a"; d=1.2)[round(Int, 1.0SR):end], SR; t0=0.0, dur=0.1)
    end

    @testset "sung phrases: every voice, sane and click-free, deterministic" begin
        text = "Glo-ri-a in ex-cel-sis De-o, strength and joy _"
        for inst in (soprano, alto, tenor, bass_voice)
            r = SynthEngine.fparam(inst.params, :ref_midi, 60.0)
            notes = [(0.5k, ScoreNote(r + [0, 2, 4, 5, 7, 5, 4, 2, 0, -1, 0, 2, 0][k+1], 0.5, 0.8)) for k in 0:12]
            ph = with_lyrics(ScorePhrase(inst, notes), text)
            el = translate(ph, TempoTrack(100), 0.0)
            x = render_mono(el)
            @test all(isfinite, x) && maximum(abs, x) > 0.01
            @test x == render_mono(el)
            # transitions are smooth: with voiced/sonorant syllables (no hiss, whose sample-to-sample
            # steps are naturally large) the click detector stays in its band-limited range (≲ 20)
            son = translate(with_lyrics(ScorePhrase(inst, notes), "La-ma-no-wa-yu-ri-e-lo-mi-na-re-lu-ma"), TempoTrack(100), 0.0)
            @test max_discontinuity(vec(render_mono(son)[:, 1])) < 20
            inst === soprano && write_wav(joinpath(TEST_OUT, "lyrics_gloria_soprano.wav"), x, SR; bits=16)
        end
    end

    @testset "lyrics survive projects and MIDI" begin
        sc = ScoreComposition([(0.0, with_lyrics(ScorePhrase(tenor, [(Float64(k), ScoreNote(57 + k, 1.0)) for k in 0:2]), "Ky-ri-e"))])
        p = SynthEngine.score_to_project(sc, TempoTrack(90))
        f = joinpath(TEST_OUT, "lyrics_project.json")
        save_project(p, f)
        sc2 = SynthEngine.project_to_score(load_project(f))[1]
        @test [n.lyric for (_, n) in sc2.elements[1][2].sequence] == ["Ky", "ri", "e"]
        m = joinpath(TEST_OUT, "lyrics.mid")
        write_midi(m, sc, TempoTrack(90))
        @test [n.lyric for (_, n) in read_midi(m)[1].elements[1][2].sequence] == ["Ky", "ri", "e"]
        # instruments that can't sing ignore lyrics
        @test render_mono(Phrase(trumpet, [(0.0, Note(60, 0.5, 0.8; lyric="la"))])) ==
              render_mono(Phrase(trumpet, [(0.0, Note(60, 0.5, 0.8))]))
    end
end
