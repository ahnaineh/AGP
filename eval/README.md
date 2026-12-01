# Retrieval benchmarks

`benchmarks/` contains `qamar-pilot` and `qamar-pilot-long`. Each benchmark has two inputs.

- `meetings/ID.txt` holds one transcript. Start with `key: value` lines and a line containing only `---`, then add the transcript. The loader requires `started_at`. The `title` and `timezone` fields are optional.
- `questions.json` holds a `questions` array. Question fields are `id`, `query`, `split` (`dev` or `test`), `category`, `meeting_ids`, `evidence`, `required_propositions`, `forbidden_claims`, and `expect_abstain`. `evidence` lists alternative groups of verbatim transcript phrases. A match requires all phrases in at least one group.

`Benchmark.load` checks that every gold phrase appears in a transcript. Gold labels match transcript text independently of chunk IDs, so changing chunk IDs or boundaries cannot change the labels. Tune on `dev` and report on `test`.

```sh
cd packages/agp_memory
dart run agp_memory eval-retrieval --benchmark ../../eval/benchmarks/qamar-pilot --split test --k 10
```

Add `--output report.json` to save the JSON report.

**Qamar Pilot test example (offline, BM25 chunks, 2026-12-01, 22 questions).** Recall@1 was 45.45% (10/22), recall@3 was 86.36% (19/22), and recall@5 and recall@10 were both 90.91% (20/22). Mean reciprocal rank was 0.6303. Retrieval scoring skips the two abstention questions in this split.
