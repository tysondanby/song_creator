# SynthEngine — song creator

A Julia synthesis engine and composition toolkit: physically-motivated instruments fitted to
real recordings, expressive notes (velocity-dependent timbre, vibrato, bends, glides, legato,
articulations, vowel morphs), beat-based scores with tempo ramps and meters, natural tuning,
a bus mixer with effects, loudness-normalised mastering, MIDI import/export, a project file
format, and a browser-based studio GUI.

```julia
using SynthEngine, SynthEngine.Instruments

riff = ScorePhrase(distorted_guitar, [(0.0, ScoreNote(:E3, 0.5, 0.9)), (0.5, ScoreNote(:G3, 0.5, 0.7)),
                                      (1.0, ScoreNote(:A3, 1.0, 0.8; bend=[(0.5, 0), (0.75, 100)]))])
sing = ScorePhrase(soprano, [(0.0, ScoreNote(:E5, 2.0, 0.8; morph=[(0, :A), (1.5, :I)]))])
song = ScoreComposition([(0.0, riff), (0.0, sing)])
compile_song(translate(song, TempoTrack(120)), "out.wav")       # stereo, mixed, −14 LUFS, 24-bit
```

## Layout

| Path | What |
|---|---|
| `src/` | the `SynthEngine` package (see below) |
| `src/instruments/library.jl` | the instrument presets (`SynthEngine.Instruments`) |
| `src/instruments/fitted.json` | parameter values fitted to reference recordings (applied on load) |
| `examples/` | song/riff/beat generators (outputs in `examples/output/`, gitignored) |
| `test/` | test suite (`Pkg.test()`); rendered samples in `test/output/` |
| `tools/` | reference-recording fetch / compare / fit tools (own environment) |
| `gui/` | local web studio (own environment) |

## Running

```bash
julia --project -e 'using Pkg; Pkg.instantiate()'
julia --project -t auto examples/generate_full_song.jl      # the 5-minute 7/4 epic
julia --project -t auto -e 'using Pkg; Pkg.test()'          # full suite; SYNTHENGINE_QUICK=1 for a fast run
julia --project=gui -t auto gui/server.jl                   # studio GUI at http://localhost:8765
```

Use `-t auto`: phrases render in parallel.

## Song Studio (AI-assisted creation)

A click-to-launch GUI for generating musical **elements** — rhythms, one-instrument phrases, harmonies,
variations, connective tissue, choruses, verses and whole songs — with a cheap Claude Haiku model
(or a local LLM), rendering them with this engine, and saving the ones you like as self-describing JSON.

```bash
launcher/install_desktop.sh      # optional: adds “Song Studio” to your applications menu / Desktop
launcher/SongStudio.sh           # or just run this (first run installs packages)
```

It opens http://127.0.0.1:8765/create.html: choose or create a **project folder**, pick what to create, attach
context elements (from the library or uploaded `.json`), write a style prompt, choose 2–5 options, **Generate**,
listen, and save the ones you want under names you choose. Needs Julia and either the `claude` CLI
(default, `--model haiku`, low effort) or an OpenAI-compatible local server (Settings). `SONGSTUDIO_MOCK=1`
uses canned results offline.

- Element format: [docs/ELEMENTS.md](docs/ELEMENTS.md), examples in `examples/elements/`
- Engine side: `src/elements.jl` (validate / repair / compile / render); app side: `gui/projectdir.jl`, `gui/generation.jl`, `gui/songstudio.jl`, `gui/static/create.*`
- Tests: `julia --project -t auto -e 'using Pkg; Pkg.test()'` (elements) and, for the app,
  `julia --project=gui -t auto gui/test_projectdir.jl`, `gui/test_generation.jl`, `SONGSTUDIO_MOCK=1 … gui/test_songstudio.jl`
  (`SONGSTUDIO_LIVE=1 … gui/test_generation.jl` makes real Haiku calls)

## Engine overview

**Instruments** combine a synthesis model with a parameter set and named *profiles* (articulations
that override parts of the default):

| Model | Used for | Highlights |
|---|---|---|
| `AdditiveModel` | piano (grand/upright), electric piano, organ, bells | per-partial two-stage decay, inharmonicity, strike-position comb, unison beating, hammer/key noise, soundboard (dense modal convolution), sympathetic strings |
| `PluckModel` | guitars, bass, pizzicato | Karplus–Strong with fractional delay (bends/legato), frequency-dependent loss, string-stiffness dispersion, dual polarization (beating, two-stage decay), pickup/body coloration, harmonics, slap/pop |
| `SourceFilterModel` | voices (SATB, AEIOU), brass, reeds, flute, bowed strings | phase-coherent harmonic source × fixed-Hz formants/EQ (morphable; Klatt-style cascade for voices), dense irregular body response that tracks the pitch (strings), period-synchronous noise (bow scrape, glottal breath, reed buzz), per-harmonic attack |
| `DrumModel` | kit and percussion | Bessel membrane modes with pitch sweep, colored noise layers, metallic clusters, cymbal mode clouds, choke groups |
| `WaveguideModel` | sax reed-buzz layer; `:waveguide` profiles of violin, cello, clarinet, flute, sax | digital waveguides: bowed string (stick–slip), clarinet, flute (offset jet), conical-bore saxophone |
| `SynthModel_VA` | synth lead/pad/bass | band-limited oscillators, resonant filter with envelope |

