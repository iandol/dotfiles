#!/usr/bin/env python3
# =============================================================================
# openboxKeys — what does this keyboard actually do?
# =============================================================================
# Openbox has no built-in "show my keybindings" action, and its defaults are
# spread through a 700-line rc.xml. This script parses the *live* config and
# presents every <keybind> in a rofi list, so the list cannot drift from the
# file: change rc.xml, press W-F1, see the change.
#
# Usage
#   openboxKeys              # rofi list; Enter replays the selected binding
#   openboxKeys --print      # plain table on stdout
#   openboxKeys --no-exec    # rofi list that only documents (Enter is inert)
#   openboxKeys --file FILE  # parse a specific rc.xml
#
# Installed by `mise bootstrap` to ~/bin/openboxKeys from
# ~/.dotfiles/bin/openboxKeys.py and bound to W-F1 in rc.xml.
#
# Replaying works because the binding is re-sent with xdotool after rofi exits:
# Openbox sees the same chord it would have seen from the keyboard, so the list
# doubles as a launcher for actions you cannot remember.
# =============================================================================
from __future__ import annotations

import html
import os
import subprocess
import sys
import xml.etree.ElementTree as ElementTree

# Execute commands are more readable as intents than as command lines. First
# substring match wins; the command itself is the fallback.
FRIENDLY = [
	("rofi -show combi", "rofi: apps / commands / windows"),
	("rofi -show run", "rofi: run a command"),
	("openboxKeys", "this cheatsheet"),
	("flameshot full", "screenshot: whole screen"),
	("flameshot gui", "screenshot: pick a region"),
	("pactl set-sink-volume @DEFAULT_SINK@ +", "volume up"),
	("pactl set-sink-volume @DEFAULT_SINK@ -", "volume down"),
	("pactl set-sink-mute", "mute speakers"),
	("pactl set-source-mute", "mute microphone"),
	("playerctl play-pause", "play / pause"),
	("playerctl next", "next track"),
	("playerctl previous", "previous track"),
	("brightnessctl set +", "brightness up"),
	("brightnessctl set 10%-", "brightness down"),
	("openbox --exit", "log out (asks first)"),
	("i3lock", "lock screen"),
	("exec kitty", "terminal"),
	("xdg-open", "file manager"),
]

ACTION_NAMES = {
	"Close": "close window",
	"ToggleMaximize": "maximise / restore",
	"ToggleFullscreen": "fullscreen",
	"ToggleDecorations": "titlebar on / off",
	"ToggleShowDesktop": "show desktop",
	"ToggleOmnipresent": "sticky (all desktops)",
	"Move": "move with arrows, Enter to finish",
	"Resize": "resize with arrows, Enter to finish",
	"NextWindow": "next window",
	"PreviousWindow": "previous window",
	"Reconfigure": "reload rc.xml + menu.xml",
	"Restart": "restart Openbox",
	"Exit": "exit the window manager",
}

DIGIT_CORNERS = {"1": "top-left", "2": "top-right", "3": "bottom-left",
	"4": "bottom-right"}


def config_path() -> str:
	explicit = None
	if "--file" in sys.argv:
		index = sys.argv.index("--file")
		if index + 1 < len(sys.argv):
			explicit = sys.argv[index + 1]
	if explicit:
		return os.path.expanduser(explicit)
	base = os.environ.get("XDG_CONFIG_HOME", os.path.expanduser("~/.config"))
	return os.path.join(base, "openbox", "rc.xml")


def local_name(tag: str) -> str:
	"""Strip the {namespace} prefix ElementTree adds."""
	return tag.rsplit("}", 1)[-1]


def text_of(node: ElementTree.Element | None) -> str:
	if node is None:
		return ""
	return (node.text or "").strip()


def desktop_names(root: ElementTree.Element) -> list[str]:
	"""Desktop names in index order from <desktops><names>."""
	for node in root.iter():
		if local_name(node.tag) != "desktops":
			continue
		for child in node:
			if local_name(child.tag) == "names":
				return [text_of(name) for name in child
					if local_name(name.tag) == "name"]
	return []


def desktop_label(value: str, names: list[str]) -> str:
	"""Resolve a desktop index (1-based) to its <names> entry."""
	try:
		index = int(value)
	except ValueError:
		return value
	if 1 <= index <= len(names):
		return names[index - 1]
	return value


def friendly_command(command: str) -> str:
	lower = command.lower()
	for needle, label in FRIENDLY:
		if needle.lower() in lower:
			return label
	# Fall back to the raw command, trimmed so a row stays readable.
	single_line = " ".join(command.split())
	return single_line if len(single_line) <= 64 else single_line[:61] + "…"


def tile_label(action: ElementTree.Element) -> str:
	"""Turn a MoveResizeTo geometry into a zone name."""
	def value(tag: str) -> str:
		return text_of(action.find(tag)).lower()

	x, y, width, height = (value(tag) for tag in ("x", "y", "width", "height"))
	if x == "center" or y == "center":
		return f"centre, {width} x {height}"
	if width == "50%" and height == "100%":
		return "left half" if x in ("0", "0%") else "right half"
	if width == "100%" and height == "50%":
		return "top half" if y in ("0", "0%") else "bottom half"
	if width == "50%" and height == "50%":
		left = x in ("0", "0%")
		top = y in ("0", "0%")
		return f"{'top' if top else 'bottom'}-{'left' if left else 'right'} quarter"
	return f"{width} x {height} at {x},{y}"


