#!/bin/sh
# Register mise's JDK with macOS java_home (MISE_JAVA_REGISTER_SYSTEM=1 for /Library).
# Invoked by [tasks."java:register"].
set -eu
mode="user"
[ "${MISE_JAVA_REGISTER_SYSTEM:-0}" = "1" ] && mode="system"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "java-register: macOS only — nothing to do"
  exit 0
fi

jdk="$(mise where java 2>/dev/null || true)"
if [ -z "$jdk" ] || [ ! -d "$jdk" ]; then
  echo "java-register: mise has no java tool here; set one with 'mise use -g java@25'" >&2
  exit 1
fi

# Normalise to the .jdk bundle root (the directory containing Contents/).
case "$jdk" in
  */Contents/Home) bundle="${jdk%/Contents/Home}" ;;
  *)               bundle="$jdk" ;;
esac
home="$bundle/Contents/Home"
if [ ! -x "$home/bin/java" ]; then
  echo "java-register: $jdk has no Contents/Home/bin/java (not a macOS .jdk bundle)" >&2
  exit 1
fi

major="$(awk -F= '/^JAVA_VERSION=/{gsub(/"/, "", $2); split($2, v, "."); print v[1]; exit}' "$home/release" 2>/dev/null || true)"

# Prefer mise's major-version alias (…/installs/java/25) so patch upgrades of
# that major are picked up without re-running this task.
src="$bundle"
if [ -n "$major" ] && [ -d "$(dirname "$jdk")/$major/Contents" ]; then
  src="$(dirname "$jdk")/$major"
fi

case "$mode" in
  user)
    base="$HOME/Library/Java/JavaVirtualMachines"
    target="$base/mise-java.jdk"
    mkdir -p "$target"
    ;;
  system)
    base="/Library/Java/JavaVirtualMachines"
    target="$base/mise-java.jdk"
    sudo mkdir -p "$target"
    ;;
esac

if [ -e "$target/Contents" ] && [ ! -L "$target/Contents" ]; then
  echo "java-register: refusing to replace real directory $target/Contents" >&2
  exit 1
fi

if [ -L "$target/Contents" ] && [ "$(readlink "$target/Contents")" = "$src/Contents" ]; then
  echo "already registered: $target/Contents -> $src/Contents"
else
  if [ "$mode" = "system" ]; then
    sudo rm -f "$target/Contents"
    sudo ln -s "$src/Contents" "$target/Contents"
  else
    rm -f "$target/Contents"
    ln -s "$src/Contents" "$target/Contents"
  fi
  echo "registered: $target/Contents -> $src/Contents"
fi

if [ -x /usr/libexec/java_home ]; then
  echo
  /usr/libexec/java_home -V 2>&1 | sed -n '1,8p'
  if [ -n "$major" ]; then
    found="$(/usr/libexec/java_home -v "$major" 2>/dev/null || true)"
    [ -n "$found" ] && echo "java_home -v $major -> $found"
  fi
fi

echo
echo "MATLAB: pin this JDK per release (jenv \"system\" goes through java_home):"
echo "  /Applications/MATLAB_R2026b.app/bin/matlab_jenv \"$home\""
echo "The link pins one installation: re-run after 'mise upgrade java' unless"
echo "the major-version alias was used."
