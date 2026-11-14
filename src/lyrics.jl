# src/lyrics.jl
# Sung syllables for the voices: consonants (plosives, fricatives, nasals, liquids, glides,
# affricates), vowel nuclei/diphthongs, and lyric text → per-note syllables.
#
# A syllable becomes a timeline of parameter sets for the source–filter voice: the vowel
# profiles (:A :E :I :O :U) plus consonant segments that change four time-varying controls —
# `:voicing_db` (glottal source level), `:fric_db/:fric_hz/:fric_q` (band-passed frication
# noise: s, sh, f, bursts), `:asp_db` (aspiration through the current formants: h, aspirated
# stops) — and move F1–F3 toward each consonant's place-of-articulation targets (the formant
# transitions are what make b/d/g, m/n, l/r, w/y audible).

const VOWEL_SYMS = (:A, :E, :I, :O, :U)
const _VOWEL_LETTERS = Dict('a' => :A, 'e' => :E, 'i' => :I, 'o' => :O, 'u' => :U)

"""
One consonant segment: duration (s), transition time into it (s), source levels, and F1–F3
targets (Hz, bandwidth Hz, gain dB) for an adult male tract (scaled per voice by `:formant_scale`).
`coart` is how far the formants stay pulled toward the adjacent vowel (0 = pure target).
"""
struct PhonemeSeg
    dur::Float64
    ramp::Float64
    voicing_db::Float64
    fric_db::Float64
    fric_hz::Float64
    fric_q::Float64
    asp_db::Float64
    f123::Union{Nothing,NTuple{3,NTuple{3,Float64}}}
    coart::Float64
    hi_db::Float64           # change to F4+ (nasal murmur and closures lose the upper formants)
end
PhonemeSeg(dur, ramp; voicing=0.0, fric=-100.0, hz=3000.0, q=1.0, asp=-100.0, f=nothing, coart=0.3, hi=0.0) =
    PhonemeSeg(dur, ramp, voicing, fric, hz, q, asp, f, coart, hi)

const _OFF = -70.0           # voicing off (voiceless consonants, stop closures)

# F1–F3 targets by place of articulation (Hz, bw, dB)
const _LABIAL   = ((250.0, 90.0, 0.0), (850.0, 150.0, -14.0), (2250.0, 250.0, -26.0))
const _ALVEOLAR = ((250.0, 90.0, 0.0), (1750.0, 150.0, -12.0), (2650.0, 250.0, -22.0))
const _VELAR    = ((250.0, 90.0, 0.0), (2000.0, 150.0, -12.0), (2400.0, 250.0, -18.0))
const _PALATAL  = ((260.0, 90.0, 0.0), (2050.0, 150.0, -10.0), (2750.0, 250.0, -18.0))
const _DENTAL   = ((250.0, 90.0, 0.0), (1450.0, 150.0, -12.0), (2550.0, 250.0, -22.0))

function _stop(place, burst_hz, burst_q, voiced::Bool; burst_db=-8.0)
    closure = PhonemeSeg(voiced ? 0.045 : 0.055, 0.012; voicing=voiced ? -24.0 : _OFF,
                         f=(((200.0, 80.0, 0.0), place[2], place[3])), coart=0.2, hi=-30.0)
    burst = PhonemeSeg(0.012, 0.002; voicing=voiced ? -12.0 : _OFF, fric=voiced ? burst_db - 5 : burst_db,
                       hz=burst_hz, q=burst_q, f=place, coart=0.3)
    segs = [closure, burst]
    voiced || push!(segs, PhonemeSeg(0.035, 0.006; voicing=_OFF, asp=-15.0, f=place, coart=0.6))   # aspiration
    return segs
end
_fricative(place, hz, q, db; voiced=false, dur=0.09) =
    [PhonemeSeg(dur, 0.025; voicing=voiced ? -12.0 : _OFF, fric=voiced ? db - 4 : db, hz=hz, q=q, f=place, coart=0.35)]
_sonorant(f, voicing; dur=0.06, ramp=0.03, coart=0.15, hi=-6.0) = [PhonemeSeg(dur, ramp; voicing=voicing, f=f, coart=coart, hi=hi)]

