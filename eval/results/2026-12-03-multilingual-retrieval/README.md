# Multilingual retrieval benchmark

On the held-out Cedar test, E5 alone retrieved complete evidence in the top 10 for **28/66** questions, against **20/66** for BM25 and **24/66** for the shipped hybrid. Arabic normalization moved one extra Arabic query into the top five and left top-ten recall unchanged. This run measured retrieval locally without network access or API keys. Live answer accuracy and abstention remain open.

## What the comparison shows

- **E5 adds useful retrieval signal.** E5 alone had the highest Cedar Recall@5 and Recall@10, especially for code-switched evidence (12/17 at ten versus 8/17 for BM25). The gain for fully cross-lingual questions was one question (2/30 versus 1/30) and the reciprocal rank was lower. Reliable cross-lingual retrieval remains open.
- **Shipped fusion showed a smaller gain on Cedar.** Hybrid added four top-ten hits overall versus BM25. Its MRR@10 was very close to BM25 (0.1781 versus 0.1784), while E5 alone led at 0.1906. BM25 led the Cedar English-query slice at both depths. E5 led the Arabic- and French-query slices at ten and tied hybrid for Arabic queries at five. Within monolingual evidence, E5 led English and Arabic Recall@10, and hybrid led French Recall@10. These slices overlap.
- **The English baseline supports keeping E5 available.** On Larkspur, E5 alone had the highest Recall@10 (35/66), and hybrid had the highest MRR@10 (0.2591). E5 and hybrid tied for Recall@5 (26/66). The Cedar and Larkspur corpora differ in length, topic, and question mix, so the comparison within each corpus carries the evidence.
- **The spelling comparator needs more evidence before adoption on retrieval grounds.** Normalized BM25 improved Arabic-query Recall@5 from 4/23 to 5/23. Both scored 6/23 at ten, and normalization reduced Arabic-query MRR@10 from 0.1649 to 0.1420. At ten, normalization gained one hit on the monolingual Arabic-evidence slice and lost one on the code-switched slice. Across Larkspur, the two BM25 variants had identical per-question ranks. The experiment applies all of PR #73's normalization and light stemming together, so it leaves their individual effects unresolved.

## Method

Each condition searched the same original source revisions, with a 100-candidate limit per branch and a return limit of ten. Gold phrases match within original passages after case and punctuation normalization. All phrases of any one gold group must be present by the cutoff. A question can require several passages. MRR@10 averages the reciprocal of the depth where the first group is complete, with zero for a miss. Recall columns report complete groups as a share of questions. Retrieval excludes the six Cedar and seven Larkspur test questions that expect abstention.

Standard BM25 uses the PR #68 index and query. The Arabic variant ports PR #73 at `f9e64b0` and transforms the disposable FTS bodies and query tokens using the same normalization and Light10 stemmer. The retrieval chunks and source text stay original. E5 uses the app's pinned quantized multilingual E5 small bundle and native CPU encoder. E5-only disables the lexical branch. Hybrid uses standard BM25 and the app's reciprocal rank fusion. A model-guided search process, expanded source reads, and final answers are outside this run.

Linux x64, Dart 3.13.5, system SQLite 3.46.1. The app encoder completed all 145 planned embedding spans on Cedar (12 sources) and all 872 on Larkspur (22 sources). All four conditions ran offline inside a network namespace. This is one authored corpus per setting with small held-out slices. The test questions, gold labels, and ranking were frozen for both Cedar runs. The reported run includes the final spelling-coverage edit recorded in the [label review](../../benchmarks/cedar/review/label_review.md).

## Cedar

See the [corpus and slice definitions](../../benchmarks/cedar/SPEC.md). Query languages include mixed evidence. Evidence languages and alignment tables use monolingual evidence. The three questions that combine monolingual evidence in multiple languages count in the query and overall tables.

### All answerable test questions

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 66 | 27.3% (18/66) | 30.3% (20/66) | 0.1784 |
| BM25 + Arabic normalization | 66 | 28.8% (19/66) | 30.3% (20/66) | 0.1705 |
| E5 only | 66 | 36.4% (24/66) | 42.4% (28/66) | 0.1906 |
| Shipped hybrid | 66 | 31.8% (21/66) | 36.4% (24/66) | 0.1781 |

### English queries

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 23 | 43.5% (10/23) | 43.5% (10/23) | 0.2384 |
| BM25 + Arabic normalization | 23 | 43.5% (10/23) | 43.5% (10/23) | 0.2384 |
| E5 only | 23 | 30.4% (7/23) | 34.8% (8/23) | 0.1860 |
| Shipped hybrid | 23 | 39.1% (9/23) | 39.1% (9/23) | 0.1920 |

### Arabic queries

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 23 | 17.4% (4/23) | 26.1% (6/23) | 0.1649 |
| BM25 + Arabic normalization | 23 | 21.7% (5/23) | 26.1% (6/23) | 0.1420 |
| E5 only | 23 | 34.8% (8/23) | 47.8% (11/23) | 0.2102 |
| Shipped hybrid | 23 | 34.8% (8/23) | 34.8% (8/23) | 0.1862 |

