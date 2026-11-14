# PIPELINE_PLAN.md — AI Song-Creation Pipeline ("Song Studio")

> **Status (2026-11-14): implemented** — phases 1–4, 6, 7 are built and tested; phase 5 results are in `docs/GENERATION_NOTES.md`. This file remains the design record.

This plan is self-contained. An agent should be able to build the whole feature from this file plus the repo.
Work phase by phase; each phase has acceptance checks. Commit after each phase. Do not skip tests.

## 0. Goal

A clickable app that opens a GUI where the user:

1. Picks or creates a **project folder** (all artifacts are saved there).
2. Chooses an **element type** to create: `rhythm`, `phrase` (one instrument), `harmony`, `variation`, `connective` (transition/fill/bridge tissue), `chorus`, `verse`, `song`.
3. Optionally attaches one or more **context JSONs** (previously saved elements from the project, or any element file uploaded from disk).
4. Writes a **style prompt** (free text; may say how to use the references, e.g. "same groove as the context but darker").
5. Sets **N outputs** (2–5, user configurable) and clicks **Generate**.
6. A cheap **Claude Haiku** model (low effort, via the Claude CLI; or a local LLM) returns N candidate element JSONs. The program validates them, renders each to audio with the existing SynthEngine, and shows them in the GUI with play buttons.
7. The user picks which candidates to **save**, names them, and they are written to the project folder as `.json` files. Elements reference other elements (context used, children) so a saved file is enough to re-render it.

## 1. What already exists (reuse, do not rewrite)

Julia package `SynthEngine` (repo root, `Project.toml`, Julia ≥ 1.10; Julia 1.12 installed).

- `src/project.jl`: the project document format `synthengine-project` v1 (JSON): `tempo`, `meter`, `instruments` (preset + overrides), `tracks`, `sections` (each has `clips` per track, each clip has `notes` `{t, d, p, v, ...}` in beats), `arrangement` (sections on the timeline), `mixer`, `master`, `tuning`. Helpers: `new_project`, `add_instrument!`, `add_track!`, `add_section!`, `add_clip!`, `add_note!`, `arrange!`, `arrange_sequence!`, `load_project`, `save_project`, `parse_project`, `render_project(p, filename)`, `project_to_score`.
- `src/instruments/library.jl`: preset keys (`piano`, `electric_guitar`, `distorted_guitar`, `electric_bass`, `violin`, `cello`, `trumpet`, `flute`, `soprano`, `synth_lead`, `synth_pad`, `synth_bass`, `kick_drum`, `snare_drum`, `hihat_closed`, `hihat_open`, `crash_cymbal`, …). `PRESETS::Dict{String,Instrument}`, `profile_names(inst)`; `preset_info` in `gui/server.jl` lists them with profiles and `percussion` flag.
- `src/theory.jl`: `SCALES`, `CHORDS`, `scale_notes`, `chord`, `apply_mood`. `src/timing.jl`: tempo/meter, `T1/T2` triplets, `swing`, `humanize`. `src/lyrics.jl`: `with_lyrics`.
- `src/midi.jl`: MIDI import/export.
- `gui/server.jl` (HTTP.jl, `gui/Project.toml` env): routes `GET /api/presets`, `POST /api/audition`, `GET/POST /api/project`, `POST /api/render` (returns WAV, supports `?from=&to=`), `POST /api/export/wav|midi`, `POST /api/import/midi`; static front end in `gui/static/{index.html,app.js,style.css}`. `examples/generate_gui_project.jl` shows generating a project programmatically.
- Run today: `julia --project=gui -t auto gui/server.jl` → http://localhost:8765. Use `-t auto`.
- Tests: `test/runtests.jl` (`SYNTHENGINE_QUICK=1` for fast). Add new tests under `test/`.

**Decision: the GUI is the existing local web studio extended with a new "Create" workspace, served by the Julia server and opened in the browser (or a webview). Do not introduce Electron/Qt.**

## 2. Architecture

