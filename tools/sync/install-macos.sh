#!/usr/bin/env bash
set -Eeuo pipefail
SCRIPT_DIR=$( cd -- "$( dirname -- "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )

mkdir -p "$HOME/bin" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/folder-sync"
ln -sfv "$SCRIPT_DIR/sync-to-ubuntu.sh" "$HOME/bin"
chmod +x "$HOME/bin/sync-to-ubuntu.sh"

plist_src="$SCRIPT_DIR/sync-to-ubuntu.plist"
plist_dst="$HOME/Library/LaunchAgents/sync-to-ubuntu.plist"
ln -sfv "$plist_src" "$plist_dst"

# Replace /Users/ian with the current home directory if needed.
# perl -0pi -e 's#/Users/ian#$ENV{HOME}#g' "$plist_dst"

launchctl bootout "gui/$(id -u)" "$plist_dst" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$plist_dst"
launchctl enable "gui/$(id -u)/org.ian.sync-to-ubuntu"
launchctl kickstart -k "gui/$(id -u)/org.ian.sync-to-ubuntu"

echo "Installed macOS LaunchAgent: $plist_dst"
echo "Edit $HOME/bin/sync-to-ubuntu.sh to set REMOTE_HOST, REMOTE_USER, SRC, DEST."
echo "View logs: tail -f $HOME/Library/Logs/folder-sync/sync-to-ubuntu.out.log"
