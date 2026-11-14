# examples/sing_lyrics.jl — SATB voices singing words: consonants, syllables, melismas.
#
#   julia --project -t auto examples/sing_lyrics.jl
#
# Lyrics use pure (Latin/Italian) vowels, the choral convention; hyphens split syllables and
# `_` continues the previous syllable over another note (melisma). See `parse_syllable`.
using SynthEngine, SynthEngine.Instruments

const OUT = joinpath(@__DIR__, "output")
mkpath(OUT)

# "Gloria in excelsis Deo" — the famous melisma on "Glo-": soprano and alto in thirds,
# tenor and bass in long notes underneath.
sop = [(:G5, 0.5), (:F5, 0.25), (:E5, 0.25), (:D5, 0.5), (:E5, 0.25), (:F5, 0.25), (:E5, 0.5), (:D5, 0.5),
       (:C5, 1.0), (:D5, 0.5), (:E5, 0.5), (:C5, 1.0), (:D5, 0.5), (:B4, 0.5), (:C5, 2.0)]
alt = [(:E5, 0.5), (:D5, 0.25), (:C5, 0.25), (:B4, 0.5), (:C5, 0.25), (:D5, 0.25), (:C5, 0.5), (:B4, 0.5),
       (:A4, 1.0), (:B4, 0.5), (:C5, 0.5), (:A4, 1.0), (:B4, 0.5), (:G4, 0.5), (:G4, 2.0)]
upper = "Glo _ _ _ _ _ _ _ ri-a in ex-cel-sis De-o"
ten = [(:C4, 2.0), (:G3, 1.0), (:A3, 1.0), (:E4, 1.0), (:F4, 0.5), (:E4, 0.5), (:D4, 1.0), (:G3, 1.0), (:E4, 2.0)]
bas = [(:C3, 2.0), (:E3, 1.0), (:F3, 1.0), (:C3, 1.0), (:F3, 0.5), (:G3, 0.5), (:F3, 1.0), (:G2, 1.0), (:C3, 2.0)]
lower = "Glo-ri-a in ex-cel-sis De-o"

line(inst, notes) = (t = 0.0; seq = Tuple{Float64,ScoreNote}[];
                     for (p, d) in notes; push!(seq, (t, ScoreNote(p, d, 0.75))); t += d; end;
                     ScorePhrase(inst, seq))
song = ScoreComposition([
    (0.0, with_lyrics(line(soprano, sop), upper)),
    (0.0, with_lyrics(line(alto, alt), upper)),
    (0.0, with_lyrics(line(tenor, ten), lower)),
    (0.0, with_lyrics(line(bass_voice, bas), lower)),
])
compile_song(translate(song, TempoTrack(72), 0.0), joinpath(OUT, "gloria_satb.wav"))
