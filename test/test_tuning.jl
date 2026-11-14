@testset "Natural tuning (TODO #11)" begin
    "Frequency of the strongest spectral peak within ±tol of f (fine FFT, parabolic interpolation)."
    function peak_hz(x, f; t0=0.4, dur=0.8, tol=0.03)
        fr, db = average_spectrum(x, SR; t0=t0, dur=dur, nfft=65536)
        m = findall((fr .> f * (1 - tol)) .& (fr .< f * (1 + tol)))
        i = m[argmax(db[m])]
        a, b, c = db[i - 1], db[i], db[i + 1]
        δ = 0.5 * (a - c) / (a - 2b + c)
        return fr[i] + δ * (fr[2] - fr[1])
    end

    @testset "tuning systems" begin
        @test tuning_cents(Tuning(:equal), 64) == 0
        @test tuning_cents(Tuning(:equal; a4=442.0), 60) ≈ 1200log2(442 / 440)
        just = Tuning(:just)                       # relative to C
        @test tuned_hz(just, :E4) / tuned_hz(just, :C4) ≈ 5 / 4 rtol = 1e-4
        @test tuned_hz(just, :G4) / tuned_hz(just, :C4) ≈ 3 / 2 rtol = 1e-4
        @test tuned_hz(Tuning(:just; root=2), :Fs4) / tuned_hz(Tuning(:just; root=2), :D4) ≈ 5 / 4 rtol = 1e-4   # D major
        for sys in (:werckmeister3, :meantone)
            @test tuning_cents(Tuning(sys), 69) ≈ 0 atol = 1e-9           # A stays at a4
        end
        mt = Tuning(:meantone)
        @test 1200log2(tuned_hz(mt, :E4) / tuned_hz(mt, :C4)) ≈ 386.3 atol = 0.2   # pure major third
        @test SynthEngine.railsback_cents(21) ≈ -30 atol = 0.1
        @test SynthEngine.railsback_cents(117) ≈ 30 atol = 0.1
        @test tuning_cents(Tuning(:stretched), 96) > 5
        c = Tuning(:custom; cents=[0, 0, 0, 0, -14, 0, 0, 2, 0, 0, 0, 0])
        @test tuning_cents(c, 64) ≈ -14 && tuning_cents(c, 69) == 0
        # songs render in the requested tuning
        flat = sine_inst(env=Dict(:attack => 0.01, :release => 0.05))
        x = render_mono(Phrase(flat, [(0.0, Note(:E4, 1.5, 0.8))]); tuning=just)
        @test cents(peak_hz(x, 329.6), midi_to_hz(64)) ≈ -13.69 atol = 0.3
    end

    @testset "per-instrument intonation" begin
        # piano: stretch tuning on top of the song tuning
        p7 = render_note(piano, :C7, 1.0, 0.7; vibrato=NO_VIBRATO)
        @test cents(peak_hz(p7, midi_to_hz(96); t0=0.05, dur=0.3), midi_to_hz(96)) > 5
        # guitar chord: each string is a few cents off, deterministically per seed
        chordph() = Phrase(acoustic_guitar, [(0.0, Note(n, 2.0, 0.7)) for n in (:E3, :Gs3, :B3)])
        a = render_mono(chordph(); seed=1)
        devs = [cents(peak_hz(a, midi_to_hz(n); tol=0.015), midi_to_hz(n)) for n in (52, 56, 59)]
        @test any(abs.(devs) .> 0.5)                # not mathematically perfect …
        @test all(abs.(devs) .< 15)                 # … but within the configured scatter
        clear_render_cache!()
        @test render_mono(chordph(); seed=1) == a
        b = render_mono(chordph(); seed=2)
        devs2 = [cents(peak_hz(b, midi_to_hz(n); tol=0.015), midi_to_hz(n)) for n in (52, 56, 59)]
        @test maximum(abs.(devs .- devs2)) > 0.3   # another "take" is tuned differently
        # pluck glide: the attack is sharper than the sustain
        g = render_note(electric_guitar, :E4, 1.0, 1.0; effects=false)
        early = cents(detect_pitch(g, SR; t0=0.005, dur=0.04, fmin=200), midi_to_hz(64))
        late = cents(detect_pitch(g, SR; t0=0.6, dur=0.1, fmin=200), midi_to_hz(64))
        @test early > late + 2
        # string stiffness: upper partials are progressively sharp
        s = render_note(acoustic_guitar, :E2, 2.0, 0.8)
        f1 = peak_hz(s, midi_to_hz(40); t0=0.1, dur=0.5, tol=0.02)
        f12 = peak_hz(s, 12 * f1; t0=0.1, dur=0.5, tol=0.01)
        @test 1200log2(f12 / (12f1)) > 1.0
    end

    @testset "double-tracking" begin
        st = render_stems(Phrase(distorted_guitar, [(0.0, Note(:E3, 1.0, 0.8))]))
        L, R = st[:guitars]
        @test L != R
        c = sum(L .* R) / sqrt(sum(abs2, L) * sum(abs2, R))
        @test c < 0.95                                      # two different takes, not a copy
    end
end
