# TODO

This is a list of changes that need to be made. Decisions recorded below come from a Q&A pass on 2026-10-19.

**Suggested order:** 8 (bugs) → 1 (organization) → 3 + 5 (envelopes, vibrato/pitch) → 2 + 4 (instruments, profiles) → 7 (tests, built up alongside everything) → 9 + 10 (mixing, composition/performance) → 6 (GUI).

---

## 1. Better organization

Right now, there are a lot of tests and examples (and an output folder) loose in the repo. These scripts and their outputs need to be moved.

- **Make the engine a proper Julia package named `SynthEngine`.** Add a name/uuid to `Project.toml` and load it with `using SynthEngine` instead of `include("src/SynthEngine.jl")`. This enables `Pkg.test()`, Revise.jl live-reload, and a clean GUI backend later.
- **Layout:**
  - `src/`: the library
  - `test/`: Julia convention, singular. Entry point `test/runtests.jl`, outputs in `test/output/`.
  - `examples/`: outputs in `examples/output/`
- **All 9 existing scripts are examples** (`test.jl`, `test_full_song.jl`, and every `generate_*.jl`), because none of them assert anything. Real tests are written from scratch in `test/` (see #7).
- **Library contents:**
  - `resources/instruments.jl` becomes an exported library submodule (e.g. `SynthEngine.Instruments`) instead of globals dumped into `Main`.
  - `resources/7_4_song_beats.jl` is song-specific and moves to `examples/` next to the scripts that use it.
- **Shared helpers move into the library** (they are currently copy-pasted or redefined across scripts):
  - Modes/scales (`apply_mood`: Aeolian, Phrygian, Locrian, harmonic minor, Ionian, Mixolydian, Lydian).
  - Waveforms (sine, saw, square, triangle; band-limited, see #8d).
  - Rhythm helpers (triplet constants, swing, bar/beat offset math; see also #10).
  - **Pitch input accepts either note names or MIDI numbers** everywhere (e.g. `:E3`, `"Bb4"`, or `52`, `70.5` for microtones).
- **Rendered WAVs:**
  - Add a `.gitignore` covering `test/output/`, `examples/output/`, and the reference-recording cache (#2).
  - **Scrub existing WAVs from git history** (e.g. `git filter-repo`) to shrink `.git` (currently ~240 MB). This is destructive: it rewrites every commit hash and needs a force-push. Make a backup/mirror clone first and confirm before running.
- Fix the duplicate header comment in `instruments.jl` while moving it.

## 2. Better instrument sounds

The attack, sustain, and release profiles for many instruments all just sound like synth organs. Make them sound real. Compare to recordings of actual instruments found on the web; the spectra should match. Fine-tune every instrument that exists, and make this the default standard for all instruments.

- **Synthesis approach:**
  - Pure synthesis is preferred.
  - Hybrid (recorded transients or noise layers over a synthesized body) is allowed only when high fidelity is achievable AND free, open-licensed sources exist. There is no existing sample library.
  - If ANY intellectual-property restriction exists, use pure synthesis.
  - **Always retain the ability to synthesize every instrument** as a fallback, even when a hybrid layer exists.
- **Redesign `Oscillator` into an abstract sound source with multiple synthesis models**, and pick the best model per instrument:
  - Additive (per-partial control).
  - Physical modeling: Karplus–Strong for guitar, bass, and plucks; waveguides for strings and winds.
  - Modal synthesis for drums, bells, and cymbals.
  - Source + filter (formant filters) for voice and brass.
- **Non-harmonic content.** Support all of the following, not just integer overtones:
  - **Inharmonicity:** stretched partials, e.g. piano `fₙ = n·f₀·√(1+Bn²)`.
  - **Inharmonic modes:** drum membranes (Bessel ratios 1, 1.59, 2.14, 2.30, …), bells, cymbals, bars.
  - **Formants:** resonances at fixed Hz (voice vowels, violin/guitar bodies) that shape harmonics regardless of pitch. The current `Harmonic(ratio, amp)` can only express note-relative ratios.
  - **Noise components:** shaped breath, bow, pick, and hammer noise. Percussion noise should be colored (broadband but spectrally biased), not white. Match it to real spectra.
- **Timbre varies with playing:**
  - Velocity → timbre: louder notes are brighter, with noisier attacks. Currently velocity only scales amplitude.
  - Register → timbre: a low note is not a transposed high note.
- **Effects become a separate chain** instead of being baked into waveforms. Example: clean guitar model → drive/amp/cab, with `heavy_chug_wave` and `gritty_clean_wave` replaced by effect presets. Effects can attach to instruments, phrases, or buses (#9).
- **Kick drum** needs a fast downward pitch sweep. The other drums need modal bodies plus colored noise.
- **New instruments:**
  - Electric bass guitar (fingered/picked), as a real alternative to the square-wave `synth_bass`.
  - Saxophone and clarinet.
  - Choir/vocals: SATB, see #4.
  - More percussion: tambourine, shaker, cowbell, clap, rimshot, china/splash cymbals.
- **Reference recordings:**
  - Candidate free sources: University of Iowa MIS, Philharmonia, Freesound CC0, NSynth. Use only license-clean sources.
  - **Fetch them with a script into a gitignored cache. Never commit them.**
- **Verifying the match** (all three):
  - **Automated metric in tests:** spectral distance (e.g. log-spectrum/MFCC distance, plus partial amplitude and decay-rate error) with a pass threshold.
  - **Comparison plots:** side-by-side spectrum, spectrogram, and envelope (CairoMakie).
  - **Listening A/B files:** synth vs. reference rendered back-to-back.

## 3. Envelopes and decay during sustain

Many instruments (like guitar and piano) get quieter following an e^(−kt)-ish profile. Make this a property of an instrument and assign the right decay constants. The end of each envelope stage must match the start of the next: attack → sustain, sustain → release.

- **Envelope structure:**
  - Full ADSR plus sustain decay: attack → peak → decay to sustain level → sustain with e^(−kt) decay → release.
  - **Every join is continuous.** Release starts from the actual level at gate-off, whatever stage the note is in.
- **Per-partial decay:** each partial/mode has its own decay constant, so high partials die faster.
- **Multi-stage decay:** a sum of exponentials, `a₁e^(−k₁t) + a₂e^(−k₂t)`, for piano's prompt sound/aftersound. Allow optional slight detuning/beating between unison strings.
- **Pitch-dependent decay:** the decay constant is a per-instrument function of frequency (high notes die faster), fit to the reference recordings.
- **Sustainers** (violin, cello, organ, trumpet, flute, voice, etc.) have k = 0. Use natural micro-fluctuation (breath/bow variation) instead of decay.
- **Curve shapes are chosen per instrument, per segment:** linear, exponential, or custom.
  - Exponential segments end at a threshold (e.g. −80 dB) that defines when a note is finished.
- Rename `Envelope.decay_time`; it is actually a release time (see #8f).

## 4. Instrument profiles (articulations)

One instrument can have multiple profiles, one of which is the default. When a series of notes is played on an instrument, any note can be played differently (like muting a trumpet).

- **A profile is a set of overrides on the default.** Unspecified parameters inherit from the default.
- **Selection, both ways:**
  - Per note, e.g. `Note(..., profile=:muted)`.
  - Switch points within a phrase that persist until changed, like DAW keyswitches.
- **Morphing:** a note can carry a profile trajectory, e.g. `[(0.0, :A), (0.6, :I)]`, and numeric parameters interpolate over time. Uses include diphthongs and wah-wah mutes opening and closing.
- **Vocals:**
  - Vowel profiles for the 5 Latin vowels A, E, I, O, U, using formant tables.
  - Voices are **SATB as separate instruments** (soprano, alto, tenor, bass), each with its own formant table and range.
  - **Vowels now; consonants, syllables, and lyrics are a later TODO** (plosives, fricatives, nasals, syllable-level input).
- **Other articulations:**
  - **Brass:** trumpet straight/cup/harmon mutes, plus tuba/trombone equivalents.
  - **Guitar/bass:** palm mute, natural/pinch harmonics, slap/pop for bass, hammer-on/pull-off (no re-pluck; see legato in #5).
  - **Strings:** pizzicato, tremolo, spiccato, sul ponticello, legato.
  - **Drums:** rimshot, cross-stick, snare-off, choked crash, ride bell, half-open hi-hat.
- **Choke groups:** instruments in the same group cut each other's tails with a short click-free fade. Examples: a closed hi-hat cuts an open hi-hat; a hand-muted cymbal.

## 5. Vibrato and pitch motion

Add vibrato as a property that can bend the frequency at a given rate and magnitude, and bend the volume at a given rate and magnitude. **Requires #8b (phase accumulator) first.**

- **Units:**
  - Pitch depth in cents; volume depth in dB (or %).
  - Rate in Hz, **with optional tempo sync** (rate in beats).
- **Onset:** a delay before vibrato starts, plus a fade-in time to reach full depth.
- **Drift:** an optional humanize amount (0 = perfectly regular) adds slow, seeded random wander to rate and depth.
- **Scope:** vibrato can be set on the instrument (and profile), the phrase, and the note. More specific levels override less specific ones.
- **Pitch motion:**
  - **Per-note pitch bends:** a pitch curve over the note, e.g. bend up 2 semitones over 100 ms and release. This replaces the static microtonal "blue note" hacks.
  - **Portamento/glide:** slide continuously from the previous note's pitch.
  - **Legato:** connected notes change pitch without re-triggering the envelope (slurs, hammer-ons).

## 6. GUI

Make a GUI that is as versatile, fast, and user-friendly as possible.

- **Audience: both.** It must be approachable for musicians who don't code. Power users get escape hatches through Julia scripts that read and write GUI projects, and through MIDI.
- **Platform: browser UI served by a local Julia server.** It works offline on localhost and is cross-platform.
  - Backend candidates: HTTP.jl + WebSockets, Oxygen.jl, or Genie.jl.
  - Front end: a modern JS framework with canvas/WebGL editors and the Web Audio API for playback.
- **Views, in priority order:**
  1. **Instrument designer:** controls for synthesis model, partials/modes, envelopes, decay, profiles, and effects. Live spectrum, spectrogram, and envelope plots, with instant audition from an on-screen keyboard.
  2. **Piano roll:** note editing per phrase, including velocity, profile, vibrato, bends, and glides.
  3. **Section arranger:** blocks (intro, verse, chorus, …) on a timeline, with tempo and time-signature lanes, mirroring how the song scripts are structured.
- **Source of truth: the GUI's own project format**, which the Julia API can also load and save.
  - Scripts can open a GUI project, modify or extend it, and write it back.
  - Generator scripts (like those in `examples/`) can emit projects that open in the GUI.
  - The format should be versioned and human-readable/diffable (e.g. TOML or JSON).
- **MIDI import and export**, so songs can move to and from MuseScore or any DAW (track → instrument mapping on import).
- **Playback latency:**
  - Aim for instant audition after edits. This depends on optimized, cached, multithreaded, incremental rendering (#10).
  - It is **lower priority than every other feature.** If instant playback isn't achieved after ~5 hours of work on that specific feature, move it to a later TODO and accept a short re-render delay.
  - Baseline measured 2026-10-19: ~13× realtime per voice, so a 10-voice song renders at roughly realtime.

## 7. Instrument test suite

There should be a test that runs and creates audio samples for the instruments to verify everything works. It lives in `test/` and runs via `Pkg.test()`.

- **Automated checks:**
  - **Signal sanity:** no NaN/Inf, no clipping, no DC offset, correct output length, silence where expected.
  - **Click detection:** no discontinuities at envelope joins, note boundaries, chokes, or legato transitions. This verifies #3.
  - **Pitch & spectrum:**
    - Detected f₀ matches the requested note.
    - Spectral centroid and partials fall within expected ranges.
    - The reference-match metric from #2 passes.
  - **Determinism:** the same seed gives bit-identical output.
- **Rendered samples** go to `test/output/`, for every instrument × profile:
  - A matrix of single notes at low/mid/high pitch × soft/loud.
  - A short demo phrase: scale/arpeggio for melodic instruments, a groove for drums.
- **Golden fingerprints:**
  - Commit compact spectral/envelope fingerprints, not WAVs.
  - A test fails when an instrument's sound drifts beyond tolerance.
  - A command re-blesses fingerprints after intentional changes.
- **CI:** GitHub Actions runs `Pkg.test()` on push/PR and uploads rendered samples and plots as build artifacts.
- Every bug fix in #8 gets a regression test here.

## 8. Fix existing bugs

Do these early, since #3, #5, and the song examples depend on them. Each fix should get a regression test (see #7).

- **a. Modulations use note-local time.**
  - `render(::Composition)` passes its modulation functions down to `render(::Note)`, where `t` restarts at 0 for every note.
  - Time-based ramps (e.g. `verse3_build`, `break_build` in the song scripts) never build; they reset each note.
  - Fix: evaluate modulations against time relative to the start of the Composition that owns them (pass a time offset down the render tree).
- **b. Frequency modulation is computed wrong.**
  - The oscillator evaluates `sin(2π·f(t)·t)` instead of integrating phase, `sin(2π·∫f(t)dt)`.
  - The pitch error grows with time into the note: the 0.3% / 6 Hz `strained` modulation actually swings pitch by roughly ±11% (~2 semitones) one second in.
  - Fix: switch every waveform (and its harmonics) to a per-sample phase accumulator. Vibrato (#5) depends on this.
- **c. Phrases are forced monophonic.**
  - `render(::Phrase)` cuts every note off when the next note starts. Chords can't live in one phrase, and ringing notes (guitar, piano, cymbal-like instruments) get choked.
  - Fix: make the cutoff opt-in (e.g. a monophonic/legato flag on the instrument or phrase) and allow polyphony by default.
  - Also remove the O(n²) `findfirst` used for buffer sizing.
- **d. Aliasing.**
  - Naive sawtooth/square waves, harmonics above Nyquist, and the `tanh` drive in `heavy_chug_wave` fold high frequencies back down as inharmonic noise.
  - Fix: use band-limited oscillators (PolyBLEP, or additive up to Nyquist) and oversample nonlinear stages (distortion).
- **e. Non-reproducible output.**
  - Noise uses unseeded `rand()` during rendering.
  - The `Instrument` constructor's loudness normalization also uses `rand()`, so instrument volumes differ slightly between runs.
  - Fix: pass an explicit, seedable RNG through rendering, and make the normalization deterministic.
- **f. Smaller issues:**
  - `Phrase.instrument` is never used; each `Note` carries its own instrument. Either remove one or make the Phrase's instrument the default for its notes.
  - `Envelope.decay_time` actually behaves as a release time. Rename it (this will be revisited in #3).
  - Percussion ignores note duration entirely, so a note can't be choked or let ring longer.
  - The kick drum is a static sine; real kicks have a fast downward pitch sweep (fold into #2).
  - `test.jl` passes frequencies (e.g. `440.0`) where MIDI numbers are expected (440 as MIDI is ~6 MHz). It also never includes `src/SynthEngine.jl`, so it can't run standalone.
  - Neither `test.jl` nor `test_full_song.jl` asserts anything; they are examples, not tests (fold into #1 and #7).

## 9. Mixing and output

- **Stereo, panning, and reverb:**
  - Stereo output with per-instrument/phrase panning.
  - Room reverb (convolution with an impulse response, or algorithmic). A dry mono signal sounds fake even with perfect instruments, so this is likely the biggest realism gain per unit of effort.
- **Mixer/buses:** named buses (drums, guitars, …) with gain, effect chains (#2), and sends. This replaces the ad-hoc "MIXER" volume tweaks scattered through `instruments.jl` and `7_4_song_beats.jl`.
- **Mastering:**
  - Loudness normalization (LUFS) plus a true-peak limiter, replacing `tanh(1.2x)` applied to the whole mix.
  - 24-bit or float WAV output.
  - Selectable sample rate.

## 10. Composition features and performance

- **First-class time signatures and bars:** meter changes (7/4, 5/4, 3/4, …) and `bar:beat` positions, instead of hand-computed offsets like `(i - 1) * 21.0`.
- **Tempo ramps:** accelerando/ritardando curves, not just instant `TempoChange` jumps. `beat_to_sec` must integrate them.
- **Humanization:** library-level, seeded timing and velocity jitter and swing, replacing the hand-coded swing in `generate_full_song.jl`.
- **Multithreading + caching:**
  - Render phrases in parallel (the dev machine has 12 cores).
  - Cache rendered phrases/notes so an edit re-renders only what changed.
  - Make the hot path type-stable (e.g. the `wave_func::Function` field and the `rendered_elements = []` buffer are untyped).
  - This underpins GUI playback speed (#6).

## 11. Natural (imperfect) tuning — "too perfect" harmony

Feedback from listening to the 7/4 epic (2026-10-19): guitar harmonies sound too mathematically perfect, like tones on an old phone. Real instruments are never exactly in tune, and the ear prefers a slightly tempered or stretched result to mathematical perfection.

- **Tuning systems** as a song/project-level setting (and per-instrument override):
  - 12-TET (current default).
  - Stretched tuning (Railsback curve, as pianos are tuned, matching string inharmonicity).
  - Just intonation relative to a key.
  - Historical temperaments (e.g. Werckmeister III, quarter-comma meantone).
  - Custom cents tables.
  - Tuning reference (A4 = 440 by default).
- **Per-note imperfection** (seeded, so reproducible), configurable per instrument:
  - **Intonation scatter:** each string/fret (or key, valve, voice) is off by a few cents; consistent per pitch, not random per note.
  - **Pluck pitch glide:** plucked/struck strings start slightly sharp (tension modulation) and settle within ~50–150 ms, more at high velocity.
  - **String stiffness:** inharmonic (stretched) partials in the plucked-string model too (dispersion), not just the piano.
  - **Slow pitch drift and wander** on sustained notes, so chord tones beat against each other naturally.
  - **Detuned doubles/unison** (e.g. two guitar takes slightly apart).
- Apply sensible defaults to every library instrument (guitars and bass especially), and verify by ear and with a test: chord tones in a rendered guitar chord are not exactly 12-TET, but stay within the configured cents, and beating is present.

## 12. Instrument refinements from listening (INSTRUMENT_CHANGES.md, 2026-10-19)

Listening feedback on the rendered samples (`test/output/instruments/`). The ear wins over the
metrics: where a fitted parameter set sounds wrong, change the model or constrain the fit.

1. **Cello** sounds like a horn, not a string. **Violin** has the same problem to a lesser degree.
   Real bowed strings have a dense, irregular body response (many sharp resonances, so harmonics
   fluctuate under vibrato), stick–slip bow noise, and per-period irregularity.
2. **China and crash cymbals** sound too much like white noise; the cymbal tones should ring out.
3. **Piano** sounds like an electric keyboard: keep the current sound as an **electric piano**, and
   make a new piano with real soundboard/string resonance, with **upright** and **grand** profiles.
4. **Ride cymbal** sounds too staticky in all configurations: more ping and tonal ring, less hiss.
   (Hydrogen drum kits can't be used as samples because of their licences.)
5. **Rimshot** and **snare `:snares_off`** sound like a much larger drum than a typical snare.
6. **Saxophone** sounds like a generic woodwind; it lacks the brassy reed buzz/growl of a sax.
7. **Vowels** don't sound like vowels (the fixed formant overtones aren't audible), for all
   voices; they sound like double-reed woodwinds and lack the human quality.
8. Add an **oboe** and a **bassoon**.
9. Add a **French horn** and a **harpsichord**.
10. **Toms** don't ring out with the distinctive hollow sound; they should.

---

# Status — completed 2026-10-20

All items above are implemented and covered by tests (`Pkg.test()`: 6,188 checks; `gui/test_server.jl`: 15).

1. **Organization** — `SynthEngine` package (`using SynthEngine, SynthEngine.Instruments`); `src/`, `test/`, `examples/`, `tools/`, `gui/`; all 9 scripts ported to `examples/`; instruments are the `SynthEngine.Instruments` submodule; `7_4_song_beats.jl` lives in `examples/`; modes, waveforms, rhythm helpers, and note-name/MIDI pitch input are in the library; `.gitignore` covers outputs and the reference cache. **History scrubbed locally** with `git filter-repo` (`.git` 240 MB → 31 KB; mirror backup at `../song_creator_backup.git`). **You still need to `git push --force origin main`.**
2. **Instrument sounds** — models: additive (inharmonicity, per-partial two-stage decay, unison beating, hammer noise), Karplus–Strong plucked strings (stiffness dispersion, dual polarization, pick/pickup/body), modal/noise drums and cymbals (Bessel modes, pitch sweep, colored noise, metal clusters, mode clouds), source–filter (fixed-Hz formants/EQ, per-harmonic attack, breath/bow noise), digital waveguides (bowed string, clarinet, flute, saxophone — `:waveguide` profiles; the sax waveguide is also layered into the default sax), virtual analog. Velocity and register change timbre. Effects are a separate chain (drive with 4× oversampling + ADAA, cabinet, …). New: electric bass, trombone, saxophone, clarinet, SATB voices, tambourine, shaker, cowbell, clap, rimshot, china, splash, mid tom. **Reference matching:** 58 recordings (27 University of Iowa MIS — unrestricted; 13 Sonic Pi CC0 drums; 4 freesound.org CC0 claps/shakers; 6 Wikimedia CC BY-SA — a rimshot and five spoken vowels — and 8 NSynth CC BY 4.0 electric guitar/bass/organ/synth-bass notes, both used for analysis only) fetched by `tools/fetch_references.jl` into a gitignored cache; parameters fitted with `tools/fit_instruments.jl` (stored in `src/instruments/fitted.json`); verified by automated metrics (`test/test_references.jl`), comparison plots with spectrograms, and A/B files (`tools/compare_references.jl --plots --ab`). Optional hybrid transient layers (Iowa/CC0 only, off by default, synthesis always the fallback). The synth bass is fitted to a recorded analog-style synth bass (NSynth); the synth lead and pad are patch designs with no matching free recording (NSynth's free splits have no lead/pad patch like them); every other instrument is fitted to recordings — electric guitar, electric bass and organ are fitted to NSynth notes (#14).
3. **Envelopes** — ADSR + sum-of-exponentials sustain decay, per-partial and pitch-dependent decay, k = 0 for sustainers, per-segment curves with a −80 dB end floor, continuity at every join (tested), `decay_time` → `release`.
4. **Profiles** — overrides on the default, per-note and keyswitch selection, time-varying morphs, SATB × AEIOU vowels (consonants/lyrics remain a later item, as decided), brass mutes incl. trombone, guitar/bass/string/drum articulations, choke groups.
5. **Vibrato & pitch motion** — cents/dB depths, Hz or tempo-synced rate, delay + fade, seeded drift, instrument/phrase/note scope, bends, glides, legato.
6. **GUI** — `julia --project=gui gui/server.jl` → arranger, piano roll, instrument designer (sliders, model switch, partial/mode tables, effects, spectrum/spectrogram/envelope, keyboard), mixer & master, project JSON; MIDI import/export; WAV export. Project JSON is shared with scripts (`examples/generate_gui_project.jl`). **Latency (measured):** audition ≈ 60 ms, section playback after an edit ≈ 0.3 s, whole-song playback streams and starts in ≈ 0.5–0.6 s — instant playback achieved, nothing deferred.
7. **Tests** — (CI verified locally on a clean copy of exactly the files git would commit: engine suite and GUI
   tests pass without the local reference cache; GitHub runs it on the first push.) signal sanity, clicks, pitch, velocity → brightness, centroid ranges, lengths/silence, determinism, 854 rendered instrument samples + demo phrases per instrument × profile in `test/output/`, golden fingerprints (`test/bless_fingerprints.jl`), reference metrics; GitHub Actions workflow in `.github/workflows/ci.yml`.
8. **Bugs** — all fixed with regression tests (plus found along the way: a `OnePole` constructor that silently used a Float64 cutoff as the coefficient, and choked notes not matching their unchoked prefix).
9. **Mixing** — stereo, constant-power pan, buses with sends, FDN and convolution reverb, BS.1770 loudness normalization, true-peak limiter, 16/24/32-bit, any sample rate.
10. **Composition & performance** — meters and bar:beat, tempo ramps, swing/humanize, multithreaded phrase *and* voice rendering, phrase/voice caches with oldest-first eviction.
11. **Natural tuning** — equal, stretched, just, Werckmeister III, meantone, custom tables, A4 reference; per-instrument intonation scatter, pluck pitch glide, drift, string stiffness, double-tracked guitars; tested.

12. **Listening refinements** (each point has an objective check in `test/test_listening.jl`):
    1. Violin/cello: dense, sharp body modes evaluated at the moving pitch (harmonics now swing 8–11 dB under vibrato, as on real instruments) + period-synchronous bow scrape; the brass-like harmonic build-up was removed.
    2. Crash/china (and splash): ringing inharmonic cymbal tones, peaky mode clouds, noise reduced to the strike wash; refitted with a spectral-flatness term and noise kept below the tones.
    3. Piano: the old sound is now **Electric Piano**; the new **Piano** adds a soundboard (dense modal convolution) and sympathetic strings, with `:grand` (default) and `:upright` profiles. Test: it matches a real piano recording better than the electric piano.
    4. Ride: tonal ring layer, far less hiss; bell profile clearly tonal.
    5. Rimshot / snares-off: higher-tuned, shorter (normal-size snare).
    6. Saxophone: a conical-bore reed waveguide layered under the spectral tone + reed-closure buzz.
    7. Vowels: Klatt-style cascade formants (F1–F3) + parallel upper formants; the tenor's vowel formants are fitted to recorded spoken vowels; fixed a bug that collapsed soprano/alto F1 on high notes (`1.08f0` Float32 literal).
    8–9. New **oboe**, **bassoon**, **French horn** (fitted to Iowa recordings) and **harpsichord**.
    10. Toms: air-cavity mode, quieter noise, fundamental rings ≥ 1.2 s.

## Formerly "Later" — also completed (2026-10-20)
13. **Consonants, syllables, and lyrics** (#4): `lyric=` on notes, `with_lyrics(phrase, "Glo-ri-a in ex-cel-sis _ De-o")`
    (hyphenated syllables, `_` melisma), `parse_syllable` (spelling or `[phonemes]`). Consonants: stops p b t d k g
    (closure → burst → aspiration), fricatives f v s z sh zh th dh h, affricates ch j, nasals m n ng, liquids l r,
    glides w y — rendered in the source–filter voice with time-varying voicing, band-passed frication, aspiration
    through the vocal-tract formants, and F1–F3 transitions toward each consonant's place of articulation. Lyrics are
    saved in projects, MIDI (lyric meta events), and edited in the GUI's note inspector (per note or per clip).
    Tests: `test/test_lyrics.jl`; example: `examples/sing_lyrics.jl`; the GUI demo's choir sings "Sanc-tus" / "A-men".
14. **References for electric guitar, electric bass, organ** (plus freesound.org CC0 claps and shakers, so every
    non-synth instrument now has recordings): NSynth (Google Magenta, CC BY 4.0 — analysis only,
    16 kHz; the synth is band-limited to match) single notes, fetched from the test-split archive into the
    gitignored cache. Electric guitar and bass are fitted to them (the distorted guitar inherits the fitted
    strings); the organ's tonewheel physics are fitted through a new `:flute` registration (8′ 4′ 2⅔′) that
    matches the recorded organ's stops. Fits are bounded to the physics where the recordings differ from the
    instrument: the organ keeps its tonewheel key click and a ≤ 60 ms key-contact release, the clap a dry decay
    (the recordings' room comes from the mixer's reverb instead).

## Still open
- None from this pass. (No free recording matches the default 16′ tonewheel registration; the organ's
  registrations remain musical choices.)
