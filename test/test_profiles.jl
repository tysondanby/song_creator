@testset "Instrument profiles (TODO #4)" begin
    band(x, lo, hi; t0=0.2, dur=0.6) = begin
        f, db = average_spectrum(x, SR; t0=t0, dur=dur, nfft=8192)
        m = (f .>= lo) .& (f .<= hi)
        10log10(sum(10 .^ (db[m] ./ 10)))
    end

    @testset "overrides inherit from the default" begin
        h = profile_params(trumpet, :harmon)
        @test h[:source] == :brass                          # inherited
        @test h[:mute_eq] != trumpet.params[:mute_eq]       # overridden
        @test profile_params(trumpet, nothing) === trumpet.params
        @test_throws ArgumentError profile_params(trumpet, :kazoo)
        @test :A in profile_names(soprano) && :U in profile_names(soprano)
        # nested Dict overrides merge one level deep (envelope tweaks keep the other fields)
        st = profile_params(piano, :staccato)
        @test st[:env][:release] == 0.09 && st[:env][:attack] == piano.params[:env][:attack]
        # derived instruments
        @test rimshot.params[:click] == profile_params(snare_drum, :rimshot)[:click]
        tweaked = with(piano; params=Dict(:tilt => -9.0))
        @test tweaked.params[:tilt] == -9.0 && tweaked.params[:inharmonicity] == piano.params[:inharmonicity]
    end

    @testset "per-note profiles and keyswitches" begin
        notes = [(t, Note(:E3, 0.9, 0.8)) for t in (0.0, 1.0, 2.0)]
        ph = Phrase(acoustic_guitar, notes; switches=[(0.0, :palm_mute), (1.5, :default)])
        x = render_mono(ph)
        # palm-muted notes die fast; after the switch back the note rings
        @test rms_at(x, 0.6, 0.1) < 0.3 * rms_at(x, 2.6, 0.1)
        @test rms_at(x, 1.6, 0.1) < 0.3 * rms_at(x, 2.6, 0.1)
        # an explicit note profile beats the keyswitch
        ph2 = Phrase(acoustic_guitar, [(0.0, Note(:E3, 0.9, 0.8; profile=:default))]; switches=[(0.0, :palm_mute)])
        y = render_mono(ph2)
        @test rms_at(y, 0.6, 0.1) > 2 * rms_at(x, 0.6, 0.1)
    end

    @testset "vowels: distinct formants, and morphing between them" begin
        f0 = midi_to_hz(:A2)
        v(vowel) = render_note(tenor, :A2, 1.0, 0.8; profile=vowel, vibrato=NO_VIBRATO)
        pa = Dict(s => partial_amps(v(s), SR, f0; n=30, t0=0.2, dur=0.6) for s in (:A, :E, :I, :O, :U))
        # each vowel's spectrum peaks where its profile puts F1, and /i/ has an F2 bump (formants are
        # read from the profiles — the tenor's are fitted to recorded speech)
        F(v, k) = profile_params(tenor, v)[:formants][k][1]
        near(v, f) = clamp(round(Int, f / f0), 1, 30)
        for v in (:A, :I, :U)
            h = near(v, F(v, 1))
            @test maximum(pa[v][max(1, h - 1):h + 1]) > -4          # F1 region within 4 dB of the strongest
        end
        hi2 = near(:I, F(:I, 2))
        h1 = near(:I, F(:I, 1))
        @test pa[:I][hi2] - minimum(pa[:I][h1 + 2:hi2 - 2]) > 4      # F2 peak stands above the F1–F2 valley
        # every vowel profile has a different harmonic spectrum
        for a in (:A, :E, :I, :O, :U), b in (:A, :E, :I, :O, :U)
            a < b && @test sum(abs.(max.(pa[a][1:20], -60) .- max.(pa[b][1:20], -60))) / 20 > 2
        end
        # morph A → I over the note: the /a/ F1 region (≈ 660 Hz) fades
        m = render_note(tenor, :A2, 2.0, 0.8; morph=[(0.0, :A), (1.8, :I)], vibrato=NO_VIBRATO)
        @test band(m, 600, 720; t0=0.1, dur=0.15) - band(m, 600, 720; t0=1.85, dur=0.1) > 10
    end

    @testset "brass mutes" begin
        c(prof) = spectral_centroid(render_note(trumpet, :G4, 1.0, 0.8; profile=prof), SR; t0=0.2, dur=0.6)
        @test c(:cup) < 0.8 * c(nothing)
        @test c(:harmon) > c(:cup)
        # wah: morph from closed to open harmon mute
        w = render_note(trumpet, :G4, 1.6, 0.8; morph=[(0.1, :harmon_closed), (1.3, :harmon)])
        @test spectral_centroid(w, SR; t0=1.35, dur=0.2) > 1.2 * spectral_centroid(w, SR; t0=0.12, dur=0.15)
    end

    @testset "articulations switch models and envelopes" begin
        pz = render_note(violin, :A4, 1.5, 0.8; profile=:pizzicato)
        ar = render_note(violin, :A4, 1.5, 0.8)
        @test rms_at(pz, 1.0, 0.1) < 0.1 * rms_at(pz, 0.03, 0.05)      # plucked: decays
        @test rms_at(ar, 1.0, 0.1) > 0.5 * rms_at(ar, 0.3, 0.1)        # bowed: sustains
        cs = render_note(snare_drum, 38, 0.5, 0.9; profile=:cross_stick)
        sn = render_note(snare_drum, 38, 0.5, 0.9)
        @test length(cs) < length(sn)
        @test band(cs, 1500, 2100; t0=0.0, dur=0.05) - band(cs, 4000, 9000; t0=0.0, dur=0.05) >
              band(sn, 1500, 2100; t0=0.0, dur=0.05) - band(sn, 4000, 9000; t0=0.0, dur=0.05)
        ho = render_note(hihat_closed, 42, 0.5, 0.8; profile=:half_open)
        @test 0.1 < length(ho) / SR < length(render_note(hihat_open, 42, 0.5, 0.8)) / SR
        bell = render_note(ride_cymbal, 51, 0.5, 0.8; profile=:bell)
        # the bell is tonal: a clear partial near 1.19 kHz above the regular ride
        @test band(bell, 1150, 1230; t0=0.05, dur=0.5) > band(render_note(ride_cymbal, 51, 0.5, 0.8), 1150, 1230; t0=0.05, dur=0.5)
        sl = render_note(electric_bass, :E1, 0.6, 0.9; profile=:slap)
        fi = render_note(electric_bass, :E1, 0.6, 0.9)
        @test spectral_centroid(sl, SR; dur=0.1) > 1.3 * spectral_centroid(fi, SR; dur=0.1)
    end
