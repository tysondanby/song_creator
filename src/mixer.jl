# src/mixer.jl
# Named buses with gain, pan, insert effects, and sends (e.g. a shared reverb), summed
# into a master bus. Replaces the ad-hoc "MIXER" volume tweaks of the old scripts.

"""
    Bus(name; gain_db=0, pan=0, effects=[], sends=Dict(), output=:master)

A mixer channel. Phrases are routed to buses by name (see `phrase_bus`). `sends` maps a
destination bus to a linear send level (post-fader), e.g. `Dict(:reverb => 0.25)`.
"""
struct Bus
    name::Symbol
    gain_db::Float64
    pan::Float64
    effects::Vector{AbstractEffect}
    sends::Dict{Symbol,Float64}
    output::Symbol
end
Bus(name::Symbol; gain_db::Real=0.0, pan::Real=0.0, effects=AbstractEffect[], sends=Dict{Symbol,Float64}(),
    output::Symbol=:master) =
    Bus(name, Float64(gain_db), Float64(pan), AbstractEffect[effects...],
        Dict{Symbol,Float64}(Symbol(k) => Float64(v) for (k, v) in sends), output)

"""
    Mixer(buses; master_effects=[])

A set of buses. Phrases routed to a bus that isn't defined go straight to `:main`
(which goes to master).
"""
struct Mixer
    buses::Dict{Symbol,Bus}
    master_effects::Vector{AbstractEffect}
end
Mixer(buses::AbstractVector{Bus}; master_effects=AbstractEffect[]) =
    Mixer(Dict(b.name => b for b in buses), AbstractEffect[master_effects...])

"""
    default_mixer(; reverb=Reverb(t60=1.6, damping=0.45, predelay=0.018), reverb_send=0.18)

Buses for every instrument family (drums, bass, guitars, keys, strings, brass, winds,
vocals, synths, main) with gentle bus EQ/compression, all sending to a shared room reverb.
"""
function default_mixer(; reverb::AbstractEffect=Reverb(t60=1.6, damping=0.45, predelay=0.018), reverb_send::Real=0.18)
    s(x) = Dict(:reverb => reverb_send * x)
    buses = [
        Bus(:main; sends=s(1.0)),
        Bus(:drums; effects=[EQ([(:highshelf, 6000, 0.7, -2.5)]), Compressor(threshold_db=-14, ratio=3, attack=0.004, release=0.12, makeup_db=1.5)], sends=s(0.6)),
        Bus(:bass; effects=[Compressor(threshold_db=-16, ratio=4, attack=0.01, release=0.15, makeup_db=1.0)], sends=s(0.1)),
        Bus(:guitars; effects=[EQ([(:highpass, 70, 0.7, 0)])], sends=s(0.6)),
        Bus(:keys; sends=s(1.0)),
        Bus(:strings; sends=s(1.4)),
        Bus(:brass; sends=s(1.2)),
        Bus(:winds; sends=s(1.2)),
        Bus(:vocals; effects=[Compressor(threshold_db=-18, ratio=2.5, attack=0.01, release=0.1, makeup_db=1.0)], sends=s(1.5)),
        Bus(:synths; effects=[Chorus(rate=0.4, depth_ms=2.0, mix=0.25)], sends=s(0.8)),
        Bus(:reverb; effects=[reverb]),
    ]
    return Mixer(buses)
end

"A mixer with no effects at all (every bus straight to master)."
dry_mixer() = Mixer(Bus[Bus(:main)])

"Topological order of buses so every bus is processed after everything feeding it."
function _bus_order(mx::Mixer, present::AbstractVector{Symbol})
    names = union(present, collect(keys(mx.buses)))
    feeds = Dict{Symbol,Vector{Symbol}}(n => Symbol[] for n in names)
    for n in names
        b = get(mx.buses, n, nothing)
        b === nothing && continue
        for d in keys(b.sends)
            d in names && push!(feeds[d], n)
        end
        b.output != :master && b.output in names && push!(feeds[b.output], n)
    end
    order = Symbol[]
    visiting = Set{Symbol}()
    function visit(n)
        n in order && return
        n in visiting && throw(ArgumentError("Mixer routing loop at bus :$n"))
        push!(visiting, n)
        foreach(visit, feeds[n])
        delete!(visiting, n)
        push!(order, n)
    end
    foreach(visit, names)
    return order
end

"""
    mix(stems, mixer, sr) -> (L, R)

Run stems through the mixer: bus effects (with room for tails), gain/pan, sends, and
master effects.
"""
function mix(stems::Stems, mx::Mixer, sr::Real)
    isempty(stems) && return (Float64[], Float64[])
    n0 = length(first(values(stems))[1])
    tail = 0.0
    for b in values(mx.buses), fx in b.effects
        tail = max(tail, tail_seconds(fx))
    end
    for fx in mx.master_effects
        tail = max(tail, tail_seconds(fx))
    end
    n = n0 + ceil(Int, tail * sr)
    bufs = Dict{Symbol,Tuple{Vector{Float64},Vector{Float64}}}()
    for (k, (L, R)) in stems
        bus = haskey(mx.buses, k) ? k : :main
        BL, BR = get!(() -> (zeros(n), zeros(n)), bufs, bus)
        @views BL[1:length(L)] .+= L
        @views BR[1:length(R)] .+= R
    end
    ML, MR = zeros(n), zeros(n)
    order = _bus_order(mx, collect(keys(bufs)))
    # buses fed only by stems (no sends/outputs into them) can run their effect chains in parallel
    fed = Set{Symbol}()
    for b in values(mx.buses)
        union!(fed, keys(b.sends))
        b.output != :master && push!(fed, b.output)
    end
    first_level = [k for k in order if haskey(bufs, k) && !(k in fed)]
    done = Dict{Symbol,Tuple{Vector{Float64},Vector{Float64}}}()
    lk = ReentrantLock()
    @sync for k in first_level
        Threads.@spawn begin
            L, R = bufs[k]
            r = process_chain(get(mx.buses, k, Bus(k)).effects, L, R, sr)
            lock(() -> (done[k] = r), lk)
        end
    end
    for name in order
        haskey(bufs, name) || continue
        b = get(mx.buses, name, Bus(name))
        L, R = haskey(done, name) ? done[name] : process_chain(b.effects, bufs[name]..., sr)
        g = db_to_amp(b.gain_db)
        gl, gr = b.pan == 0 ? (1.0, 1.0) : (sqrt(2) .* _pan_gains(b.pan))
        L = L .* (g * gl)
        R = R .* (g * gr)
        for (dest, lvl) in b.sends
            haskey(mx.buses, dest) || continue
            DL, DR = get!(() -> (zeros(n), zeros(n)), bufs, dest)
            DL .+= lvl .* L
            DR .+= lvl .* R
        end
        out = b.output
        if out == :master || !haskey(mx.buses, out)
            ML .+= L
            MR .+= R
        else
            DL, DR = get!(() -> (zeros(n), zeros(n)), bufs, out)
            DL .+= L
            DR .+= R
        end
    end
    return process_chain(mx.master_effects, ML, MR, sr)
end
