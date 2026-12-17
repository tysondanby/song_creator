# src/master.jl
# Mastering: ITU-R BS.1770 integrated loudness (LUFS), a true-peak limiter (4×
# oversampled detection, look-ahead, smooth release), and WAV output (16/24-bit PCM
# or 32-bit float) at any sample rate. Replaces the old `tanh(1.2·x)` on the whole mix.

"""
K-weighting pre-filter (ITU-R BS.1770) for any sample rate, using the exact analogue
prototypes (B. De Man's derivation), which reproduce the standard's 48 kHz coefficients.
"""
function k_weighting(sr::Real)
    # stage 1: high shelf
    f0, G, Q = 1681.974450955533, 3.999843853973347, 0.7071752369554196
    K = tan(π * f0 / sr)
    Vh = 10^(G / 20)
    Vb = Vh^0.4996667741545416
    a0 = 1 + K / Q + K^2
    s1 = Biquad((Vh + Vb * K / Q + K^2) / a0, 2(K^2 - Vh) / a0, (Vh - Vb * K / Q + K^2) / a0,
                2(K^2 - 1) / a0, (1 - K / Q + K^2) / a0, 0.0, 0.0)
    # stage 2: RLB high-pass
    f0, Q = 38.13547087602444, 0.5003270373238773
    K = tan(π * f0 / sr)
    a0 = 1 + K / Q + K^2
    s2 = Biquad(1.0, -2.0, 1.0, 2(K^2 - 1) / a0, (1 - K / Q + K^2) / a0, 0.0, 0.0)
    return FilterChain([s1, s2])
end

"""
    integrated_loudness(L, R, sr) -> LUFS

Gated integrated loudness per ITU-R BS.1770-4 (400 ms blocks, 75 % overlap, −70 LUFS
absolute gate, −10 LU relative gate). Returns `-Inf` for silence.
"""
function integrated_loudness(L::AbstractVector, R::AbstractVector, sr::Real)
    n = length(L)
    n == 0 && return -Inf
    kl, kr = k_weighting(sr), k_weighting(sr)
    zl = [tick(kl, Float64(x)) for x in L]
    zr = [tick(kr, Float64(x)) for x in R]
    blk = round(Int, 0.4sr)
    hop = round(Int, 0.1sr)
    if n < blk
        ms = (sum(abs2, zl) + sum(abs2, zr)) / n
        return ms > 0 ? -0.691 + 10log10(ms) : -Inf
    end
    pw = Float64[]
    cl = cumsum(abs2.(zl)); cr = cumsum(abs2.(zr))
    for s in 1:hop:(n - blk + 1)
        e = s + blk - 1
        a = (cl[e] - (s > 1 ? cl[s - 1] : 0.0)) + (cr[e] - (s > 1 ? cr[s - 1] : 0.0))
        push!(pw, a / blk)
    end
    lk(p) = -0.691 + 10log10(max(p, 1e-30))
    abs_ok = filter(p -> lk(p) > -70, pw)
    isempty(abs_ok) && return -Inf
    rel = lk(sum(abs_ok) / length(abs_ok)) - 10
    gated = filter(p -> lk(p) > rel, abs_ok)
    isempty(gated) && return -Inf
    return lk(sum(gated) / length(gated))
end
integrated_loudness(x::AbstractVector, sr::Real) = integrated_loudness(x, x, sr) - 3.0103  # mono as dual-mono-equivalent

"Modified Bessel function I₀ (series) for the Kaiser window."
function besseli0(x::Float64)
    s, t = 1.0, 1.0
    for k in 1:30
        t *= (x / (2k))^2
        s += t
    end
    return s
end

# 4× polyphase interpolator for true-peak detection (48-tap Kaiser-windowed sinc, as in
# ITU-R BS.1770 Annex 2): 12 taps per phase.
const _TP_TAPS = let N = 48, L = 4, β = 6.0
    h = [begin
        n = k - (N - 1) / 2
        sinc_ = n == 0 ? 1.0 : sin(π * n / L) / (π * n / L)
        w = besseli0(β * sqrt(max(0.0, 1 - (2n / (N - 1))^2))) / besseli0(β)
        sinc_ * w
    end for k in 0:(N - 1)]
    [h[p:L:end] for p in 1:L]
end

"Per-sample true-peak magnitude: the largest of the 4 interpolated points in each sample period."
function true_peak_env(x::AbstractVector)
    n = length(x)
    out = zeros(n)
    m = length(_TP_TAPS[1])
    @inbounds for i in 1:n
        pk = abs(Float64(x[i]))
        for ph in _TP_TAPS
            acc = 0.0
            for j in 1:m
                k = i - j + m ÷ 2 + 1
                (1 <= k <= n) && (acc += ph[j] * x[k])
            end
            pk = max(pk, abs(acc))
        end
        out[i] = pk
    end
    return out
end

"True peak (dBTP) of a signal."
true_peak_db(x::AbstractVector) = isempty(x) ? -Inf : amp_to_db(maximum(true_peak_env(x)))
true_peak_db(L::AbstractVector, R::AbstractVector) = max(true_peak_db(L), true_peak_db(R))

