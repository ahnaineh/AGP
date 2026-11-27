#!/usr/bin/env bash
set -euo pipefail
# Run from the extracted bundle. Retain the established desktop/application ID.
bundle_dir=$(cd -- "$(dirname -- "$0")" && pwd)
if [[ ! -x "$bundle_dir/agp" || ! -f "$bundle_dir/data/icons/org.agp.notebook.png" ]]; then
  echo 'Run this installer from a complete Yari Linux release bundle.' >&2
  exit 1
fi
data_home=${XDG_DATA_HOME:-"$HOME/.local/share"}
mkdir -p "$data_home/applications" "$data_home/icons/hicolor/256x256/apps"
cp -- "$bundle_dir/data/icons/org.agp.notebook.png" \
  "$data_home/icons/hicolor/256x256/apps/org.agp.notebook.png"
# Desktop Entry quoting differs from shell quoting; escape reserved characters.
escaped=${bundle_dir//\\/\\\\}
escaped=${escaped//\"/\\\"}
escaped=${escaped//\$/\\\$}
escaped=${escaped//\`/\\\`}
escaped=${escaped//%/%%}
{
  printf '%s\n' '[Desktop Entry]' 'Type=Application' 'Name=Yari'
  printf 'Exec="%s/agp"\n' "$escaped"
  printf '%s\n' 'Icon=org.agp.notebook' 'Terminal=false' \
    'StartupWMClass=org.agp.notebook' 'Categories=Office;Utility;' \
    'Comment=Your meeting transcripts and cited answers'
} > "$data_home/applications/org.agp.notebook.desktop"
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$data_home/applications" || true
fi
if command -v gtk-update-icon-cache >/dev/null 2>&1; then
  gtk-update-icon-cache -f -t "$data_home/icons/hicolor" >/dev/null 2>&1 || true
fi
echo 'Yari is available in your application launcher.'