```
launcher (click) ─► julia server (gui/server.jl + new modules) ─► browser tab / webview
                         │
   ┌─────────────────────┼───────────────────────────────────────┐
   │ src/elements.jl      element schema, validation, compile      │
   │ src/generation.jl    prompt build → Haiku call → parse/repair │
   │ gui/projectdir.jl    project folder IO, element library       │
   │ gui/server.jl        new /api/* routes                        │
   └──────────────────────────────────────────────────────────────┘
```

New files (create): `src/elements.jl`, `src/generation.jl` (include + export from `src/SynthEngine.jl`), `gui/projectdir.jl`, `gui/static/create.js` (+ markup/CSS in existing files), `test/test_elements.jl`, `test/test_generation.jl`, `launcher/` (see §8), `docs/ELEMENTS.md`.

## 3. Element JSON format (the core contract)

Every saved artifact is one file `<project_folder>/<kind>s/<slug>.json` (folders: `rhythms/ phrases/ harmonies/ variations/ connectives/ choruses/ verses/ songs/`, plus `audio/` for cached WAV previews and `project.songstudio.json` as the folder manifest).

Common envelope (`format: "synthengine-element"`, `version: 1`):

```json
{
  "format": "synthengine-element", "version": 1,
  "kind": "phrase",                       // rhythm|phrase|harmony|variation|connective|chorus|verse|song
  "id": "phrase-7f3a",                    // unique within project
  "name": "Dark riff A",
  "created": "2026-11-13T12:00:00Z",
  "style_prompt": "…user text…",
  "generated_by": {"model": "haiku", "context_ids": ["rhythm-12ab"]},
  "context": [{"id": "rhythm-12ab", "path": "rhythms/groove.json", "role": "reference"}],
  "timing": {"tempo": [{"beat":0,"bpm":118,"ramp":false}], "meter": [{"bar":1,"num":7,"den":4}], "length_beats": 14.0},
  "key": {"root": "E", "mode": "aeolian"},            // optional but recommended
  "body": { ... kind-specific ... }
}
```

Self-contained rule: an element's `body` must contain everything needed to render it. References (`context`, `refs`) are for provenance and for composite kinds; **on save, referenced children are resolved by path, and the loader must also accept an `embedded` copy** (`"embedded": true` writes child bodies inline) so a file can be moved alone. Default: reference by relative path AND store `content_hash` of the child; the loader warns on hash mismatch.

Kind-specific `body` (all times in **beats**, pitches as MIDI numbers or names like `"E3"`, velocities 0–1):

| kind | body |
|---|---|
| `rhythm` | `{"lanes":[{"instrument":"kick_drum","hits":[{"t":0,"d":0.5,"v":0.9}]}]}` — drum/percussion preset keys only (preset `percussion: true`). No pitches. |
| `phrase` | `{"instrument":"electric_bass","profile":null,"notes":[{"t":0,"d":0.5,"p":"E2","v":0.8}]}` — exactly one instrument. Optional note fields already supported by the engine (`bend`, `lyric`, `profile`…). |
| `harmony` | `{"progression":[{"t":0,"d":4,"chord":"Em","voicing":[52,55,59]}], "voices":[{"instrument":"piano","notes":[…]}]}` — chords plus optional rendered voicings per instrument. |
| `variation` | `{"base":{"ref":"phrase-7f3a"}, "transform":"free"\|"transpose"\|"invert"\|"rhythm_shift"\|"…", "result": <full body of the same kind as base>}` — `result` is always concrete notes. |
| `connective` | `{"tracks":[{"instrument":…,"notes":[…]}], "role":"fill"\|"riser"\|"transition"\|"intro"\|"outro"\|"bridge", "from_ref":null, "to_ref":null}` — short (≤ 8 bars), multi-instrument allowed. |
| `chorus` / `verse` | `{"bars":N,"tracks":[{"instrument":…,"notes":[…]}], "layers":[{"ref":"rhythm-…"},{"ref":"harmony-…"}], "lyrics":null\|"text"}` — tracks and/or layers of referenced elements. |
| `song` | `{"sections":[{"label":"Verse 1","ref":"verse-…","repeat":1,"transpose":0}, …], "form":"ABAB…"}` — arrangement of referenced sections/connectives; resolution inlines them. |

