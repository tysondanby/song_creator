# tools/fetch_references.jl
# Download the reference recordings listed in tools/references.toml into references/cache/
# (gitignored), convert them to mono 44.1 kHz WAV with `sox`, and cut out the requested
# note from multi-note files.
#
#   julia --project=tools tools/fetch_references.jl [ids...]
#
# Requires `sox` on PATH (with AIFF and Ogg Vorbis support).

using SynthEngine, TOML, Downloads, WAV

const ROOT = normpath(joinpath(@__DIR__, ".."))
const CACHE = joinpath(ROOT, "references", "cache")
const RAW = joinpath(CACHE, "raw")
const MANIFEST = TOML.parsefile(joinpath(@__DIR__, "references.toml"))

"Onset sample indices: the 20 ms RMS level jumps ≥ 15 dB within 40 ms, near full level (≥ 250 ms apart)."
function onsets(x, sr)
    env = rms_envelope(x, sr; hop=0.005, window=0.02)
    pk = sort(env)[clamp(round(Int, 0.995length(env)), 1, length(env))]   # robust to isolated spikes
    on = Int[]
    last = -1000
    for i in 2:length(env)
        lo = minimum(env[max(1, i - 8):i-1])
        if env[i] > pk - 28 && env[i] - lo > 15 && i - last >= 50
            # back up to where the rise started
            j = i
            while j > 1 && env[j-1] < env[j] - 1 && env[j-1] > lo + 1
                j -= 1
            end
            push!(on, (j - 1) * round(Int, 0.005sr) + 1)
            last = i
        end
    end
    return on
end

function fetch_one(id, e)
    out = joinpath(CACHE, "$id.wav")
    isfile(out) && (println("✓ $id (cached)"); return out)
    mkpath(RAW)
    url = replace(e["url"], " " => "%20")
    if haskey(e, "member")
        # one file inside a (shared, cached) tar.gz archive, e.g. an NSynth note
        archive = joinpath(RAW, basename(split(url, "?")[1]))
        if !isfile(archive)
            println("↓ $(basename(archive))  ← $url")
            Downloads.download(url, archive; headers=Dict("User-Agent" => "SynthEngine-reference-fetcher/0.2 (instrument research)"))
        end
        raw = joinpath(RAW, e["member"])
        isfile(raw) || run(`tar -xzf $archive -C $RAW $(e["member"])`)
    else
        ext = lowercase(splitext(split(url, "?")[1])[2])
        raw = joinpath(RAW, "$id$ext")
        if !isfile(raw)
            println("↓ $id  ← $url")
            Downloads.download(url, raw; headers=Dict("User-Agent" => "SynthEngine-reference-fetcher/0.2 (instrument research)"))
            sleep(1.0)   # be polite to the hosting servers
        end
    end
    tmp = joinpath(RAW, "$id.full.wav")
    # 3 dB headroom (full-scale notes overshoot when resampled; the cut is peak-normalised below),
    # then remove room rumble below 30 Hz
    run(`sox $raw -c 1 -b 24 $tmp gain -3 highpass 30 rate 44100`)
    x, fs = wavread(tmp)
    x = vec(x)
    on = onsets(x, fs)
    k = get(e, "note", 1)
    if isempty(on)          # slow (bowed/blown) attack: start where the level first comes up
        env = rms_envelope(x, fs; hop=0.005, window=0.02)
        on = [(something(findfirst(>(maximum(env) - 30), env), 1) - 1) * round(Int, 0.005fs) + 1]
    end
    if length(on) > 1 && e["midi"] > 0
        # pick the segment whose pitch matches the requested note (robust to miscounted onsets)
        target = midi_to_hz(e["midi"])
        errs = map(eachindex(on)) do j
            f = detect_pitch(x, fs; t0=on[j] / fs + 0.1, dur=0.15, fmin=0.4target)
            isnan(f) ? Inf : abs(1200log2(f / target))
        end
        best = argmin(errs)
        get(ENV, "FETCH_DEBUG", "") == "1" && println(id, " onsets(s)=", round.(on ./ fs; digits=1), " cents=", round.(errs; digits=0))
        errs[best] < 100 || error("$id: no segment within 100 cents of $(midi_to_name(e["midi"])) (best $(errs[best]) ¢)")
        k = best
    end
    k > length(on) && error("$id: asked for note $k but found $(length(on)) onsets")
    i0 = max(1, on[k] - round(Int, 0.005fs))
    i1 = k < length(on) ? on[k + 1] - round(Int, 0.02fs) : length(x)
    i1 = min(i1, i0 + round(Int, 6fs))
    seg = x[i0:i1]
    seg ./= maximum(abs, seg)
    wavwrite(seg .* 0.9, out; Fs=fs, nbits=24, compression=WAV.WAVE_FORMAT_PCM)
    rm(tmp)
    println("✓ $id  ($(round(length(seg) / fs; digits=2)) s, note $k of $(length(on)))")
    return out
end

ids = isempty(ARGS) ? sort(collect(keys(MANIFEST))) : ARGS
failed = String[]
for id in ids
    try
        fetch_one(id, MANIFEST[id])
    catch err
        @warn "Failed to fetch $id" exception = err
        push!(failed, id)
    end
end
isempty(failed) || println("\nFailed: ", join(failed, ", "))
