@testset "Bug regressions (TODO #8)" begin
    flat = sine_inst(env=Dict(:attack => 0.002, :release => 0.01))

    @testset "a. modulations use their Composition's clock" begin
        note() = Phrase(flat, [(0.0, Note(flat, 69, 0.4, 0.5))])
        comp = Composition([(0.5, note()), (2.5, note())], [Modulation(:dynamic, t -> t)])
        x = render_mono(comp)
        r1 = rms_at(x, 0.65, 0.1)
        r2 = rms_at(x, 2.65, 0.1)
        @test r2 / r1 ≈ 2.7 / 0.7 rtol = 0.05        # old engine: ratio ≈ 1 (clock reset per note)
        # nested: t is measured from the *inner* composition's start
        inner = Composition([(0.0, note()), (1.0, note())], [Modulation(:dynamic, t -> t < 0.9 ? 1.0 : 3.0)])
        y = render_mono(Composition([(2.0, inner)]))
        @test rms_at(y, 3.15, 0.1) / rms_at(y, 2.15, 0.1) ≈ 3.0 rtol = 0.02
    end

    @testset "b. frequency modulation integrates phase" begin
        comp = Composition([(0.0, Phrase(flat, [(0.0, Note(flat, 69, 3.0, 0.8))]))],
                           [Modulation(:freq, t -> 1 + 0.003sin(2π * 6t))])
        x = render_mono(comp)
        for t in (0.5, 1.0, 2.0, 2.8)
            @test abs(cents(pitch_at(x, t), 440.0)) < 8     # ±0.3 % ≈ ±5 cents; old engine: up to ±180 cents
        end
        # a static bend is exactly in tune throughout
        y = render_note(flat, 69, 2.0, 0.8; bend=[(0.0, 100.0)])
        @test abs(cents(pitch_at(y, 1.5), midi_to_hz(70))) < 2
    end

    @testset "c. phrases are polyphonic by default; mono is opt-in" begin
        chordph = Phrase(flat, [(0.0, Note(flat, n, 1.0)) for n in (69, 73, 76)])
        x = render_mono(chordph)
        for n in (69, 73, 76)
            @test level_near(x, midi_to_hz(n); t0=0.3, dur=0.4) > -6
        end
        overlap(mono) = Phrase(flat, [(0.0, Note(flat, 69, 2.0)), (0.5, Note(flat, 76, 2.0))]; mono=mono)
        poly = render_mono(overlap(nothing))
        mono = render_mono(overlap(true))
        @test level_near(poly, 440.0; t0=1.0, dur=0.5) > -6        # first note keeps ringing
        @test level_near(mono, 440.0; t0=1.0, dur=0.5) < -50       # cut when the next note starts
        # mono still allows chords (simultaneous onsets)
        mchord = render_mono(Phrase(flat, [(0.0, Note(flat, n, 1.0)) for n in (69, 76)]; mono=true))
        @test level_near(mchord, 440.0; t0=0.3, dur=0.4) > -6
    end

    @testset "d. oscillators and distortion are alias-free" begin
        saw = Instrument("Saw", Oscillator(sawtooth_wave, Harmonic[], 0.0), Envelope(0.005, 0.05), false)
        f0 = midi_to_hz(100)                       # 2637 Hz: a naive saw aliases badly here
        x = render_note(saw, 100, 0.6, 1.0)
        fr, db = average_spectrum(x, SR; t0=0.1, dur=0.4, nfft=16384)
        harmonic = [any(abs(f - k * f0) < 0.012 * k * f0 + 30 for k in 1:9) for f in fr]
        inharm = maximum(db[.!harmonic .& (fr .> 100)]) - maximum(db)
        @test inharm < -45
        # distortion runs oversampled
        tone = [0.5sin(2π * 3000 * i / SR) for i in 0:SR÷2]
        y = SynthEngine.process(Drive(gain_db=36.0, tone=20000.0, tight=20.0), tone, SR)
        fr2, db2 = average_spectrum(y, SR; t0=0.1, dur=0.3, nfft=16384)
        harm2 = [any(abs(f - k * 3000) < 40 for k in 1:7) for f in fr2]
        @test maximum(db2[.!harm2 .& (fr2 .> 100)]) - maximum(db2) < -40
    end

    @testset "e. rendering is reproducible" begin
        song() = Composition([(0.0, Phrase(snare_drum, [(t, Note(snare_drum, 0, 0.1, 0.9)) for t in 0:0.25:1])),
                              (0.0, Phrase(violin, [(0.0, Note(violin, :A4, 1.0, 0.8))]))])
        a = render_mono(song(); seed=7)
        clear_render_cache!()
        b = render_mono(song(); seed=7)
        @test a == b
        @test render_mono(song(); seed=8) != a
        # instrument loudness calibration is deterministic
        mk() = Instrument("Hat", DrumModel(); params=Dict(:noise => [Dict(:level => 0.0, :hp => 5000.0, :t60 => 0.1)],
                                                          :gate_mode => :one_shot), percussion=true)
        @test mk().volume == mk().volume
    end

    @testset "f. smaller issues" begin
        # notes may omit the instrument; the phrase's instrument is used
        x = render_mono(Phrase(flat, [(0.0, Note(:A4, 0.5, 0.8))]))
        @test abs(cents(pitch_at(x, 0.2), 440.0)) < 3
        # percussion rings naturally past a short note duration (one-shot) …
        c = render_mono(Phrase(crash_cymbal, [(0.0, Note(crash_cymbal, 0, 0.05, 0.9))]))
        @test length(c) / SR > 2.0
        @test rms_at(c, 1.0, 0.1) > 1e-3
        # … and can be choked by duration with the :choke profile
        ch = render_mono(Phrase(crash_cymbal, [(0.0, Note(crash_cymbal, 0, 0.3, 0.9; profile=:choke))]))
        @test length(ch) / SR < 0.45
        # hi-hat choke group: a closed hat cuts a ringing open hat
        open_only = render_mono(Phrase(hihat_open, [(0.0, Note(hihat_open, 0, 0.1, 0.8))]))
        choked = render_mono(Composition([(0.0, Phrase(hihat_open, [(0.0, Note(hihat_open, 0, 0.1, 0.8))])),
                                          (0.0, Phrase(hihat_closed, [(0.25, Note(hihat_closed, 0, 0.1, 0.01))]))]))
        @test rms_at(choked, 0.4, 0.1) < 0.05 * rms_at(open_only, 0.4, 0.1)
        # the kick drum sweeps downward in pitch
        k = render_note(kick_drum, 36, 0.5, 1.0)
        peakfreq(t0, dur) = (fr = average_spectrum(k, SR; t0=t0, dur=dur, nfft=8192); fr[1][argmax(fr[2])])
        @test peakfreq(0.0, 0.02) > 1.5 * peakfreq(0.12, 0.2)
    end
