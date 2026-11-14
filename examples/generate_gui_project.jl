# examples/generate_gui_project.jl
# Build a project with the scripting API, save it where the GUI finds it
# (gui/projects/demo.json), and render it. Open it in the GUI with
#   julia --project=gui gui/server.jl     →  Open… → demo
# Anything edited in the GUI can be loaded back here with `load_project`.

using Pkg
Pkg.activate(joinpath(@__DIR__, ".."))
using SynthEngine, SynthEngine.Instruments

p = new_project(name="Demo in 7/4", bpm=118, meter=(7, 4))
p["tempo"] = Any[Dict("beat" => 0.0, "bpm" => 118.0, "ramp" => false),
                 Dict("beat" => 56.0, "bpm" => 118.0, "ramp" => false),
                 Dict("beat" => 70.0, "bpm" => 96.0, "ramp" => true)]          # ritardando into the end

drums = Dict(k => add_track!(p; name=v, instrument=k) for (k, v) in
             ("kick_drum" => "Kick", "snare_drum" => "Snare", "hihat_closed" => "Hats", "crash_cymbal" => "Crash"))
bass = add_track!(p; name="Bass", instrument="electric_bass")
gtr = add_track!(p; name="Guitar", instrument="electric_guitar")
vln = add_track!(p; name="Violin", instrument="violin")
choir = add_track!(p; name="Choir (alto)", instrument="alto")
tpt = add_track!(p; name="Trumpet", instrument="trumpet")

function groove!(sec; fill=false)
    k = add_clip!(p, sec, drums["kick_drum"]); s = add_clip!(p, sec, drums["snare_drum"])
    h = add_clip!(p, sec, drums["hihat_closed"]); c = add_clip!(p, sec, drums["crash_cymbal"])
    add_note!(c, 0, 49, 1, 0.8)
    for bar in 0:1
        o = 7bar
        foreach(b -> add_note!(k, o + b, 36, 0.5, 0.9), (0, 2 + T1, 4, 6 + T2))
        foreach(b -> add_note!(s, o + b, 38, 0.5, 0.85), (1, 3, 5))
        for b in 0:0.5:6.5
            add_note!(h, o + b, 42, 0.25, iseven(round(Int, 2b)) ? 0.6 : 0.35; profile=(b == 6.5 ? :open : nothing))
        end
    end
    fill && foreach(b -> add_note!(s, 12 + b, 38, 0.25, 0.5 + 0.15b; profile=(b >= 1.5 ? :rimshot : nothing)), 0:0.5:1.5)
end

# --- Verse: bass + clean guitar arpeggios with palm-muted keyswitch, violin legato line
verse = add_section!(p; name="Verse", length=14)
groove!(verse)
b = add_clip!(p, verse, bass)
for (t, n) in ((0, :E2), (2 + T1, :E2), (4, :D2), (6 + T2, :D2), (7, :C2), (9 + T1, :C2), (11, :D2), (13, :B1))
    add_note!(b, t, n, 0.9, 0.85)
end
g = add_clip!(p, verse, gtr; switches=[(0, :palm_mute), (7, :default)])
for (i, n) in enumerate([:E3, :B3, :E4, :G4, :B3, :E4, :D3, :A3, :D4, :Fs4, :A3, :D4, :C3, :G3, :C4, :E4, :G3, :C4, :D3, :A3, :D4, :Fs4, :A3, :D4])
    add_note!(g, (i - 1) * 0.5 + (i > 12 ? 1 : 0), n, 0.45, 0.6)
end
v = add_clip!(p, verse, vln)
add_note!(v, 0, :B4, 2.0, 0.7)
add_note!(v, 2, :C5, 1.5, 0.75; legato=true)
add_note!(v, 3.5, :D5, 3.5, 0.8; legato=true)
add_note!(v, 7, :E5, 3.0, 0.85; bend=[(2.5, 0.0), (3.0, -100.0)])      # falls a semitone
add_note!(v, 10, :D5, 4.0, 0.7)

# --- Chorus: choir singing "Sanc-tus, sanc-tus" (lyrics: consonants + vowels), trumpet with a wah
#     (harmon mute opening and closing)
chorus = add_section!(p; name="Chorus", length=14)
groove!(chorus; fill=true)
b2 = add_clip!(p, chorus, bass)
for (t, n) in ((0, :C2), (2, :C2), (4, :G1), (6, :G1), (7, :A1), (9, :A1), (11, :B1), (13, :B1))
    add_note!(b2, t, n, 1.0, 0.9)
end
ch = add_clip!(p, chorus, choir)
for (t, n, d, l) in ((0, :E4, 3.5, "Sanc"), (3.5, :D4, 3.5, "tus"), (7, :E4, 3.5, "sanc"), (10.5, :Fs4, 3.5, "tus"))
    add_note!(ch, t, n, d, 0.75; lyric=l)
end
tp = add_clip!(p, chorus, tpt)
for (t, n, d) in ((0, :G4, 1.5), (2, :A4, 1.0), (3, :B4, 3.0), (7, :C5, 1.5), (9, :B4, 1.0), (10, :A4, 3.5))
    add_note!(tp, t, n, d, 0.8; morph=[(0.0, :harmon_closed), (d / 2, :harmon), (d, :harmon_closed)])
end

# --- Outro: one bar, everything rings out
outro = add_section!(p; name="Outro", length=7)
add_note!(add_clip!(p, outro, drums["crash_cymbal"]), 0, 49, 1, 0.9)
add_note!(add_clip!(p, outro, drums["kick_drum"]), 0, 36, 1, 1.0)
add_note!(add_clip!(p, outro, bass), 0, :E1, 6, 0.9)
foreach(n -> add_note!(add_clip!(p, outro, gtr), 0, n, 6, 0.8), (:E3, :B3, :E4, :Gs4))
oc = add_clip!(p, outro, choir)
add_note!(oc, 0, :A4, 2, 0.7; lyric="A")
add_note!(oc, 2, :Gs4, 4, 0.7; lyric="men", legato=true)

SynthEngine.arrange_sequence!(p, [verse, verse, chorus, verse, chorus, chorus, outro])

f = save_project(p, joinpath(@__DIR__, "..", "gui", "projects", "demo.json"))
println("Saved $f")
render_project(load_project(f), joinpath(@__DIR__, "output", "gui_demo.wav"))
