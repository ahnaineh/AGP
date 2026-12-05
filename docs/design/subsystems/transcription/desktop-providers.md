# Desktop transcription

The desktop recording and transcription controls work on both Linux and Windows.
On Windows, AGP records the default microphone and default-output system audio
through the native WASAPI runner and uses the same Settings and Meetings
transcription controls as Linux. See [Windows meeting capture](../capture/windows.md),
the [Windows validation evidence](../../../../eval/speech/results/windows-audio-chain-2026-11-25.md),
and the [pinned Windows speech runtime](../../../../eval/speech/requirements-local-speech-windows.txt).

The local runner validates complete mono PCM16 input and bounds every word and speaker interval against the decoded audio. Invalid or unlocated speech prevents result publication; word times are not clamped to make a run pass. Exact zero-valued PCM produces an empty result without invoking either model. This is not a low-volume threshold, a general noise detector, or proof that physical capture worked. Existing saved transcripts are not automatically reprocessed by this guard.

Whisper alignment can place a word at a point with identical start and end times. If any word in a segment has collapsed alignment, AGP preserves all of that segment's decoded words as one text unit using the decoder's existing, positive segment interval. The JSON unit is marked `timing: segment`, and its speaker is unknown. Normal units are marked `timing: word`. This does not manufacture individual word durations or establish that the text is accurate. Every original word must still have finite, ordered bounds inside the source and that segment. A fallback crossing a packed capture discontinuity is rejected before publication; the host supplies those boundaries to the Python runner. Source mapping and citations therefore do not silently clip a coarse unit across missing audio.

Use compatible Python dependencies during provisioning. Faster Whisper 1.2.1 calls PyAV with `metadata_errors`, which PyAV 19 rejects. The local probe now checks that decoder call before loading the models. The [tested ASR constraints](../../../../eval/speech/requirements-local-asr.txt) use PyAV 16.0.1; they do not install pyannote.audio, torch or Community-1 weights. The [ICSI pilot](../../../../eval/speech/results/icsi-pilot-2026-11-25.md) records complete meeting ASR and the alignment fix. [Earlier measurements](../../../../eval/speech/results/local-runner-followup.md) remain historical evidence; neither report grades real speaker accuracy.

In **Settings → Transcription**, validate a provider and select a model and language. **Meetings → Transcribe** processes a selected saved recording. For a cloud provider, the manual action asks before uploading audio. Automatic saved-audio processing and live streaming are explicit choices for the current AGP session. Recording defaults to local WAVs and manual dispatch. Chat connections use their own Settings page and credential slots.

| Provider | Saved audio | Live | Arabic and English in the same recording |
| --- | --- | --- | --- |
| Speechmatics | Standard or Enhanced, speaker diarization | Standard or Enhanced, speaker diarization | Enhanced with the Arabic + English pack |
| Deepgram | Nova-3, diarizer v2 | Nova-3, diarizer v1 | Nova-3 multilingual with Arabic and English hints |
| On this computer | Multilingual Faster Whisper with pyannote Community-1 | | Detects the language or uses the selected language. It has no Arabic–English mode in AGP. |

Use the masked field for a transcription API key. A session-only key stays in process memory. A remembered key resides in the Linux Secret Service and needs validation after restart. If the keyring is locked, unlock it or use an explicitly entered session-only key. Use **Forget key** to remove a remembered credential.

For local processing, provide the absolute path to a Python interpreter with Faster Whisper and pyannote.audio 4 installed, a complete multilingual CTranslate2 Whisper model directory (including the tokenizer), and the downloaded Community-1 directory (including its configuration and weights). Provision these before opening AGP. Community-1 requires accepting the model's access conditions during provisioning. AGP probes both models and runs CPU inference entirely on those paths in offline mode. [Faster Whisper local model instructions](https://github.com/SYSTRAN/faster-whisper#model-conversion), [Community-1 offline instructions](https://huggingface.co/pyannote/speaker-diarization-community-1#offline-use)

Capture produces separate audio routes. Each route supplies one mono stream to the selected provider, with a stereo source recorded as a stereo WAV and downmixed for inference. Rollover WAVs within a route and capture epoch are submitted together in batch. Anonymous labels are scoped to that track and epoch, with a separate scope after a live reconnect. They do not establish a person's identity. Community-1's simultaneous-speaker intervals can mark overlapping words; whether a cloud engine can attribute overlapping speech depends on its results. Unattributed words appear as unknown.

## Existing transcripts and model changes

Changing the selected model or language does not currently upgrade an already
saved recording. In [the batch path](../../../../apps/agp/lib/desktop_speech_run.dart#L246),
the decoder identity contains the provider name, while the saved-window
fingerprint contains finalized media metadata, hashes and frame counts. It does
not contain the model or language. A matching saved window returns before
another transcription runs. A different provider/mode is rejected by the
existing recording contract.

Required follow-up is an explicit reprocessing operation with non-secret model,
language, diarizer and runner provenance. Define transcript revision selection,
preserve old cited revisions, and review anonymous speaker mappings when outputs
change. Verify both identical-configuration replay and a deliberate model change.
This is proposed work. The real-model comparison uses fresh temporary workspaces
so an earlier saved transcript cannot stand in for the selected candidate.

## Live transcription

Live interim results appear in recording controls. A clean stop drains final results into searchable transcript passages with capture route, timing and speaker evidence. A stream interruption leaves the local recording running. AGP tries to reconnect, and an interrupted live transcript stays out of the archive so an explicitly authorized saved-audio run can cover the recording without duplicate passages.

[Speechmatics batch](https://docs.speechmatics.com/api-ref/batch/create-a-new-job) · [Speechmatics realtime](https://docs.speechmatics.com/api-ref/realtime-transcription-websocket) · [Language packs](https://docs.speechmatics.com/speech-to-text/languages) · [Deepgram diarization](https://developers.deepgram.com/docs/diarization) · [Nova-3 language prompting](https://developers.deepgram.com/docs/nova-3-language-prompting)
