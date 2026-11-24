"""Offline, capture-track-wide diarization and word-timed transcription."""
import json
import sys
import wave

import torch
from pathlib import Path

from faster_whisper import WhisperModel
from pyannote.audio import Pipeline

mode, whisper_dir, diarizer_dir, language, *files = sys.argv[1:]
whisper = Path(whisper_dir)
diarizer = Path(diarizer_dir)
if not whisper.is_absolute() or not diarizer.is_absolute():
    sys.exit(2)
if any(not (whisper / asset).is_file()
       for asset in ("config.json", "model.bin", "tokenizer.json")):
    sys.exit(2)
if not (diarizer / "config.yaml").is_file():
    sys.exit(3)
# Community-1's bundled weights must be resolved from this local pipeline.
pipeline = Pipeline.from_pretrained(str(diarizer))
model = WhisperModel(str(whisper), device="cpu", compute_type="int8",
                     local_files_only=True)
if not model.model.is_multilingual:
    sys.exit(4)
if mode == "probe":
    sys.exit(0)

wav, destination = files
# The host supplies mono PCM16 WAV. Use an in-memory tensor so Community-1
# does not need TorchCodec to open this input.
with wave.open(wav, "rb") as audio:
    if audio.getnchannels() != 1 or audio.getsampwidth() != 2:
        sys.exit(5)
    pcm = bytearray(audio.readframes(audio.getnframes()))
    rate = audio.getframerate()
waveform = torch.frombuffer(pcm, dtype=torch.int16).to(torch.float32)
del pcm
waveform = waveform.unsqueeze(0).div_(32768)
diarization = pipeline({"waveform": waveform, "sample_rate": rate}).speaker_diarization
del waveform
turns = sorted((float(start), float(end), str(speaker))
               for (start, end), speaker in diarization)
segments, _ = model.transcribe(wav, word_timestamps=True, vad_filter=True,
                               language=None if language == "auto" else language)
# Use the ordinary diarization track so simultaneous speech remains visible.
# A sequential speaker change inside one word is ambiguous, but not overlap.
active = []
cursor = 0
words = []
for segment in segments:
    for word in segment.words or []:
        text = word.word.strip()
        if not text:
            continue
        active = [turn for turn in active if turn[1] > word.start]
        while cursor < len(turns) and turns[cursor][0] < word.end:
            if turns[cursor][1] > word.start:
                active.append(turns[cursor])
            cursor += 1
        candidates = [turn for turn in active if turn[0] < word.end]
        speakers = {turn[2] for turn in candidates}
        overlap = any(
            a[2] != b[2] and max(a[0], b[0], word.start) < min(a[1], b[1], word.end)
            for i, a in enumerate(candidates) for b in candidates[i + 1:]
        )
        words.append({
            "start": word.start,
            "end": word.end,
            "text": text,
            "speaker": next(iter(speakers)) if len(speakers) == 1 else None,
            "overlap": overlap,
        })
Path(destination).write_text(json.dumps(words, ensure_ascii=False), encoding="utf-8")
