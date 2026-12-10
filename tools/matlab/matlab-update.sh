#!/bin/sh
# Scheduler entrypoint shared by systemd (Linux) and launchd (macOS).
set -eu

mise_bin=$(command -v mise 2>/dev/null || true)
if [ -z "$mise_bin" ]; then
  for candidate in "$HOME/.local/bin/mise" /opt/homebrew/bin/mise /usr/local/bin/mise; do
    if [ -x "$candidate" ]; then
      mise_bin=$candidate
      break
    fi
  done
fi
if [ -z "$mise_bin" ]; then
  echo "matlab-update: mise not found" >&2
  exit 127
fi

exec "$mise_bin" run matlab-update
