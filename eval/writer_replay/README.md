# Local writer replay

[Requests](requests.json) contains deduplicated messages from the frozen synthetic writer experiments. Each case expands to the original loopback chat request by selecting message indices in order. The gold answers were kept outside provider messages. The [32-case manual grades](writer32-grades.json), [rubric](scoring.md), and [18 paired current-decision results](decisions-results.json) record the historical measurements.

The original run used Qwen3-4B-Instruct-2507 Q4_K_M on an Intel Iris Xe GPU with llama.cpp b12248, six host threads, one slot, an 8,192-token context, seed 42, temperature zero, disabled prompt caching, and a 512-token output cap. The [model repository revision](https://huggingface.co/bartowski/Qwen_Qwen3-4B-Instruct-2507-GGUF/tree/ae44f08e1392f39c0e474af10c3ff8355c8b6688) and [runtime release](https://github.com/ggml-org/llama.cpp/releases/tag/b12248) identify the assets. Verify the downloads before running.

| Asset | SHA-256 |
| --- | --- |
| Qwen_Qwen3-4B-Instruct-2507-Q4_K_M.gguf | `2fde00ce69dd4899c70d020845e2638353015bba0fdf161b3eb965f2bca4464e` |
| llama-b12248-bin-ubuntu-vulkan-x64.tar.gz | `092d7097cf90c1d1a22d0bba5147500f2420bdb9630db8734230f35bcb664bed` |

Start the server and run the client in the same loopback-only network namespace. Use fresh output files and wait for the server's health endpoint before running the client.

```sh
llama-server --model model.gguf --host 127.0.0.1 --port 8080 --no-webui \
  --ctx-size 8192 --parallel 1 --threads 6 --threads-batch 6 \
  --n-gpu-layers all --cache-ram 0 --no-cache-prompt
```

```sh
python3 eval/writer_replay/replay.py writer32 writer-drafts.jsonl
python3 eval/writer_replay/replay.py decisions-before before-drafts.jsonl
python3 eval/writer_replay/replay.py decisions-after after-drafts.jsonl
```

Use `--case hybrid/independent/question/pickup-final` to replay one case. The script writes draft text, selections, token usage and request timings. The saved measurements include separately projected AGP releases and manual scoring. Timing and draft choices can vary with hardware and between runs. The desktop release rules have a [scripted regression](../../apps/agp/test/support/desktop_current_decisions.dart).
