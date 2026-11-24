import hashlib
import json
import math
from pathlib import Path
import struct
import sys
import wave

root = Path(sys.argv[1])
media = json.loads((root / "media.json").read_text())
note = json.loads((root / "note.json").read_text())
graph = json.loads((root / "recording-graph.json").read_text())
nodes = {item["id"]: item["info"]["props"]["node.name"] for item in graph
         if item["type"] == "PipeWire:Interface:Node"}
links = [(nodes[item["info"]["output-node-id"]], nodes[item["info"]["input-node-id"]])
         for item in graph
         if item["type"] == "PipeWire:Interface:Link" and item["info"]["state"] == "active"]
mic_recorders = [target for source, target in links if source == "agp-test-mic"]
app_recorders = [target for source, target in links if source == "agp-test-playback"]
assert len(links) == 3 and len(mic_recorders) == 1 and len(app_recorders) == 2, links
assert app_recorders[0] == app_recorders[1] != mic_recorders[0], links
assert all(target.startswith("agp-capture-") for _, target in links), links

sample_count = 4800
frequencies = (440, 660, 990)
reference = {hz: [complex(math.cos(2 * math.pi * hz * i / 48000),
                          math.sin(2 * math.pi * hz * i / 48000))
                  for i in range(sample_count)] for hz in frequencies}
windows = []
for item in media:
    if item["state"] != "ready":
        continue
    path = root / "wav" / item["file"]
    assert hashlib.sha256(path.read_bytes()).hexdigest() == item["sha256"]
    with wave.open(str(path)) as wav:
        expected = (440,) if item["track"] == "microphone" else (660, 990)
        assert wav.getnchannels() == len(expected) and wav.getframerate() == 48000
        assert wav.getsampwidth() == 2 and wav.getnframes() == item["frames"]
        for sample in ("middle", "tail"):
            start = (wav.getnframes() - sample_count) // (2 if sample == "middle" else 1)
            wav.setpos(start)
            pcm = struct.unpack("<" + "h" * sample_count * len(expected), wav.readframes(sample_count))
            for channel, tone in enumerate(expected):
                levels = {hz: round(abs(sum(value * basis for value, basis in
                                            zip(pcm[channel::len(expected)], samples))) / sample_count)
                          for hz, samples in reference.items()}
                assert levels[tone] > (1000 if tone == 440 else 4000), (item, levels)
                assert all(levels[hz] < 150 for hz in frequencies if hz != tone), (item, levels)
                windows.append({"file": item["file"], "window": sample, "startFrame": start,
                                "channel": channel + 1, "levels": levels})
assert len(windows) == 14
anchors = [item for item in media if tuple(item[key] for key in ("session", "track", "epoch"))
           == tuple(note[key] for key in ("meeting_id", "track", "epoch"))]
anchor_wav, = anchors
assert anchor_wav["state"] == "ready" and note["verified_after_restart"]
assert 0 < note["frame"] < anchor_wav["frames"] == note["ready_asset_frames"]
assert note["offset_ms"] == note["frame"] * 1000 // anchor_wav["sampleRate"]
assert note["anchor_lost"] == 0
print(json.dumps({"activeLinks": links, "sampleWindowFrames": sample_count, "windows": windows}, indent=2))