def describe_key(key: str) -> str:
	"""Human label for a key, used to name digit-based quarter tiles."""
	base = key.split("-")[-1]
	return DIGIT_CORNERS.get(base, "")


def describe_actions(actions: list[ElementTree.Element], key: str,
		names: list[str] | None = None) -> str:
	names = names or []
	parts: list[str] = []
	for action in actions:
		# The interesting part is the name attribute: <action name="Close"/>.
		name = action.get("name", "") or local_name(action.tag)
		if name == "Unmaximize":
			# Always paired with MoveResizeTo; the tile label covers it.
			continue
		if name == "Execute":
			command = text_of(action.find("command")) or text_of(
				action.find("execute"))
			parts.append(friendly_command(command))
		elif name == "GoToDesktop":
			parts.append(
				f"desktop {desktop_label(text_of(action.find('to')), names)}")
		elif name == "SendToDesktop":
			parts.append(
				"send window to desktop "
				f"{desktop_label(text_of(action.find('to')), names)}")
		elif name == "MoveResizeTo":
			label = tile_label(action)
			# On W-C-1..4 the digit already encodes the corner; prefer that.
			corner = describe_key(key)
			parts.append(f"{corner} quarter" if corner and "quarter" in label else label)
		elif name == "DirectionalCycleWindows":
			parts.append(f"focus {text_of(action.find('direction'))}")
		elif name == "ShowMenu":
			menu = text_of(action.find("menu"))
			labels = {
				"root-menu": "desktop menu",
				"client-menu": "window menu",
				"client-list-combined-menu": "all windows",
			}
			parts.append(labels.get(menu, f"menu {menu}"))
		elif name in ACTION_NAMES:
			parts.append(ACTION_NAMES[name])
		else:
			parts.append(name)
	return " + ".join(part for part in parts if part)


def collect(keymap: ElementTree.Element,
		names: list[str] | None = None) -> list[tuple[str, str]]:
	bindings: list[tuple[str, str]] = []
	for keybind in keymap:
		if local_name(keybind.tag) != "keybind":
			continue
		key = keybind.get("key", "").strip()
		if not key:
			continue

		actions = [child for child in keybind
			if local_name(child.tag) == "action"]
		bindings.append((key, describe_actions(actions, key, names)))
	return bindings


def strip_namespaces(root: ElementTree.Element) -> None:
	"""Drop the {http://openbox.org/...} prefix so find('to') works.

	ElementTree keeps the default namespace of <openbox_config> in every tag,
	which makes child lookups fail unless each call repeats the URI.
	"""
	for element in root.iter():
		element.tag = local_name(element.tag)


def load_bindings(path: str) -> list[tuple[str, str]]:
	try:
		tree = ElementTree.parse(path)
	except (OSError, ElementTree.ParseError) as error:
		raise SystemExit(f"openboxKeys: cannot read {path}: {error}")
	root = tree.getroot()
	strip_namespaces(root)
	names = desktop_names(root)
	for node in root.iter():
		if local_name(node.tag) == "keyboard":
			bindings = collect(node, names)
			if bindings:
				return bindings
	raise SystemExit(f"openboxKeys: no <keyboard> bindings in {path}")


def xdotool_chord(key: str) -> str:
	"""Convert Openbox key syntax (W-C-1) to xdotool syntax (super+ctrl+1)."""
	names = {"W": "super", "A": "alt", "C": "ctrl", "S": "shift", "M": "meta"}
	pieces = key.split("-")
	modifiers = [names.get(piece, piece.lower()) for piece in pieces[:-1]]
	return "+".join(modifiers + [pieces[-1]])


def rofi_rows(bindings: list[tuple[str, str]]) -> bytes:
	rows: list[str] = []
	for key, description in bindings:
		key_markup = (
			f"<span size='large' weight='heavy'>{html.escape(key)}</span>")
		description_markup = f"\t{html.escape(description)}"
		rows.append(f"{key_markup}\n{description_markup}\0")
	return "".join(rows).encode("utf-8")


def print_table(bindings: list[tuple[str, str]]) -> None:
	width = max(len(key) for key, _ in bindings) + 2
	for key, description in bindings:
		print(f"{key:<{width}}{description}")


def choose(bindings: list[tuple[str, str]]) -> int:
	try:
		process = subprocess.Popen(
			["rofi", "-dmenu", "-i", "-p", "keybindings", "-sep", r"\0",
				"-eh", "2", "-markup-rows", "-no-custom", "-format", "i"],
			stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=sys.stderr)
	except OSError as error:
		raise SystemExit(f"openboxKeys: cannot start rofi: {error}")
	stdout, _ = process.communicate(rofi_rows(bindings))
	if process.returncode != 0:
		return -1
	selected = stdout.decode("utf-8").strip()
	return int(selected) if selected.isdigit() else -1


def main() -> int:
	bindings = load_bindings(config_path())
	if not bindings:
		raise SystemExit("openboxKeys: no bindings found")
	if "--print" in sys.argv:
		print_table(bindings)
		return 0

	index = choose(bindings)
	if index < 0 or index >= len(bindings):
		return 0
	key, description = bindings[index]
	if "--no-exec" in sys.argv:
		print(f"{key}\t{description}")
		return 0
	try:
		subprocess.run(["xdotool", "key", "--clearmodifiers",
			xdotool_chord(key)], check=False)
	except OSError as error:
		raise SystemExit(f"openboxKeys: cannot run xdotool: {error}")
	return 0


if __name__ == "__main__":
	sys.exit(main())
