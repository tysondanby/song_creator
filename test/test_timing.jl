@testset "Tempo, meter, swing (TODO #10)" begin
    @testset "tempo maps and ramps" begin
        t = TempoTrack(120.0)
        @test beat_to_sec(4.0, t) ≈ 2.0
        @test beat_to_sec(4.0, TempoTrack([TempoChange(2.0, 60.0)])) ≈ 1.0 + 2.0    # 120 BPM before the first change
        steps = TempoTrack([TempoChange(0.0, 120.0), TempoChange(4.0, 60.0)])
        @test beat_to_sec(6.0, steps) ≈ 2.0 + 2.0
        ramp = TempoTrack([TempoChange(0.0, 120.0), TempoChange(4.0, 60.0; ramp=true)])
        @test bpm_at(2.0, ramp) ≈ 90.0
        # exact integral vs numeric quadrature
        numeric = sum(60 / bpm_at(b, ramp) * 1e-4 for b in 0.00005:1e-4:4.0)
        @test beat_to_sec(4.0, ramp) ≈ numeric rtol = 1e-6
        @test beat_to_sec(4.0, ramp) ≈ 60 / (-15) * log(60 / 120)
        @test beat_to_sec(5.0, ramp) ≈ beat_to_sec(4.0, ramp) + 1.0                # 60 BPM after the ramp
        for b in (0.0, 0.7, 2.5, 3.99, 4.0, 7.3)
            @test sec_to_beat(beat_to_sec(b, ramp), ramp) ≈ b atol = 1e-9
        end
        accel = TempoTrack([TempoChange(0.0, 90.0), TempoChange(8.0, 150.0; ramp=true)])
        @test beat_to_sec(8.0, accel) < 8 * 60 / 90 && beat_to_sec(8.0, accel) > 8 * 60 / 150
    end

    @testset "meters and bar:beat positions" begin
        m = Meter(7, 4)
        @test barbeat(m, 1) == 0.0
        @test barbeat(m, 3) == 14.0
        @test barbeat(m, 2, 5) == 11.0
        @test barbeat(Meter(6, 8), 2) == 3.0
        @test barbeat(Meter(6, 8), 1, 4) == 1.5           # beat counted in eighths
        mm = Meter([MeterChange(1, 7, 4), MeterChange(3, 5, 4), MeterChange(5, 3, 4)])
        @test barbeat(mm, 3) == 14.0
        @test barbeat(mm, 5) == 24.0
        @test barbeat(mm, 6) == 27.0
        @test bars_to_beats(mm, 2; from=4) == 8.0
        @test position_of(mm, 25.5) == (5, 2.5)
        @test position_of(m, 0.0) == (1, 1.0)
        a = ScorePhrase(piano, [(0.0, ScoreNote(:C4, 1.0))])
        sc, len = sequence_sections([(a, 7.0), (a, 5.0), (a, 3.0)])
        @test len == 15.0 && [e[1] for e in sc.elements] == [0.0, 7.0, 12.0]
    end

    @testset "swing and humanize" begin
        ph = ScorePhrase(piano, [(b, ScoreNote(:C4, 0.25, 0.8)) for b in 0.0:0.5:3.5])
        sw = swing(ph; amount=1 / 3, grid=0.5)
        @test [t for (t, _) in sw.sequence][1:4] ≈ [0.0, 0.5 + 1 / 6, 1.0, 1.5 + 1 / 6]
        si = swing(ph; amount=0.12, style=:sine)
        @test si.sequence[2][1] ≈ 0.62 && si.sequence[3][1] ≈ 1.0
        h1 = humanize(ph; timing=0.02, velocity=0.1, seed=5)
        h2 = humanize(ph; timing=0.02, velocity=0.1, seed=5)
        @test [t for (t, _) in h1.sequence] == [t for (t, _) in h2.sequence]
        @test maximum(abs(h1.sequence[i][1] - ph.sequence[i][1]) for i in eachindex(ph.sequence)) < 0.1
        @test any(h1.sequence[i][2].dynamic != 0.8 for i in eachindex(ph.sequence))
    end

    @testset "translate converts expression timing" begin
        t60 = TempoTrack(60.0)
        n = translate(ScoreNote(:A4, 2.0, 0.8; bend=[(0.0, 0.0), (1.0, 100.0)], glide=0.5,
                                morph=[(0.0, :A), (2.0, :I)], vibrato=Vibrato(delay=1.0, fade=1.0)), t60, 0.0)
        @test n.duration ≈ 2.0 && n.bend[2][1] ≈ 1.0 && n.glide ≈ 0.5 && n.morph[2][1] ≈ 2.0
        @test n.vibrato.delay ≈ 1.0
        t120 = TempoTrack(120.0)
        n2 = translate(ScoreNote(:A4, 2.0, 0.8; bend=[(1.0, 100.0)], vibrato=Vibrato(delay=1.0, fade=1.0)), t120, 0.0)
        @test n2.duration ≈ 1.0 && n2.bend[1][1] ≈ 0.5 && n2.vibrato.delay ≈ 0.5
        sp = translate(ScorePhrase(piano, [(0.0, ScoreNote(:C4, 1.0)), (2.0, ScoreNote(:D4, 1.0))]; switches=[(2.0, :soft)]),
                       t120, 4.0)
        @test sp.sequence[2][1] ≈ 1.0 && sp.switches[1][1] ≈ 1.0
    end
end
