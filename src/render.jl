# src/render.jl
# The rendering engine.
#
#   1. flatten   — walk the Composition tree into phrase jobs with absolute start times,
#                  accumulated gain, and modulations tagged with their owner's start time
#                  (so modulation `t` is "seconds since that Composition began").
#   2. chokes    — find, for every note in a choke group, when the next hit in the
#                  same group (on any instrument) cuts it off.
#   3. voices    — group notes into voices (legato chains, mono cut-offs), build
#                  per-sample pitch/amplitude curves, synthesize, apply envelopes.
#   4. phrases   — insert effects, pan, cache, and mix into bus stems (multithreaded).

Base.@kwdef struct RenderSettings
    sr::Int = 44100
    seed::Int = 1
    threads::Bool = true
    cache::Bool = true
    round_robin::Int = 4
    tuning::Tuning = EQUAL
end

"The tuning a voice uses: the instrument's `:tuning` param if set, else the song's."
voice_tuning(p::Params, settings::RenderSettings) = haskey(p, :tuning) ? Tuning(p[:tuning]) : settings.tuning

struct ModCtx
    target::Symbol
    fn::Function
    origin::Float64
end

struct PhraseJob
    phrase::Phrase
    start::Float64
    gain::Float64
    mods::Vector{ModCtx}
end

# ---------------------------------------------------------------------
# 1. Flatten
# ---------------------------------------------------------------------
function flatten!(jobs::Vector{PhraseJob}, c::Composition, start::Float64, gain::Float64, mods::Vector{ModCtx})
    m2 = isempty(c.modulations) ? mods : vcat(mods, [ModCtx(m.target, m.transform, start) for m in c.modulations])
    for (t, el) in c.elements
        flatten!(jobs, el, start + t, gain * c.volume, m2)
    end
    return jobs
end
flatten!(jobs::Vector{PhraseJob}, p::Phrase, start::Float64, gain::Float64, mods::Vector{ModCtx}) =
    push!(jobs, PhraseJob(p, start, gain, mods))
function flatten!(jobs::Vector{PhraseJob}, n::Note, start::Float64, gain::Float64, mods::Vector{ModCtx})
    n.instrument === nothing && throw(ArgumentError("A Note placed directly in a Composition needs an instrument"))
    return push!(jobs, PhraseJob(Phrase(n.instrument, [(0.0, n)]), start, gain, mods))
end
flatten(el::AbstractMusicalElement) = flatten!(PhraseJob[], el, 0.0, 1.0, ModCtx[])

# ---------------------------------------------------------------------
# Per-note resolution helpers
# ---------------------------------------------------------------------
"Sorted (start, note) list of a phrase with each note's instrument and effective profile."
function _resolve_notes(ph::Phrase)
    order = sortperm(ph.sequence, by=first, alg=Base.Sort.DEFAULT_STABLE)
    sw = sort(ph.switches, by=first)
    out = Vector{NamedTuple{(:idx, :start, :note, :inst, :profile),Tuple{Int,Float64,Note,Instrument,Union{Nothing,Symbol}}}}()
    for i in order
        t, n = ph.sequence[i]
        inst = n.instrument === nothing ? ph.instrument : n.instrument
        prof = n.profile
        if prof === nothing && !isempty(sw)
            j = searchsortedlast(sw, t + 1e-9, by=x -> x isa Tuple ? x[1] : x)
            j >= 1 && (prof = sw[j][2])
        end
        push!(out, (idx=i, start=t, note=n, inst=inst, profile=prof))
    end
    return out
end

function _resolve_vibrato(n::Note, ph::Phrase, p::Params)
    n.vibrato !== nothing && return n.vibrato
    ph.vibrato !== nothing && return ph.vibrato
    v = get(p, :vibrato, nothing)
    return v === nothing ? nothing : Vibrato(v)
end

_gate_mode(p::Params) = Symbol(get(p, :gate_mode, :gated))

