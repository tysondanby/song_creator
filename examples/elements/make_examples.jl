# Writes one example element per kind into examples/elements/. Run: julia --project examples/elements/make_examples.jl
using SynthEngine
const SE = SynthEngine
dir = @__DIR__
tm(len) = SE.default_timing(; bpm=118, num=7, den=4, length_beats=len)
H(t, d, v) = Dict{String,Any}("t" => t, "d" => d, "v" => v)
rhythm = new_element("rhythm"; id="rhythm-groove", name="7/4 groove", timing=tm(7.0), body=Dict{String,Any}("lanes" => Any[
    Dict("instrument" => "kick_drum", "hits" => Any[H(0.0, 0.25, 0.9), H(2.5, 0.25, 0.8), H(4.0, 0.25, 0.9)]),
    Dict("instrument" => "snare_drum", "hits" => Any[H(2.0, 0.25, 0.85), H(5.0, 0.25, 0.85)]),
    Dict("instrument" => "hihat_closed", "hits" => Any[H(t, 0.1, 0.5) for t in 0.0:0.5:6.5])]))
phrase = new_element("phrase"; id="phrase-riff", name="Bass riff", timing=tm(7.0), key=Dict("root" => "E", "mode" => "aeolian"),
    body=Dict{String,Any}("instrument" => "electric_bass", "notes" => Any[
        Dict("t" => 0.0, "d" => 1.0, "p" => "E2", "v" => 0.9), Dict("t" => 2.5, "d" => 0.5, "p" => "G2", "v" => 0.7),
        Dict("t" => 4.0, "d" => 1.5, "p" => "A2", "v" => 0.8), Dict("t" => 5.5, "d" => 1.5, "p" => "B2", "v" => 0.75)]))
harmony = new_element("harmony"; id="harmony-pad", name="Em–C–D", timing=tm(7.0), key=Dict("root" => "E", "mode" => "aeolian"),
    body=Dict{String,Any}("instrument" => "synth_pad", "progression" => Any[
        Dict("t" => 0, "d" => 3.0, "chord" => "Em"), Dict("t" => 3.0, "d" => 2.0, "chord" => "C"), Dict("t" => 5.0, "d" => 2.0, "chord" => "D")]))
variation = new_element("variation"; id="variation-riff2", name="Riff, answered", timing=tm(7.0), body=Dict{String,Any}(
    "base" => Dict{String,Any}("ref" => "phrase-riff"), "transform" => "free", "result_kind" => "phrase",
    "result" => Dict("instrument" => "electric_bass", "notes" => Any[Dict("t" => 0.0, "d" => 1.0, "p" => "E2"), Dict("t" => 3.0, "d" => 1.0, "p" => "D3"), Dict("t" => 5.0, "d" => 2.0, "p" => "B2")])))
connective = new_element("connective"; id="connective-fill", name="Snare fill", timing=tm(3.5), body=Dict{String,Any}(
    "role" => "fill", "tracks" => Any[Dict("instrument" => "snare_drum", "notes" => Any[H(t, 0.2, 0.5 + t / 8) for t in 0.0:0.5:3.0])]))
layers(ids...) = Any[Dict{String,Any}("ref" => i) for i in ids]
verse = new_element("verse"; id="verse-1", name="Verse", timing=tm(7.0), body=Dict{String,Any}("bars" => 1, "tracks" => Any[], "layers" => layers("rhythm-groove", "phrase-riff", "harmony-pad")))
chorus = new_element("chorus"; id="chorus-1", name="Chorus", timing=tm(7.0), body=Dict{String,Any}("bars" => 1, "tracks" => Any[], "layers" => layers("rhythm-groove", "variation-riff2", "harmony-pad")))
song = new_element("song"; id="song-1", name="Tiny song", timing=tm(nothing), body=Dict{String,Any}("form" => "ABA", "sections" => Any[
    Dict{String,Any}("label" => "Verse", "ref" => "verse-1", "repeat" => 2), Dict{String,Any}("label" => "Fill", "ref" => "connective-fill"),
    Dict{String,Any}("label" => "Chorus", "ref" => "chorus-1")]))
for e in (rhythm, phrase, harmony, variation, connective, verse, chorus, song)
    save_element(e, joinpath(dir, KIND_DIRS[e["kind"]], e["id"] * ".json"))
end
println("wrote examples to ", dir)
