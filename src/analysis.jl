# src/analysis.jl
# Signal analysis used by the tests, the reference-matching tools, and the GUI:
# spectra, pitch detection (YIN), partial tracking and decay fitting, loudness
# envelopes, click detection, and compact "fingerprints" for regression tests.

hann(n::Integer) = n == 1 ? [1.0] : [0.5 - 0.5cos(2π * (i - 1) / (n - 1)) for i in 1:n]

_seg(x, sr, t0, dur) = begin
    i0 = clamp(round(Int, t0 * sr) + 1, 1, max(length(x), 1))
    i1 = clamp(i0 + round(Int, dur * sr) - 1, i0, length(x))
    @view x[i0:i1]
end

"""
    average_spectrum(x, sr; t0=0.0, dur=Inf, nfft=8192) -> (freqs, mag_db)

Welch-averaged magnitude spectrum (dB) of `x[t0, t0+dur]`.
"""
function average_spectrum(x::AbstractVector, sr::Real; t0::Real=0.0, dur::Real=Inf, nfft::Integer=8192)
    s = _seg(x, sr, t0, isinf(dur) ? length(x) / sr : dur)
    w = hann(nfft)
    hop = nfft ÷ 2
    acc = zeros(nfft ÷ 2 + 1)
    cnt = 0
    if length(s) < nfft
        buf = zeros(nfft)
        buf[1:length(s)] .= s .* hann(length(s))
        acc .+= abs2.(rfft(buf))
        cnt = 1
    else
        for st in 1:hop:(length(s) - nfft + 1)
            acc .+= abs2.(rfft(s[st:st + nfft - 1] .* w))
            cnt += 1
        end
    end
    mag = sqrt.(acc ./ max(cnt, 1)) ./ (nfft / 4)
    freqs = collect(0:(nfft ÷ 2)) .* (sr / nfft)
    return freqs, 20 .* log10.(mag .+ 1e-12)
end

"""
    stft_mag(x, sr; nfft=2048, hop=512) -> (mag::Matrix (bins × frames), freqs, times)
"""
function stft_mag(x::AbstractVector, sr::Real; nfft::Integer=2048, hop::Integer=512)
    w = hann(nfft)
    nfr = max(1, 1 + (length(x) - nfft) ÷ hop)
    M = zeros(nfft ÷ 2 + 1, nfr)
    buf = zeros(nfft)
    for f in 1:nfr
        st = (f - 1) * hop + 1
        fill!(buf, 0.0)
        m = min(nfft, length(x) - st + 1)
        m > 0 && (buf[1:m] .= @view x[st:st + m - 1])
        M[:, f] .= abs.(rfft(buf .* w)) ./ (nfft / 4)
    end
    return M, collect(0:(nfft ÷ 2)) .* (sr / nfft), [((f - 1) * hop + nfft / 2) / sr for f in 1:nfr]
end

"""
    detect_pitch(x, sr; t0=0.05, dur=0.25, fmin=25, fmax=4200, threshold=0.12) -> Hz (NaN if unvoiced)

YIN fundamental-frequency estimate on a steady segment.
"""
function detect_pitch(x::AbstractVector, sr::Real; t0::Real=0.05, dur::Real=0.25, fmin::Real=25.0,
                      fmax::Real=4200.0, threshold::Real=0.12)
    s = collect(_seg(x, sr, t0, dur))
    τmax = min(floor(Int, sr / fmin), length(s) ÷ 2)
    τmin = max(2, floor(Int, sr / fmax))
    τmax <= τmin + 2 && return NaN
    W = length(s) - τmax
    d = zeros(τmax)
    @inbounds for τ in 1:τmax
        acc = 0.0
        for j in 1:W
            δ = s[j] - s[j + τ]
            acc += δ * δ
        end
        d[τ] = acc
    end
    cmnd = similar(d)
    run = 0.0
    for τ in 1:τmax
        run += d[τ]
        cmnd[τ] = run > 0 ? d[τ] * τ / run : 1.0
    end
    τ = 0
    for t in τmin:τmax-1
        if cmnd[t] < threshold
            while t + 1 < τmax && cmnd[t + 1] < cmnd[t]
                t += 1
            end
            τ = t
            break
        end
    end
    if τ == 0
        τ = argmin(@view cmnd[τmin:τmax-1]) + τmin - 1
        cmnd[τ] > 0.45 && return NaN
    end
    # parabolic interpolation
    if 1 < τ < τmax
        a, b, c = cmnd[τ - 1], cmnd[τ], cmnd[τ + 1]
        den = a - 2b + c
        δ = den != 0 ? 0.5 * (a - c) / den : 0.0
        return sr / (τ + clamp(δ, -1, 1))
    end
    return sr / τ
