#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
# Refuse malformed values without echoing provisioning input.
google_id=${AGP_GOOGLE_DESKTOP_CLIENT_ID:-}
slack_id=${AGP_SLACK_DESKTOP_CLIENT_ID:-}
if [[ -n "$google_id" && ! "$google_id" =~ ^[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com$ ]]; then
  echo 'Expected a public Google Desktop OAuth client ID.' >&2
  exit 2
fi
if [[ -n "$slack_id" && ! "$slack_id" =~ ^[0-9]+\.[0-9]+$ ]]; then
  echo 'Expected a public Slack OAuth client ID.' >&2
  exit 2
fi
flutter build linux --release \
  --dart-define="AGP_GOOGLE_DESKTOP_CLIENT_ID=${AGP_GOOGLE_DESKTOP_CLIENT_ID:-}" \
  --dart-define="AGP_SLACK_DESKTOP_CLIENT_ID=${AGP_SLACK_DESKTOP_CLIENT_ID:-}" \
  --dart-define="AGP_GOOGLE_DESKTOP_CLIENT_SECRET=${AGP_GOOGLE_DESKTOP_CLIENT_SECRET:-}" \
  --dart-define="AGP_GOOGLE_DESKTOP_WRITE=${AGP_GOOGLE_DESKTOP_WRITE:-false}" \
  --dart-define="AGP_SLACK_DESKTOP_WRITE=${AGP_SLACK_DESKTOP_WRITE:-false}" \
  "$@"
