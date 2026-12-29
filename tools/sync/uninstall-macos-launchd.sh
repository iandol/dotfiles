#!/usr/bin/env bash
set -Eeuo pipefail
plist="$HOME/Library/LaunchAgents/sync-to-ubuntu.plist"
launchctl bootout "gui/$(id -u)/org.ian.sync-to-ubuntu" 2>/dev/null || launchctl bootout "gui/$(id -u)" "$plist" 2>/dev/null || true
rm -f "$plist"
echo "Removed macOS LaunchAgent. Script left in $HOME/bin for safety."
