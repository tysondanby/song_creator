# test/runtests.jl — run with `julia --project -e 'using Pkg; Pkg.test()'`
# Set SYNTHENGINE_QUICK=1 to skip the (slower) full instrument sample matrix.

using Test
using SynthEngine
using SynthEngine.Instruments
using Random

include("helpers.jl")

@testset "SynthEngine" begin
    include("test_pitch_theory.jl")
    include("test_envelope.jl")
    include("test_bugs.jl")
    include("test_expression.jl")
    include("test_profiles.jl")
    include("test_timing.jl")
    include("test_tuning.jl")
    include("test_mixing.jl")
    include("test_project_midi.jl")
    include("test_elements.jl")
    include("test_instruments.jl")
    include("test_listening.jl")
    include("test_lyrics.jl")
    include("test_references.jl")
end
