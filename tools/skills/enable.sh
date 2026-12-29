#!/bin/sh
# Add "skills" to the env list in ~/.config/mise/miserc.local.toml.
# Invoked by [tasks."skills:enable"].
set -eu
cfg="${XDG_CONFIG_HOME:-$HOME/.config}/mise/miserc.local.toml"
mkdir -p "$(dirname "$cfg")"
python3 - "$cfg" <<'PY'
import re, sys, pathlib
p = pathlib.Path(sys.argv[1])
text = p.read_text() if p.exists() else ""
m = re.search(r'(?m)^env\s*=\s*\[([^\]]*)\]', text)
if m:
    items = [s.strip().strip("\"'") for s in m.group(1).split(",") if s.strip()]
    if "skills" in items:
        print("skills environment already selected in", p)
    else:
        items.append("skills")
        p.write_text(text[:m.start()] + "env = [" + ", ".join(f'"{i}"' for i in items) + "]" + text[m.end():])
        print('added "skills" to', p)
else:
    sep = "" if not text or text.endswith("\n") else "\n"
    p.write_text(text + sep + 'env = ["skills"]\n')
    print('wrote env = ["skills"] to', p)
PY
