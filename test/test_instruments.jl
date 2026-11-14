# The instrument test (TODO #7): every instrument × profile renders a matrix of notes
# (low/mid/high × soft/loud) and a short demo phrase to test/output/instruments/, and each
# render is checked for sanity, clicks, pitch, velocity→timbre, determinism, and against the
# committed regression fingerprints (test/fingerprints.json; re-bless with
# `julia --project test/bless_fingerprints.jl` after intentional sound changes).

const FINGERPRINT_FILE = joinpath(@__DIR__, "fingerprints.json")
const INST_OUT = joinpath(TEST_OUT, "instruments")

"Pitches to test for an instrument: its reference pitch ± an octave (± a fifth for voices)."
function test_pitches(inst)
    ref = SynthEngine.fparam(inst.params, :ref_midi, 60.0)
    inst.is_percussion && return [ref]
    span = get(inst.params, :bus, :main) == :vocals ? 7.0 : 12.0
    return QUICK ? [ref] : [ref - span, ref, ref + span]
end

"Notes are held 1 s; one-shots ring naturally."
const NOTE_DUR = 1.0

"Expected sounding pitch (tuning, stretch) — before random intonation scatter."
function expected_hz(inst, prof, midi)
    p = profile_params(inst, prof)
    m = midi + get(p, :stretch, 0.0) * SynthEngine.railsback_cents(midi) / 100
    return midi_to_hz(m)
end

octave_cents(c) = minimum(abs, (c, c - 1200, c + 1200, c - 2400))

"Is this sound pitched (should its f0 be checked)?"
pitched(inst, prof) = !inst.is_percussion && inst.preset != "bells"

demo_phrase(inst, prof) = if inst.is_percussion
    Phrase(inst, [(t, Note(inst, 0, 0.2, v; profile=prof)) for (t, v) in ((0.0, 0.9), (0.5, 0.5), (0.75, 0.7), (1.0, 1.0))])
else
    r = SynthEngine.fparam(inst.params, :ref_midi, 60.0)
    steps = get(inst.params, :bus, :main) == :vocals ? [0, 2, 4, 5, 7, 5, 4, 0] : [0, 4, 7, 12, 7, 4, 0, -12]
    Phrase(inst, [((i - 1) * 0.3, Note(inst, r + s, 0.28, 0.75; profile=prof)) for (i, s) in enumerate(steps)])
end

@testset "Instrument test suite (TODO #7)" begin
    fingerprints = isfile(FINGERPRINT_FILE) ? SynthEngine.JSON.parse(read(FINGERPRINT_FILE, String)) : nothing
    fingerprints === nothing && @warn "No $FINGERPRINT_FILE — run test/bless_fingerprints.jl to create it"
    mkpath(INST_OUT)
    for key in preset_names()
        inst = PRESETS[key]
        @testset "$key" begin
            dir = joinpath(INST_OUT, key)
            mkpath(dir)
            for prof in profile_names(inst)
                pf = prof == :default ? nothing : prof
                for midi in test_pitches(inst), vel in (0.3, 0.9)
                    x = render_note(inst, midi, NOTE_DUR, vel; profile=pf)
                    tag = "$(prof)_$(midi_to_name(midi))_v$(round(Int, 100vel))"
                    # --- signal sanity
                    @test all(isfinite, x)
                    pk = maximum(abs, x)
                    @test 1e-4 < pk < 4.0
                    body = x[1:min(end, round(Int, 0.5SR))]
                    @test abs(sum(body) / length(body)) < 0.02pk                 # no DC offset
                    # --- clicks: starts from silence and ends at exactly zero
                    @test abs(x[1]) < 0.05pk
                    @test abs(x[end]) < 1e-6
                    @test maximum(abs, x[end - 20:end]) < 0.01pk
                    # --- pitch
                    if pitched(inst, pf) && vel > 0.5
                        f = detect_pitch(x, SR; t0=min(0.25, length(x) / SR / 3), dur=0.15, fmin=25.0)
                        @test !isnan(f) && octave_cents(1200log2(f / expected_hz(inst, pf, midi))) < 35
                    end
                    QUICK || write_wav(joinpath(dir, tag * ".wav"), x ./ max(pk, 1e-9) .* 0.9, SR; bits=16)
                end
                # --- velocity changes timbre, not just level
                r = SynthEngine.fparam(inst.params, :ref_midi, 60.0)
                soft = render_note(inst, r, NOTE_DUR, 0.25; profile=pf)
                loud = render_note(inst, r, NOTE_DUR, 1.0; profile=pf)
                if pitched(inst, pf)
                    # harmonic brightness: partials 4… (up to 5 kHz) relative to the strongest
                    f0 = expected_hz(inst, pf, r)
                    K = clamp(floor(Int, 5000 / f0), 5, 40)
                    hb(x) = (pa = partial_amps(x, SR, f0; n=K, t0=0.02, dur=0.3); sum(max.(pa[4:K], -60)) / (K - 3))
                    @test hb(loud) >= hb(soft) - 1.0
                else
                    @test spectral_centroid(loud, SR; dur=0.3) >= 0.97 * spectral_centroid(soft, SR; dur=0.3)
                end
                @test maximum(abs, loud) > maximum(abs, soft)
                # --- demo phrase through the default mixer
                QUICK || begin
                    L, R = mix(render_stems(demo_phrase(inst, pf)), default_mixer(), SR)
                    @test all(isfinite, L) && all(isfinite, R)
                    write_wav(joinpath(dir, "$(prof)_demo.wav"), L ./ max(maximum(abs, L), 1e-9) .* 0.9,
                              R ./ max(maximum(abs, R), 1e-9) .* 0.9, SR; bits=16)
                end
                # --- regression fingerprint
                if fingerprints !== nothing
                    fk = "$key/$prof"
                    @test haskey(fingerprints, fk)
                    if haskey(fingerprints, fk)
                        x = render_note(inst, r, NOTE_DUR, 0.8; profile=pf)
                        d = fingerprint_distance(fingerprint(x, SR), fingerprints[fk])
                        ok = d["body"] < 3 && d["attack"] < 5 && d["tail"] < 6 && d["env"] < 4 && d["centroid_cents"] < 150
                        ok || @info "fingerprint drift" fk d
                        @test ok
                    end
                end
            end
            # --- determinism
            r = SynthEngine.fparam(inst.params, :ref_midi, 60.0)
            @test render_note(inst, r, 0.5, 0.7; seed=3) == render_note(inst, r, 0.5, 0.7; seed=3)
        end
    end