"""
Consonant inventory. Stops: p b t d k g (closure → burst → aspiration if voiceless);
fricatives: f v s z sh zh th dh h; affricates: ch j; nasals: m n ng; liquids: l r; glides: w y.
"""
const CONSONANTS = Dict{Symbol,Vector{PhonemeSeg}}(
    :p => _stop(_LABIAL, 900.0, 0.6, false; burst_db=-12.0),
    :b => _stop(_LABIAL, 900.0, 0.6, true; burst_db=-12.0),
    :t => _stop(_ALVEOLAR, 4200.0, 1.2, false; burst_db=-6.0),
    :d => _stop(_ALVEOLAR, 3800.0, 1.2, true; burst_db=-8.0),
    :k => _stop(_VELAR, 1900.0, 2.5, false; burst_db=-6.0),
    :g => _stop(_VELAR, 1900.0, 2.5, true; burst_db=-8.0),
    :f => _fricative(_LABIAL, 6000.0, 0.35, -22.0),
    :v => _fricative(_LABIAL, 5000.0, 0.35, -22.0; voiced=true, dur=0.07),
    :s => _fricative(_ALVEOLAR, 6800.0, 1.4, -8.0; dur=0.11),
    :z => _fricative(_ALVEOLAR, 6500.0, 1.4, -10.0; voiced=true, dur=0.08),
    :sh => _fricative(_PALATAL, 3100.0, 1.3, -8.0; dur=0.11),
    :zh => _fricative(_PALATAL, 3000.0, 1.3, -10.0; voiced=true, dur=0.08),
    :th => _fricative(_DENTAL, 6500.0, 0.3, -24.0),
    :dh => _fricative(_DENTAL, 5500.0, 0.3, -24.0; voiced=true, dur=0.06),
    :h => [PhonemeSeg(0.07, 0.025; voicing=_OFF, asp=-12.0, coart=1.0)],      # aspiration shaped by the vowel
    :ch => vcat(_stop(_PALATAL, 3100.0, 1.3, false)[1:1], _fricative(_PALATAL, 3100.0, 1.3, -8.0; dur=0.07)),
    :j => vcat(_stop(_PALATAL, 3000.0, 1.3, true)[1:1], _fricative(_PALATAL, 3000.0, 1.3, -10.0; voiced=true, dur=0.06)),
    :m => _sonorant(((250.0, 70.0, 0.0), (1000.0, 300.0, -24.0), (2200.0, 400.0, -34.0)), -9.0; dur=0.075, ramp=0.035, hi=-28.0),
    :n => _sonorant(((250.0, 70.0, 0.0), (1650.0, 300.0, -24.0), (2550.0, 400.0, -32.0)), -9.0; dur=0.075, ramp=0.035, hi=-28.0),
    :ng => _sonorant(((250.0, 70.0, 0.0), (2050.0, 300.0, -24.0), (2600.0, 400.0, -30.0)), -9.0; dur=0.075, ramp=0.035, hi=-28.0),
    :l => _sonorant(((350.0, 80.0, 0.0), (1050.0, 120.0, -10.0), (2700.0, 200.0, -20.0)), -4.0; dur=0.065),
    :r => _sonorant(((420.0, 90.0, 0.0), (1150.0, 120.0, -8.0), (1550.0, 150.0, -10.0)), -3.0; dur=0.06),
    :w => _sonorant(((300.0, 60.0, 0.0), (650.0, 80.0, -14.0), (2200.0, 200.0, -30.0)), -3.0; dur=0.05, ramp=0.04),
    :y => _sonorant(((270.0, 60.0, 0.0), (2200.0, 100.0, -12.0), (3000.0, 150.0, -18.0)), -3.0; dur=0.05, ramp=0.04),
)

"A parsed syllable: onset consonants, vowel nucleus (1 vowel, or 2+ for a diphthong glide), coda consonants."
struct Syllable
    onset::Vector{Symbol}
    nucleus::Vector{Symbol}
    coda::Vector{Symbol}
end
Base.:(==)(a::Syllable, b::Syllable) = a.onset == b.onset && a.nucleus == b.nucleus && a.coda == b.coda

const _DIGRAPHS = [("tch", [:ch]), ("sch", [:s, :k]), ("ch", [:ch]), ("sh", [:sh]), ("zh", [:zh]), ("th", [:th]),
                   ("dh", [:dh]), ("ng", [:ng]), ("ph", [:f]), ("ck", [:k]), ("qu", [:k, :w]), ("wh", [:w])]
