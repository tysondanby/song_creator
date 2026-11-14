# src/instrument.jl
# Instruments: a synthesis model + a default parameter set + named profiles
# (articulations) that override parts of it.

"A synthesis model (additive, plucked string, drum, source-filter, …)."
abstract type SynthModel end

"An audio effect. Effects are immutable descriptions; state is created per `process!` call."
abstract type AbstractEffect end

"""
Everything a model needs to synthesize one voice.

- `freq`: per-sample frequency (Hz) including bends, vibrato, glides, and modulations.
- `gate`: seconds until gate-off (`Inf` for one-shot percussion).
- `params`: (possibly time-varying) resolved profile parameters.
- `legato_onsets`: sample indices where legato-connected notes begin (no re-attack).
"""
struct VoiceContext
    sr::Float64
    n::Int
    gate::Float64
    freq::Vector{Float64}
    midi::Float64
    velocity::Float64
    params::ParamTrack
    rng::Xoshiro
    legato_onsets::Vector{Int}
end

"Raw (pre-envelope) signal of one voice. Every model implements this."
function synthesize end

"""
    Instrument(name, model; params=Dict(), profiles=Dict(), volume=1.0, effects=[],
               percussion=false, preset="", normalize=true)

A playable instrument.

- `params`: default-profile parameters read by the model, plus common keys:
  `:env` (Dict of envelope settings, see `envelope_from`), `:gate_mode` (`:gated` or
  `:one_shot`), `:mono` (Bool), `:choke_group` (Symbol), `:vibrato` (`Vibrato`/Dict),
  `:pan` (−1…1), `:bus` (Symbol), `:ref_midi` (calibration pitch), `:vel_amount` (0–1, how
  much velocity scales loudness; default 1), `:layers` (extra models blended into each voice).
- `profiles`: `Dict(:muted => Dict(...overrides...))`; unspecified keys inherit from the
  default profile.
- `volume`: mixing level. With `normalize=true` the instrument is first calibrated so
  its default profile has a standard short-term loudness, then scaled by `volume`.
- `effects`: insert chain applied to each phrase played on the instrument (pre-pan).
"""
struct Instrument
    name::String
    model::SynthModel
    params::Params
    profiles::Dict{Symbol,Params}
    volume::Float64
    effects::Vector{AbstractEffect}
    is_percussion::Bool
    preset::String
    resolved::Dict{Symbol,Params}
end

const DEFAULT_PROFILE = :default

function Instrument(name::AbstractString, model::SynthModel; params::AbstractDict=Params(),
                    profiles::AbstractDict=Dict{Symbol,Params}(), volume::Real=1.0,
                    effects::AbstractVector=AbstractEffect[], percussion::Bool=false,
                    preset::AbstractString="", normalize::Bool=true)
    p = Params(Symbol(k) => v for (k, v) in params)
    profs = Dict{Symbol,Params}(Symbol(k) => Params(Symbol(a) => b for (a, b) in v) for (k, v) in profiles)
    resolved = Dict{Symbol,Params}(DEFAULT_PROFILE => p)
    for (k, v) in profs
        resolved[k] = merge_params(p, v)
    end
    inst = Instrument(String(name), model, p, profs, Float64(volume), AbstractEffect[effects...],
                      percussion, String(preset), resolved)
    if normalize
        g = calibration_gain(inst)
        inst = Instrument(inst.name, model, p, profs, Float64(volume) * g, inst.effects, percussion,
                          inst.preset, resolved)
    end
    return inst
end

"Copy of an instrument with some fields replaced (no re-calibration unless `normalize=true`)."
function with(inst::Instrument; name=inst.name, params=nothing, profiles=nothing, volume=nothing,
              effects=inst.effects, preset=inst.preset, normalize::Bool=false)
    p = params === nothing ? inst.params : merge_params(inst.params, params)
    # profile overrides refine existing profiles (keys not mentioned keep their values)
    profs = profiles === nothing ? inst.profiles :
            merge(inst.profiles, Dict{Symbol,Params}(Symbol(k) => merge_params(get(inst.profiles, Symbol(k), Params()),
                                                                                Params(Symbol(a) => b for (a, b) in v))
                                                     for (k, v) in profiles))
    vol = volume === nothing ? inst.volume : Float64(volume)
    if normalize
        return Instrument(name, inst.model; params=p, profiles=profs, volume=vol, effects=effects,
                          percussion=inst.is_percussion, preset=preset, normalize=true)
    end
    resolved = Dict{Symbol,Params}(DEFAULT_PROFILE => p)
    for (k, v) in profs
        resolved[k] = merge_params(p, v)
    end
    return Instrument(String(name), inst.model, p, profs, vol, AbstractEffect[effects...],
                      inst.is_percussion, preset, resolved)