end

@testset "Hybrid sample layers (optional, synthesis is the fallback)" begin
    synth = render_note(piano, :C4, 0.5, 0.7)
    @test !SynthEngine.USE_SAMPLE_LAYERS[]
    use_sample_layers!(true)
    try
        hybrid = render_note(piano, :C4, 0.5, 0.7)
        if isfile(joinpath(SynthEngine.SAMPLE_DIR[], "piano_c4_mf.wav"))
            @test hybrid != synth                                   # the recorded transient is mixed in
            @test hybrid[round(Int, 0.2SR):end] == synth[round(Int, 0.2SR):end]   # only the attack changes
        else
            @test hybrid == synth                                   # no cache → pure synthesis
        end
        old = SynthEngine.SAMPLE_DIR[]
        SynthEngine.SAMPLE_DIR[] = mktempdir()                      # missing files are skipped silently
        @test render_note(piano, :C4, 0.5, 0.7) == synth
        SynthEngine.SAMPLE_DIR[] = old
    finally
        use_sample_layers!(false)
    end
end

@testset "soprano formant tracking follows f0 on high notes" begin
    p = profile_params(soprano, nothing)
    fm = SynthEngine._formants_for(p, midi_to_hz(79))
    @test fm[1].freq ≈ 1.08 * midi_to_hz(79)
    x = render_note(soprano, 79, 1.0, 0.9)
    @test abs(cents(detect_pitch(x, SR; t0=0.25, dur=0.15, fmin=25.0), midi_to_hz(79))) < 35
end