Library: piano (grand/upright), electric piano, organ, harpsichord, bells, acoustic/electric/distorted
guitar, electric bass, violin, cello, trumpet, trombone, French horn, tuba, flute, clarinet, oboe,
bassoon, saxophone, soprano/alto/tenor/bass voices, synth lead/pad/bass,
kick, snare, rimshot, hi-hats (closed/half/open/pedal), crash, ride (+bell), china, splash, toms,
tambourine, shaker, cowbell, clap. `profile_names(inst)` lists each instrument's articulations
(e.g. organ `:full, :jazz, :flute, :percussion`; trumpet `:straight, :cup, :harmon, :harmon_closed`; trombone adds `:plunger_closed/open`; violin
`:pizzicato, :tremolo, :spiccato, :sul_ponticello, :legato, :waveguide`; voices `:A :E :I :O :U`).
Any instrument can blend extra models into each voice with the `:layers` parameter (the saxophone
layers a reed waveguide under its spectral tone). Each instrument's default model is whichever matched the reference recordings best after fitting
(the spectral source–filter models beat the waveguides for the bowed and blown presets; the
waveguides remain available as `:waveguide` profiles).

**Notes** (`Note` in seconds, `ScoreNote` in beats) take `profile`, `morph=[(t, :A), (t, :I)]`,
`vibrato=Vibrato(rate, depth (¢), amp_depth (dB), delay, fade, drift, sync)`, `bend=[(t, cents)]`,
`glide`, `legato`, `lyric`. Phrases add `switches` (keyswitches), `pan`, `bus`, `mono`, phrase vibrato and
effects. Pitches are MIDI numbers or names (`:E3`, `"Bb4"`, `"C4+25c"`).

**Lyrics**: the voices sing words. `with_lyrics(phrase, "Glo-ri-a in ex-cel-sis _ De-o")` assigns
syllables to notes in time order (hyphens split syllables, `_` holds a melisma), or set
`lyric="glo"` per note. Syllables become onset consonants → vowel (diphthongs glide) → coda
consonants: stops (closure, burst, aspiration), fricatives (s, sh, f, th, h, voiced v/z/zh/dh),
affricates (ch, j), nasals, liquids and glides, each with its own formant transitions. Vowels are
pure (Latin/Italian choral spelling); `parse_syllable("[s t r I ng s]")` takes phonemes directly.
Lyrics are kept in project files, MIDI (lyric meta events) and the GUI's note inspector.
See `examples/sing_lyrics.jl`.

**Envelopes**: ADSR with a decaying sustain (sum of exponentials, pitch-dependent), per-segment
curves, and guaranteed continuity between stages.

**Timing**: `TempoTrack` with ramps (`TempoChange(beat, bpm; ramp=true)`), `Meter`/`barbeat`,
`swing`, `humanize`, triplet constants `T1`, `T2`, `sequence_sections`.

**Tuning**: `Tuning(:equal | :stretched | :just | :werckmeister3 | :meantone | :custom; a4, root)` per
song (or per instrument), plus natural intonation per instrument (per-pitch scatter, pluck pitch
glide, drift), string stiffness, and double-tracking (`:double`).

**Mixing & mastering**: `default_mixer()` (family buses with compression/EQ → shared FDN reverb),
`Bus`, `Mixer`, effects (`Drive` with oversampling + ADAA, `Cabinet`, `EQ`, `Compressor`, `Delay`,
`Chorus`, `Rotary`, `Reverb`, `ConvolutionReverb`), BS.1770 loudness normalisation and a
true-peak limiter (`Mastering(target_lufs, ceiling_dbtp, bits)`), 16/24/32-bit output.

**Projects & MIDI**: `new_project`, `add_track!`, `add_section!`, `add_clip!`, `add_note!`,
`arrange!`, `save_project`/`load_project` (versioned JSON, also the GUI's format),
`render_project`, `score_to_project` (generator scripts → GUI), `read_midi`/`write_midi`.

## Realism workflow (tools/)

```bash
julia --project=tools tools/fetch_references.jl                 # Iowa MIS, CC0 drums, Wikimedia, NSynth → references/cache (gitignored)
julia --project=tools -t auto tools/compare_references.jl --plots --ab   # distances, plots, A/B files → references/report
julia --project=tools -t auto tools/fit_instruments.jl piano    # fit → src/instruments/fitted.json
julia --project=tools -t auto tools/compare_references.jl --write-targets  # refresh test/reference_targets.toml
julia --project test/bless_fingerprints.jl                      # accept intentional sound changes
```

Only URLs/licences (`tools/references.toml`) and derived numbers are committed — never audio.
Attribution-licensed references (Wikimedia CC BY-SA vowels/rimshot; NSynth CC BY 4.0 electric
guitar, electric bass and organ notes — Engel et al. 2017, Google Magenta) and the lossy
freesound.org CC0 clap/shaker previews are used only for analysis and fitting, never inside
rendered audio.
Hybrid sample layers (`use_sample_layers!(true)`) are off by default and only reference
unrestricted (Iowa MIS / CC0) material; every instrument always synthesizes without them.

## GUI

`gui/server.jl` serves a no-build browser app with an **arranger** (sections on a bar grid,
tempo/meter maps, tuning), **piano roll** (draw/move/resize notes, velocity lane, per-note
profile/vibrato/bend/glide/legato/morph, keyswitches), **instrument designer** (sliders, on-screen
keyboard, live spectrum/spectrogram/envelope, partial/mode tables, model switch, effect chain),
**mixer & master**, and the raw **project JSON**. Auditions and section playback re-render only
what changed (phrase caching) — typically tens of milliseconds once warm; whole-song playback
streams (the first window starts within about a second while the rest renders ahead).
MIDI import/export and mastered WAV export are built in.