### French queries

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 20 | 20.0% (4/20) | 20.0% (4/20) | 0.1250 |
| BM25 + Arabic normalization | 20 | 20.0% (4/20) | 20.0% (4/20) | 0.1250 |
| E5 only | 20 | 45.0% (9/20) | 45.0% (9/20) | 0.1733 |
| Shipped hybrid | 20 | 20.0% (4/20) | 35.0% (7/20) | 0.1527 |

### English evidence

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 16 | 31.2% (5/16) | 31.2% (5/16) | 0.1896 |
| BM25 + Arabic normalization | 16 | 31.2% (5/16) | 31.2% (5/16) | 0.1896 |
| E5 only | 16 | 43.8% (7/16) | 43.8% (7/16) | 0.2229 |
| Shipped hybrid | 16 | 31.2% (5/16) | 31.2% (5/16) | 0.1615 |

### Arabic evidence

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 15 | 20.0% (3/15) | 20.0% (3/15) | 0.2000 |
| BM25 + Arabic normalization | 15 | 26.7% (4/15) | 26.7% (4/15) | 0.1778 |
| E5 only | 15 | 26.7% (4/15) | 33.3% (5/15) | 0.1729 |
| Shipped hybrid | 15 | 26.7% (4/15) | 26.7% (4/15) | 0.1800 |

### French evidence

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 15 | 26.7% (4/15) | 26.7% (4/15) | 0.1667 |
| BM25 + Arabic normalization | 15 | 26.7% (4/15) | 26.7% (4/15) | 0.1667 |
| E5 only | 15 | 26.7% (4/15) | 26.7% (4/15) | 0.1467 |
| Shipped hybrid | 15 | 26.7% (4/15) | 33.3% (5/15) | 0.1907 |

### Same language

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 16 | 68.8% (11/16) | 68.8% (11/16) | 0.5021 |
| BM25 + Arabic normalization | 16 | 75.0% (12/16) | 75.0% (12/16) | 0.4812 |
| E5 only | 16 | 81.2% (13/16) | 87.5% (14/16) | 0.4975 |
| Shipped hybrid | 16 | 75.0% (12/16) | 81.2% (13/16) | 0.4934 |

### Cross-lingual

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 30 | 3.3% (1/30) | 3.3% (1/30) | 0.0167 |
| BM25 + Arabic normalization | 30 | 3.3% (1/30) | 3.3% (1/30) | 0.0167 |
| E5 only | 30 | 6.7% (2/30) | 6.7% (2/30) | 0.0133 |
| Shipped hybrid | 30 | 3.3% (1/30) | 3.3% (1/30) | 0.0083 |

### Code-switched evidence

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 17 | 35.3% (6/17) | 47.1% (8/17) | 0.1907 |
| BM25 + Arabic normalization | 17 | 35.3% (6/17) | 41.2% (7/17) | 0.1794 |
| E5 only | 17 | 52.9% (9/17) | 70.6% (12/17) | 0.2483 |
| Shipped hybrid | 17 | 47.1% (8/17) | 58.8% (10/17) | 0.2123 |

## Larkspur English baseline

The overall, English query, English evidence, and same-language slices have the same 66 questions.

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 66 | 28.8% (19/66) | 43.9% (29/66) | 0.2098 |
| BM25 + Arabic normalization | 66 | 28.8% (19/66) | 43.9% (29/66) | 0.2098 |
| E5 only | 66 | 39.4% (26/66) | 53.0% (35/66) | 0.2395 |
| Shipped hybrid | 66 | 39.4% (26/66) | 51.5% (34/66) | 0.2591 |

## Reproduce

Use the [local E5 bundle](../../../packages/agp_local_embeddings/README.md) already installed by the app, or provision it in advance with `packages/agp_local_embeddings/tool/install.dart`. Resolve Dart package dependencies before disabling networking. Set `AGP_E5_TEST_INSTALL` to the parent directory of the versioned bundle, as for the native integration tests. Omitting it runs the two lexical conditions and marks E5 and hybrid skipped in the JSON.

From `packages/agp_memory_embeddings` on Linux:

```sh
export AGP_E5_TEST_INSTALL=/path/to/embedding-models
unshare -Urn dart run tool/eval_multilingual.dart ../../eval/benchmarks/cedar
unshare -Urn dart run tool/eval_multilingual.dart ../../eval/benchmarks/larkspur --english-baseline
```

Hashes are SHA-256. The benchmark hash covers the sorted transcript files and the question file.

- Cedar `4cc5fcc2f709196f7c05a100010504cf88978e33a85d5bb7adf690c6a3dbe692`
- Larkspur `357d7c08e44f91fda9785a247946b2807fb78301eb2d51aa2248c3b2395be68d`
- E5 profile `02ad1253c77baacaf42d4cf67da6f0238647a766ffcef2b828c811d3f7206061`
