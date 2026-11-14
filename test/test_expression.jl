@testset "Vibrato, bends, glides, legato (TODO #5)" begin
    flat = sine_inst(env=Dict(:attack => 0.01, :release => 0.05))
    track(x, ts; f0=440.0) = [cents(detect_pitch(x, SR; t0=t, dur=0.03, fmin=150.0), f0) for t in ts]

    @testset "pitch vibrato: depth, rate, delayed onset" begin
        v = Vibrato(rate=5.0, depth=50.0, delay=0.5, fade=0.5)
        x = render_note(flat, 69, 3.0, 0.8; vibrato=v)
        before = track(x, 0.1:0.02:0.4)
        @test maximum(abs, before) < 3                        # straight tone before the delay
        dev = track(x, 1.2:0.005:2.6)
        @test 40 < maximum(dev) < 60                           # ±50 cents (window smoothing tolerated)
        @test -60 < minimum(dev) < -40
        crossings = count(i -> dev[i] < 0 <= dev[i + 1], 1:length(dev) - 1)
        @test crossings in 6:8                                 # 5 Hz over 1.4 s → 7 upward crossings
        fading = track(x, 0.6:0.005:0.8)
        @test maximum(abs, fading) < 45                        # still ramping in
    end

    @testset "volume vibrato (tremolo) in dB" begin
        v = Vibrato(rate=5.0, depth=0.0, amp_rate=4.0, amp_depth=6.0, delay=0.0, fade=0.0)
        x = render_note(flat, 69, 2.0, 0.8; vibrato=v)
        env = rms_envelope(x[round(Int, 0.3SR):round(Int, 1.8SR)], SR; hop=0.005, window=0.01)
        @test 10 < maximum(env) - minimum(env) < 13.5         # ±6 dB swing
    end

    @testset "drift is seeded and humanizes the rate" begin
        v = Vibrato(rate=5.5, depth=40.0, delay=0.0, fade=0.0, drift=1.0)
        ph() = Phrase(flat, [(0.0, Note(flat, 69, 3.0, 0.8; vibrato=v))])
        a = render_mono(ph(); seed=3); clear_render_cache!()
        b = render_mono(ph(); seed=3)
        @test a == b
        dev = track(a, 0.2:0.005:2.8)
        ups = [i for i in 1:length(dev) - 1 if dev[i] < 0 <= dev[i + 1]]
        periods = diff(ups) .* 0.005
        @test maximum(periods) - minimum(periods) > 0.012      # not perfectly regular
    end

    @testset "tempo-synced vibrato" begin
        sc = ScorePhrase(flat, [(0.0, ScoreNote(:A4, 6.0, 0.8; vibrato=Vibrato(sync=2.0, depth=50.0, delay=0.0, fade=0.0)))])
        x = render_mono(translate(ScoreComposition([(0.0, sc)]), TempoTrack(120.0)))
        dev = track(x, 0.5:0.005:2.5)
        crossings = count(i -> dev[i] < 0 <= dev[i + 1], 1:length(dev) - 1)
        @test crossings in 7:9                                  # 2 cycles/beat at 2 beats/s = 4 Hz → 8 in 2 s
    end

    @testset "vibrato scope: note > phrase > instrument" begin
        @test violin.params[:vibrato] isa Vibrato
        withv = render_note(violin, 69, 2.0, 0.8)
        off = render_note(violin, 69, 2.0, 0.8; vibrato=NO_VIBRATO)
        @test maximum(abs, track(withv, 1.0:0.01:1.8)) > 8
        offdev = track(off, 1.0:0.01:1.8)                     # (intonation may offset it, but no wobble)
        @test maximum(offdev) - minimum(offdev) < 8
        ph = Phrase(flat, [(0.0, Note(:A4, 2.0, 0.8))]; vibrato=Vibrato(rate=5.0, depth=40.0, delay=0.0, fade=0.0))
        @test maximum(abs, track(render_mono(ph), 0.5:0.01:1.5)) > 30
        ph2 = Phrase(flat, [(0.0, Note(:A4, 2.0, 0.8; vibrato=NO_VIBRATO))]; vibrato=Vibrato(depth=40.0, delay=0.0))
        @test maximum(abs, track(render_mono(ph2), 0.5:0.01:1.5)) < 3
    end

    @testset "bends and glides" begin
        x = render_note(flat, 69, 1.5, 0.8; bend=bend_up(200, 0.1; start=0.3, release_at=0.9, release_time=0.1))
        @test abs(track(x, [0.15])[1]) < 3
        @test abs(track(x, [0.6])[1] - 200) < 4
        @test abs(track(x, [1.2])[1]) < 4
        ph = Phrase(flat, [(0.0, Note(:A4, 0.5, 0.8)), (0.5, Note(:E5, 1.0, 0.8; glide=0.3))])
        y = render_mono(ph)
        early = track(y, [0.53]; f0=midi_to_hz(76))[1]
        @test early < -300                                     # still near A4 (−700 cents)
        @test abs(track(y, [1.1]; f0=midi_to_hz(76))[1]) < 4
    end

    @testset "legato: no re-attack, pitch moves" begin
        slow = sine_inst(env=Dict(:attack => 0.08, :release => 0.05))
        seq(leg) = [(0.0, Note(slow, :A4, 0.5, 0.8)), (0.5, Note(slow, :C5, 0.5, 0.8; legato=leg))]
        lx = render_mono(Phrase(slow, seq(true); mono=true))
        nx = render_mono(Phrase(slow, seq(false); mono=true))
        @test rms_at(lx, 0.505, 0.01) > 0.9 * rms_at(lx, 0.45, 0.04)       # legato: level continues
        @test rms_at(nx, 0.505, 0.01) < 0.6 * rms_at(nx, 0.45, 0.04)       # normal: re-attack dip
        @test abs(track(lx, [0.8]; f0=midi_to_hz(72))[1]) < 4
        # legato on a plucked string: no new pluck transient (hammer-on), but pitch changes
        g = render_mono(Phrase(acoustic_guitar, [(0.0, Note(:E3, 0.5, 0.8)), (0.5, Note(:G3, 0.5, 0.8; legato=true))]; mono=true))
        @test abs(cents(detect_pitch(g, SR; t0=0.7, dur=0.1), midi_to_hz(55))) < 10
    end
end