"Pan law: constant power."
@inline _pan_gains(pan::Float64) = (θ = (clamp(pan, -1.0, 1.0) + 1) * π / 4; (cos(θ), sin(θ)))

# ---------------------------------------------------------------------
# 3. Voices
# ---------------------------------------------------------------------
"""
A voice = one attack: a single note, or a legato chain of notes sharing one envelope.
`cutoff`: absolute (phrase-relative) time the voice must stop (mono), or Inf.
`choke`: phrase-relative time a choke group cuts it, or Inf.
"""
struct VoicePlan
    inst::Instrument
    notes::Vector{NamedTuple}
    start::Float64
    gate::Float64          # seconds from voice start until gate-off (Inf = ring)
    length::Float64        # total seconds of audio
    params::Params         # resolved params of the first note
    env::Envelope
    prev_midi::Float64     # previous note pitch (for glide), NaN if none
end

function _plan_voice(chain::Vector, cutoff::Float64, choke::Float64, prev_midi::Float64)
    first_n = chain[1]
    inst = first_n.inst
    p = profile_params(inst, first_n.profile)
    f0 = midi_to_hz(first_n.note.midi)
    env = envelope_from(get(p, :env, nothing), f0)
    mode = _gate_mode(p)
    vstart = first_n.start
    last_n = chain[end]
    if mode == :one_shot
        nat = natural_length(model_of(inst, p), p, f0)
        len = nat === nothing ? min(envelope_length(env, Inf), 30.0) : nat
        gate = Inf
    elseif mode == :attack_only
        gate = env.attack
        len = env.attack + env.release
    else
        gate = (last_n.start + last_n.note.duration) - vstart
        len = envelope_length(env, gate)
    end
    # mono cut-off and chokes force an earlier gate-off
    hard = min(cutoff, choke) - vstart
    if hard < gate
        rel = choke - vstart <= hard + 1e-9 ? fparam(p, :choke_release, 0.04) : env.release
        gate = max(hard, 0.0)
        env = Envelope(env.attack, env.decay, env.sustain, rel, env.peak, env.attack_curve, env.decay_curve,
                       env.release_curve, env.sustain_amps, env.sustain_rates, env.floor_db)
        len = min(len, gate + rel)
    end
    return VoicePlan(inst, chain, vstart, gate, max(len, 1e-3), p, env, prev_midi)
end

