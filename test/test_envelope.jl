@testset "Envelopes & decay (TODO #3)" begin
    ε = 1e-9
    curves = (LINEAR, EXPONENTIAL, -3.0, 5.0)
    @testset "continuity at every join (curve $c)" for c in curves
        env = Envelope(attack=0.02, decay=0.1, sustain=0.6, release=0.3, peak=1.0, attack_curve=c, decay_curve=c,
                       release_curve=c, sustain_amps=[0.7, 0.3], sustain_rates=[3.0, 0.5])
        for gate in (0.005, 0.02, 0.05, 0.12, 0.5, 2.0)   # gate-off during attack, at peak, in decay, in sustain
            # gate-off join: release starts at exactly the level reached
            @test abs(envelope_level(env, gate - ε, gate) - envelope_level(env, gate + ε, gate)) < 1e-6
            # attack → decay and decay → sustain joins
            for tj in (0.02, 0.12)
                tj < gate && @test abs(envelope_level(env, tj - ε, gate) - envelope_level(env, tj + ε, gate)) < 1e-6
            end
            # ends at exactly zero
            @test envelope_level(env, gate + env.release + 1e-6, gate) == 0.0
            @test envelope_level(env, gate + env.release - 1e-12, gate) ≈ 0.0 atol = 1e-6
        end
        @test envelope_level(env, 0.0, 1.0) == 0.0
        @test envelope_level(env, 0.02, 1.0) ≈ 1.0
        @test envelope_level(env, 0.12, 1.0) ≈ 0.6
    end

    @testset "sustain decays as a sum of exponentials" begin
        env = Envelope(attack=0.0, decay=0.0, sustain=1.0, release=0.1, sustain_amps=[0.75, 0.25], sustain_rates=[5.0, 0.5])
        for τ in (0.1, 0.5, 2.0)
            @test envelope_level(env, τ, 10.0) ≈ 0.75exp(-5τ) + 0.25exp(-0.5τ) rtol = 1e-9
        end
        # T60 helper and envelope_from(:sustain_t60)
        @test t60_to_rate(2.0) ≈ log(1000) / 2
        e2 = envelope_from(Dict(:attack => 0.0, :sustain_t60 => [2.0]), 261.63)
        @test envelope_level(e2, 2.0, 10.0) ≈ 1e-3 rtol = 1e-6       # −60 dB after T60
        # pitch-dependent decay: an octave up decays 2^exp times faster
        hi = envelope_from(Dict(:attack => 0.0, :sustain_t60 => [2.0], :pitch_exp => 1.0, :ref_hz => 261.63), 2 * 261.63)
        @test hi.sustain_rates[1] ≈ 2 * e2.sustain_rates[1]
        # a decaying sustain ends the note early (silence) even if the gate is long
        @test envelope_length(e2, 100.0) < 3.0
        @test envelope_length(Envelope(attack=0.01, release=0.2), 1.0) ≈ 1.2
    end

    @testset "legacy two-argument Envelope" begin
        e = Envelope(0.05, 0.2)
        @test e.attack == 0.05 && e.release == 0.2 && e.sustain == 1.0
        @test envelope_level(e, 0.025, 1.0) ≈ 0.5
        @test envelope_level(e, 1.1, 1.0) ≈ 0.5
    end

    @testset "rendered notes have no clicks at stage joins" begin
        for (gate, env) in ((0.004, Dict(:attack => 0.01, :decay => 0.05, :sustain => 0.5, :release => 0.05)),
                            (0.03, Dict(:attack => 0.01, :decay => 0.05, :sustain => 0.5, :release => 0.05)),
                            (0.5, Dict(:attack => 0.002, :decay => 0.1, :sustain => 0.4, :release => 0.02, :sustain_t60 => [1.0])))
            inst = sine_inst(env=env)
            x = render_note(inst, 69, gate, 1.0)
            @test max_discontinuity(x) < 4.0
            @test abs(x[1]) < 1e-3 && abs(x[end]) < 1e-9
        end
    end
end