end

"Spectral centroid (Hz) of a segment."
function spectral_centroid(x::AbstractVector, sr::Real; t0::Real=0.0, dur::Real=Inf)
    f, db = average_spectrum(x, sr; t0=t0, dur=dur, nfft=4096)
    m = 10 .^ (db ./ 20)
    return sum(f .* m) / max(sum(m), 1e-12)
end

"RMS envelope in dB with hop `hop` seconds."
function rms_envelope(x::AbstractVector, sr::Real; hop::Real=0.01, window::Real=0.02)
    h = max(1, round(Int, hop * sr))
    w = max(1, round(Int, window * sr))
    out = Float64[]
    for st in 1:h:max(1, length(x) - w + 1)
        seg = @view x[st:min(st + w - 1, length(x))]
        push!(out, amp_to_db(sqrt(sum(abs2, seg) / length(seg))))
    end
    return out
end

"""
    partial_amps(x, sr, f0; n=16, t0=0.05, dur=0.3, search=0.03) -> dB (relative to the strongest)

Amplitudes of the first `n` partials, each found as the spectral peak within ±`search`
(fractional) of `k·f0` (tolerates inharmonicity).
"""
function partial_amps(x::AbstractVector, sr::Real, f0::Real; n::Integer=16, t0::Real=0.05, dur::Real=0.3,
                      search::Real=0.03, nfft::Integer=16384)
    f, db = average_spectrum(x, sr; t0=t0, dur=dur, nfft=nfft)
    df = f[2] - f[1]
    out = fill(-120.0, n)
    for k in 1:n
        fk = k * f0
        fk > 0.48sr && break
        lo = max(2, floor(Int, fk * (1 - search) / df) + 1)
        hi = min(length(f), ceil(Int, fk * (1 + search) / df) + 1)
        lo <= hi && (out[k] = maximum(@view db[lo:hi]))
    end
    return out .- maximum(out)
end

"""
    partial_t60(x, sr, f0; n=8, t0=0.05, dur=1.5) -> Vector of T60 (s; Inf if not decaying)

Per-partial decay times from a linear fit of each partial's level (dB) over time.
"""
function partial_t60(x::AbstractVector, sr::Real, f0::Real; n::Integer=8, t0::Real=0.05, dur::Real=1.5,
                     nfft::Integer=4096, hop::Integer=1024)
    s = collect(_seg(x, sr, t0, dur))
    M, f, t = stft_mag(s, sr; nfft=nfft, hop=hop)
    df = f[2] - f[1]
    out = fill(Inf, n)
    for k in 1:n
        fk = k * f0
        fk > 0.48sr && break
        lo = max(2, floor(Int, fk * 0.97 / df) + 1)
        hi = min(length(f), ceil(Int, fk * 1.03 / df) + 1)
        lv = [amp_to_db(maximum(@view M[lo:hi, j])) for j in 1:size(M, 2)]
        ok = lv .> (maximum(lv) - 50)
        count(ok) < 4 && continue
        tt = t[ok]; yy = lv[ok]
        A = hcat(ones(length(tt)), tt)
        β = A \ yy
        slope = β[2]
        out[k] = slope < -1e-3 ? -60 / slope : Inf
    end
    return out
end

"""
    max_discontinuity(x; skip=0) -> ratio

Largest sample-to-sample jump relative to the local signal slope (median of |Δx| in a
±5 ms neighbourhood, assuming 44.1 kHz). Band-limited audio stays ≲ 10–20; clicks give
large ratios. Pass the envelope-only (sine) render to test envelope joins.
"""
function max_discontinuity(x::AbstractVector; win::Integer=220)
    n = length(x)
    n < 3 && return 0.0
    d = abs.(diff(x))
    worst = 0.0
    step = max(1, win ÷ 4)
    for c in 1:step:length(d)
        lo, hi = max(1, c - win), min(length(d), c + win)
        seg = @view d[lo:hi]
        ref = sum(seg) / length(seg) + 1e-9
        loc = maximum(@view d[c:min(c + step - 1, length(d))])
        worst = max(worst, loc / ref)
    end
    return worst
