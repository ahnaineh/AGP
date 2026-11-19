#!/usr/bin/env bash
set -euo pipefail
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../../.." && pwd)
if [[ $# -ne 1 ]]; then
  echo 'Usage: bash transport_loopback.sh PATH_TO_HISTORICAL_GUARD' >&2
  exit 2
fi
expected=ee467cb53087fd3aff06bacdb8923b7dbc19575db6aff2d6fc0f16a4e57674ff
if [[ $(sha256sum < "$1" | cut -d' ' -f1) != "$expected" ]]; then
  echo 'The historical guard does not match the frozen SHA-256.' >&2
  exit 1
fi
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
cp -- "$1" "$fixture/historical_guard.dart"
cp -- "$repo/eval/chronology/seeded_followup/transport_loopback.dart" "$fixture/transport_loopback.dart"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=AGP-Loopback \
  -addext 'subjectAltName=IP:127.0.0.1' \
  -keyout "$fixture/key.pem" -out "$fixture/cert.pem" 2>/dev/null
cat > "$fixture/main.dart" <<'DART'
import 'historical_guard.dart';
import 'transport_loopback.dart';

Future<void> main(List<String> args) => runLoopback(
  args.single,
  (root, sentinel, reserve) => Guard(root, sentinel, reserve)..begin('loopback', 8),
);
DART
dart --packages="$repo/packages/agp_agent/.dart_tool/package_config.json" \
  "$fixture/main.dart" "$fixture"
