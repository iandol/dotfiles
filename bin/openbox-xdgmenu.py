#!/usr/bin/env python3
# =============================================================================
# openbox-xdgmenu — Openbox pipe menu built from the installed .desktop files
# =============================================================================
# Openbox supports "pipe menus": a <menu execute="CMD"> in menu.xml makes
# Openbox run CMD and read menu XML from its stdout. This script reads the
# freedesktop .desktop files, groups them by category and prints the result, so
# the Applications submenu always matches what is actually installed — no menu
# file to maintain, unlike openbox's own static menu.
#
# Usage
#   openbox-xdgmenu                 # print the pipe-menu XML (what Openbox does)
#   openbox-xdgmenu --no-cache      # ignore/refresh the cached XML
#   openbox-xdgmenu --list          # plain-text dump, for debugging
#
# Installed by `mise bootstrap` to ~/bin/openbox-xdgmenu from
# ~/.dotfiles/bin/openbox-xdgmenu.py; menu.xml calls it as `openbox-xdgmenu`.
#
# Decisions
#   * Localised Name[xx] wins over Name when the locale is set.
#   * Hidden=true and NoDisplay=true are skipped, as is a missing TryExec.
#   * OnlyShowIn is ignored on purpose: it marks desktop integration, not
#     availability, and honouring it hides most of a normal installation.
#     NotShowIn is honoured when it names OPENBOX.
#   * A user copy in ~/.local/share/applications shadows the system copy of
#     the same file name, matching the XDG spec.
# =============================================================================
from __future__ import annotations

import configparser
import locale
import os
import re
import shlex
import shutil
import sys
from xml.sax.saxutils import escape, quoteattr

# Menu order and the freedesktop main categories that feed each group. The
# first entry whose category appears in the .desktop file wins, so specific
# groups are listed before Utilities.
GROUP_ORDER = [
	("internet", "Internet", ("Network",)),
	("development", "Development", ("Development", "IDE", "Debugger")),
	("office", "Office", ("Office",)),
	("graphics", "Graphics", ("Graphics", "Photography")),
	("av", "Audio & Video", ("AudioVideo", "Audio", "Video")),
	("science", "Science", ("Science", "Math", "Engineering")),
	("education", "Education", ("Education",)),
	("utilities", "Utilities", ("Utility",)),
	("games", "Games", ("Game",)),
	("system", "System", ("System", "Settings", "PackageManager")),
]
OTHER_GROUP = ("other", "Other", ())

# Field codes are %f %F %u %U %d %D %n %N %i %c %k %v %m; drop them all.
FIELD_CODE = re.compile(r"%[fFuUdDnNickvm]")

CACHE_NAME = "openbox-xdgmenu.xml"


def data_dirs() -> list[str]:
	"""Return applications/ directories, highest priority first (XDG spec)."""
	dirs = [
		os.path.join(os.environ.get("XDG_DATA_HOME",
			os.path.expanduser("~/.local/share")), "applications"),
	]
	for base in os.environ.get(
			"XDG_DATA_DIRS", "/usr/local/share:/usr/share").split(":"):
		if base:
			dirs.append(os.path.join(base, "applications"))
	return [d for d in dirs if os.path.isdir(d)]


def desktop_files() -> dict[str, str]:
	"""Map desktop-file-id -> path, user copies shadowing system copies."""
	found: dict[str, str] = {}
	for directory in data_dirs():
		try:
			names = sorted(os.listdir(directory))
		except OSError:
			continue
		for name in names:
			if name.endswith(".desktop"):
				found.setdefault(name, os.path.join(directory, name))
	return found


def localised(parser: configparser.ConfigParser, key: str) -> str:
	"""Prefer Name[xx_YY], then Name[xx], then Name."""
	lang = locale.getlocale()[0] or os.environ.get("LANG", "")
	base = lang.split(".")[0]
	for candidate in (f"{key}[{base}]", f"{key}[{base.split('_')[0]}]", key):
		if parser.has_option("Desktop Entry", candidate):
			value = parser.get("Desktop Entry", candidate).strip()
			if value:
				return value
	return ""


def terminal_prefix() -> str:
	"""Command prefix for Terminal=true entries, honouring $TERMINAL."""
	term = os.environ.get("TERMINAL") or ""
	if not term:
		for candidate in ("kitty", "alacritty", "ghostty", "foot", "xterm"):
			if shutil.which(candidate):
				term = candidate
				break
	if not term:
		return ""
	# kitty takes the program directly after `--`; the others use -e.
	name = os.path.basename(term)
	rest = term.split()[1:]
	if name == "kitty":
		return " ".join([name, *rest, "--"])
	return " ".join([name, *rest, "-e"])


def launch_command(path: str, exec_line: str, label: str) -> str:
	"""Build the <execute> command for one Exec line.

	Most entries are a plain argv, which we pass through (minus field codes).
	Two families cannot be reproduced that way and are handed to gtk-launch,
	which is GIO's own .desktop launcher and expands them correctly:

	  * flatpak placeholders (`@@`, `@@u`, `@@f`) — flatpak's own syntax, not
	    freedesktop's, and meaningless without a file argument;
	  * shell logic in Exec (`bash -c "$(dirname ...)"`, as Zotero ships).

	gtk-launch does not honour Terminal=true, so terminal entries always take
	the direct route.
	"""
	if "@@" in exec_line or "$(" in exec_line:
		launcher = shutil.which("gtk-launch")
		if launcher:
			return f"{launcher} {shlex.quote(os.path.basename(path))}"
	command = exec_line.replace("%k", path).replace("%c", label)
	command = FIELD_CODE.sub("", command)
	command = re.sub(r"\s*@@[uUfF]?(?=\s|$)", "", command)
	return re.sub(r"\s+", " ", command).strip()