end

"An instrument whose default profile is one of its profiles (e.g. `rimshot = default_profile(snare, :rimshot)`)."
function default_profile(inst::Instrument, profile::Symbol; name=inst.name, preset=inst.preset)
    haskey(inst.resolved, profile) || throw(ArgumentError("$(inst.name) has no profile :$profile"))
    p = inst.resolved[profile]
    profs = Dict{Symbol,Params}(k => v for (k, v) in inst.profiles if k != profile)
    profs[:standard] = Params(k => v for (k, v) in inst.params)
    return Instrument(name, inst.model; params=p, profiles=profs, volume=inst.volume, effects=inst.effects,
                      percussion=inst.is_percussion, preset=preset, normalize=false)
end

const MODEL_NAMES = Dict{Symbol,Any}()

"""
The model used for a note: the instrument's, unless the profile sets `:model` (a
`SynthModel` or one of `:additive, :pluck, :drum, :sourcefilter, :va`) — e.g. violin
pizzicato switches to the plucked-string model.
"""
function model_of(inst::Instrument, p::Params)
    m = get(p, :model, nothing)
    m === nothing && return inst.model
    m isa SynthModel && return m
    return MODEL_NAMES[Symbol(m)]()
end

model_name(m::SynthModel) = (for (k, v) in MODEL_NAMES; v() isa typeof(m) && return k; end; Symbol(nameof(typeof(m))))

"Resolved parameters of a profile (`:default` if `nothing`)."
function profile_params(inst::Instrument, profile::Union{Nothing,Symbol})
    profile === nothing && return inst.resolved[DEFAULT_PROFILE]
    haskey(inst.resolved, profile) && return inst.resolved[profile]
    throw(ArgumentError("Instrument \"$(inst.name)\" has no profile :$profile " *
                        "(available: $(join(sort(collect(keys(inst.resolved))), ", ")))"))
end

profile_names(inst::Instrument) = sort(collect(keys(inst.resolved)))

Base.show(io::IO, inst::Instrument) =
    print(io, "Instrument(\"", inst.name, "\", ", nameof(typeof(inst.model)), ", profiles=", profile_names(inst), ")")

"""
Build an `Envelope` from an `:env` parameter Dict. Keys: `attack, decay, sustain, release,
peak, attack_curve, decay_curve, release_curve, floor_db`, and either `sustain_t60`
(vector of decay times to −60 dB, `Inf` = no decay) or `sustain_rates` (1/s), with
optional `sustain_amps` weights. `pitch_exp`/`ref_hz` make decay pitch-dependent.
Curves may be numbers or `:linear` / `:exp`.
"""
function envelope_from(d::AbstractDict, f::Real)
    g(k, dflt) = get(d, k, dflt)
    curve(x) = x === :linear ? LINEAR : x === :exp ? EXPONENTIAL : Float64(x)
    rates = if haskey(d, :sustain_rates)
        Float64.(collect(d[:sustain_rates]))
    elseif haskey(d, :sustain_t60)
        Float64[t60_to_rate(t) for t in d[:sustain_t60]]
    else
        [0.0]
    end
    amps = haskey(d, :sustain_amps) ? Float64.(collect(d[:sustain_amps])) : fill(1.0, length(rates))
    env = Envelope(attack=g(:attack, 0.01), decay=g(:decay, 0.0), sustain=g(:sustain, 1.0),
                   release=g(:release, 0.1), peak=g(:peak, 1.0),
                   attack_curve=curve(g(:attack_curve, LINEAR)), decay_curve=curve(g(:decay_curve, EXPONENTIAL)),
                   release_curve=curve(g(:release_curve, EXPONENTIAL)), sustain_amps=amps,
                   sustain_rates=rates, floor_db=g(:floor_db, -80.0))
    return pitch_scaled(env, f, g(:ref_hz, 261.63), g(:pitch_exp, 0.0))
end
envelope_from(e::Envelope, f::Real) = e
envelope_from(::Nothing, f::Real) = Envelope()