const _SINGLE = Dict('b' => :b, 'd' => :d, 'f' => :f, 'g' => :g, 'h' => :h, 'k' => :k, 'l' => :l, 'm' => :m,
                     'n' => :n, 'p' => :p, 'r' => :r, 's' => :s, 't' => :t, 'v' => :v, 'w' => :w, 'z' => :z,
                     'j' => :j, 'q' => :k)

"""
    parse_syllable(text) -> Syllable

Spelling → phonemes. Vowel letters are pure (Latin/Italian, the choral convention): a e i o u →
:A :E :I :O :U; different adjacent vowels glide (`"ai"` → A→I); doubled vowels collapse, with the
English conveniences `ee`/`ea` → I and `oo` → U. `y` is a glide before a vowel, else I. Consonant
spellings: b d f g h j k l m n p q r s t v w z, digraphs ch sh th dh zh ng ph ck qu wh tch sch,
`c` = k (ch before e/i, as in sung Latin), `x` = k s. A silent final `e` after a consonant is
dropped when an earlier vowel exists ("love", "time"); a trailing `h` after a vowel is silent ("ah").
Phonemes can also be given directly: `"[s t r I ng s]"`. One syllable per note: hyphenate words
(`"Ky-ri-e"`); consonants between the vowels of an unhyphenated word are dropped.
"""
function parse_syllable(text::AbstractString)
    s = strip(text)
    if startswith(s, "[") && endswith(s, "]")
        ph = Symbol.(split(s[2:end-1]))
        vi = findall(in(VOWEL_SYMS), ph)
        isempty(vi) && return Syllable(ph, Symbol[], Symbol[])
        return Syllable(ph[1:vi[1]-1], ph[vi[1]:vi[end]], ph[vi[end]+1:end])
    end
    w = lowercase(filter(isletter, s))
    # silent final e
    if length(w) >= 3 && w[end] == 'e' && !haskey(_VOWEL_LETTERS, w[end-1]) && w[end-1] != 'y' &&
       any(c -> haskey(_VOWEL_LETTERS, c), w[1:end-2])
        w = w[1:end-1]
    end
    ph = Symbol[]                    # consonants as symbols, vowels as (:A, …) — tagged by membership
    i = 1
    chars = collect(w)
    isvowel(c) = haskey(_VOWEL_LETTERS, c)
    while i <= length(chars)
        c = chars[i]
        rest = String(chars[i:end])
        if startswith(rest, "gh") && i > 1          # "night", "though": silent after the first letter
            i += 2; continue
        end
        dg = findfirst(d -> startswith(rest, d[1]), _DIGRAPHS)
        if dg !== nothing
            append!(ph, _DIGRAPHS[dg][2]); i += length(_DIGRAPHS[dg][1]); continue
        end
        if isvowel(c)
            nxt = i < length(chars) ? chars[i+1] : ' '
            if (c == 'e' && nxt in ('e', 'a'))
                push!(ph, :I); i += 2; continue
            elseif c == 'o' && nxt == 'o'
                push!(ph, :U); i += 2; continue
            end
            v = _VOWEL_LETTERS[c]
            (isempty(ph) || ph[end] != v) && push!(ph, v)
            i += 1; continue
        end
        if c == 'y'
            nxt = i < length(chars) ? chars[i+1] : ' '
            push!(ph, isvowel(nxt) ? :y : :I); i += 1; continue
        elseif c == 'c'
            nxt = i < length(chars) ? chars[i+1] : ' '
            push!(ph, nxt in ('e', 'i') ? :ch : :k); i += 1; continue
        elseif c == 'x'
            append!(ph, [:k, :s]); i += 1; continue
        end
        k = get(_SINGLE, c, nothing)
        k !== nothing && (isempty(ph) || ph[end] != k) && push!(ph, k)     # doubled consonants: one
        i += 1
    end
    vi = findall(in(VOWEL_SYMS), ph)
    isempty(vi) && return Syllable(ph, Symbol[], Symbol[])
    coda = ph[vi[end]+1:end]
    !isempty(coda) && coda[end] == :h && pop!(coda)
    # a whole word given as one syllable: keep its vowels as a glide (hyphenate words for clarity)
    nuc = Symbol[]
    for v in ph[vi]
        (isempty(nuc) || nuc[end] != v) && push!(nuc, v)
    end
    return Syllable(ph[1:vi[1]-1], nuc, coda)
