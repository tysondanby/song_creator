# Reference matching (TODO #2): every library instrument that has a reference recording
# must keep matching it. The committed targets (test/reference_targets.toml) hold only
# numbers derived from the recordings (spectra, partials, decays, envelopes). When the
# recordings themselves are cached locally (tools/fetch_references.jl), the test also
# writes synth-vs-reference A/B listening files to test/output/references/.

using TOML, WAV

const TARGETS_FILE = joinpath(@__DIR__, "reference_targets.toml")
const REF_CACHE = joinpath(@__DIR__, "..", "references", "cache")

"Render the synth counterpart of a reference target exactly as the fitting tools do."
function counterpart(t)
    inst = preset(t["preset"])
    prof = haskey(t, "profile") ? Symbol(t["profile"]) : nothing
    midi = get(t, "play_midi", t["midi"] > 0 ? t["midi"] : SynthEngine.fparam(inst.params, :ref_midi, 60.0))
    y = render_note(inst, midi, t["duration"], t["velocity"]; profile=prof, seed=1, vibrato=nothing)
    haskey(t, "bandlimit_hz") && (y = SynthEngine.bandlimit(y, t["bandlimit_hz"], SR))
    y = y[1:min(length(y), t["samples"])]
    return y ./ (maximum(abs, y) + 1e-12)
end

@testset "Reference matching (TODO #2)" begin
    if !isfile(TARGETS_FILE)
        @warn "No $TARGETS_FILE — run tools/compare_references.jl --write-targets"
        @test_skip false
    else
        targets = TOML.parsefile(TARGETS_FILE)
        outdir = joinpath(TEST_OUT, "references")
        mkpath(outdir)
        for (id, t) in sort(collect(targets), by=first)
            @testset "$id" begin
                y = counterpart(t)
                fs = reference_features(y, SR; midi=t["midi"])
                d = feature_distance(fs, t["features"]; sustained=get(t, "sustained", false))
                d["score"] <= t["max_score"] || @info "reference drift" id d t["max_score"]
                @test d["score"] <= t["max_score"]       # no regression from the fitted match
                @test d["bands"] < 16                    # spectrum within ~16 dB/band on average
                haskey(d, "partials") && @test d["partials"] < 14
                if haskey(t["features"], "f0")
                    @test abs(1200log2(fs["f0"] / t["features"]["f0"])) < 100
                end
                ref = joinpath(REF_CACHE, "$id.wav")
                if isfile(ref)
                    x, fsr = wavread(ref)
                    x = vec(x)[1:min(length(x), t["samples"])]
                    x ./= maximum(abs, x)
                    lsd = log_spectral_distance(y, x, SR; t0=0.0, dur=min(0.5, length(x) / SR))
                    @test lsd < get(t, "max_lsd", 20.0) && lsd < 30   # no regression; sane absolute bound
                    write_wav(joinpath(outdir, "$(id)_AB.wav"), vcat(0.9 .* y, zeros(round(Int, 0.6SR)), 0.9 .* x), SR; bits=16)
                end
            end
        end
    end
end