"Per-sample frequency (Hz) and amplitude multipliers for a voice."
function _voice_curves(vp::VoicePlan, ph::Phrase, n::Int, sr::Float64, abs_start::Float64, mods::Vector{ModCtx}, rng,
                       settings::RenderSettings=RenderSettings())
    cents = zeros(n)
    amp = ones(n)
    chain = vp.notes
    p = vp.params
    tun = voice_tuning(p, settings)
    stretch = fparam(p, :stretch, 0.0)          # e.g. pianos: Railsback stretch on top of the song tuning
    tm(m) = tuned_midi(tun, m) + stretch * railsback_cents(m) / 100
    base_midi = tm(chain[1].note.midi)
    inv = 1.0 / sr
    legato_time = fparam(p, :legato_time, 0.012)
    onsets = Int[]
    for (j, nt) in enumerate(chain)
        i0 = j == 1 ? 1 : clamp(round(Int, (nt.start - vp.start) * sr) + 1, 1, n)
        i1 = j < length(chain) ? clamp(round(Int, (chain[j + 1].start - vp.start) * sr), i0, n) : n
        j > 1 && push!(onsets, i0)
        seg = i1 - i0 + 1
        seg <= 0 && continue
        off = (tm(nt.note.midi) - base_midi) * 100
        # glide into this note: from the previous note's pitch
        from = j == 1 ? (isnan(vp.prev_midi) ? 0.0 : (tm(vp.prev_midi) - tm(nt.note.midi)) * 100) :
               (tm(chain[j - 1].note.midi) - tm(nt.note.midi)) * 100
        gtime = nt.note.glide > 0 ? nt.note.glide : (j > 1 ? legato_time : 0.0)
        gl = glide_curve(from, gtime, seg, sr)
        bd = bend_curve(nt.note.bend, seg, sr)
        @inbounds for k in 1:seg
            cents[i0 + k - 1] = off + gl[k] + bd[k]
        end
        # extend the last segment's bend hold through the release tail
        if j == length(chain) && i1 < n
            last = cents[i1]
            cents[(i1 + 1):n] .= last
        end
        # legato dynamics: ramp amplitude relative to the first note's velocity
        if j > 1
            r0 = chain[j - 1].note.dynamic / chain[1].note.dynamic
            r1 = nt.note.dynamic / chain[1].note.dynamic
            ramp = max(1, round(Int, 0.015sr))
            @inbounds for k in i0:n
                x = min(1.0, (k - i0) / ramp)
                amp[k] = r0 + (r1 - r0) * x
            end
        end
    end
    # natural intonation: per-pitch scatter, pluck glide, slow drift
    if haskey(p, :intonation)
        cents .+= intonation_cents(p, chain[1].note.midi, chain[1].note.dynamic, n, sr, settings.seed, vp.inst.name, substream(rng))
    end
    vib = _resolve_vibrato(chain[1].note, ph, p)
    if is_active(vib)
        vc, va = vibrato_curves(vib, n, sr, substream(rng))
        cents .+= vc
        @inbounds for i in 1:n
            amp[i] *= db_to_amp(va[i])
        end
    end
    f0 = midi_to_hz(base_midi)
    freq = Vector{Float64}(undef, n)
    @inbounds for i in 1:n
        freq[i] = f0 * cents_to_ratio(cents[i])
    end
    # Composition modulations, evaluated in their owners' time frames (control rate, interpolated)
    if !isempty(mods)
        step = 16
        for m in mods
            m.target in (:freq, :dynamic) || continue
            tgt = m.target == :freq ? freq : amp
            prev_v = Float64(m.fn(abs_start - m.origin))
            for i0 in 1:step:n
                i1 = min(i0 + step, n)
                v1 = Float64(m.fn(abs_start + (i1 - 1) * inv - m.origin))
                @inbounds for i in i0:min(i0 + step - 1, n)
                    w = (i - i0) / step
                    tgt[i] *= prev_v + (v1 - prev_v) * w
                end
                prev_v = v1
            end
        end
    end
    return freq, amp, onsets
end

function _param_track(vp::VoicePlan)
    lt = _lyric_track(vp)
    lt !== nothing && return lt
    chain = vp.notes
    first_n = chain[1]
    inst = vp.inst
    morph = first_n.note.morph
    times = Float64[]
    sets = Params[]
    if morph !== nothing && !isempty(morph)
        for (t, prof) in morph
            push!(times, t)
            push!(sets, profile_params(inst, prof))
        end
    else
        push!(times, 0.0)
        push!(sets, vp.params)
    end
    # legato notes with a different profile switch (with a short crossfade) at their onsets
    for j in 2:length(chain)
        nt = chain[j]
        nt.profile == chain[j - 1].profile && nt.note.morph === nothing && continue
        t = nt.start - vp.start
        push!(times, max(t - 0.02, times[end]))
        push!(sets, sets[end])
        push!(times, t)
        push!(sets, profile_params(inst, nt.profile))
    end
    return ParamTrack(times, sets)
end

