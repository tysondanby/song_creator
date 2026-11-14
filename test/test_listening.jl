# Listening feedback (TODO #12): objective checks for each point in INSTRUMENT_CHANGES.md.
using TOML

@testset "Listening refinements (TODO #12)" begin
    flatness(x; t0=0.05, dur=0.6) = reference_features(x[1:min(end, round(Int, (t0 + dur) * SR))], SR)["flatness"]
    # prominence (dB) of the strongest peak in [lo, hi] Hz over the median level of that band
    function prominence(x, lo, hi; t0, dur)
        f, db = average_spectrum(x, SR; t0=t0, dur=dur, nfft=16384)
        m = (f .>= lo) .& (f .<= hi)
        return maximum(db[m]) - sort(db[m])[cld(count(m), 2)]
    end

    @testset "cymbals ring with audible tones, not just hiss" begin
        for inst in (crash_cymbal, china_cymbal, ride_cymbal, splash_cymbal)
            x = render_note(inst, 49, 0.2, 0.8)
            @test flatness(x) < -5                                     # white noise ≈ 0 dB
            @test prominence(x, 200, 3000; t0=0.8, dur=0.6) > 12       # discrete cymbal tones ring after 0.8 s
        end
        bell = render_note(ride_cymbal, 51, 0.5, 0.8; profile=:bell)
        @test flatness(bell) < flatness(render_note(ride_cymbal, 51, 0.5, 0.8))
    end

    @testset "toms ring out with a hollow body" begin
        for inst in (tom_high, tom_mid, tom_floor)
            x = render_note(inst, 45, 0.3, 0.9)
            @test amp_to_db(rms_at(x, 0.6, 0.05) / rms_at(x, 0.01, 0.03)) > -32    # still ringing at 0.6 s
            @test length(x) / SR > 0.8
            @test any(m -> m[1] == 1.27, profile_params(inst, nothing)[:modes])     # air-cavity mode
        end
    end

    @testset "rimshot and snares-off sound like a normal-size snare" begin
        function fund(x)
            f, db = average_spectrum(x, SR; t0=0.0, dur=0.08, nfft=8192)
            m = (f .>= 80) .& (f .<= 600)
            return f[m][argmax(db[m])]
        end
        for prof in (:rimshot, :snares_off)
            x = render_note(snare_drum, 38, 0.3, 0.9; profile=prof)
            @test fund(x) >= 190                                    # not a big low drum
            @test amp_to_db(rms_at(x, 0.35, 0.05) / maximum(abs, x)) < -35   # short
        end
    end

    @testset "electric piano vs acoustic (grand / upright) piano" begin
        ep = render_note(electric_piano, :C4, 2.0, 0.7)
        gp = render_note(piano, :C4, 2.0, 0.7)
        up = render_note(piano, :C4, 2.0, 0.7; profile=:upright)
        # the acoustic piano is closer to a real piano recording than the electric piano is …
        tg = TOML.parsefile(joinpath(@__DIR__, "reference_targets.toml"))["piano_c4_mf"]
        score(inst) = (y = render_note(inst, 60, tg["duration"], tg["velocity"]; vibrato=nothing)[1:min(end, tg["samples"])];
                       feature_distance(reference_features(y ./ maximum(abs, y), SR; midi=60), tg["features"])["score"])
        @test score(piano) < score(electric_piano)
        # … and its sympathetic strings make each partial shimmer (beat) as it decays
        shimmer(x) = (lv = [partial_amps(x, SR, midi_to_hz(60); n=4, t0=t, dur=0.05, nfft=8192)[2] for t in 0.3:0.05:1.6];
                      d = diff(lv); sum(abs, d .- sum(d) / length(d)) / length(d))
        @test shimmer(gp) > shimmer(ep)
        @test haskey(profile_params(piano, :upright)[:soundboard], :box_hz)
        @test gp != up
        @test electric_piano.name == "Electric Piano" && !haskey(electric_piano.params, :soundboard)
    end

    @testset "bowed strings: dense body response flickers under vibrato" begin
        for inst in (violin, cello)
            r = SynthEngine.fparam(inst.params, :ref_midi, 60.0)
            x = render_note(inst, r, 2.5, 0.8; vibrato=Vibrato(rate=5.5, depth=30.0, delay=0.0, fade=0.0))
            f0 = midi_to_hz(r)
            # level of harmonic 6 over successive 40 ms frames: body resonances make it fluctuate
            lv = [partial_amps(x, SR, f0; n=8, t0=t, dur=0.04, nfft=4096)[6] for t in 0.5:0.04:2.0]
            @test maximum(lv) - minimum(lv) > 4
            @test reference_features(x, SR; midi=r)["jagged"] > 3
        end
    end

    @testset "saxophone has a reed-buzz layer" begin
        p = profile_params(saxophone, nothing)
        @test p[:layers][1][:kind] == :sax && haskey(p, :pulse_noise)
        nolayer = with(saxophone; params=Dict(:layers => [], :pulse_noise => Dict(:level => -200.0)))
        @test render_note(saxophone, 66, 1.0, 0.8) != render_note(nolayer, 66, 1.0, 0.8)
    end

    @testset "new instruments" begin
        for (inst, m) in ((oboe, 69), (bassoon, 50), (french_horn, 60), (harpsichord, 60))
            x = render_note(inst, m, 1.0, 0.8)
            @test abs(cents(detect_pitch(x, SR; t0=0.2, dur=0.15, fmin=30.0), midi_to_hz(m))) < 35
        end
        # harpsichord: plucked (decays) and nearly velocity-insensitive
        h1 = render_note(harpsichord, 60, 1.0, 0.3); h2 = render_note(harpsichord, 60, 1.0, 1.0)
        @test maximum(abs, h2) / maximum(abs, h1) < 1.6
        @test :stopped in profile_names(french_horn) && :lute in profile_names(harpsichord)
    end
end