def build_entry(path: str) -> tuple[str, str, str] | None:
	"""Return (label, execute-command, icon) for one .desktop file."""
	parser = configparser.ConfigParser(interpolation=None, strict=False)
	try:
		# .desktop files are UTF-8 and may repeat keys; keep parsing lenient.
		with open(path, encoding="utf-8", errors="replace") as handle:
			parser.read_file(handle, source=path)
	except (OSError, configparser.Error):
		return None
	if not parser.has_section("Desktop Entry"):
		return None
	section = parser["Desktop Entry"]

	if section.get("Type", "Application") != "Application":
		return None
	for flag in ("Hidden", "NoDisplay"):
		if section.get(flag, "false").strip().lower() == "true":
			return None
	not_show_in = [x for x in section.get("NotShowIn", "").split(";") if x]
	if "OPENBOX" in not_show_in:
		return None
	try_exec = section.get("TryExec", "").strip()
	if try_exec:
		executable = try_exec if os.path.isabs(try_exec) else shutil.which(try_exec)
		if not executable or not os.access(executable, os.X_OK):
			return None

	exec_line = section.get("Exec", "").strip()
	if not exec_line:
		return None
	label = localised(parser, "Name") or os.path.basename(path)
	command = launch_command(path, exec_line, label)
	if not command:
		return None
	if section.get("Terminal", "false").strip().lower() == "true":
		prefix = terminal_prefix()
		if not prefix:
			return None
		command = f"{prefix} {command}"

	icon = section.get("Icon", "").strip()
	return label, command, icon


def group_for(categories: str) -> tuple[str, str]:
	"""Pick (id, label) for a ';'-separated Categories list."""
	tokens = {x for x in categories.split(";") if x}
	for group_id, label, keys in GROUP_ORDER:
		if tokens.intersection(keys):
			return group_id, label
	return OTHER_GROUP[0], OTHER_GROUP[1]


def read_categories(path: str) -> str:
	parser = configparser.ConfigParser(interpolation=None, strict=False)
	try:
		with open(path, encoding="utf-8", errors="replace") as handle:
			parser.read_file(handle, source=path)
	except (OSError, configparser.Error):
		return ""
	return parser.get("Desktop Entry", "Categories", fallback="")


def build_menu() -> str:
	groups: dict[str, list[tuple[str, str, str]]] = {}
	seen: set[tuple[str, str]] = set()
	labels: dict[str, str] = {gid: label for gid, label, _ in GROUP_ORDER}
	labels[OTHER_GROUP[0]] = OTHER_GROUP[1]

	for path in desktop_files().values():
		entry = build_entry(path)
		if not entry:
			continue
		label, command, icon = entry
		# Several .desktop files can describe the same program (NoMachine
		# ships one per DE). Keep the first and drop exact repeats.
		if (label, command) in seen:
			continue
		seen.add((label, command))
		group_id, group_label = group_for(read_categories(path))
		labels[group_id] = group_label
		groups.setdefault(group_id, []).append((label, command, icon))

	lines = ['<openbox_pipe_menu>']
	for group_id, label, _ in GROUP_ORDER + [OTHER_GROUP]:
		items = groups.get(group_id)
		if not items:
			continue
		lines.append(f'  <menu id="{group_id}" label={quoteattr(label)}>')
		for item_label, command, icon in sorted(
				items, key=lambda item: item[0].casefold()):
			icon_xml = f"\n      <icon>{escape(icon)}</icon>" if icon else ""
			lines.append(
				f"    <item label={quoteattr(item_label)}>{icon_xml}\n"
				f"      <action name=\"Execute\">\n"
				f"        <execute>{escape(command)}</execute>\n"
				f"      </action>\n"
				f"    </item>")
		lines.append("  </menu>")
	lines.append("</openbox_pipe_menu>")
	return "\n".join(lines) + "\n"


def cache_path() -> str:
	base = os.environ.get("XDG_CACHE_HOME", os.path.expanduser("~/.cache"))
	return os.path.join(base, CACHE_NAME)


def stamp() -> str:
	"""Cheap fingerprint of the applications directories (mtime + size)."""
	parts = []
	for directory in data_dirs():
		try:
			info = os.stat(directory)
			parts.append(f"{directory}:{info.st_mtime_ns}:{info.st_size}")
		except OSError:
			continue
	return "|".join(parts)


def main() -> int:
	listing = "--list" in sys.argv
	use_cache = "--no-cache" not in sys.argv and not listing
	target = cache_path()
	key = stamp()

	if use_cache:
		try:
			with open(target, encoding="utf-8") as handle:
				cached_key = handle.readline().strip()
				body = handle.read()
			if cached_key == key and body.strip():
				sys.stdout.write(body)
				return 0
		except OSError:
			pass

	xml = build_menu()
	if listing:
		import xml.etree.ElementTree as ElementTree
		root = ElementTree.fromstring(xml)
		for menu in root:
			print(menu.get("label"))
			for item in menu:
				execute = item.find("./action/execute")
				print(f"  {item.get('label'):30s} {execute.text if execute is not None else ''}")
		return 0

	if use_cache:
		try:
			os.makedirs(os.path.dirname(target), exist_ok=True)
			tmp = f"{target}.{os.getpid()}"
			with open(tmp, "w", encoding="utf-8") as handle:
				handle.write(key + "\n" + xml)
			os.replace(tmp, target)
		except OSError:
			pass

	sys.stdout.write(xml)
	return 0


if __name__ == "__main__":
	sys.exit(main())
