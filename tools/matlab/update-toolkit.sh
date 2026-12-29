#!/bin/sh
# Update the MATLAB MCP server and toolkit skills to the latest releases.
# Invoked by [tasks."matlab:update"]; also run weekly by the scheduler
# (tools/matlab/matlab-update.sh -> mise run matlab:update).
set -eu
# `mise run` does not guarantee mise itself is on PATH (macOS launchd/ssh).
# Append, don't prepend: mise's tool shims must stay first or a stale
# /usr/local/bin/matlab-mcp-server shadows the configured version.
PATH="$PATH:$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin"
export PATH
bundle="$HOME/.dotfiles/package-managers/mise.skills.toml"
catalog="$HOME/.local/share/matlab-agentic/toolkit/tools-catalog/matlab-core"
[ -f "$bundle" ] || { echo "missing $bundle" >&2; exit 1; }
mise config ls 2>/dev/null | grep -q 'config\.skills\.toml' || {
  echo "skills config environment is not selected on this host; nothing to update."
  exit 0
}

# `mise latest` honours minimum_release_age; git tags are the no-auth fallback.
mcp_latest=$(mise latest github:matlab/matlab-mcp-server 2>/dev/null || true)
if [ -z "$mcp_latest" ]; then
  mcp_latest=$(git ls-remote --tags --refs https://github.com/matlab/matlab-mcp-server.git 'v*' 2>/dev/null \
    | awk '{ sub("refs/tags/v", "", $2); print $2 }' \
    | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' \
    | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
fi
skill_ref=$(git ls-remote --tags --refs https://github.com/matlab/matlab-agentic-toolkit.git 'MATK-*' 2>/dev/null \
  | awk '{ sub("refs/tags/", "", $2); print $2 }' \
  | sort | tail -1)

mcp_cur=$(python3 - "$bundle" <<'PY'
import re, sys
m = re.search(r'"github:matlab/matlab-mcp-server"\s*=\s*\{[^\n]*?version\s*=\s*"([^"]+)"', open(sys.argv[1]).read())
print(m.group(1) if m else "")
PY
)
skill_cur=$(python3 - "$bundle" <<'PY'
import re, sys
refs = sorted(set(re.findall(r'(?m)^ref = "([^"]+)"$', open(sys.argv[1]).read())))
print("|".join(refs))
PY
)
if [ -z "$mcp_latest" ] || [ -z "$skill_ref" ] || [ -z "$mcp_cur" ] || [ -z "$skill_cur" ]; then
  echo "could not determine current or latest versions" >&2
  exit 1
fi

echo "MCP server: $mcp_cur -> $mcp_latest"
echo "toolkit:    $skill_cur -> $skill_ref"

if [ "${MATLAB_UPDATE_CHECK:-0}" = "1" ]; then
  if [ "$mcp_cur" = "$mcp_latest" ] && [ "$skill_cur" = "$skill_ref" ]; then
    echo "up to date"
    exit 0
  fi
  echo "update available"
  exit 1
fi

changed=0
if [ "$mcp_cur" != "$mcp_latest" ]; then
  python3 - "$bundle" "$mcp_latest" <<'PY'
import re, sys
path, version = sys.argv[1], sys.argv[2]
text = open(path).read()
new = re.sub(
    r'("github:matlab/matlab-mcp-server"\s*=\s*\{[^\n]*?version\s*=\s*")[^"]+(")',
    lambda m: m.group(1) + version + m.group(2),
    text,
)
new = re.sub(
    r'(#\s+tool\s+github:matlab/matlab-mcp-server )\S+',
    lambda m: m.group(1) + version,
    new,
)
open(path, "w").write(new)
PY
  changed=1
fi

if [ "$skill_cur" != "$skill_ref" ]; then
  python3 - "$bundle" "$skill_ref" <<'PY'
import re, sys
path, ref = sys.argv[1], sys.argv[2]
text = open(path).read()
text = re.sub(r'(?m)^ref = "[^"]+"$', 'ref = "' + ref + '"', text)
text = re.sub(r'(#\s+skills \d+ skills of )\S+', lambda m: m.group(1) + ref, text)
open(path, "w").write(text)
PY
  # mise only stores skill directories, so refresh the MCP tools catalog too.
  if [ -d "$(dirname "$catalog")" ]; then
    tmp=$(mktemp -d)
    trap 'rm -r "$tmp"' EXIT
    git clone --quiet --depth 1 --branch "$skill_ref" \
      https://github.com/matlab/matlab-agentic-toolkit.git "$tmp/toolkit"
    [ -f "$tmp/toolkit/tools-catalog/matlab-core/tools.json" ] || {
      echo "tools catalog missing from toolkit $skill_ref" >&2
      exit 1
    }
    python3 - "$tmp/toolkit/tools-catalog/matlab-core" "$catalog" <<'PY'
import os, shutil, sys
src, dst = sys.argv[1], sys.argv[2]
if os.path.isdir(dst):
    shutil.rmtree(dst)
shutil.copytree(src, dst)
PY
  fi
  changed=1
fi

# Always converge installed state, including after a git pull that changed pins.
# skills auto_sync (settings.skills) re-links changed skill dirs after install.
mise install

mise which matlab-mcp-server
matlab-mcp-server --version
printf 'skills declared: %s\n' "$(mise skills ls | awk '$1 != "mise"' | wc -l)"
printf 'skills commit:   %s\n' "$(mise skills ls | awk '$1 != "mise" {print $3}' | sort -u | tr '\n' ' ')"
if [ -f "$catalog/VERSION" ]; then
  printf 'toolkit catalog version: %s (reinstall its .mltbx when this changes)\n' \
    "$(awk 'NF && $1 !~ /^#/ { v=$1 } END { print v }' "$catalog/VERSION")"
fi
if [ "$changed" = "1" ] && ! git -C "$HOME/.dotfiles" diff --quiet -- package-managers/mise.skills.toml; then
  echo "dotfiles changed: review and commit package-managers/mise.skills.toml"
fi
echo "Restart the Hermes gateway or run /reload-mcp to use the new server."
