"""Offline, capture-track-wide diarization and validated word timing."""
import inspect
import json
import io
import math
import os
from pathlib import Path
import sys
import tempfile
import wave


# Whisper keeps at most 223 prompt tokens (half its 448-token context). The
# vocabulary takes part of that, leaving room for the previous window's text.
VOCABULARY_TOKEN_BUDGET = 120
MAX_VOCABULARY_TERMS = 200
MAX_VOCABULARY_TERM_LENGTH = 50


class InvalidAudio(ValueError):
    pass


class MultilingualRequired(ValueError):
    pass


class InvalidSpeechResult(ValueError):
    """A complete local result cannot safely be published."""


class IncompatibleDecoder(RuntimeError):
    pass


def check_decoder(decoder=None):
    """Exercise the file-decoding call used by Faster Whisper, without models."""
    if decoder is None:
        import av as decoder
    sample = io.BytesIO()
    with wave.open(sample, "wb") as audio:
        audio.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
        audio.writeframes(bytes(2))
    sample.seek(0)
    try:
        with decoder.open(sample, mode="r", metadata_errors="ignore"):
            pass
    except TypeError as error:
        raise IncompatibleDecoder("Install a decoder compatible with Faster Whisper") from error


def read_pcm(path):
    """Read complete mono PCM16; derive duration from decoded frames."""
    with wave.open(str(path), "rb") as audio:
        if (audio.getnchannels() != 1 or audio.getsampwidth() != 2
                or audio.getcomptype() != "NONE" or audio.getframerate() <= 0):
            raise InvalidAudio("Expected mono PCM16 audio")
        frames, rate = audio.getnframes(), audio.getframerate()
        if frames <= 0:
            raise InvalidAudio("Audio must contain frames")
        pcm = bytearray(audio.readframes(frames))
        if len(pcm) != frames * 2 or audio.readframes(1):
            raise InvalidAudio("The WAV payload is truncated")
    return pcm, rate, frames / rate


def valid_interval(start, end, duration, allow_point=False):
    return (isinstance(start, (int, float)) and not isinstance(start, bool)
            and isinstance(end, (int, float)) and not isinstance(end, bool)
            and math.isfinite(start) and math.isfinite(end)
            and 0 <= start <= end <= duration
            and (allow_point or start < end))


def validate_capture_breaks(capture_breaks, duration):
    if (not isinstance(capture_breaks, (list, tuple))
            or any(not isinstance(point, (int, float)) or isinstance(point, bool)
                   or not math.isfinite(point) or not 0 < point < duration
                   for point in capture_breaks)
            or list(capture_breaks) != sorted(set(capture_breaks))):
        raise InvalidSpeechResult('Invalid capture discontinuities')


def collect_words(segments, turns, duration, capture_breaks=()):
    """Validate the batch; use reported segment bounds for collapsed alignment.

    Faster Whisper can return zero-duration word alignment points. Preserve every
    word by publishing that segment as one coarsely timed text unit, rather than
    manufacturing word durations or letting isolated points disappear in the
    host's positive-duration passage builder. Coarse units have unknown speakers.
    """
    validate_capture_breaks(capture_breaks, duration)
    checked_turns = []
    for start, end, speaker in turns:
        if (not valid_interval(start, end, duration)
                or not isinstance(speaker, str) or not speaker.strip()):
            raise InvalidSpeechResult("Invalid diarization interval")
        checked_turns.append((start, end, speaker))
    checked_turns.sort()
    active, cursor, words, previous_start, previous_unit_start = [], 0, [], -1.0, -1.0
    for segment in segments:
        timed = list(segment.words or [])
        if not timed and (segment.text or "").strip():
            raise InvalidSpeechResult("Speech text has no timed words")
        for word in timed:
            if not isinstance(word.word, str) or not word.word.strip():
                raise InvalidSpeechResult("A timed word has no text")
            if (not valid_interval(word.start, word.end, duration, allow_point=True)
                    or word.start < previous_start):
                raise InvalidSpeechResult(
                    f"Word timing {word.start}-{word.end}; previous {previous_start}; duration {duration}")
            previous_start = word.start
        if any(word.start == word.end for word in timed):
            start, end = getattr(segment, 'start', None), getattr(segment, 'end', None)
            if (not valid_interval(start, end, duration)
                    or any(word.start < start or word.end > end for word in timed)
                    or any(start < point < end for point in capture_breaks)):
                raise InvalidSpeechResult('Collapsed word alignment has no safe segment bounds')
            units = [(start, end, ' '.join(word.word.strip() for word in timed), 'segment')]
        else:
            units = [(word.start, word.end, word.word.strip(), 'word') for word in timed]
        for start, end, text, precision in units:
            if start < previous_unit_start:
                raise InvalidSpeechResult('Text units are not in source order')
            previous_unit_start = start
            active = [turn for turn in active if turn[1] > start]
            while cursor < len(checked_turns) and checked_turns[cursor][0] < end:
                if checked_turns[cursor][1] > start:
                    active.append(checked_turns[cursor])
                cursor += 1
            candidates = [turn for turn in active if turn[0] < end]
            speakers = {turn[2] for turn in candidates}
            overlap = any(
                a[2] != b[2]
                and max(a[0], b[0], start) < min(a[1], b[1], end)
                for i, a in enumerate(candidates) for b in candidates[i + 1:]
            )
            words.append({
                "start": start, "end": end, "text": text,
                "speaker": next(iter(speakers)) if len(speakers) == 1 and precision == 'word' else None,
                "overlap": overlap, "timing": precision,
            })
    return words


