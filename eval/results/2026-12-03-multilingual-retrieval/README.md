# Multilingual retrieval benchmark

On the corrected Cedar test set, E5 alone retrieved complete evidence in the top ten for **28/66** questions. The shipped hybrid reached **23/66**, standard BM25 **21/66**, and Arabic-normalized BM25 **22/66**. Standard BM25 had the highest Cedar MRR@10 (0.2062). The runs used the local E5 bundle with networking disabled. Live answer accuracy and abstention remain open.

## What the comparison shows

- **E5 adds retrieval signal.** E5 alone led Cedar Recall@5 and Recall@10, including code-switched evidence (12/17 at ten versus 9/17 for BM25). Fully cross-lingual retrieval remained weak at 2/30 for E5 and 1/30 for each other condition. The translation diagnostic below isolates one factor.
- **Fusion helped top-ten coverage.** The shipped hybrid retrieved complete evidence for two more Cedar questions than standard BM25 at ten. Its MRR@10 was lower (0.1879 versus 0.2062). Both BM25 versions led the English-query slice at both depths. E5 led Arabic and French queries at ten and shared the Arabic-query lead with hybrid at five. For monolingual evidence, E5 led English and Arabic Recall@10, and hybrid led French Recall@10.
- **Arabic normalization had a small recall gain with a ranking tradeoff.** For Arabic queries, normalized BM25 went from 6/23 to 7/23 at five and from 7/23 to 8/23 at ten. MRR@10 decreased from 0.2446 to 0.1783. Normalization and Light10 stemming were applied together. Larkspur's two BM25 rankings matched question by question.
- **Larkspur also showed an E5 recall gain.** E5 alone led Recall@10 (35/66), hybrid led MRR@10 (0.2591), and the two tied at five (26/66). Length, topic, and question mix differ between Cedar and Larkspur, so use the within-corpus comparisons.

## Method

Each condition searched the same original source revisions, with a 100-candidate limit per branch and a return limit of ten. Gold phrases match within original passages after case and punctuation normalization. Recall counts questions with all phrases of at least one gold group present by the cutoff. MRR@10 averages the reciprocal of the depth where the first group is complete, with zero for a miss. Retrieval excludes the six Cedar and seven Larkspur test questions that expect abstention.

Standard BM25 uses the PR #68 index and query. The Arabic comparator applies PR #73 at `f9e64b0` to query text and disposable FTS bodies inside the evaluation tool. It searches and returns the original chunks using the shared ranking path. E5-only requests the vector branch of that path. Hybrid uses the app's standard BM25 and E5 reciprocal rank fusion. These conditions measure retrieval before expanded reads and answer generation.

Linux x64, Dart 3.13.5, system SQLite 3.46.1. The app's pinned quantized multilingual E5 small CPU encoder completed all 145 planned embedding spans on Cedar (12 sources) and all 872 on Larkspur (22 sources). The Cedar tables use the [reviewed labels and transcript corrections](../../benchmarks/cedar/review/label_review.md). Each setting has one authored corpus and small held-out slices.

## Cedar

See the [corpus and slice definitions](../../benchmarks/cedar/SPEC.md). Query languages include mixed evidence. Evidence languages and alignment slices use monolingual evidence. The three questions that combine monolingual evidence in multiple languages count in the query and overall tables.

### All answerable test questions

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 66 | 30.3% (20/66) | 31.8% (21/66) | 0.2062 |
| BM25 + Arabic normalization | 66 | 31.8% (21/66) | 33.3% (22/66) | 0.1831 |
| E5 only | 66 | 36.4% (24/66) | 42.4% (28/66) | 0.1935 |
| Shipped hybrid | 66 | 31.8% (21/66) | 34.8% (23/66) | 0.1879 |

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
| BM25 | 23 | 26.1% (6/23) | 30.4% (7/23) | 0.2446 |
| BM25 + Arabic normalization | 23 | 30.4% (7/23) | 34.8% (8/23) | 0.1783 |
| E5 only | 23 | 34.8% (8/23) | 47.8% (11/23) | 0.2185 |
| Shipped hybrid | 23 | 34.8% (8/23) | 34.8% (8/23) | 0.2188 |