"Synthesize one voice (mono, without instrument effects/volume). `abs_start` is the voice's absolute start time (s)."
function render_voice(vp::VoicePlan, ph::Phrase, settings::RenderSettings, abs_start::Float64, mods::Vector{ModCtx})
    sr = Float64(settings.sr)
    n = max(1, ceil(Int, vp.length * sr))
    first_n = vp.notes[1]
    # round-robin variant from the note's position within its phrase: repeated hits vary, but a
    # phrase renders identically wherever it is placed (so caches survive re-arranging)
    rr = settings.round_robin > 0 ? mod(hash(round(Int, vp.start * 1000)), settings.round_robin) : 0
    rng = Xoshiro(hash((settings.seed, vp.inst.name, round(Int, first_n.note.midi * 100), rr)))
    freq, amp, onsets = _voice_curves(vp, ph, n, sr, abs_start, mods, rng, settings)
    ctx = VoiceContext(sr, n, vp.gate, freq, first_n.note.midi, clamp(first_n.note.dynamic, 0.0, 1.5),
                       _param_track(vp), rng, onsets)
    raw = synthesize(model_of(vp.inst, vp.params), ctx)
    length(raw) < n && append!(raw, zeros(n - length(raw)))
    # layered synthesis: extra models blended into the voice (e.g. a waveguide reed buzz under a
    # spectral saxophone); each layer's Dict overrides the voice params for that model
    for layer in get(vp.params, :layers, ())
        lp = merge_params(vp.params, Params(Symbol(k) => v for (k, v) in layer if k != :mix))
        delete!(lp, :layers)
        lctx = VoiceContext(sr, n, vp.gate, freq, first_n.note.midi, ctx.velocity, ParamTrack(lp), substream(rng), onsets)
        lr = synthesize(model_of(vp.inst, lp), lctx)
        m = _f(get(layer, :mix, 0.3))
        # level-match the layer to the main voice before blending
        g = (sqrt(sum(abs2, raw) / n) + 1e-12) / (sqrt(sum(abs2, lr) / max(length(lr), 1)) + 1e-12)
        @inbounds for i in 1:min(n, length(lr))
            raw[i] = (1 - m) * raw[i] + m * g * lr[i]
        end
    end
    ev = vp.env
    # a sung onset consonant shapes the start itself (s, t, m …), so the envelope opens quickly
    la = _lyric_attack(vp)
    la !== nothing && (ev = Envelope(min(ev.attack, la), ev.decay, ev.sustain, ev.release, ev.peak,
                                       ev.attack_curve, ev.decay_curve, ev.release_curve, ev.sustain_amps, ev.sustain_rates, ev.floor_db))
    env = render_envelope(ev, n, vp.gate, sr)
    out = Vector{Float64}(undef, n)
    # how much velocity scales loudness (1 = proportional; harpsichords and organs barely change)
    va = fparam(vp.params, :vel_amount, 1.0)
    vel = (1 - va) + va * first_n.note.dynamic
    @inbounds for i in 1:n
        out[i] = raw[i] * env[i] * amp[i] * vel
    end
    # guarantee the voice ends at exactly zero (no truncation click)
    f = min(n, round(Int, 0.004sr))
    @inbounds for k in 1:f
        out[n - f + k] *= (f - k) / f
    end
    return out
end

# ---------------------------------------------------------------------
# Caches
# ---------------------------------------------------------------------
const _VOICE_CACHE = Dict{UInt64,Vector{Float64}}()
const _PHRASE_CACHE = Dict{UInt64,Tuple{Vector{Float64},Vector{Float64}}}()
const _CACHE_LOCK = ReentrantLock()
const _CACHE_SAMPLES = Ref(0)
const _CACHE_ORDER = Tuple{Dict,UInt64,Int}[]          # insertion order, for oldest-first eviction
const CACHE_LIMIT = Ref(80_000_000)   # samples kept across both caches (~640 MB)

"Empty the voice and phrase render caches."
function clear_render_cache!()
    lock(_CACHE_LOCK) do
        empty!(_VOICE_CACHE)
        empty!(_PHRASE_CACHE)
        empty!(_CACHE_ORDER)
        _CACHE_SAMPLES[] = 0
    end
    return nothing
end

