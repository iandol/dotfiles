#!/bin/sh

# Some events send additional information specific to the event in the $INFO
# variable. E.g. the front_app_switched event sends the name of the newly
# focused application in the $INFO variable:
# https://felixkratz.github.io/SketchyBar/config/events#events-and-scripting

if [ "$SENDER" = "front_app_switched" ]; then
	PLUGIN_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
	LUA=/opt/homebrew/bin/lua
	[ -x "$LUA" ] || LUA=$(command -v lua)

	icon='❧'
	if [ -n "$LUA" ]; then
		icon=$("$LUA" "$PLUGIN_DIR/app_icon.lua" "$INFO" 2>/dev/null)
		[ -n "$icon" ] || icon='❧'
	fi

	# The app font has no fleuron (U+2767), so the fallback uses the same icon
	# font as the chevron item, where CoreText's fallback already renders it.
	font="sketchybar-app-font:Regular:16.0"
	[ "$icon" = '❧' ] && font="Symbols Nerd Font:Regular:16.0"

	sketchybar --set "$NAME" label="$INFO" icon="$icon" icon.font="$font"
fi
