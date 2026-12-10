#!/bin/sh
# Install the MATLAB update schedule: systemd user timer on Linux,
# launchd LaunchAgent on macOS.
set -eu

dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
chmod +x "$dir/matlab-update.sh"

case "$(uname -s)" in
Linux)
  unit_dir="$HOME/.config/systemd/user"
  mkdir -p "$unit_dir"
  ln -sf "$dir/matlab-update.service" "$unit_dir/matlab-update.service"
  ln -sf "$dir/matlab-update.timer" "$unit_dir/matlab-update.timer"
  systemctl --user daemon-reload
  systemctl --user enable --now matlab-update.timer
  systemctl --user list-timers matlab-update.timer --no-pager
  ;;
Darwin)
  mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
  plist_src="$dir/org.ian.matlab-update.plist"
  plist_dst="$HOME/Library/LaunchAgents/org.ian.matlab-update.plist"
  if command -v plutil >/dev/null 2>&1; then
    plutil -lint "$plist_src"
  fi
  ln -sf "$plist_src" "$plist_dst"
  launchctl bootout "gui/$(id -u)" "$plist_dst" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$plist_dst"
  launchctl enable "gui/$(id -u)/org.ian.matlab-update"
  echo "Installed macOS LaunchAgent: $plist_dst"
  echo "Runs Sundays at 03:00; log: $HOME/Library/Logs/matlab-update.log"
  ;;
*)
  echo "unsupported OS: $(uname -s)" >&2
  exit 1
  ;;
esac