end

"""
    split_lyrics(text) -> Vector{String}

Split lyric text into syllables: words by whitespace, syllables by `-` (`"Glo-ri-a in ex-cel-sis"`).
`_` holds the previous syllable over another note (melisma). Punctuation is ignored. (Bracketed
phoneme spellings contain spaces, so give those per note with `lyric=`.)
"""
function split_lyrics(text::AbstractString)
    out = String[]
    for word in split(text)
        for syl in split(word, '-')
            syl = filter(c -> isletter(c) || c in ('_', '[', ']', ' '), syl)
            isempty(syl) || push!(out, syl)
        end
    end
    return out
end

"""
    with_lyrics(phrase, text) -> phrase

Assign lyric syllables to the notes of a phrase in time order (`Phrase` or `ScorePhrase`).
Extra syllables are ignored; notes beyond the text keep their current lyric. Use `_` for a
melisma: the note continues the previous syllable (it is played legato so the vowel carries
over, and the syllable's final consonants move to the last note of the melisma).
"""
function with_lyrics(ph::Union{Phrase,ScorePhrase}, text::AbstractString)
    syl = split_lyrics(text)
    order = sortperm(ph.sequence, by=first)
    seq = copy(ph.sequence)
    for (k, i) in enumerate(order)
        k > length(syl) && break
        t, n = seq[i]
        seq[i] = (t, syl[k] == "_" ? with(n; lyric="_", legato=true) : with(n; lyric=syl[k]))
    end
    T = ph isa Phrase ? Phrase : ScorePhrase
    return T(ph.instrument, seq, ph.volume; pan=ph.pan, mono=ph.mono, bus=ph.bus, vibrato=ph.vibrato,
             switches=ph.switches, effects=ph.effects)
end

# ---------------------------------------------------------------------
# Syllables → parameter timeline
# ---------------------------------------------------------------------
_sings_lyrics(inst::Instrument) = all(v -> haskey(inst.profiles, v), VOWEL_SYMS) && model_of(inst, inst.params) isa SourceFilterModel

"Vowel parameter set with the lyric controls at their neutral values."
function _lyric_vowel(inst::Instrument, v::Symbol)
    p = copy(profile_params(inst, v))
    p[:formants] = copy(_formants(p[:formants]))      # Formant vectors so consonant transitions interpolate
    p[:voicing_db] = 0.0; p[:fric_db] = -100.0; p[:fric_hz] = 3000.0; p[:fric_q] = 1.0; p[:asp_db] = -100.0
    return p
end

function _lyric_consonant(vowel::Params, seg::PhonemeSeg, scale::Float64)
    p = copy(vowel)
    p[:voicing_db] = seg.voicing_db; p[:fric_db] = seg.fric_db; p[:fric_hz] = seg.fric_hz
    p[:fric_q] = seg.fric_q; p[:asp_db] = seg.asp_db
    if seg.f123 !== nothing
        fm = copy(_formants(vowel[:formants]))
        c = seg.coart
        for k in 1:min(3, length(fm))
            tf, tb, tg = seg.f123[k]
            fm[k] = Formant((1 - c) * tf * scale + c * fm[k].freq, (1 - c) * tb + c * fm[k].bw,
                            (1 - c) * tg + c * fm[k].gain_db)
        end
        for k in 4:length(fm)
            fm[k] = Formant(fm[k].freq, fm[k].bw, fm[k].gain_db + seg.hi_db)
        end
        p[:formants] = fm
    end
    return p
end