function _cache_put!(d::Dict, k::UInt64, v, nsamp::Int)
    lock(_CACHE_LOCK) do
        haskey(d, k) && return
        if _CACHE_SAMPLES[] + nsamp > CACHE_LIMIT[]
            # evict the oldest entries until we're back under 75 % of the limit
            target = 0.75CACHE_LIMIT[] - nsamp
            i = 0
            while _CACHE_SAMPLES[] > target && i < length(_CACHE_ORDER)
                i += 1
                dd, kk, nn = _CACHE_ORDER[i]
                if haskey(dd, kk)
                    delete!(dd, kk)
                    _CACHE_SAMPLES[] -= nn
                end
            end
            deleteat!(_CACHE_ORDER, 1:i)
        end
        d[k] = v
        push!(_CACHE_ORDER, (d, k, nsamp))
        _CACHE_SAMPLES[] += nsamp
    end
end

_note_key(n::Note) = hash((n.instrument === nothing ? UInt(0) : objectid(n.instrument), n.midi, n.duration, n.dynamic,
                           n.profile, n.morph, n.vibrato, n.bend, n.glide, n.legato, n.lyric))

function _mods_key(mods::Vector{ModCtx}, abs_start::Float64)
    h = UInt(0)
    for m in mods
        h = hash((m.target, objectid(m.fn), round(abs_start - m.origin; digits=6)), h)
    end
    return h
end

# ---------------------------------------------------------------------
# 4. Phrases
# ---------------------------------------------------------------------
"Plan all voices of a phrase (legato chains, mono cut-offs, chokes)."
function plan_phrase(ph::Phrase, chokes::AbstractDict, jobidx::Int)
    notes = _resolve_notes(ph)
    isempty(notes) && return VoicePlan[]
    mono = ph.mono !== nothing ? ph.mono : Bool(get(ph.instrument.params, :mono, false))
    chains = Vector{Vector{eltype(notes)}}()
    for nt in notes
        if nt.note.legato && !isempty(chains) && chains[end][end].inst === nt.inst
            push!(chains[end], nt)
        else
            push!(chains, [nt])
        end
    end
    plans = VoicePlan[]
    prev_midi = NaN
    for (ci, ch) in enumerate(chains)
        cutoff = Inf
        if mono
            # cut at the next *later* onset (simultaneous notes form a chord)
            st = ch[1].start
            for cj in (ci + 1):length(chains)
                if chains[cj][1].start > st + 1e-6
                    cutoff = chains[cj][1].start
                    break
                end
            end
        end
        choke = get(chokes, (jobidx, ch[1].idx), Inf)
        push!(plans, _plan_voice(ch, cutoff, choke, prev_midi))
        prev_midi = ch[end].note.midi
    end
    return plans
end

"Effects applied to a phrase: the instrument's insert chain, then the phrase's own."
_phrase_effects(ph::Phrase) = vcat(ph.instrument.effects, ph.effects)

function _phrase_key(ph::Phrase, plans::Vector{VoicePlan}, job::PhraseJob, settings::RenderSettings)
    h = hash((objectid(ph.instrument), ph.volume, ph.pan, ph.mono, ph.vibrato, ph.switches,
              [objectid(e) for e in ph.effects], settings.sr, settings.seed, settings.round_robin, settings.tuning.system,
              settings.tuning.a4, settings.tuning.root, settings.tuning.cents))
    for vp in plans
        h = hash((vp.start, vp.gate, vp.length, [(nt.start, _note_key(nt.note), nt.profile) for nt in vp.notes]), h)
        # round-robin index depends on the onset within the phrase
        settings.round_robin > 0 && (h = hash(mod(hash(round(Int, vp.start * 1000)), settings.round_robin), h))
    end
    return hash(_mods_key(job.mods, job.start), h)
end

