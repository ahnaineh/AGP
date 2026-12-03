# Heads Up calendar eval (live)

`calendar_cases.json` holds short turn sets with the `calendar_event` arguments Heads Up should produce. The meeting is on Monday 30 November 2026 and the user is in `Asia/Beirut`. It includes the four review cases, Arabic and French deadlines, a date-only deadline and a no-deadline control.

The runner sends each turn as its own batch through the real Heads Up prompt, host validation and storage. It then compares the stored arguments with the expected ones. A case passes when every expected event matches on start, time zone and, if given, a title word. Any other calendar event must be listed under `allow`.

```sh
cd apps/agp
OPENROUTER_API_KEY=... HEADS_UP_EVAL_MODEL=<openrouter model id> \
HEADS_UP_EVAL_UPSTREAM=<provider pin, e.g. openai> \
HEADS_UP_EVAL_SPEND_CAP=0.50 \
flutter test tool/heads_up_calendar_eval_test.dart
```

The runner stops sending requests once the provider-reported cost reaches the spend cap. A response without a reported cost counts as `HEADS_UP_EVAL_UNKNOWN_COST` (default 0.02 USD). The report goes to `HEADS_UP_EVAL_OUTPUT`, which defaults to `apps/agp/build/heads_up_eval.json`. `HEADS_UP_EVAL_UPSTREAM` is the OpenRouter provider pin that the app requires for every OpenRouter route. Without a key, model or upstream the test is skipped. A failed provider request or the spend cap fails that case and the test; it never counts as a quiet result.