"""
Parameter timeline for one syllable over [t0, t1] (s from voice onset): onset consonants, the
vowel nucleus (diphthongs glide late in the note), coda consonants ending at t1. Returns
`(times, sets)` keyframes; consonants are compressed when the note is too short for them.
"""
function _syllable_keys(inst::Instrument, syl::Syllable, t0::Float64, t1::Float64, fallback::Symbol)
    scale = fparam(inst.params, :formant_scale, 1.0)
    nucleus = isempty(syl.nucleus) ? [fallback] : syl.nucleus
    V = [_lyric_vowel(inst, v) for v in nucleus]
    on = PhonemeSeg[s for c in syl.onset for s in get(CONSONANTS, c, PhonemeSeg[])]
    co = PhonemeSeg[s for c in syl.coda for s in get(CONSONANTS, c, PhonemeSeg[])]
    # a final stop releases into silence
    !isempty(syl.coda) && syl.coda[end] in (:p, :b, :t, :d, :k, :g) &&
        push!(co, PhonemeSeg(0.03, 0.01; voicing=_OFF, f=nothing, coart=1.0))
    span = t1 - t0
    need = sum(s -> s.dur, on; init=0.0) + sum(s -> s.dur, co; init=0.0)
    sc = need > 0.6span ? 0.6span / need : 1.0
    segs = Tuple{Float64,Float64,Params}[]          # (duration, ramp-in, params)
    for s in on
        push!(segs, (s.dur * sc, s.ramp * sc, _lyric_consonant(V[1], s, scale)))
    end
    vdur = span - need * sc
    if length(V) == 1
        push!(segs, (vdur, on == PhonemeSeg[] ? 0.0 : 0.04sc, V[1]))
    else
        # hold the first vowel; glide through the others in the last ~30 % (≤ 0.25 s)
        g = min(0.3vdur, 0.25)
        push!(segs, (vdur - g, 0.04sc, V[1]))
        for k in 2:length(V)
            push!(segs, (g / (length(V) - 1), 0.6g / (length(V) - 1), V[k]))
        end
    end
    for s in co
        push!(segs, (s.dur * sc, s.ramp * sc, _lyric_consonant(V[end], s, scale)))
    end
    times = Float64[]; sets = Params[]
    t = t0
    for (k, (d, r, p)) in enumerate(segs)
        rn = k < length(segs) ? segs[k+1][2] : 0.0
        a = t + min(r / 2, d / 2)
        b = t + d - min(rn / 2, d / 2)
        push!(times, a); push!(sets, p)
        b > a + 1e-6 && (push!(times, b); push!(sets, p))
        t += d
    end
    return times, sets
end

"""
Lyric timeline for a voice (a note or a legato chain): each lyric note starts a syllable that
lasts until the next lyric note (notes with lyric `"_"` or none extend it). `nothing` if the
voice has no lyrics or the instrument can't sing them.
"""
function _lyric_track(vp)
    chain = vp.notes
    any(nt -> nt.note.lyric !== nothing, chain) || return nothing
    _sings_lyrics(vp.inst) || return nothing
    groups = Tuple{Float64,Float64,Syllable,Symbol}[]
    for nt in chain
        t0 = nt.start - vp.start
        t1 = t0 + nt.note.duration
        fb = nt.profile in VOWEL_SYMS ? nt.profile : (isempty(groups) ? :A : groups[end][4])
        lyr = nt.note.lyric
        if lyr === nothing || lyr == "_"
            if isempty(groups)
                push!(groups, (t0, t1, Syllable(Symbol[], [fb], Symbol[]), fb))
            else
                g = groups[end]; groups[end] = (g[1], max(g[2], t1), g[3], g[4])
            end
        else
            syl = parse_syllable(lyr)
            !isempty(groups) && (g = groups[end]; groups[end] = (g[1], min(g[2], t0), g[3], g[4]))
            push!(groups, (t0, t1, syl, isempty(syl.nucleus) ? fb : syl.nucleus[end]))
        end
    end
    times = Float64[]; sets = Params[]
    for (t0, t1, syl, fb) in groups
        tt, ss = _syllable_keys(vp.inst, syl, t0, max(t1, t0 + 0.02), fb)
        for (t, s) in zip(tt, ss)
            !isempty(times) && t < times[end] && (t = times[end])
            push!(times, t); push!(sets, s)
        end
    end
    return ParamTrack(times, sets)
end

"""
Envelope attack (s) for a voice that begins with an onset consonant, or `nothing`: consonants
that start (nearly) silent — stops, voiceless fricatives — shape the onset themselves, so the
envelope opens at once; voiced onsets (m, l, w, …) get a short, click-free attack.
"""
function _lyric_attack(vp)
    l = vp.notes[1].note.lyric
    (l === nothing || l == "_" || !_sings_lyrics(vp.inst)) && return nothing
    on = parse_syllable(l).onset
    isempty(on) && return nothing
    segs = get(CONSONANTS, on[1], PhonemeSeg[])
    isempty(segs) && return nothing
    return segs[1].voicing_db < -20 ? 0.008 : 0.03
end