"""
Render one phrase job to a stereo buffer (relative to the job start), including
instrument/phrase effects, volumes, and pan — but not the composition gain.
"""
function render_phrase(job::PhraseJob, settings::RenderSettings, chokes::AbstractDict, jobidx::Int)
    ph = job.phrase
    plans = plan_phrase(ph, chokes, jobidx)
    isempty(plans) && return (Float64[], Float64[])
    key = settings.cache ? _phrase_key(ph, plans, job, settings) : UInt(0)
    if settings.cache
        hit = lock(() -> get(_PHRASE_CACHE, key, nothing), _CACHE_LOCK)
        hit !== nothing && return hit
    end
    sr = settings.sr
    fx = _phrase_effects(ph)
    tail = isempty(fx) ? 0.0 : sum(tail_seconds, fx)
    total = maximum(vp.start + vp.length for vp in plans) + tail
    g = ph.volume * ph.instrument.volume
    pan = ph.pan !== nothing ? ph.pan : fparam(ph.instrument.params, :pan, 0.0)
    dbl = get(ph.instrument.params, :double, nothing)
    if dbl === nothing
        buf = process_chain(fx, _render_voices(plans, ph, job, settings, total), sr)
        gl, gr = _pan_gains(pan)
        L = buf .* (g * gl)
        R = buf .* (g * gr)
    else
        # double-tracking: a second "take" — different seed, slightly detuned and late —
        # through the same effects, the two takes spread left/right around the pan position
        c = _f(get(dbl, :cents, 7.0))
        delay = _f(get(dbl, :delay, 0.015))
        spread = _f(get(dbl, :spread, 0.6))
        lvl = _f(get(dbl, :level, 0.85))
        t2 = Tuning(settings.tuning.system, settings.tuning.a4 * cents_to_ratio(c), settings.tuning.root, settings.tuning.cents)
        s2 = RenderSettings(sr=settings.sr, seed=settings.seed + 7919, threads=settings.threads, cache=settings.cache,
                            round_robin=settings.round_robin, tuning=t2)
        a = process_chain(fx, _render_voices(plans, ph, job, settings, total), sr)
        b = process_chain(fx, _render_voices(plans, ph, job, s2, total), sr)
        d = round(Int, delay * sr)
        b = vcat(zeros(d), b)
        a = vcat(a, zeros(d))
        norm = 1 / sqrt(1 + lvl^2)
        al, ar = _pan_gains(clamp(pan - spread, -1.0, 1.0))
        bl, br = _pan_gains(clamp(pan + spread, -1.0, 1.0))
        L = (a .* al .+ lvl .* b .* bl) .* (g * norm)
        R = (a .* ar .+ lvl .* b .* br) .* (g * norm)
    end
    settings.cache && _cache_put!(_PHRASE_CACHE, key, (L, R), 2length(L))
    return (L, R)
end

"Render (or fetch from cache) every voice of a phrase into one mono buffer (voices in parallel)."
function _render_voices(plans::Vector{VoicePlan}, ph::Phrase, job::PhraseJob, settings::RenderSettings, total::Float64)
    sr = settings.sr
    buf = zeros(ceil(Int, total * sr) + 1)
    voices = Vector{Vector{Float64}}(undef, length(plans))
    function one(k)
        vp = plans[k]
        abs_start = job.start + vp.start
        v = nothing
        vkey = UInt(0)
        if settings.cache && isempty(job.mods)
            rr = settings.round_robin > 0 ? mod(hash(round(Int, vp.start * 1000)), settings.round_robin) : 0
            vkey = hash((objectid(vp.inst), vp.gate, vp.length, rr, settings.seed, sr, ph.vibrato, settings.tuning.system,
                         settings.tuning.a4, settings.tuning.root, settings.tuning.cents,
                         [(nt.start - vp.start, _note_key(nt.note), nt.profile) for nt in vp.notes], vp.prev_midi))
            v = lock(() -> get(_VOICE_CACHE, vkey, nothing), _CACHE_LOCK)
        end
        if v === nothing
            v = render_voice(vp, ph, settings, abs_start, job.mods)
            settings.cache && isempty(job.mods) && _cache_put!(_VOICE_CACHE, vkey, v, length(v))
        end
        voices[k] = v
    end
    if settings.threads && Threads.nthreads() > 1 && length(plans) > 1
        @sync for k in eachindex(plans)
            Threads.@spawn one(k)
        end
    else
        foreach(one, eachindex(plans))
    end
    for (k, vp) in enumerate(plans)
        v = voices[k]
        i0 = floor(Int, vp.start * sr) + 1
        m = min(length(v), length(buf) - i0 + 1)
        @views buf[i0:i0 + m - 1] .+= v[1:m]
    end
    return buf
