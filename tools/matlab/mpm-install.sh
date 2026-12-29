#!/bin/sh
# Download/refresh the MATLAB Package Manager (mpm) into ~/.local/bin.
# Invoked by [tasks."matlab:mpm-install"].
set -eu
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64)  url="https://www.mathworks.com/mpm/glnxa64/mpm" ;;
  Darwin-arm64)  url="https://www.mathworks.com/mpm/maca64/mpm" ;;
  Darwin-x86_64) url="https://www.mathworks.com/mpm/maci64/mpm" ;;
  *)
    echo "no mpm URL for $(uname -s)-$(uname -m); get it from https://www.mathworks.com/products/mpm.html" >&2
    exit 1
    ;;
esac

dest="$HOME/.local/bin/mpm"
etag="$HOME/.local/bin/.mpm.etag"
mkdir -p "$(dirname "$dest")"

# HEAD first: mpm is ~73 MB, so skip the download when the ETag is unchanged.
remote="$(curl -fsSL -I "$url" 2>/dev/null | tr -d '\r' | sed -n 's/^[Ee][Tt][Aa][Gg]: //p' | tail -n 1)"
if [ -x "$dest" ] && [ -n "$remote" ] && [ -f "$etag" ] && [ "$(cat "$etag")" = "$remote" ]; then
  echo "mpm already current: $("$dest" --version 2>/dev/null | sed -n '1p')"
else
  tmp="$(mktemp)"
  trap 'rm -f "$tmp"' EXIT
  echo "downloading $url"
  curl -fsSL -o "$tmp" "$url" || { echo "download failed: $url" >&2; exit 1; }
  chmod 755 "$tmp"
  # A wrong platform URL yields an HTML error page; insist on a working --version.
  ver="$("$tmp" --version 2>&1 | sed -n '1p')" || ver=""
  case "$ver" in
    *"Package Manager"*) ;;
    *) echo "downloaded file is not a working mpm ($url): ${ver:-no output}" >&2; exit 1 ;;
  esac
  old="none"
  [ -x "$dest" ] && old="$("$dest" --version 2>/dev/null | sed -n '1p')"
  mv "$tmp" "$dest"
  trap - EXIT
  echo "installed $dest: $ver (was: $old)"
  [ -n "$remote" ] && printf '%s\n' "$remote" > "$etag"
fi

command -v mpm >/dev/null || echo "warning: ~/.local/bin is not on PATH here; call $dest directly"
command -v unzip >/dev/null || echo "warning: unzip is required by 'mpm install'; sudo apt install unzip"
