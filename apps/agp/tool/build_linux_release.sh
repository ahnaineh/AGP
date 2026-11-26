#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
flutter build linux --release \
  --dart-define="AGP_GOOGLE_DESKTOP_CLIENT_ID=${AGP_GOOGLE_DESKTOP_CLIENT_ID:-}" \
  --dart-define="AGP_SLACK_DESKTOP_CLIENT_ID=${AGP_SLACK_DESKTOP_CLIENT_ID:-}" \
  --dart-define="AGP_GOOGLE_DESKTOP_WRITE=${AGP_GOOGLE_DESKTOP_WRITE:-false}" \
  --dart-define="AGP_SLACK_DESKTOP_WRITE=${AGP_SLACK_DESKTOP_WRITE:-false}" \
  "$@"