end

"""
    bandlimit(x, fc, sr) -> Vector

Steep (48 dB/oct, zero-phase) low-pass at `fc`: compare a full-band render with a reference
recorded at a lower sample rate (e.g. NSynth's 16 kHz notes, `fc` ≈ 7.6 kHz).
"""
function bandlimit(x::AbstractVector, fc::Real, sr::Real)
    y = collect(Float64, x)
    for pass in 1:2                      # forward + backward: zero phase, 4 biquads → 48 dB/oct total
        for q in (0.54, 1.31)
            process!(Biquad(:lowpass, fc, sr; q=q), y)
        end
        reverse!(y)
    end
    return y
end

"Third-octave band centres from 31.5 Hz to 16 kHz."
const THIRD_OCTAVES = [31.5 * 2.0^(k / 3) for k in 0:27]

"Energy (dB) in third-octave bands of a segment."
function band_energies(x::AbstractVector, sr::Real; t0::Real=0.0, dur::Real=Inf)
    f, db = average_spectrum(x, sr; t0=t0, dur=dur, nfft=4096)
    p = 10 .^ (db ./ 10)
    out = Float64[]
    for fc in THIRD_OCTAVES
        lo, hi = fc / 2^(1 / 6), fc * 2^(1 / 6)
        m = (f .>= lo) .& (f .< hi)
        push!(out, 10log10(sum(p[m]) + 1e-12))
    end
    return out
end

"""
    fingerprint(x, sr) -> Dict

Compact description of a rendered sound for regression tests: third-octave spectra of
the attack (0–60 ms), body (60–400 ms) and tail (0.4–1.2 s) normalised to the body's
peak band; a 40-point RMS envelope (dB re peak); spectral centroid; f0; length.
"""
function fingerprint(x::AbstractVector, sr::Real)
    pk = maximum(abs, x) + 1e-12
    y = x ./ pk
    body = band_energies(y, sr; t0=0.06, dur=0.34)
    ref = maximum(body)
    env = rms_envelope(y, sr; hop=max(length(y) / sr / 40, 0.005))
    env = env[round.(Int, range(1, length(env); length=min(40, length(env))))]
    return Dict{String,Any}(
        "attack" => band_energies(y, sr; t0=0.0, dur=0.06) .- ref,
        "body" => body .- ref,
        "tail" => length(y) > 0.5sr ? band_energies(y, sr; t0=0.4, dur=0.8) .- ref : fill(-120.0, length(THIRD_OCTAVES)),
        "env" => env .- maximum(env),
        "centroid" => spectral_centroid(y, sr; t0=0.0, dur=min(0.6, length(y) / sr)),
        "f0" => (p = detect_pitch(y, sr; t0=0.05, dur=0.2); isnan(p) ? 0.0 : p),
        "length" => length(y) / sr,
    )
end

"""
    fingerprint_distance(a, b) -> Dict of errors

Mean absolute dB differences per section (bands clipped at −60 dB so noise floors don't
dominate), envelope error, and centroid ratio (in cents).
"""
function fingerprint_distance(a::AbstractDict, b::AbstractDict)
    cl(v) = max.(Float64.(v), -60.0)
    d(k) = sum(abs.(cl(a[k]) .- cl(b[k]))) / length(a[k])
    ea, eb = cl(a["env"]), cl(b["env"])
    m = min(length(ea), length(eb))
    return Dict(
        "attack" => d("attack"), "body" => d("body"), "tail" => d("tail"),
        "env" => sum(abs.(ea[1:m] .- eb[1:m])) / max(m, 1),
        "centroid_cents" => abs(1200log2(max(a["centroid"], 1.0) / max(b["centroid"], 1.0))),
    )
end

