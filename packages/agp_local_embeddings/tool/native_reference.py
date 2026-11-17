"""Compare a local Dart probe with HF Tokenizers and ONNX Runtime Python."""
import json
from pathlib import Path
import statistics
import sys

import numpy as np
import onnxruntime as ort
import tokenizers
from tokenizers import Tokenizer


def check(probe):
    assert ort.__version__ == "1.24.4"
    assert tokenizers.__version__ == "0.20.4"
    options = ort.SessionOptions()
    options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
    options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_EXTENDED
    options.intra_op_num_threads = 1
    session = ort.InferenceSession(
        probe["model"], sess_options=options, providers=["CPUExecutionProvider"]
    )
    tokenizer = Tokenizer.from_file(str(Path(probe["install"]) / "tokenizer.json"))
    max_error = 0.0
    min_cosine = 1.0
    vectors = 0
    boundaries = {"query": set(), "passage": set()}
    for index, row in enumerate(probe["samples"]):
        ids = tokenizer.encode(row["formatted"]).ids
        assert ids == row["ids"], f"Token IDs differ for case {index}"
        mode = row["formatted"].split(": ", 1)[0]
        if len(ids) in (512, 513):
            boundaries[mode].add(len(ids))
        if len(ids) > 512:
            assert row["vector"] is None
            continue
        inputs = {
            "input_ids": np.array([ids], dtype=np.int64),
            "attention_mask": np.ones((1, len(ids)), dtype=np.int64),
        }
        if any(item.name == "token_type_ids" for item in session.get_inputs()):
            inputs["token_type_ids"] = np.zeros_like(inputs["input_ids"])
        hidden, = session.run(["last_hidden_state"], inputs)
        assert hidden.shape == (1, len(ids), 384)
        pooled = hidden.mean(axis=1, dtype=np.float32)[0]
        ref = (pooled / np.linalg.norm(pooled)).astype(np.float64)
        dart = np.asarray(row["vector"], dtype=np.float64)
        assert dart.shape == ref.shape == (384,)
        assert np.isfinite(ref).all() and np.isfinite(dart).all()
        assert abs(np.linalg.norm(dart) - 1.0) <= 1e-12
        max_error = max(max_error, float(np.max(np.abs(ref - dart))))
        min_cosine = min(min_cosine, float(ref @ dart / np.linalg.norm(ref) / np.linalg.norm(dart)))
        vectors += 1
    assert all(lengths == {512, 513} for lengths in boundaries.values())
    assert max_error <= 2e-5 and min_cosine >= .999999
    return {
        "signature": {
            node.name: [node.type, node.shape]
            for node in session.get_inputs() + session.get_outputs()
        },
        "token_cases": len(probe["samples"]),
        "vector_cases": vectors,
        "overlength_cases": len(probe["samples"]) - vectors,
        "max_absolute_delta": max_error,
        "min_cosine": min_cosine,
        "tokenization_p50_us": statistics.median(
            row["tokenization_us"] for row in probe["samples"]
        ),
        **{
            key: probe[key]
            for key in ("startup_us", "short_us", "boundary_us", "process_rss_bytes")
        },
    }


if __name__ == "__main__":
    with open(sys.argv[1], encoding="utf-8") as file:
        print(json.dumps(check(json.load(file)), indent=2))