**Compile step** (`elements.jl`): `compile_element(el, library) -> Project` converts any element (resolving refs recursively, cycle-checked, depth ≤ 6) into a `SynthEngine.Project` using the existing helpers (each `body` track → track + one section clip; `song` → `arrange_sequence!`). Rendering always goes through `render_project` / `/api/render`; no new audio code. Also provide `element_to_midi`.

Validation (`validate_element(el) -> (ok, errors::Vector{String})`), hand-written, no new heavy deps:
- required envelope fields; `kind` known; unknown instrument preset → error listing nearest valid keys;
- pitches in 0–127 (names parsed by the engine's pitch parser); `v∈[0,1]`; `d>0`; `t≥0`; ≤ 2000 notes per element; all notes within `length_beats` (+ tail tolerance);
- `rhythm` lanes use percussion presets only; `phrase` uses a non-percussion single instrument (percussion phrases are rhythm);
- refs exist in the project folder; no cycles.
Provide `repair_element!(el)` for safe auto-fixes (clamp velocities, drop out-of-range notes, snap unknown profile to `nothing`, fill missing `id`/timestamps/timing from context). Errors that remain after repair reject that candidate.

## 4. AI generation (Haiku "agent hook")

Module `src/generation.jl` (`gui/generation.jl` (HTTP.jl only needed for the LocalLLM provider); `src/elements.jl` stays pure).

**Provider interface** — `abstract type LLMProvider`, `complete_json(provider, system, user, schema; n) -> Vector{Dict}`. **No Anthropic API key is used.** Two real providers plus a mock:

1. `ClaudeCLI` (default): shells out to Claude Code in print mode with Haiku at low effort: `claude -p --model haiku --output-format json --json-schema <schema-json> --append-system-prompt <system>` via `Cmd` (no shell string interpolation), user prompt on stdin, `--max-turns 1`, tools disabled (`--tools ""` or equivalent; check `claude --help` for the installed version's flags and adapt). Parse the CLI's JSON envelope (`result` / `structured_output`, `usage`, `total_cost_usd`). Timeout 120 s. Detect missing binary (`Sys.which("claude")`) and show a clear GUI message.
2. `LocalLLM`: any **OpenAI-compatible** local server (Ollama `http://localhost:11434/v1`, llama.cpp server, LM Studio). `POST {base_url}/chat/completions` with `model`, `messages`, `response_format: {"type":"json_schema", ...}` (fall back to `{"type":"json_object"}` plus "reply with JSON only" if unsupported). Settings: `base_url`, `model`, optional `api_key`. "Test connection" lists `/models`. Small local models are less reliable, so the repair/validate/top-up loop in §4 matters most here.
3. `MockProvider` (tests/offline): canned valid elements per kind; selected when `SONGSTUDIO_MOCK=1`.

Provider, model (default `haiku`), base URL and default N live in `~/.config/songstudio/settings.json`. Nothing secret is ever written into project folders or element JSON or logged. First-run GUI banner if no provider is usable, with a "Test connection" button. Because the CLI has no prompt caching control, keep the system prompt compact.

**Prompt construction** (`build_prompt(kind, n, style_prompt, contexts, project_defaults)`):
- *System* (static, cacheable): role ("you are a composition engine emitting JSON for a synthesizer"), the element spec for the requested kind (condensed from §3), the instrument catalogue (preset keys + one-line description + `percussion` flag + profile names, generated from `PRESETS` at runtime), beat/pitch conventions, musical guidance (stay in key, respect meter, leave rests, vary velocity, keep within instrument range via `ref_midi`), and the rule "return exactly N distinct candidates; make them meaningfully different from each other".
- *User*: style prompt verbatim; project defaults (tempo, meter, key) unless overridden by context; each context element **compacted** (`summarize_element`: kind, name, timing, key, instruments, and notes as a compact array `[t,d,p,v]`; truncate to ≤ 400 notes/context with a note "truncated"); target kind; N; requested length in bars if the user set one.
- Token guard: estimate size (chars/3.5); if > 60k tokens, refuse with a clear GUI message to remove contexts.
- Kind-specific constraints in the prompt: e.g. `variation` must keep the base's length/instrument unless asked; `harmony` must reference the context's key; `song` should compose from referenced sections rather than raw notes; `chorus`/`verse` ≤ 16 bars default.

**Pipeline** `generate(kind, n, style, contexts; provider) -> Vector{Candidate}`:
1. build prompt → call provider (retry ≤ 2 on 429/5xx/invalid JSON with exponential backoff; on JSON/validation failure re-ask once with the error list appended).
2. for each returned candidate: fill envelope (`id`, `created`, `style_prompt`, `generated_by`, `context` refs with hashes), `repair_element!`, `validate_element`. Drop invalid ones; if fewer than N valid, make **one** top-up call for the shortfall; report any shortfall to the GUI.
3. `compile_element` → render preview WAV (`render_project`, 44.1 kHz, 16-bit for previews; cap preview at 60 s — for longer songs render first 60 s and flag "preview truncated" plus a "render full" button) into `<project>/.cache/previews/<candidate-id>.wav` (not the saved `audio/` dir). Render candidates in parallel (`Threads`), concurrency-limited to avoid RAM spikes; run in a background `Task` with progress.
4. return candidates `{id, element, valid, warnings, audio_url, duration_s}`.

Cost control: show CLI-reported cost/usage per call in the GUI status bar when available; no streaming needed.

## 5. HTTP API additions (`gui/songstudio.jl`, merged into the route table in `gui/server.jl`)

> As built, all routes live under `/api/ss/…` (e.g. `/api/ss/generate`, `/api/ss/save`) rather than the unprefixed names below, and the Create workspace is its own page `gui/static/create.html` linked from the studio, not a tab inside it.

| Route | Purpose |
|---|---|
| `GET /api/songstudio/settings` / `POST` | provider, model, N default, last project folder; `POST /api/songstudio/test_llm` |
| `POST /api/folder/open` `{path, create:bool}` | set the active project folder (create dirs + manifest if `create`); returns library listing |
| `GET /api/folder/pick` | native-ish folder chooser fallback: returns a directory listing for a simple in-GUI browser (`?path=`), since browsers cannot give real paths |
| `GET /api/library` | all saved elements (id, kind, name, path, created, timing summary, refs) |
| `GET /api/element?id=` | one element JSON |
| `POST /api/context/upload` | accept an element JSON from disk (multipart or raw body), validate, copy into `<project>/imports/`, return its id |
| `POST /api/generate` `{kind, n, style, context_ids[], options}` → `{job_id}` | starts generation job |
| `GET /api/generate/status?job=` | `{state: queued|calling|validating|rendering|done|error, candidates:[…], message, usage}` (poll every 500 ms; simple and robust vs SSE) |
| `GET /api/preview?id=` | candidate WAV (`audio/wav`, support `Range`) |
| `POST /api/save` `{candidate_id, name, embed:bool}` | write final element JSON into the right kind folder with a slug filename (uniquify), refresh library; optionally render and store `audio/<slug>.wav` |
| `DELETE /api/element?id=` / `POST /api/element/rename` | housekeeping (confirm in GUI; refuse to delete an element that others reference unless `force`) |
| `POST /api/element/render` | render a saved element to WAV (full length) |

Security: bind `127.0.0.1` only; reject path traversal (all file paths resolved against the project folder with `normpath` + prefix check); cap request body at 5 MB; escape names into slugs `[a-z0-9-_]`.

## 6. GUI (Create workspace)

Add a "Create" tab to the existing studio (keep the Designer/Studio tabs working). Vanilla JS (match existing `app.js` style; no build step).

Screens:
1. **Project picker** (shown at launch if no folder is remembered): path text box + in-GUI folder browser + "New folder…" + recent list. Opening an empty dir offers "Create project here".
2. **Create view** (main):
   - **Type** selector: 8 big buttons/radio (rhythm, phrase, harmony, variation, connective, chorus, verse, song) with a one-line description each.
   - **Context**: list of project library elements (filterable by kind, with a mini play button) + "Upload .json…" (file input, multiple) ; selected contexts shown as chips with a per-chip role label (free text, e.g. "use this groove"). Warn if kind/context combination is odd (not an error).
   - **Style prompt**: textarea (+ small examples placeholder), optional controls: tempo, meter, key/mode, length in bars, instrument hints (multi-select from presets; for `phrase` a required single-instrument select, default "auto").
   - **Outputs**: number input 2–5 (default 3, persisted in settings).
   - **Generate** button; disabled without style prompt or context-appropriate inputs; shows progress states and token cost; Cancel button.
3. **Results**: N cards, each with: waveform/length, ▶/⏹ (HTML `<audio>`; only one plays at a time), key/tempo/instrument summary, expandable "view JSON", validation warnings, name field (prefilled from model-suggested `name`), **Save** checkbox/button, "Use as context" (adds to Create view's context without saving), "Regenerate this one" (optional stretch). "Save selected" saves all checked with their names; saved items appear in the **Library** panel and can be opened in the Studio tab (compile to a project) for manual editing.
4. **Library** side panel: grouped by kind, search, play, rename, delete, "show references/used-by", open-in-studio.

UX rules: all errors are shown inline in plain language (e.g. "Haiku returned 2 of 3 valid options; 1 dropped: unknown instrument 'guitarr'"); nothing is written to the project folder until the user clicks Save; leaving with unsaved candidates prompts a confirmation.

## 7. Phases

**Phase 1 — Elements & compile (engine side, no AI).**
Implement `src/elements.jl`: schema constants, `validate_element`, `repair_element!`, `summarize_element`, `compile_element`, `content_hash`, `load_element`, `save_element`, `element_to_midi`. Write `docs/ELEMENTS.md` (condensed §3 with examples, one per kind) and example element files in `examples/elements/`.
*Accept:* `test/test_elements.jl` — round-trip save/load for all 8 kinds; validation catches each error class in §3; compile of a `song` referencing a `verse` referencing a `rhythm` + `phrase` renders non-silent audio of the expected length (±50 ms); cycle detection; hash-mismatch warning; embedded vs referenced give audio equal within 1e-9.

**Phase 2 — Project folder & library.**
`gui/projectdir.jl`: create/open folder, manifest, folder layout, slug/uniquify, library scan, reference-aware delete/rename (rename updates `name` only; `id` is stable so refs never break), imports, preview cache cleanup on close.
*Accept:* temp-dir tests for create/open/scan/save/delete-with-references/path-traversal rejection.

**Phase 3 — Generation backend.**
`gui/generation.jl` (providers, prompt builder, pipeline, job manager with `Dict{job_id,Job}` guarded by a lock). Settings file handling. Mock provider with fixtures for all kinds.
*Accept:* `test/test_generation.jl` using the mock: N in 2..5 yields N candidates; invalid candidate is dropped/repaired; shortfall triggers top-up; prompt contains catalogue, style text, and compacted contexts; prompt never includes the API key; oversize context rejected. **Live smoke test** (skipped unless `claude` is on PATH and `SONGSTUDIO_LIVE=1`): one real Haiku CLI call for each kind at N=2 returns valid, renderable elements; record cost in the test log.

**Phase 4 — API routes + minimal GUI.**
Add routes (§5) with tests via the existing `gui/test_server.jl` pattern (call `handle(HTTP.Request(...))` directly). Build Create tab, project picker, results cards, library panel (§6).
*Accept:* with `SONGSTUDIO_MOCK=1` run the server, and drive the flow end-to-end (use the `/run` skill or a headless browser if available; otherwise HTTP-level test): open folder → generate rhythm ×3 → preview URLs return playable WAV (RIFF header, duration > 0) → save 2 with names → files exist in `rhythms/` → generate a phrase with a saved rhythm as context → generate a verse using both → generate a song using the verse → save → re-open app on same folder and the library lists everything.

**Phase 5 — Quality pass on musical output.**
Tune system prompt using a fixed battery of 8 prompts × 3 runs against live Haiku via the CLI: check validity rate (target ≥ 90% valid on first try), in-key rate, meter adherence, distinctness among candidates (not identical note sets), time per generation (target < 25 s for N=3 excluding render). Add few-shot examples (one compact, valid example per kind) to the cached system prompt if validity is low. Record results in `docs/GENERATION_NOTES.md`.

**Phase 6 — Launcher.** See §8.

**Phase 7 — Docs & polish.** Update `README.md` (new section "Song Studio"), `docs/ELEMENTS.md`, add a short in-app help dialog; run the full test suite (`julia --project -t auto -e 'using Pkg; Pkg.test()'`) and the GUI tests.

## 8. Launcher (clickable, Linux only)

Decision: script launcher + browser; Julia must be installed (juliaup). No compiled bundle, no Windows/macOS support.

Goal: double-click → server starts → default browser opens `http://127.0.0.1:<port>/#create` (first free port from 8765) → GUI shows the project picker. Provide a **Quit** button (`POST /api/quit`) and auto-exit after 30 min with no requests (configurable).

Deliver in `launcher/`:
- `gui/studio.jl`: entry point. Starts the server, runs the existing renderer warm-up, opens the browser with `xdg-open`, prints the URL.
- `launcher/SongStudio.sh` (`chmod +x`): `cd` to repo root via `$(dirname "$(readlink -f "$0")")/..`; verifies `julia` exists (else prints install hint); on first run instantiates `gui/` env with a "first run: installing packages, this takes a few minutes" message; runs `julia --project=gui -t auto gui/studio.jl`.
- `launcher/SongStudio.desktop.template` + `launcher/install_desktop.sh`, which fills in absolute paths and installs to `~/.local/share/applications/` and marks it trusted so it can be clicked from the file manager/app menu (include an icon `launcher/icon.svg`).

*Accept:* from a clean checkout, `launcher/SongStudio.sh` opens the GUI; the `.desktop` entry launches it; Quit exits the process.

## 9. Non-goals / constraints

- Linux only. No Anthropic API-key path, no compiled app, no Electron/native webview.

- No cloud storage, accounts, or telemetry. Network use is only whatever the local `claude` CLI does, or a user-configured local LLM server.
- The AI emits note data/JSON, never audio. Rendering is always the local SynthEngine.
- Don't modify instrument sound code (TODO.md items cover that). Don't break existing tests, `/api/*` routes, or the project format (`synthengine-project` v1 must still load).
- Keep dependencies minimal: HTTP (already in `gui/`) and JSON. No PackageCompiler.
- Never commit settings files, rendered WAVs, `.cache/`, or `dist/` (add to `.gitignore`).

## 10. Definition of done

- [ ] All 8 element kinds generate, validate, render, save, reload.
- [ ] Context JSONs (saved or uploaded) influence generation and are recorded in the output's `context` with hashes.
- [ ] 2–5 outputs configurable; results playable in the GUI; only user-selected ones are saved, with user-chosen names.
- [ ] Saved JSON re-renders identically (audio equal within float rounding given same seed) after moving the folder.
- [ ] Project folder chosen/created at launch and remembered.
- [ ] Haiku (`--model haiku`, low cost) used via the Claude CLI with structured output; local OpenAI-compatible LLM and mock providers also work.
- [ ] Linux launcher script and .desktop entry work; tests pass (`Pkg.test()` and GUI tests); README updated.