"""
    true_peak_limit(L, R, sr; ceiling_db=-1.0, lookahead=0.005, release=0.08)

Look-ahead brick-wall limiter on true (inter-sample) peaks. Gain reduction is computed
from the 4×-oversampled peak envelope, spread over the look-ahead window so it never
clicks, and released smoothly.
"""
function true_peak_limit(L::Vector{Float64}, R::Vector{Float64}, sr::Real; ceiling_db::Real=-1.0,
                         lookahead::Real=0.005, release::Real=0.08)
    n = length(L)
    n == 0 && return L, R
    ceil_amp = db_to_amp(ceiling_db)
    peak = max.(true_peak_env(L), true_peak_env(R))
    need = [p > ceil_amp ? ceil_amp / p : 1.0 for p in peak]
    la = max(1, round(Int, lookahead * sr))
    # min over the look-ahead window (so gain is already down when the peak arrives)
    g = similar(need)
    dq = Int[]   # monotonic deque for sliding-window minimum
    @inbounds for i in n:-1:1
        while !isempty(dq) && need[dq[end]] >= need[i]
            pop!(dq)
        end
        push!(dq, i)
        while dq[1] > i + la
            popfirst!(dq)
        end
        g[i] = need[dq[1]]
    end
    # exponential release (gain may only rise slowly; it drops immediately to g)
    rel = exp(-1 / (release * sr))
    r = similar(g)
    cur = 1.0
    @inbounds for i in 1:n
        cur = g[i] < cur ? g[i] : rel * cur + (1 - rel) * g[i]
        r[i] = cur
    end
    # backward moving average over the look-ahead window: smooth attack ramps. Every
    # r[j] in the window of a peak at p is ≤ need[p] (window-min), so the average is too.
    sm = similar(r)
    acc = 0.0
    @inbounds for i in 1:n
        acc += r[i]
        i > la && (acc -= r[i - la])
        sm[i] = acc / min(i, la)
    end
    return L .* sm, R .* sm
end

"""
    Mastering(; target_lufs=-14.0, ceiling_dbtp=-1.0, bits=24, normalize=true, limit=true)

Final-stage settings: loudness normalisation to `target_lufs`, true-peak ceiling, and
output format (`bits` = 16, 24 → PCM, 32 → IEEE float).
"""
Base.@kwdef struct Mastering
    target_lufs::Float64 = -14.0
    ceiling_dbtp::Float64 = -1.0
    bits::Int = 24
    normalize::Bool = true
    limit::Bool = true
end

"Apply mastering to a stereo mix; returns `(L, R, report)`."
function master(L::Vector{Float64}, R::Vector{Float64}, sr::Real, m::Mastering)
    report = Dict{Symbol,Float64}()
    lufs_in = integrated_loudness(L, R, sr)
    report[:input_lufs] = lufs_in
    if m.normalize && isfinite(lufs_in)
        g = db_to_amp(m.target_lufs - lufs_in)
        L = L .* g
        R = R .* g
    end
    if m.limit
        for _ in 1:3
            L, R = true_peak_limit(L, R, sr; ceiling_db=m.ceiling_dbtp)
            tp = true_peak_db(L, R)
            tp <= m.ceiling_dbtp + 0.05 && break
            t = db_to_amp(m.ceiling_dbtp - tp)
            L .*= t
            R .*= t
        end
    end
    report[:output_lufs] = integrated_loudness(L, R, sr)
    report[:true_peak_dbtp] = true_peak_db(L, R)
    return L, R, report
end

"Write a stereo (or mono) WAV at the chosen bit depth (16/24 PCM, 32 float)."
function write_wav(filename::AbstractString, L::AbstractVector, R::Union{Nothing,AbstractVector}, sr::Integer; bits::Integer=24)
    mkpath(dirname(abspath(filename)))
    data = R === nothing ? reshape(Float64.(L), :, 1) : hcat(Float64.(L), Float64.(R))
    if bits == 32
        wavwrite(Float32.(data), filename; Fs=sr, nbits=32, compression=WAV.WAVE_FORMAT_IEEE_FLOAT)
    else
        wavwrite(clamp.(data, -1.0, 1.0), filename; Fs=sr, nbits=bits, compression=WAV.WAVE_FORMAT_PCM)
    end
    return filename
end
write_wav(filename::AbstractString, x::AbstractVector, sr::Integer; bits::Integer=24) = write_wav(filename, x, nothing, sr; bits=bits)

"""
    compile_song(song, filename; sample_rate=44100, mixer=default_mixer(), mastering=Mastering(),
                 seed=1, threads=true, verbose=true) -> report

Render a Song/Composition (or a ScoreComposition with `tempo=`) through the mixer and
mastering chain and write a stereo WAV.
"""
function compile_song(song::AbstractMusicalElement, filename::AbstractString; sample_rate::Integer=44100,
                      mixer::Mixer=default_mixer(), mastering::Mastering=Mastering(), seed::Integer=1,
                      threads::Bool=true, verbose::Bool=true, tuning=EQUAL, progress=nothing)
    verbose && println("Compiling song...")
    t0 = time()
    stems = render_stems(song; sr=sample_rate, seed=seed, threads=threads, tuning=tuning, progress=progress)
    L, R = mix(stems, mixer, sample_rate)
    L, R, report = master(L, R, sample_rate, mastering)
    write_wav(filename, L, R, sample_rate; bits=mastering.bits)
    report[:seconds] = length(L) / sample_rate
    report[:render_time] = time() - t0
    verbose && @printf("Saved to %s  (%.1f s audio, %.1f LUFS, %.1f dBTP, rendered in %.1f s)\n", filename,
                       report[:seconds], report[:output_lufs], report[:true_peak_dbtp], report[:render_time])
    return report
end
compile_song(score::AbstractScoreElement, filename::AbstractString; tempo::TempoTrack=TempoTrack(120.0), kwargs...) =
    compile_song(translate(score, tempo), filename; kwargs...)
