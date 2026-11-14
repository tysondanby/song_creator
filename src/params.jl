# src/params.jl
# Instrument parameter sets, profile overrides, and time-varying profile morphs.

const Params = Dict{Symbol,Any}

"Merge `overrides` on top of `base` (shallow; nested Dicts are merged one level deep)."
function merge_params(base::Params, overrides::AbstractDict)
    out = copy(base)
    for (k, v) in overrides
        k = Symbol(k)
        if v isa AbstractDict && get(out, k, nothing) isa AbstractDict
            out[k] = merge(Dict{Symbol,Any}(Symbol(a) => b for (a, b) in out[k]),
                           Dict{Symbol,Any}(Symbol(a) => b for (a, b) in v))
        else
            out[k] = v
        end
    end
    return out
end

# only floating-point values blend; integers (counts, seeds, harmonic numbers) switch
_isnumeric(x) = x isa AbstractFloat
_isnumarray(x) = x isa AbstractArray && !isempty(x) && all(v -> v isa Real || _isnumarray(v) || v isa Tuple, x)

"Interpolate two parameter values. Numbers and (nested) numeric arrays/tuples blend; anything else switches at w = 0.5."
function lerp_param(a, b, w::Float64)
    if _isnumeric(a) && _isnumeric(b)
        return (1 - w) * a + w * b
    elseif a isa Tuple && b isa Tuple && length(a) == length(b)
        return Tuple(lerp_param(a[i], b[i], w) for i in eachindex(a))
    elseif a isa AbstractArray && b isa AbstractArray && length(a) == length(b) && (_isnumarray(a) || eltype(a) <: Formant)
        return [lerp_param(a[i], b[i], w) for i in eachindex(a)]
    elseif a isa Formant && b isa Formant
        return Formant((1 - w) * a.freq + w * b.freq, (1 - w) * a.bw + w * b.bw, (1 - w) * a.gain_db + w * b.gain_db)
    elseif a isa AbstractDict && b isa AbstractDict
        out = Dict{Symbol,Any}()
        for k in union(keys(a), keys(b))
            out[k] = haskey(a, k) && haskey(b, k) ? lerp_param(a[k], b[k], w) : (haskey(b, k) && w >= 0.5 ? b[k] : get(a, k, b[k]))
        end
        return out
    end
    return w < 0.5 ? a : b
end

"Blend two whole parameter sets."
function lerp_params(a::Params, b::Params, w::Float64)
    w <= 0 && return a
    w >= 1 && return b
    out = Params()
    for k in union(keys(a), keys(b))
        if haskey(a, k) && haskey(b, k)
            out[k] = lerp_param(a[k], b[k], w)
        else
            out[k] = haskey(a, k) ? a[k] : b[k]
        end
    end
    return out
end

"""
A time-varying parameter set: resolved profile parameters at a list of times
(seconds from note onset), linearly interpolated between stops. A single stop is static.
"""
struct ParamTrack
    times::Vector{Float64}
    sets::Vector{Params}
end
ParamTrack(p::Params) = ParamTrack([0.0], [p])

"Parameters at time `t` (seconds since note onset)."
function params_at(pt::ParamTrack, t::Real)
    n = length(pt.times)
    (n == 1 || t <= pt.times[1]) && return pt.sets[1]
    t >= pt.times[end] && return pt.sets[end]
    i = searchsortedlast(pt.times, t)
    t0, t1 = pt.times[i], pt.times[i + 1]
    w = t1 > t0 ? (t - t0) / (t1 - t0) : 1.0
    return lerp_params(pt.sets[i], pt.sets[i + 1], Float64(w))
end

is_static(pt::ParamTrack) = length(pt.sets) == 1

"Look up a parameter with a default."
@inline param(p::Params, k::Symbol, default) = get(p, k, default)
"Numeric parameter as Float64 (type-asserted so model inner loops stay type-stable)."
@inline fparam(p::AbstractDict, k::Symbol, default::Real)::Float64 = Float64(get(p, k, default))
"Integer parameter."
@inline iparam(p::AbstractDict, k::Symbol, default::Integer)::Int = round(Int, get(p, k, default))
"Type-asserting conversions for values pulled out of parameter Dicts."
@inline _f(x)::Float64 = Float64(x)
@inline _i(x)::Int = round(Int, x)
