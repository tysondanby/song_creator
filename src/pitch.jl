# src/pitch.jl
# Pitch input helpers. Every API that takes a pitch accepts either a MIDI number
# (Real, microtones allowed: 70.5) or a note name (:E3, "Bb4", "F#2", :Fs2, "E5+50c").

const _NOTE_OFFSETS = Dict('C' => 0, 'D' => 2, 'E' => 4, 'F' => 5, 'G' => 7, 'A' => 9, 'B' => 11)
const _NOTE_NAMES = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]

"""
    to_midi(pitch) -> Float64

Convert a pitch to a (possibly fractional) MIDI number.
Accepts numbers (returned as-is) and note names: `:E3`, `"Bb4"`, `"F#2"`, `:Fs2`
(`s` = sharp, handy in Symbols), `"C4+25c"` / `"A4-10c"` (cent offsets). Middle C is C4 = 60.
"""
to_midi(x::Real) = Float64(x)
to_midi(s::Symbol) = to_midi(String(s))
function to_midi(s::AbstractString)
    m = match(r"^\s*([A-Ga-g])((?:#|b|s|♯|♭)*)(-?\d+)([+-]\d+(?:\.\d+)?c)?\s*$", s)
    m === nothing && throw(ArgumentError("Unrecognized note name: \"$s\" (examples: E3, Bb4, F#2, C4+25c)"))
    letter = uppercase(m.captures[1][1])
    acc = 0
    for c in m.captures[2]
        acc += (c == '#' || c == 's' || c == '♯') ? 1 : -1
    end
    octave = parse(Int, m.captures[3])
    cents = m.captures[4] === nothing ? 0.0 : parse(Float64, m.captures[4][1:end-1])
    return Float64(12 * (octave + 1) + _NOTE_OFFSETS[letter] + acc) + cents / 100.0
end

"Frequency in Hz of a pitch (MIDI number or note name). A4 = 440 Hz."
midi_to_hz(m) = 440.0 * 2.0^((to_midi(m) - 69.0) / 12.0)

"MIDI number (fractional) of a frequency in Hz."
hz_to_midi(f::Real) = 69.0 + 12.0 * log2(f / 440.0)

"Note name of a MIDI number, e.g. `midi_to_name(70) == \"Bb4\"`. Fractional parts become cent offsets."
function midi_to_name(m::Real)
    r = round(Int, m)
    cents = round(Int, (m - r) * 100)
    name = _NOTE_NAMES[mod(r, 12) + 1] * string(fld(r, 12) - 1)
    return cents == 0 ? name : name * (cents > 0 ? "+" : "") * string(cents) * "c"
end

"Frequency ratio for an interval in cents."
cents_to_ratio(c) = 2.0^(c / 1200.0)
"Interval in cents for a frequency ratio."
ratio_to_cents(r) = 1200.0 * log2(r)

db_to_amp(db) = 10.0^(db / 20.0)
amp_to_db(a) = 20.0 * log10(max(abs(a), 1e-12))
