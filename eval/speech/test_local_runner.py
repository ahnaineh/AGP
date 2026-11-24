"""Deterministic local-runner controls. No neural model calls or downloads."""
import importlib.util
import json
from pathlib import Path
import tempfile
from types import SimpleNamespace as NS
import unittest
from unittest.mock import Mock, patch
import wave

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("agp_local", ROOT / "apps/agp/assets/transcribe_local.py")
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


def word(start=0.1, end=0.3, text="quiet"):
    return NS(start=start, end=end, word=text)


def segment(words, text="quiet"):
    return NS(words=words, text=text)


class LocalRunnerTests(unittest.TestCase):
    def test_incompatible_decoder_fails_before_any_model_is_loaded(self):
        decoder = Mock()
        decoder.open.side_effect = TypeError("unexpected metadata_errors")
        with self.assertRaises(runner.IncompatibleDecoder):
            runner.check_decoder(decoder)

    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.wav = self.root / "input.wav"
        self.output = self.root / "output.json"

    def audio(self, payload=None, channels=1):
        with wave.open(str(self.wav), "wb") as stream:
            stream.setparams((channels, 2, 16000, 0, "NONE", "not compressed"))
            stream.writeframes(bytes(32000) if payload is None else payload)

    def test_digital_zero_returns_empty_without_loading_or_calling_models(self):
        self.audio()
        loader = Mock(side_effect=AssertionError("Zero input must not invoke models"))
        runner.transcribe(self.wav, self.output, None, None, "auto", loader=loader)
        self.assertEqual(json.loads(self.output.read_text()), [])
        loader.assert_not_called()

    def test_single_lsb_of_either_sign_reaches_model_loader(self):
        for sample in [b"\x01\x00", b"\xff\xff"]:
            with self.subTest(sample=sample):
                self.audio(bytes(15998) + sample + bytes(16000))
                loader = Mock(side_effect=RuntimeError("reached-model-loader"))
                with self.assertRaisesRegex(RuntimeError, "reached-model-loader"):
                    runner.transcribe(self.wav, self.output, None, None, "en", loader=loader)
                loader.assert_called_once()
                self.assertFalse(self.output.exists())

    def test_nonzero_batch_preserves_local_decoder_options_and_speaker(self):
        self.audio(b"\x01\x00" + bytes(31998))
        model = NS(model=NS(is_multilingual=True), transcribe=Mock(
            return_value=([segment([word()])], None)))
        pipeline = Mock(return_value=NS(speaker_diarization=[((0, 1), "speaker-a")]))
        with patch.dict("sys.modules", {"torch": Mock()}):
            runner.transcribe(self.wav, self.output, None, None, "auto",
                              loader=lambda *_: (model, pipeline))
        model.transcribe.assert_called_once_with(self.wav, word_timestamps=True,
                                                vad_filter=True, language=None)
        rows = json.loads(self.output.read_text())
        self.assertEqual(rows[0]["speaker"], "speaker-a")
        self.assertEqual((rows[0]["start"], rows[0]["end"]), (.1, .3))

    def test_nonzero_batch_does_not_publish_valid_prefix_when_tail_is_invalid(self):
        self.audio(b"\x01\x00" + bytes(31998))
        model = NS(model=NS(is_multilingual=True), transcribe=Mock(
            return_value=([segment([word(), word(.8, 1.1)])], None)))
        pipeline = Mock(return_value=NS(speaker_diarization=[]))
        with patch.dict("sys.modules", {"torch": Mock()}):
            with self.assertRaises(runner.InvalidSpeechResult):
                runner.transcribe(self.wav, self.output, None, None, "en",
                                  loader=lambda *_: (model, pipeline))
        self.assertFalse(self.output.exists())

    def test_truncated_silent_audio_is_not_reported_as_successful_silence(self):
        self.audio()
        self.wav.write_bytes(self.wav.read_bytes()[:-2])
        loader = Mock()
        with self.assertRaises(runner.InvalidAudio):
            runner.transcribe(self.wav, self.output, None, None, "en", loader=loader)
        loader.assert_not_called()
        self.assertFalse(self.output.exists())

    def test_partial_pcm_frame_is_not_misclassified_as_silence(self):
        self.audio(bytes(32001))
        with self.assertRaises(runner.InvalidAudio):
            runner.read_pcm(self.wav)

    def test_stereo_and_empty_audio_rejected_before_model_loading(self):
        for payload, channels in [(bytes(32000), 2), (b"", 1)]:
            with self.subTest(channels=channels, empty=not payload):
                self.audio(payload, channels)
                with self.assertRaises(runner.InvalidAudio):
                    runner.read_pcm(self.wav)

    def test_timing_outside_audio_is_rejected_without_clamping(self):
        for start, end in [(0, 1.0000625), (-.001, .2), (.3, .3), (.4, .3),
                           (float("nan"), .3), (.1, float("inf")), (False, .3)]:
            with self.subTest(start=start, end=end):
                with self.assertRaises(runner.InvalidSpeechResult):
                    runner.collect_words([segment([word(start, end)])], [], 1)

    def test_invalid_tail_prevents_any_result_from_reaching_writer(self):
        self.output.write_text("previous-complete-result")
        with self.assertRaises(runner.InvalidSpeechResult):
            rows = runner.collect_words([segment([word(), word(.5, 2)])], [], 1)
            runner.write_result(self.output, rows)
        self.assertEqual(self.output.read_text(), "previous-complete-result")

    def test_nonmonotonic_words_rejected_before_speaker_assignment(self):
        with self.assertRaises(runner.InvalidSpeechResult):
            runner.collect_words([segment([word(.4, .5), word(.1, .3)])], [], 1)

    def test_speech_without_word_timing_is_not_silently_lost(self):
        with self.assertRaises(runner.InvalidSpeechResult):
            runner.collect_words([segment(None, "do not approve")], [], 1)
        self.assertEqual(runner.collect_words([segment([], "")], [], 1), [])

    def test_empty_word_text_is_invalid(self):
        with self.assertRaises(runner.InvalidSpeechResult):
            runner.collect_words([segment([word(text="  ")])], [], 1)

    def test_gap_offsets_are_preserved_and_unattributed_speech_stays_unknown(self):
        rows = runner.collect_words([segment([word(2, 2.3), word(8, 8.4)])], [], 10)
        self.assertEqual([(r["start"], r["end"]) for r in rows], [(2, 2.3), (8, 8.4)])
        self.assertTrue(all(r["speaker"] is None for r in rows))

    def test_sequential_speaker_change_is_ambiguous_but_not_overlap(self):
        rows = runner.collect_words([segment([word(.1, .9)])], [(0, .5, "a"), (.5, 1, "b")], 1)
        self.assertIsNone(rows[0]["speaker"])
        self.assertFalse(rows[0]["overlap"])

    def test_actual_simultaneous_speakers_are_marked_overlap(self):
        rows = runner.collect_words([segment([word(.2, .8)])], [(0, .7, "a"), (.5, 1, "b")], 1)
        self.assertIsNone(rows[0]["speaker"])
        self.assertTrue(rows[0]["overlap"])

    def test_one_returning_speaker_keeps_its_recording_local_label(self):
        rows = runner.collect_words([segment([word(.1, .3), word(.8, .9)])],
                                    [(0, .4, "a"), (.7, 1, "a")], 1)
        self.assertEqual([r["speaker"] for r in rows], ["a", "a"])

    def test_diarizer_bounds_cannot_extend_beyond_real_audio(self):
        with self.assertRaises(runner.InvalidSpeechResult):
            runner.collect_words([segment([word()])], [(0, 2, "a")], 1)

    def test_failed_json_write_preserves_existing_result_and_removes_scratch(self):
        self.output.write_text("previous-complete-result")
        with self.assertRaises(ValueError):
            runner.write_result(self.output, [{"start": float("nan")}])
        self.assertEqual(self.output.read_text(), "previous-complete-result")
        self.assertEqual(list(self.root.iterdir()), [self.output])

    def test_cli_preserves_model_probe_and_reports_invalid_batch_separately(self):
        whisper, diarizer = self.root / "whisper", self.root / "diarizer"
        whisper.mkdir(); diarizer.mkdir()
        for name in ["config.json", "model.bin", "tokenizer.json"]:
            (whisper / name).write_text("fixture only")
        (diarizer / "config.yaml").write_text("fixture only")
        with patch.object(runner, "load_models", return_value=(NS(model=NS(is_multilingual=True)), None)) as load:
            self.assertEqual(runner.main(["probe", str(whisper), str(diarizer), "auto"]), 0)
            load.assert_called_once()
        with patch.object(runner, "load_models", side_effect=runner.IncompatibleDecoder):
            self.assertEqual(runner.main(["probe", str(whisper), str(diarizer), "auto"]), 7)
        with patch.object(runner, "transcribe", side_effect=runner.InvalidSpeechResult):
            self.assertEqual(runner.main(["transcribe", str(whisper), str(diarizer), "en", str(self.wav), str(self.output)]), 6)
        self.assertFalse(self.output.exists())


if __name__ == "__main__":
    unittest.main()