end

# Plausible spectral-centroid ranges (Hz) at each instrument's reference pitch/velocity —
# family-level acoustics, not fitted values, so gross timbre breakage is caught.
const CENTROID_RANGES = Dict(
    "kick_drum" => (30, 1500), "electric_bass" => (60, 1500), "synth_bass" => (60, 1500),
    "cello" => (200, 3000), "violin" => (800, 6000), "piano" => (200, 3000), "organ" => (150, 3000),
    "acoustic_guitar" => (150, 2500), "electric_guitar" => (300, 4000), "distorted_guitar" => (500, 5000),
    "trumpet" => (800, 5000), "trombone" => (300, 3000), "french_horn" => (150, 2500), "oboe" => (600, 5000),
    "bassoon" => (200, 3000), "harpsichord" => (500, 6000), "electric_piano" => (200, 3000), "tuba" => (100, 3000), "flute" => (600, 6000),
    "clarinet" => (400, 4000), "saxophone" => (600, 5000), "soprano" => (300, 3000), "alto" => (300, 3000),
    "tenor" => (300, 3000), "bass_voice" => (300, 3000), "bells" => (500, 6000), "synth_lead" => (500, 8000),
    "synth_pad" => (200, 5000), "snare_drum" => (1000, 10000), "rimshot" => (1000, 12000),
    "tom_high" => (100, 4000), "tom_mid" => (100, 4000), "tom_floor" => (100, 4000), "cowbell" => (400, 4000),
    "clap" => (1000, 8000), "hihat_closed" => (3000, 15000), "hihat_open" => (3000, 15000),
    "crash_cymbal" => (3000, 15000), "ride_cymbal" => (3000, 15000), "china_cymbal" => (3000, 15000),
    "splash_cymbal" => (3000, 15000), "shaker" => (3000, 15000), "tambourine" => (3000, 15000),
)

@testset "Signal structure: lengths, silence, joins, timbre ranges" begin
    @testset "every preset has a centroid range and sits inside it" begin
        for k in preset_names()
            @test haskey(CENTROID_RANGES, k)
            haskey(CENTROID_RANGES, k) || continue
            inst = PRESETS[k]
            x = render_note(inst, SynthEngine.fparam(inst.params, :ref_midi, 60.0), 1.0, 0.8)
            lo, hi = CENTROID_RANGES[k]
            c = spectral_centroid(x, SR; dur=0.3)
            lo <= c <= hi || @info "centroid out of range" k c (lo, hi)
            @test lo <= c <= hi
        end
    end
    flat = sine_inst(env=Dict(:attack => 0.01, :release => 0.1))
    @testset "output length" begin
        @test length(render_note(flat, 69, 0.5, 0.8)) / SR ≈ 0.6 atol = 0.002          # gate + release
        st = render_stems(Composition([(1.0, Phrase(flat, [(0.0, Note(flat, 69, 0.5, 0.8))]))]))
        @test length(st[:main][1]) / SR ≈ 1.6 atol = 0.002
        # a decaying one-shot ends when it reaches the −80 dB floor, not at an arbitrary length
        bell = render_note(bells, 84, 0.2, 0.8)
        @test 1.0 < length(bell) / SR < 30
    end
    @testset "silence where expected" begin
        x = render_mono(Composition([(1.0, Phrase(flat, [(0.0, Note(flat, 69, 0.3, 0.8))]))]))
        @test all(==(0.0), x[1:SR])                     # nothing before the first onset
        @test all(==(0.0), x[round(Int, 1.41SR):end])   # nothing after the release ends
    end
    @testset "no clicks at legato joins or chokes" begin
        leg = render_mono(Phrase(flat, [(0.0, Note(:A4, 0.5, 0.8)), (0.5, Note(:C5, 0.5, 0.8; legato=true)),
                                        (1.0, Note(:E5, 0.5, 0.6; legato=true))]; mono=true))
        @test max_discontinuity(leg) < 4
        ring = Instrument("Ring", AdditiveModel(); params=Dict(:partials => [(1.0, 0.0, 1.0)], :partial_t60 => 3.0,
                          :gate_mode => :one_shot, :choke_group => :ring, :env => Dict(:attack => 0.005, :release => 0.05)),
                          normalize=false)
        ch = render_mono(Phrase(ring, [(0.0, Note(ring, :A4, 0.1, 0.9)), (0.4, Note(ring, :A4, 0.1, 0.9))]))
        @test max_discontinuity(ch) < 4
        @test rms_at(ch, 0.38, 0.02) > 0.1 && length(ch) / SR < 0.4 + 1.35 * 3.0 + 0.1
    end
end
