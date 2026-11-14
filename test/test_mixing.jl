using WAV: wavread

@testset "Mixing & mastering (TODO #9)" begin
    flat = sine_inst(env=Dict(:attack => 0.005, :release => 0.02))
    tone(; pan=nothing, bus=nothing) = Phrase(flat, [(0.0, Note(:A4, 0.5, 0.8))]; pan=pan, bus=bus)

    @testset "panning and bus routing" begin
        st = render_stems(tone(pan=-1.0))
        L, R = st[:main]
        @test maximum(abs, R) < 1e-9 && maximum(abs, L) > 0.1
        L2, R2 = render_stems(tone(pan=0.0))[:main]
        @test L2 ≈ R2
        @test maximum(abs, L2) ≈ maximum(abs, L) / sqrt(2) rtol = 1e-6           # constant-power law
        @test haskey(render_stems(Phrase(violin, [(0.0, Note(:A4, 0.3))])), :strings)  # instrument default bus
        @test haskey(render_stems(tone(bus=:fx)), :fx)                                 # phrase override
        # stems of different buses have equal length
        s = render_stems(Composition([(0.0, tone(bus=:a)), (1.0, tone(bus=:b))]))
        @test length(s[:a][1]) == length(s[:b][1])
    end

    @testset "buses, sends, outputs" begin
        stems = render_stems(tone(bus=:lead))
        mx = Mixer([Bus(:lead; gain_db=-6.0, sends=Dict(:verb => 0.5)), Bus(:verb; effects=[Gain(0.0)])])
        L, R = mix(stems, mx, SR)
        dry = stems[:lead][1]
        @test maximum(abs, L) ≈ maximum(abs, dry) * db_to_amp(-6) * 1.5 rtol = 1e-3   # direct + 0.5 send
        loop = Mixer([Bus(:a; sends=Dict(:b => 1.0)), Bus(:b; sends=Dict(:a => 1.0))])
        @test_throws ArgumentError mix(render_stems(tone(bus=:a)), loop, SR)
        # reverb on a send adds a tail
        wet = mix(stems, Mixer([Bus(:lead; sends=Dict(:verb => 0.3)), Bus(:verb; effects=[Reverb(t60=1.5)])]), SR)
        @test length(wet[1]) > length(dry) + SR
        @test sqrt(sum(abs2, wet[1][end - SR:end])) > 1e-4
        cv = SynthEngine.process(ConvolutionReverb(t60=1.0, sr=SR), vcat(1.0, zeros(SR)), zeros(SR + 1), SR)
        @test sum(abs2, cv[1][round(Int, 0.2SR):end]) > 0
    end

    @testset "effects" begin
        imp = vcat(1.0, zeros(SR))
        d = SynthEngine.process(Delay(time=0.25, feedback=0.5, mix=1.0, pingpong=false), imp, copy(imp), SR)
        @test abs(d[1][round(Int, 0.25SR) + 1]) > 0.5
        loud = [i < SR ÷ 2 ? 0.05sin(2π * 440i / SR) : 0.9sin(2π * 440i / SR) for i in 1:SR]
        c = SynthEngine.process(Compressor(threshold_db=-20.0, ratio=8.0), loud, SR)
        @test maximum(abs, c[end - 4000:end]) < 0.5 * 0.9
        @test maximum(abs, c[1:4000]) ≈ 0.05 rtol = 0.1
        @test length(SynthEngine.process(Cabinet(:bass_8x10), loud, SR)) == length(loud)
        ch = SynthEngine.process(Chorus(), loud, copy(loud), SR)
        @test ch[1] != ch[2]
    end

    @testset "loudness, true peak, limiter" begin
        sine = [sin(2π * 997 * i / 48000) for i in 0:48000*3-1]
        @test integrated_loudness(sine, sine, 48000) ≈ 0.0 atol = 0.15                  # BS.1770 reference
        @test integrated_loudness(0.1 .* sine, 0.1 .* sine, 48000) ≈ -20.0 atol = 0.15
        L, R, rep = master(0.3 .* sine, 0.3 .* sine, 48000, Mastering(target_lufs=-14.0, ceiling_dbtp=-1.0))
        @test integrated_loudness(L, R, 48000) ≈ -14.0 atol = 0.3
        @test true_peak_db(L, R) <= -0.9
        # inter-sample peaks: a sine at fs/4 with 45° phase has true peak above its sample peak
        isp = [sin(2π * 0.25i + π / 4) for i in 0:9999]
        @test true_peak_db(isp) > amp_to_db(maximum(abs, isp)) + 2.5
        hot = 4 .* [sin(2π * 220i / 44100) + 0.5sin(2π * 3300i / 44100) for i in 0:44099]
        Lh, Rh = SynthEngine.true_peak_limit(hot, copy(hot), 44100; ceiling_db=-1.0)
        @test true_peak_db(Lh, Rh) <= -0.9
        @test max_discontinuity(Lh) < 50
    end

    @testset "WAV output formats" begin
        x = [0.5sin(2π * 440 * i / 48000) for i in 0:4799]
        for bits in (16, 24, 32)
            f = joinpath(TEST_OUT, "fmt_$bits.wav")
            write_wav(f, x, x .* 0.5, 48000; bits=bits)
            y, fs, nb, _ = wavread(f)
            @test fs == 48000 && size(y) == (4800, 2) && nb == bits
            @test maximum(abs, y[:, 1] .- x) < (bits == 16 ? 1e-4 : 1e-6)
        end
        f = joinpath(TEST_OUT, "song_48k.wav")
        rep = compile_song(Composition([(0.0, tone())]), f; sample_rate=48000, verbose=false)
        y, fs, nb, _ = wavread(f)
        @test fs == 48000 && nb == 24 && size(y, 2) == 2
        @test rep[:output_lufs] ≈ -14.0 atol = 0.5
    end
end
