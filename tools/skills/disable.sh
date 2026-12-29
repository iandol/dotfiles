#!/bin/sh
# Remove "skills" from the env list in ~/.config/mise/miserc.local.toml.
# Invoked by [tasks."skills:disable"].
set -eu
cfg="${XDG_CONFIG_HOME:-$HOME/.config}/mise/miserc.local.toml"
python3 - "$cfg" <<'PY'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
if not p.exists():
    print("no", p, "- skills environment not selected")
    raise SystemExit(0)
text = p.read_text()
m = re.search(r'(?m)^env\s*=\s*\[([^\]]*)\]', text)
if not m:
    print("skills environment not selected in", p)
    raise SystemExit(0)
items = [s.strip().strip("\"'") for s in m.group(1).split(",") if s.strip()]
if "skills" not in items:
    print("skills environment not selected in", p)
    raise SystemExit(0)
items.remove("skills")
line = "env = [" + ", ".join(f'"{i}"' for i in items) + "]" if items else "env = []"
p.write_text(text[:m.start()] + line + text[m.end():])
print('removed "skills" from', p)
print("hint: run 'mise skills sync --global --prune' to remove the skill links from ~/.agents/skills")
PY