"""
    log_spectral_distance(x, y, sr; t0=0.05, dur=0.5) -> dB

RMS difference of the two signals' average log spectra (each normalised to its own peak,
smoothed to 1/12 octave), over 50 Hz–12 kHz.
"""
function log_spectral_distance(x::AbstractVector, y::AbstractVector, sr::Real; t0::Real=0.05, dur::Real=0.5,
                               fmin::Real=50.0, fmax::Real=12000.0)
    fx, dx = average_spectrum(x, sr; t0=t0, dur=dur, nfft=4096)
    _, dy = average_spectrum(y, sr; t0=t0, dur=dur, nfft=4096)
    # smooth onto a 1/12-octave log grid (mean power per bin) so noise-spectrum fluctuations
    # don't dominate the comparison
    grid = exp.(range(log(fmin), log(fmax); length=96))
    function smooth(d)
        p = 10 .^ (d ./ 10)
        [10log10(sum(p[(fx .>= g * 2^(-1 / 24)) .& (fx .< g * 2^(1 / 24))]; init=0.0) /
                 max(count((fx .>= g * 2^(-1 / 24)) .& (fx .< g * 2^(1 / 24))), 1) + 1e-12) for g in grid]
    end
    a = smooth(dx); b = smooth(dy)
    a .-= maximum(a); b .-= maximum(b)
    a = max.(a, -60); b = max.(b, -60)
    return sqrt(sum(abs2, a .- b) / length(a))
end

# ---------------------------------------------------------------------
# Reference-matching features (used by tools/ and test/test_references.jl)
# ---------------------------------------------------------------------
"""
    reference_features(x, sr; midi=0) -> Dict

Features compared between a synthesized note and a reference recording:
`f0`, `attack` (s, 10 %→90 % of the RMS peak), `env` (RMS envelope in dB re peak at 25 ms
hops over the first 1.5 s), `t60` (overall decay time from the envelope, s; Inf for
sustained notes), `bands` (third-octave spectrum of 0.03–0.5 s, dB re max),
`centroid` (Hz over 0–0.5 s), `flatness` (spectral flatness, dB), and for pitched notes
`partials` (dB of the first 12 partials re strongest, 0.1–0.4 s), `partial_t60` (first 6
partials), `noise` (energy between partials re total, dB), and `jagged` (mean |Δ dB| between
neighbouring partials — body/formant irregularity).
"""
function reference_features(x::AbstractVector, sr::Real; midi::Real=0)
    x = x ./ (maximum(abs, x) + 1e-12)
    env = rms_envelope(x, sr; hop=0.025, window=0.03)
    env = env .- maximum(env)
    n15 = min(length(env), 60)
    fine = rms_envelope(x, sr; hop=0.001, window=0.004)
    fine .-= maximum(fine)
    pk = argmax(fine)
    lin = 10 .^ (fine ./ 20)
    i10 = something(findfirst(>=(0.1), lin), 1)
    i90 = something(findfirst(>=(0.9), lin), pk)
    attack = max(i90 - i10, 0) * 0.001
    # overall decay: slope of the envelope between −3 dB and −40 dB after the peak
    tail = env[argmax(env):end]
    idx = findall(e -> -40 < e < -3, tail)
    t60 = Inf
    if length(idx) >= 4
        tt = (idx .- 1) .* 0.025
        β = hcat(ones(length(tt)), tt) \ tail[idx]
        β[2] < -1.0 && (t60 = -60 / β[2])
    end
    bands = band_energies(x, sr; t0=0.03, dur=0.47)
    bands .-= maximum(bands)
    # spectral flatness (geometric/arithmetic mean of power, 300 Hz–12 kHz): ~1 for white noise,
    # small for tonal/peaky spectra — keeps cymbals from collapsing into hiss
    ff, fdb = average_spectrum(x, sr; t0=0.03, dur=min(0.6, max(length(x) / sr - 0.03, 0.05)), nfft=4096)
    sel = (ff .>= 300) .& (ff .<= 12000)
    pw = 10 .^ (fdb[sel] ./ 10) .+ 1e-20
    flat = exp(sum(log.(pw)) / length(pw)) / (sum(pw) / length(pw))
    d = Dict{String,Any}("env" => env[1:n15], "attack" => attack, "t60" => min(t60, 60.0), "bands" => bands,
                         "flatness" => 10log10(flat),
                         "centroid" => spectral_centroid(x, sr; t0=0.0, dur=min(0.5, length(x) / sr)))
    if midi > 0
        f0 = detect_pitch(x, sr; t0=0.15, dur=0.2, fmin=0.8 * midi_to_hz(midi) / 2)
        (isnan(f0) || abs(1200log2(f0 / midi_to_hz(midi))) > 150) && (f0 = midi_to_hz(midi))
        d["f0"] = f0
        d["partials"] = partial_amps(x, sr, f0; n=12, t0=0.1, dur=0.3)
        d["partial_t60"] = [min(v, 60.0) for v in partial_t60(x, sr, f0; n=6, t0=0.05, dur=1.5)]
        fr, db = average_spectrum(x, sr; t0=0.1, dur=0.3, nfft=8192)
        p = 10 .^ (db ./ 10)
        harm = [any(abs(f - k * f0) < max(0.03k * f0, 25) for k in 1:40) for f in fr]
        sel = (fr .> 0.5 * f0) .& (fr .< 12000)
        d["noise"] = 10log10(sum(p[sel .& .!harm]) / sum(p[sel]) + 1e-12)
        # partial-to-partial irregularity (dB) of the first 20 partials: bowed strings and voices
        # are jagged (body/vocal-tract resonances), synthetic tones are smooth
        pa20 = max.(partial_amps(x, sr, f0; n=20, t0=0.1, dur=0.3), -60.0)
        d["jagged"] = sum(abs.(diff(pa20))) / 19
    end
    return d
