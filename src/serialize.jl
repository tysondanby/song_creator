# src/serialize.jl
# JSON-friendly encoding of parameter values, effects, and vibrato (projects, fitted presets).

# ---------------------------------------------------------------------
# Value encoding (params, effects, vibrato) — JSON friendly, round-trippable
# ---------------------------------------------------------------------
"Encode a Julia value for JSON: Symbols become \":name\", tuples become arrays, structs get a \"type\" tag."
encode_value(x::Symbol) = ":" * String(x)
encode_value(x::Union{Real,AbstractString,Nothing,Bool}) = x isa AbstractFloat && !isfinite(x) ? (x > 0 ? "Inf" : "-Inf") : x
encode_value(x::Tuple) = Any[encode_value(v) for v in x]
encode_value(x::AbstractVector) = Any[encode_value(v) for v in x]
encode_value(x::AbstractDict) = Dict{String,Any}(string(k) => encode_value(v) for (k, v) in x)
encode_value(v::Vibrato) = merge(Dict{String,Any}("type" => "Vibrato"), Dict{String,Any}(string(k) => x for (k, x) in dict(v)))
encode_value(f::Formant) = Any[f.freq, f.bw, f.gain_db]
encode_value(m::SynthModel) = encode_value(model_name(m))
function encode_value(fx::AbstractEffect)
    fx isa ConvolutionReverb && return Dict{String,Any}("type" => "Reverb", "t60" => 2.0, "mix" => fx.mix)
    d = Dict{String,Any}("type" => string(nameof(typeof(fx))))
    for f in fieldnames(typeof(fx))
        d[string(f)] = encode_value(getfield(fx, f))
    end
    return d
end
encode_value(x) = string(x)

const EFFECT_TYPES = Dict("Gain" => Gain, "EQ" => EQ, "Drive" => Drive, "Cabinet" => Cabinet, "Compressor" => Compressor,
                          "Delay" => Delay, "Chorus" => Chorus, "Rotary" => Rotary, "Reverb" => Reverb)

"Decode a JSON value produced by `encode_value`."
function decode_value(x)
    if x isa AbstractString
        startswith(x, ":") && return Symbol(x[2:end])
        x == "Inf" && return Inf
        x == "-Inf" && return -Inf
        return x
    elseif x isa AbstractVector
        return Any[decode_value(v) for v in x]
    elseif x isa AbstractDict
        t = get(x, "type", nothing)
        if t == "Vibrato"
            return Vibrato(Dict{Symbol,Any}(Symbol(k) => v for (k, v) in x if k != "type"))
        elseif t !== nothing && haskey(EFFECT_TYPES, t)
            return decode_effect(x)
        end
        return Dict{Symbol,Any}(Symbol(k) => decode_value(v) for (k, v) in x)
    end
    return x
end

function decode_effect(x::AbstractDict)
    T = EFFECT_TYPES[x["type"]]
    if T === EQ
        return EQ([(Symbol(decode_value(b[1])), b[2], b[3], length(b) >= 4 ? b[4] : 0.0) for b in x["bands"]])
    elseif T === Cabinet
        return Cabinet(Symbol(decode_value(x["kind"])))
    elseif T === Gain
        return Gain(Float64(x["db"]))
    end
    kw = Dict{Symbol,Any}()
    for f in fieldnames(T)
        haskey(x, string(f)) && (kw[f] = convert(fieldtype(T, f), decode_value(x[string(f)])))
    end
    return T(; kw...)
end

"Decode a params object: keys → Symbols, nested dicts stay Dict{Symbol,Any}."
decode_params(x::Nothing) = nothing
decode_params(x::AbstractDict) = Dict{Symbol,Any}(Symbol(k) => decode_value(v) for (k, v) in x)

