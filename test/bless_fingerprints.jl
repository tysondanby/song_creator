# test/bless_fingerprints.jl
# Re-record the regression fingerprints after an intentional change to how instruments
# sound:   julia --project test/bless_fingerprints.jl
# (Compact spectral/envelope summaries only — no audio is committed.)

using SynthEngine, SynthEngine.Instruments

const SR = 44100
out = Dict{String,Any}()
for key in preset_names()
    inst = PRESETS[key]
    r = SynthEngine.fparam(inst.params, :ref_midi, 60.0)
    for prof in profile_names(inst)
        x = render_note(inst, r, 1.0, 0.8; profile=prof == :default ? nothing : prof)
        fp = fingerprint(x, SR)
        out["$key/$prof"] = Dict(k => v isa AbstractVector ? round.(v; digits=2) : round(v; digits=3) for (k, v) in fp)
    end
end
f = joinpath(@__DIR__, "fingerprints.json")
open(io -> SynthEngine.JSON.json(io, SynthEngine._sorted(out); pretty=1), f, "w")
println("blessed $(length(out)) fingerprints → $f")
