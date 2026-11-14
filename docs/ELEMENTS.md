# Element JSON format

An *element* is a self-describing musical building block stored as one JSON file. The engine
validates it (`validate_element`), compiles it to a project (`compile_element`) and renders it
(`render_element`). Working examples of every kind are in `examples/elements/` (regenerate with
`julia --project examples/elements/make_examples.jl`).

## Envelope

| field | meaning |
|---|---|
| `format`, `version` | `"synthengine-element"`, `1` |
| `kind` | `rhythm`, `phrase`, `harmony`, `variation`, `connective`, `chorus`, `verse`, `song` |
| `id`, `name`, `created` | unique id within the project, display name, UTC timestamp |
| `style_prompt`, `generated_by`, `context` | provenance: prompt, model, and the context elements used (`id`, `path`, `role`) |
| `timing` | `tempo` (`beat`,`bpm`,`ramp`), `meter` (`bar`,`num`,`den`), `length_beats` |
| `key` | optional `{root, mode}` |
| `body` | kind-specific, below |

Times are in **beats**; pitches are MIDI numbers or names (`"E3"`, `"Bb4"`); velocity `v` is 0–1.
A note is `{t, d, p, v}` plus optional engine fields (`profile`, `bend`, `lyric`, …).
Percussion notes may omit `p`.

## Bodies

- **rhythm**: `lanes: [{instrument, hits: [{t,d,v}]}]`, percussion presets only.
- **phrase**: `instrument`, optional `profile`, `notes`. One pitched instrument.
- **harmony**: `progression: [{t,d,chord:"Em"|voicing:[…]}]` (+ optional `instrument`, default `piano`), or `voices: [{instrument, notes}]`.
- **variation**: `base: {ref}`, `transform`, `result_kind`, `result` (a concrete body of that kind).
- **connective**: `role`, `tracks: [{instrument, notes}]`.
- **chorus / verse**: `tracks: [{instrument, notes}]` and/or `layers: [{ref, offset?, transpose?}]` referencing other elements.
- **song**: `sections: [{label, ref, repeat?, transpose?}]` placed end to end.

## References

`ref` points at another element's `id`, resolved through a *library* (a Dict id→element, or a function).
`embed_references(el, lib)` copies each referenced element into `embedded` (with a `content_hash`),
so the file renders on its own via `embedded_library(el)`. A stale `content_hash` produces a warning.
Cycles and nesting deeper than 6 are rejected.

## Validation

Unknown instruments (with nearest-name suggestions), wrong instrument class (pitched in a rhythm,
percussion in a phrase), pitches outside 0–127, bad `t`/`d`/`v`, notes starting after `length_beats`,
more than 2000 notes, missing references, cycles. `repair_element!` fixes the safe ones (fills
the envelope, clamps velocity, drops unusable notes).