end

"For every note in a choke group: phrase-relative time of the next hit in that group."
function compute_chokes(jobs::Vector{PhraseJob})
    groups = Dict{Symbol,Vector{Tuple{Float64,Int,Int}}}()   # group => [(abs onset, job, note idx)]
    for (ji, job) in enumerate(jobs)
        ph = job.phrase
        for (ni, (t, n)) in enumerate(ph.sequence)
            inst = n.instrument === nothing ? ph.instrument : n.instrument
            g = get(profile_params(inst, n.profile), :choke_group, nothing)
            g === nothing && continue
            push!(get!(groups, Symbol(g), Tuple{Float64,Int,Int}[]), (job.start + t, ji, ni))
        end
    end
    chokes = Dict{Tuple{Int,Int},Float64}()
    for (_, hits) in groups
        sort!(hits, by=first)
        for k in 1:(length(hits) - 1)
            t, ji, ni = hits[k]
            # next hit strictly later (simultaneous hits don't choke each other)
            j = k + 1
            while j <= length(hits) && hits[j][1] <= t + 1e-6
                j += 1
            end
            j <= length(hits) || continue
            chokes[(ji, ni)] = hits[j][1] - jobs[ji].start
        end
    end
    return chokes
end

"Default bus of a phrase: explicit phrase bus, else the instrument's `:bus` param, else `:main`."
phrase_bus(ph::Phrase) = ph.bus !== nothing ? ph.bus : Symbol(get(ph.instrument.params, :bus, :main))

"Stereo stems per bus."
const Stems = Dict{Symbol,Tuple{Vector{Float64},Vector{Float64}}}

function _ensure_len!(stems::Stems, bus::Symbol, n::Int)
    L, R = get!(stems, bus) do
        (zeros(n), zeros(n))
    end
    if length(L) < n
        append!(L, zeros(n - length(L)))
        append!(R, zeros(n - length(R)))
    end
    return stems[bus]
end

"""
    render_stems(element; sr=44100, seed=1, threads=true, cache=true) -> Dict{Symbol,(L,R)}

Render a Note/Phrase/Composition into stereo stems, one per mixer bus. All stems
have the same length.
"""
function render_stems(el::AbstractMusicalElement; sr::Integer=44100, seed::Integer=1, threads::Bool=true,
                      cache::Bool=true, round_robin::Integer=4, tuning=EQUAL, progress=nothing)
    settings = RenderSettings(sr=sr, seed=seed, threads=threads, cache=cache, round_robin=round_robin, tuning=Tuning(tuning))
    jobs = flatten(el)
    ndone = Threads.Atomic{Int}(0)
    chokes = compute_chokes(jobs)
    stems = Stems()
    lk = ReentrantLock()
    function do_job(ji)
        job = jobs[ji]
        L, R = render_phrase(job, settings, chokes, ji)
        progress === nothing || progress(Threads.atomic_add!(ndone, 1) + 1, length(jobs))
        isempty(L) && return
        i0 = floor(Int, job.start * sr) + 1
        lock(lk) do
            SL, SR = _ensure_len!(stems, phrase_bus(job.phrase), i0 + length(L) - 1)
            @views SL[i0:i0 + length(L) - 1] .+= job.gain .* L
            @views SR[i0:i0 + length(R) - 1] .+= job.gain .* R
        end
    end
    if threads && Threads.nthreads() > 1 && length(jobs) > 1
        # longest phrases first for better load balance
        order = sortperm([length(j.phrase.sequence) for j in jobs], rev=true)
        @sync for ji in order
            Threads.@spawn do_job(ji)
        end
    else
        foreach(do_job, eachindex(jobs))
    end
    n = isempty(stems) ? 0 : maximum(length(v[1]) for v in values(stems))
    for k in collect(keys(stems))
        _ensure_len!(stems, k, n)
    end
    return stems
