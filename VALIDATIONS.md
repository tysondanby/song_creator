# Validation report: song_creator

Tiers: 1 self-consistency, 2 empirical rules and formulas, 3 public test cases, 4 internal test cases (none yet).
State of code commit `0f4776a` on 2026-12-23. This report records the existing tests; they were
**not rerun** for it.

The synthesizer is made to sound like instruments, so whether its voices count as physical predictions is an open
question for the owner. Until decided, the status is only recorded.

## Summary

| Model | Tier | Evidence | Note |
|---|---|---|---|
| Instrument voices with a reference recording (58 targets) | 1; compared with recordings but **fitted to them** | `test/test_references.jl` against `test/reference_targets.toml` | Not an independent comparison |
| Physical-style models (strings, reeds, voice, drums) | 1 | fingerprint regression and unit tests | No check against the governing formulas (for example string partial frequencies) was looked for in detail |
| Mixing, mastering, tuning, timing | 1 | unit tests | not physical predictions |

## What the reference test does

Each preset with a recording is rendered at the recorded note and compared by spectrum bands, partial levels, pitch
(within 100 cents) and envelope features. The limit per instrument is the score reached by the fit, so it detects
regression. It does not state how close a real instrument must be. The recordings are public
(University of Iowa instrument samples and others, listed with licences in `tools/references.toml`).

To become a tier 3 validation: compare with recordings that were not used for fitting, with a tolerance taken from the
spread between recordings of the same note.
