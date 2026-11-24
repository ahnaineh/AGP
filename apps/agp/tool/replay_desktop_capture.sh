#!/usr/bin/env bash
set -euo pipefail

if (( $# != 2 )); then
  echo "Usage: bash replay_desktop_capture.sh APP_BINARY NEW_OUTPUT_DIRECTORY" >&2
  exit 2
fi

tool_dir=$(cd -- "$(dirname -- "$0")" && pwd)
binary=$(realpath -e -- "$1")
mkdir -- "$2"
output=$(realpath -- "$2")
runtime=$(mktemp -d /tmp/agp-capture.XXXXXXXX)
trap 'python3 -c "import shutil, sys; shutil.rmtree(sys.argv[1])" "$runtime"' EXIT
mkdir "$runtime"/{home,tmp,state,data,config,cache}

env -i PATH=/usr/bin:/bin LANG=C.UTF-8 HOME="$runtime/home" TMPDIR="$runtime/tmp" \
  XDG_STATE_HOME="$runtime/state" XDG_RUNTIME_DIR="$runtime" \
  AGP_PRIVATE_CAPTURE_CHECK="$runtime" LP_NUM_THREADS=2 MESA_SHADER_CACHE_DISABLE=true \
  PYTHONDONTWRITEBYTECODE=1 \
  xvfb-run -a -s "-screen 0 1600x900x24" dbus-run-session -- \
  /usr/bin/python3 "$tool_dir/verify_desktop_capture.py" "$binary" "$output" "$runtime"

/usr/bin/python3 "$tool_dir/audit_desktop_capture.py" "$output" > "$output/signal-audit.json"
