#!/bin/sh
# Remove the MATLAB update schedule installed by install-scheduler.sh.
set -eu

case "$(uname -s)" in
Linux)
  systemctl --user disable --now matlab-update.timer 2>/dev/null || true
  rm -f "$HOME/.config/systemd/user/matlab-update.service" \
    "$HOME/.config/systemd/user/matlab-update.timer"
  systemctl --user daemon-reload
  echo "Removed systemd user timer matlab-update.timer"
  ;;
Darwin)
  plist="$HOME/Library/LaunchAgents/org.ian.matlab-update.plist"
  launchctl bootout "gui/$(id -u)" "$plist" 2>/dev/null || true
  rm -f "$plist"
  echo "Removed macOS LaunchAgent org.ian.matlab-update"
  ;;
*)
  echo "unsupported OS: $(uname -s)" >&2
  exit 1
  ;;
esac
