# src/tuning.jl
# Tuning systems and natural intonation. Real ensembles are never exactly in 12-TET:
# pianos are stretch-tuned, keyboards may use historical temperaments, singers and string
# players drift toward just intervals, and every string/fret/valve is a few cents off.

"""
    Tuning(system=:equal; a4=440.0, root=0, cents=nothing)

A tuning system. `system`:

- `:equal` — 12-tone equal temperament.
- `:stretched` — Railsback-style stretch (as pianos are tuned): ≈ −30 ¢ at A0, +30 ¢ at C8.
- `:just` — 5-limit just intonation relative to `root` (pitch class 0 = C … 11 = B).
- `:werckmeister3`, `:meantone` (quarter-comma) — historical well/mean-tone temperaments,
  relative to `root`.
- `:custom` — `cents` is a 12-element vector of deviations from equal temperament
  (index 1 = `root`).

`a4` is the reference frequency. Deviations are normalised so A stays at `a4` for the
keyboard temperaments.
"""
struct Tuning
    system::Symbol
    a4::Float64
    root::Int
    cents::Vector{Float64}   # 12 deviations from ET for pitch classes root, root+1, …
end

const _TEMPERAMENTS = Dict{Symbol,Vector{Float64}}(
    :equal => zeros(12),
    # 5-limit just: 1, 16/15, 9/8, 6/5, 5/4, 4/3, 45/32, 3/2, 8/5, 5/3, 9/5, 15/8
    :just => [0.0, 11.73, 3.91, 15.64, -13.69, -1.96, -9.78, 1.96, 13.69, -15.64, 17.60, -11.73],
    :werckmeister3 => [0.0, -9.78, -7.82, -5.87, -9.78, -1.96, -11.73, -3.91, -7.82, -11.73, -3.91, -7.82],
    :meantone => [0.0, -23.95, -6.84, 10.26, -13.69, 3.42, -20.53, -3.42, -27.37, -10.26, 6.84, -17.11],
    :stretched => zeros(12),
)

function Tuning(system::Symbol=:equal; a4::Real=440.0, root::Integer=0, cents=nothing)
    tab = system == :custom ? Float64.(collect(cents)) : copy(get(_TEMPERAMENTS, system) do
        throw(ArgumentError("Unknown tuning system :$system"))
    end)
    length(tab) == 12 || throw(ArgumentError("a tuning needs 12 cent deviations"))
    if system in (:werckmeister3, :meantone, :custom)
        # keep A at the reference pitch
        a_pc = mod(9 - root, 12) + 1
        tab .-= tab[a_pc]
    end
    return Tuning(system, Float64(a4), mod(Int(root), 12), tab)
end
Tuning(d::AbstractDict) = Tuning(Symbol(get(d, :system, :equal)); a4=get(d, :a4, 440.0), root=get(d, :root, 0),
                                 cents=get(d, :cents, nothing))
Tuning(t::Tuning) = t
Tuning(s::AbstractString) = Tuning(Symbol(s))

const EQUAL = Tuning(:equal)

"Railsback-curve stretch (cents) for a MIDI pitch."
railsback_cents(m::Real) = (d = (m - 69) / 48; 30.0 * sign(d) * abs(d)^2.3)

"Deviation (cents) from 12-TET/A440 for a (possibly fractional) MIDI pitch."
function tuning_cents(t::Tuning, m::Real)
    c = 1200 * log2(t.a4 / 440.0)
    if t.system == :stretched
        c += railsback_cents(m)
    elseif t.system != :equal
        r = round(Int, m)
        pc = mod(r - t.root, 12) + 1
        c += t.cents[pc]
    end
    return c
end

"Tuned MIDI number (fractional) of a written pitch."
tuned_midi(t::Tuning, m::Real) = m + tuning_cents(t, m) / 100

"Frequency (Hz) of a written pitch under a tuning."
tuned_hz(t::Tuning, m) = midi_to_hz(tuned_midi(t, to_midi(m)))

# ---------------------------------------------------------------------
# Natural intonation (per instrument, seeded)
# ---------------------------------------------------------------------
"""
Instrument parameter `:intonation => Dict(...)` (all optional, cents):

- `:scatter` — std. dev. of a fixed per-pitch offset (each string/fret/key/valve is a little
  off; the same written pitch is always off by the same amount for a given seed).
- `:glide` — `(cents, time)`: plucked/struck strings start sharp by up to `cents` (scaled by
  velocity) and settle with time constant `time` (tension modulation).
- `:drift` — `(cents, rate_hz)`: slow random wander during the note.
"""
function intonation_cents(p::Params, midi::Float64, velocity::Float64, n::Int, sr::Float64, seed, name::String, rng)
    d = get(p, :intonation, nothing)
    out = zeros(n)
    d === nothing && return out
    sc = _f(get(d, :scatter, 0.0))
    if sc > 0
        r = Xoshiro(hash((seed, name, round(Int, midi * 100))))
        out .+= sc * clamp(randn(r), -2.5, 2.5)
    end
    gl = get(d, :glide, nothing)
    if gl !== nothing
        c, τ = _f(gl[1]) * velocity^2, max(_f(gl[2]), 1e-3)
        @inbounds for i in 1:n
            out[i] += c * exp(-((i - 1) / sr) / τ)
        end
    end
    dr = get(d, :drift, nothing)
    if dr !== nothing
        out .+= _f(dr[1]) .* smooth_noise(rng, n, sr, _f(dr[2]))
    end
    return out
end