### French queries

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 20 | 20.0% (4/20) | 20.0% (4/20) | 0.1250 |
| BM25 + Arabic normalization | 20 | 20.0% (4/20) | 20.0% (4/20) | 0.1250 |
| E5 only | 20 | 45.0% (9/20) | 45.0% (9/20) | 0.1733 |
| Shipped hybrid | 20 | 20.0% (4/20) | 30.0% (6/20) | 0.1477 |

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
| BM25 | 17 | 47.1% (8/17) | 52.9% (9/17) | 0.2985 |
| BM25 + Arabic normalization | 17 | 47.1% (8/17) | 52.9% (9/17) | 0.2284 |
| E5 only | 17 | 52.9% (9/17) | 70.6% (12/17) | 0.2595 |
| Shipped hybrid | 17 | 47.1% (8/17) | 52.9% (9/17) | 0.2506 |

## Larkspur English baseline

The overall, English-query, English-evidence, and same-language slices have the same 66 questions.

| Condition | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| BM25 | 66 | 28.8% (19/66) | 43.9% (29/66) | 0.2098 |
| BM25 + Arabic normalization | 66 | 28.8% (19/66) | 43.9% (29/66) | 0.2098 |
| E5 only | 66 | 39.4% (26/66) | 53.0% (35/66) | 0.2395 |
| Shipped hybrid | 66 | 39.4% (26/66) | 51.5% (34/66) | 0.2591 |

## Diagnostic only · E5 with queries translated into the evidence language

On Cedar dev, we translated all 16 answerable cross-lingual queries into the single language of their gold evidence. The paired runs used the same E5 index, gold groups, and cutoff. The [dev translations](../../benchmarks/cedar/review/dev_cross_lingual_translations.json) were written from the dev queries and language tags and committed before running the diagnostic. Gold evidence metadata supplied the target language.

| Query wording | n | Recall@5 | Recall@10 | MRR@10 |
| --- | ---: | ---: | ---: | ---: |
| Original cross-lingual query | 16 | 0.0% (0/16) | 0.0% (0/16) | 0.0000 |
| Manually translated query | 16 | 93.8% (15/16) | 100.0% (16/16) | 0.6479 |

Separately, the reviewer observed **2/30 → 27/30** complete top-ten hits on the cross-lingual test slice after translating its queries with index and gold fixed. That figure comes from the reviewer's run. This PR contains translations and a reproduction path for dev only.

## Reproduce

Use the [local E5 bundle](../../../packages/agp_local_embeddings/README.md) installed by the app, or provision it in advance with `packages/agp_local_embeddings/tool/install.dart`. Resolve Dart dependencies before disabling networking. Set `AGP_E5_TEST_INSTALL` to the parent directory of the versioned bundle, as for the native integration tests. Without that variable the runner can execute the two lexical conditions. The optional translation diagnostic requires the model.

From `packages/agp_agent` on Linux (the runner moved there from `packages/agp_memory_embeddings` so it can record translation calls):

```sh
export AGP_E5_TEST_INSTALL=/path/to/embedding-models
unshare -Urn dart run tool/eval_multilingual.dart ../../eval/benchmarks/cedar \
  --dev-translations ../../eval/benchmarks/cedar/review/dev_cross_lingual_translations.json
unshare -Urn dart run tool/eval_multilingual.dart ../../eval/benchmarks/larkspur --english-baseline
```

The benchmark hash covers the sorted transcript files and the question file. Hashes are SHA-256.

- Cedar `87e7c1d353b0d8a4a2d7a5a0cbcf56aec245dbce5aaf641adabd3a65e16e0d10`
- Larkspur `357d7c08e44f91fda9785a247946b2807fb78301eb2d51aa2248c3b2395be68d`
- E5 profile `02ad1253c77baacaf42d4cf67da6f0238647a766ffcef2b828c811d3f7206061`
- Dev translations `1122702a311ed227b875355ca3016a8033f43bf9b7bc71083da1de0d344a4853`