end

"""
    render(element, sr; seed=1) -> Vector{Float64}

Legacy mono render: all stems summed (no bus effects, no mastering).
"""
function render(el::AbstractMusicalElement, sr::Integer; seed::Integer=1, tuning=EQUAL, kwargs...)
    stems = render_stems(el; sr=sr, seed=seed, tuning=tuning)
    isempty(stems) && return Float64[]
    n = length(first(values(stems))[1])
    out = zeros(n)
    for (L, R) in values(stems)
        out .+= (L .+ R) ./ sqrt(2)
    end
    return out
end

"""
    render_note(inst, pitch=nothing, duration=1.0, velocity=0.8; profile=nothing, morph=nothing,
                vibrato=nothing, bend=nothing, lyric=nothing, sr=44100, seed=1, effects=true, apply_volume=true)

Render one isolated note to a mono buffer (instrument insert effects included unless
`effects=false`). Used for auditioning, calibration, and tests.
"""
function render_note(inst::Instrument, pitch=nothing, duration::Real=1.0, velocity::Real=0.8;
                     profile=nothing, morph=nothing, vibrato=nothing, bend=nothing, lyric=nothing, sr::Integer=44100,
                     seed::Integer=1, effects::Bool=true, apply_volume::Bool=true, tuning=EQUAL)
    pitch === nothing && (pitch = fparam(inst.params, :ref_midi, 60.0))
    n = Note(inst, pitch, duration, velocity; profile=profile, morph=morph, vibrato=vibrato, bend=bend, lyric=lyric)
    ph = Phrase(inst, [(0.0, n)])
    settings = RenderSettings(sr=sr, seed=seed, threads=false, cache=false, tuning=Tuning(tuning))
    plans = plan_phrase(ph, Dict{Tuple{Int,Int},Float64}(), 1)
    vp = plans[1]
    v = render_voice(vp, ph, settings, 0.0, ModCtx[])
    if effects && !isempty(inst.effects)
        tail = sum(tail_seconds, inst.effects)
        v = process_chain(inst.effects, vcat(v, zeros(round(Int, tail * sr))), sr)
    end
    apply_volume && (v .*= inst.volume)
    return v
end

"Short-term (50 ms window) peak RMS — the loudness measure used for calibration."
function short_term_peak_rms(x::AbstractVector, sr::Real; window::Real=0.05)
    w = max(1, round(Int, window * sr))
    length(x) < w && return sqrt(sum(abs2, x) / max(length(x), 1))
    s = sum(abs2, @view x[1:w])
    best = s
    @inbounds for i in (w + 1):length(x)
        s += x[i]^2 - x[i - w]^2
        best = max(best, s)
    end
    return sqrt(max(best, 0.0) / w)
end

const CALIBRATION_TARGET = 0.2

"Gain that brings an instrument's default profile to the standard short-term loudness."
function calibration_gain(inst::Instrument)
    try
        dur = inst.is_percussion ? 0.5 : 0.6
        x = render_note(inst, nothing, dur, 0.8; sr=22050, seed=12345, apply_volume=false)
        r = short_term_peak_rms(x, 22050)
        return r > 1e-9 ? CALIBRATION_TARGET / r : 1.0
    catch err
        @warn "Calibration failed for $(inst.name); using unity gain" exception = err
        return 1.0
    end
end
