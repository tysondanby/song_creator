# Generation quality notes

Live battery: `julia --project=gui -t auto gui/eval_generation.jl 2` (Haiku via the `claude` CLI, `--effort low`,
N=3 options per call, 8 prompts × 2 runs, context from `examples/elements/`). Run on 2026-11-14.

| kind | runs | valid first try | avg valid/3 | avg secs | whole-bar length | in-key | distinct |
|---|---|---|---|---|---|---|---|
| rhythm | 2 | 100% | 3.0 | 32.0 | 100% | – | 100% |
| phrase | 4 | 100% | 3.0 | 10.2 | 100% | 99% | 100% |
| harmony | 2 | 100% | 3.0 | 10.8 | 100% | – | 100% |
| variation | 2 | 100% | 3.0 | 10.8 | 100% | 100% | 100% |
| connective | 2 | 100% | 3.0 | 15.8 | 100% | – | 100% |
| verse | 2 | 100% | 3.0 | 20.2 | 100% | 100% | 100% |
| song | 2 | 100% | 3.0 | 8.8 | 100% | – | 100% |

Total cost for the 16 calls: about $0.054 (roughly $0.003 per call). Target was ≥ 90% valid on first try; no few-shot examples were needed.

What mattered:
- **Variation** initially failed 100%: Haiku copied the compact context format (`parts`, `[t,d,p,v]` arrays) into `result`.
  Fixed with an explicit prompt instruction plus `normalize_body!`, which converts that format into real bodies.
- Empty candidates (all notes dropped by repair) are rejected (“no playable notes”) so they trigger the top-up call.
- Rhythm is the slowest (about 30 s) because it emits many hits across several lanes. Hat lanes dominate the output.
- Exact-duplicate candidates are dropped and re-requested.