end

@testset "one-pole filter constructor (Float64 cutoff and sample rate)" begin
    op = SynthEngine.OnePole(1000.0, 44100.0)
    @test op.a ≈ 1 - exp(-2π * 1000 / 44100) && op.y == 0.0
    y = SynthEngine.onepole_lowpass(ones(44100), 100.0, 44100.0)
    @test isapprox(y[end], 1.0; atol=1e-6) && all(isfinite, y)
    # reverb and delay are stable when called with a Float64 sample rate
    imp = vcat(1.0, zeros(44100))
    L, R = SynthEngine.process(Reverb(t60=1.0), imp, copy(imp), 44100.0)
    @test all(isfinite, L) && maximum(abs, L) < 2
    L2, _ = SynthEngine.process(Delay(), imp, copy(imp), 44100.0)
    @test all(isfinite, L2) && maximum(abs, L2) < 2
end

@testset "choked notes match unchoked ones until the choke" begin
    for inst in (hihat_open, crash_cymbal, snare_drum, violin, piano)
        full = render_note(inst, SynthEngine.fparam(inst.params, :ref_midi, 60.0), 1.0, 0.8)
        ph(choke) = Composition([(0.0, Phrase(inst, [(0.0, Note(inst, SynthEngine.fparam(inst.params, :ref_midi, 60.0), 1.0, 0.8))]; pan=0.0)),
                                 (0.0, Phrase(hihat_closed, choke ? [(0.3, Note(hihat_closed, 42, 0.1, 0.01))] : Tuple{Float64,Note}[]))])
        a = render_stems(ph(false))
        b = render_stems(ph(true))
        k = first(keys(a))
        n = round(Int, 0.29SR)
        @test a[k][1][1:n] == b[k][1][1:n]
    end
end