end

"""
    feature_distance(a, b) -> Dict

Errors between two `reference_features` results (b is the reference):
`bands`/`partials`/`env` mean |Δ dB| (clipped at −50 dB), `centroid` in cents, `attack`
ratio (log2), `t60` ratio (log2; 0 when both sustain), `partial_t60` mean |log2 ratio|,
`noise` Δ dB, and `score` — a weighted summary used for fitting. With `sustained=true`
(bowed/blown notes compared over the held part) the decay terms are ignored: a held note
doesn't decay, and the reference's fade-out is the player stopping, not the instrument.
"""
function feature_distance(a::AbstractDict, b::AbstractDict; sustained::Bool=false)
    cl(v) = max.(Float64.(v), -50.0)
    mad(u, v) = (m = min(length(u), length(v)); sum(abs.(cl(u[1:m]) .- cl(v[1:m]))) / max(m, 1))
    r = Dict{String,Float64}()
    r["bands"] = mad(a["bands"], b["bands"])
    r["env"] = mad(a["env"], b["env"])
    r["centroid"] = abs(1200log2(max(a["centroid"], 1) / max(b["centroid"], 1)))
    r["attack"] = abs(log2(max(a["attack"], 0.001) / max(b["attack"], 0.001)))
    ta, tb = Float64(a["t60"]), Float64(b["t60"])
    r["t60"] = (sustained || (ta >= 30 && tb >= 30)) ? 0.0 : abs(log2(min(ta, 60) / min(tb, 60)))
    score = r["bands"] + 0.5r["env"] + r["centroid"] / 200 + 2r["attack"] + 3r["t60"]
    if haskey(a, "flatness") && haskey(b, "flatness")
        r["flatness"] = abs(a["flatness"] - b["flatness"])
        score += 0.5r["flatness"]
    end
    if haskey(a, "partials") && haskey(b, "partials")
        r["partials"] = mad(a["partials"], b["partials"])
        pt = [abs(log2(min(x, 60) / min(y, 60))) for (x, y) in zip(a["partial_t60"], b["partial_t60"])
              if isfinite(x) && isfinite(y) && min(x, y) < 30]
        r["partial_t60"] = (sustained || isempty(pt)) ? 0.0 : sum(pt) / length(pt)
        r["noise"] = abs(a["noise"] - b["noise"])
        score += r["partials"] + 2r["partial_t60"] + 0.3r["noise"]
        if haskey(a, "jagged") && haskey(b, "jagged")
            r["jagged"] = abs(a["jagged"] - b["jagged"])
            score += 0.5r["jagged"]
        end
    end
    r["score"] = score
    return r
end
