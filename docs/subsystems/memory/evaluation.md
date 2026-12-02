# Retrieval evaluation

The `agp_memory` benchmark harness loads a directory with `meetings/*.txt` and `questions.json`. It validates question IDs, meeting references, and whether labelled evidence phrases occur in the corpus. A meeting file begins with a `started_at` header and may include `id`, `title`, and `timezone`. Use a line containing `---` before the transcript. The harness builds a fresh in-memory archive. Keep answers and evidence labels out of the model context.

Run the built-in lexical baseline from `packages/agp_memory`:

```sh
dart run agp_memory eval-retrieval --benchmark /path/to/benchmark \
  --split test --k 8 --output /tmp/agp-retrieval.json
```

The CLI prints a summary and breakdown by category. This scorer skips abstention cases. `evaluateRetrieval` can also score a supplied adapter. Use the same corpus, split, and result limit when comparing adapters.

Evidence coverage in ranked chunks measures retrieval. To evaluate the assistant, also grade the saved answer, verify the original spans that reached the model, and reopen cited revisions. See [application evaluation](../../evaluation.md).