def write_result(destination, words):
    """Replace output only after all words pass and complete JSON is written."""
    destination = Path(destination)
    temporary = None
    try:
        with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=destination.parent,
                                         prefix=destination.name + ".", delete=False) as stream:
            temporary = Path(stream.name)
            json.dump(words, stream, ensure_ascii=False, allow_nan=False)
        os.replace(temporary, destination)
    finally:
        if temporary is not None:
            temporary.unlink(missing_ok=True)


def read_vocabulary(path):
    """Read the user's custom terms: a JSON list of short strings."""
    if path is None:
        return []
    with open(path, encoding="utf-8") as stream:
        terms = json.load(stream)
    if (not isinstance(terms, list) or len(terms) > MAX_VOCABULARY_TERMS
            or any(not isinstance(term, str) or not term.strip()
                   or len(term) > MAX_VOCABULARY_TERM_LENGTH for term in terms)):
        raise ValueError("Invalid vocabulary")
    return [" ".join(term.split()) for term in terms]


def _estimated_tokens(text):
    # Byte-level BPE needs at most one token per UTF-8 byte; Arabic letters are
    # two bytes and usually one token each. Two bytes per token is conservative.
    return max(1, (len(text.encode("utf-8")) + 1) // 2)


def vocabulary_hint(terms, count_tokens=None, budget=VOCABULARY_TOKEN_BUDGET):
    """Join terms in order until the next one would exceed [budget] tokens."""
    count = count_tokens or _estimated_tokens
    picked = []
    for term in terms:
        candidate = ", ".join(picked + [term])
        if count(" " + candidate) > budget:
            break
        picked.append(term)
    return ", ".join(picked) or None


def _token_counter(model):
    tokenizer = getattr(model, "hf_tokenizer", None)
    if tokenizer is None:
        return None
    try:
        tokenizer.encode(" test", add_special_tokens=False)
    except Exception:
        return None
    return lambda text: len(tokenizer.encode(text, add_special_tokens=False).ids)


def vocabulary_options(model, terms):
    """Bias Whisper toward the user's spellings.

    Faster Whisper 1.0.2+ adds `hotwords` to the prompt of every 30 s window.
    Older versions only accept `initial_prompt`, which conditions the first.
    """
    hint = vocabulary_hint(terms, _token_counter(model))
    if hint is None:
        return {}
    try:
        hotwords = "hotwords" in inspect.signature(model.transcribe).parameters
    except (TypeError, ValueError):
        hotwords = False
    return {"hotwords": hint} if hotwords else {"initial_prompt": hint}


def load_models(whisper, diarizer):
    # Provisioning and model access-condition acceptance happen outside AGP.
    check_decoder()
    from faster_whisper import WhisperModel
    from pyannote.audio import Pipeline

    pipeline = Pipeline.from_pretrained(str(diarizer))
    model = WhisperModel(str(whisper), device="cpu", compute_type="int8",
                         local_files_only=True)
    return model, pipeline


def transcribe(wav, destination, whisper, diarizer, language, loader=None, capture_breaks=(),
               vocabulary=()):
    pcm, rate, duration = read_pcm(wav)
    validate_capture_breaks(capture_breaks, duration)
    # This is exact digital zero, not an amplitude threshold. Even one nonzero
    # sample still reaches the models. Empty output does not prove healthy capture.
    if not any(pcm):
        write_result(destination, [])
        return
    model, pipeline = (loader or load_models)(whisper, diarizer)
    if not model.model.is_multilingual:
        raise MultilingualRequired()
    import torch

    waveform = torch.frombuffer(pcm, dtype=torch.int16).to(torch.float32)
    del pcm
    waveform = waveform.unsqueeze(0).div_(32768)
    diarization = pipeline({"waveform": waveform, "sample_rate": rate}).speaker_diarization
    del waveform
    turns = [(float(start), float(end), str(speaker))
             for (start, end), speaker in diarization]
    segments, _ = model.transcribe(wav, word_timestamps=True, vad_filter=True,
                                  language=None if language == "auto" else language,
                                  **vocabulary_options(model, vocabulary))
    write_result(destination, collect_words(segments, turns, duration, capture_breaks))


def main(args=None):
    args = sys.argv[1:] if args is None else args
    if len(args) not in (4, 6, 7, 8):
        return 2
    mode, whisper_dir, diarizer_dir, language, *files = args
    if ((mode == "probe" and files) or (mode == "transcribe" and len(files) not in (2, 3, 4))
            or mode not in ("probe", "transcribe") or language not in ("auto", "en", "ar")):
        return 2
    whisper, diarizer = Path(whisper_dir), Path(diarizer_dir)
    if (not whisper.is_absolute() or not diarizer.is_absolute()
            or any(not (whisper / asset).is_file()
                   for asset in ("config.json", "model.bin", "tokenizer.json"))):
        return 2
    if not (diarizer / "config.yaml").is_file():
        return 3
    try:
        if mode == "probe":
            model, _ = load_models(whisper, diarizer)
            return 0 if model.model.is_multilingual else 4
        try:
            capture_breaks = json.loads(files[2]) if len(files) >= 3 else []
            vocabulary = read_vocabulary(files[3] if len(files) == 4 else None)
        except (OSError, ValueError):
            return 2
        transcribe(files[0], files[1], whisper, diarizer, language, capture_breaks=capture_breaks,
                   vocabulary=vocabulary)
    except MultilingualRequired:
        return 4
    except IncompatibleDecoder:
        return 7
    except (InvalidAudio, wave.Error, EOFError):
        return 5
    except InvalidSpeechResult:
        return 6
    return 0


if __name__ == "__main__":
    sys.exit(main())
