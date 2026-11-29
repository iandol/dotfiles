#!/usr/bin/env bash
# clashctl — control Clash Verge Rev / Mihomo from the terminal.
#
# Design (Clash Verge Rev 2.x, service-managed core):
#   * All runtime control goes through the mihomo external controller:
#     Unix socket first, HTTP 127.0.0.1:9097 + secret as fallback.
#   * Core lifecycle and subscription application are delegated to the Clash
#     Verge GUI, because the GUI owns the service session and is the component
#     that regenerates clash-verge.yaml from the profile + merge chain.  In
#     service mode the core's runtime config lives under /var/lib and cannot be
#     reloaded from an arbitrary user path.
#   * `mihomosh` drives the interactive log/traffic viewers when present; every
#     command has an API fallback, so it is never required.
#
# Exit codes: 0 success, 1 failure, 2 usage error.

set -Eeuo pipefail

CLASHCTL_VERSION="2.2.0"
PROG="${0##*/}"

# ── output helpers ────────────────────────────────────────────────────────────

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    B=$'\e[1m' D=$'\e[2m' R=$'\e[0m'
    RED=$'\e[31m' GRN=$'\e[32m' YEL=$'\e[33m' CYN=$'\e[36m'
else
    B="" D="" R="" RED="" GRN="" YEL="" CYN=""
fi

say()  { printf '%s\n' "$*"; }
ok()   { printf '%s✓%s %s\n' "$GRN" "$R" "$*"; }
warn() { printf '%s!%s %s\n' "$YEL" "$R" "$*" >&2; }
err()  { printf '%s✗%s %s\n' "$RED" "$R" "$*" >&2; }
die()  { err "$*"; exit 1; }
info() { printf '%s%s%s\n' "$D" "$*" "$R"; }

# ── platform and file locations ───────────────────────────────────────────────

_UNAME=$(uname -s)
if [[ "$_UNAME" == Darwin ]]; then
    PLATFORM=macos
    DATA_DIR="${CLASH_VERGE_DIR:-$HOME/Library/Application Support/io.github.clash-verge-rev.clash-verge-rev}"
    MIHOMOSH_CONFIG="${MIHOMOSH_CONFIG:-$HOME/Library/Application Support/io.github.SamuNatsu.mihomosh/config.yaml}"
    GUI_APP_NAME="Clash Verge"
else
    PLATFORM=linux
    DATA_DIR="${CLASH_VERGE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/io.github.clash-verge-rev.clash-verge-rev}"
    MIHOMOSH_CONFIG="${MIHOMOSH_CONFIG:-${XDG_DATA_HOME:-$HOME/.local/share}/mihomosh/config.yaml}"
    GUI_APP_NAME="clash-verge"
fi

CLASH_CONFIG="${CLASH_CONFIG:-$DATA_DIR/clash-verge.yaml}"
VERGE_YAML="$DATA_DIR/verge.yaml"
PROFILES_YAML="$DATA_DIR/profiles.yaml"
PROFILES_DIR="$DATA_DIR/profiles"

SUB_UA="${CLASH_SUB_UA:-clash-verge/v2.5.10}"
DELAY_URL="${DELAY_URL:-https://www.gstatic.com/generate_204}"
DELAY_TIMEOUT="${DELAY_TIMEOUT:-5000}"
# Real-path targets that switch-auto must actually fetch before it may call a
# switch verified (same hosts `test` uses by default).
SWITCH_AUTO_VERIFY_URLS=(
    "${SWITCH_AUTO_VERIFY_URL_1:-https://www.gstatic.com/generate_204}"
    "${SWITCH_AUTO_VERIFY_URL_2:-https://github.com}"
)
START_TIMEOUT="${CLASH_START_TIMEOUT:-40}"
UPDATE_TIMEOUT="${CLASH_UPDATE_TIMEOUT:-180}"
GUI_UNIT="clash-verge-gui"

# ── interpreters ──────────────────────────────────────────────────────────────

# Prefer a python with PyYAML.  The mise-managed python on this machine has no
# yaml module; /usr/bin/python3 does.  Ruby is a read-only YAML fallback.
PY=""
for _cand in "${CLASHCTL_PYTHON:-}" /usr/bin/python3 python3; do
    [[ -n "$_cand" ]] || continue
    if command -v "$_cand" >/dev/null 2>&1 && "$_cand" -c 'import json' >/dev/null 2>&1; then
        PY=$(command -v "$_cand")
        break
    fi
done
[[ -n "$PY" ]] || die "python3 is required but was not found"

YAML_PY=""
for _cand in "$PY" /usr/bin/python3 python3; do
    if "$_cand" -c 'import yaml' >/dev/null 2>&1; then
        YAML_PY=$_cand
        break
    fi
done

have() { command -v "$1" >/dev/null 2>&1; }

_need_yaml_py() {
    [[ -n "$YAML_PY" ]] || die "PyYAML is required for profile editing (try: sudo apt install python3-yaml)"
}

# YAML file -> JSON on stdout.
_yaml_to_json() {
    local f="$1"
    [[ -r "$f" ]] || return 1
    if [[ -n "$YAML_PY" ]]; then
        "$YAML_PY" - "$f" <<'PY'
import json, sys, yaml
with open(sys.argv[1], encoding="utf-8") as fh:
    print(json.dumps(yaml.safe_load(fh), ensure_ascii=False, default=str))
PY
    elif have ruby; then
        ruby -ryaml -rjson -e 'puts JSON.generate(YAML.load_file(ARGV[0]))' "$f"
    else
        return 1
    fi
}

# Read a dotted path from JSON on stdin (null -> empty string).
_json_path() {
    "$PY" -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(1)
for p in sys.argv[1].split("."):
    if not p:
        continue
    d = d.get(p) if isinstance(d, dict) else None
    if d is None:
        break
if d is None:
    print("")
elif isinstance(d, (dict, list)):
    print(json.dumps(d, ensure_ascii=False))
else:
    print(d)
' "$1"
}

_urlencode() {
    "$PY" -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"
}

_json_name_body() {
    "$PY" -c 'import json, sys; print(json.dumps({"name": sys.argv[1]}, ensure_ascii=False))' "$1"
}

_tmpdir=$(mktemp -d "${TMPDIR:-/tmp}/clashctl.XXXXXX") || die "cannot create temp dir"

GUI_RESTORE_PENDING=0

_cleanup() {
    if [[ "$GUI_RESTORE_PENDING" == 1 ]]; then
        trap - EXIT
        _gui_start >/dev/null 2>&1 || true
    fi
    rm -rf "$_tmpdir"
}
trap _cleanup EXIT

# Serialise mutating operations (profile switches/updates, GUI restarts).
_lock() {
    [[ -d "$DATA_DIR" ]] || die "Clash Verge data dir not found: $DATA_DIR"
    if have flock; then
        exec 9>"$DATA_DIR/.clashctl.lock"
        flock -w 120 9 || die "another clashctl operation is running"
    fi
}

# ── secret and API discovery ──────────────────────────────────────────────────

_secret_from() {
    local f="$1" s
    [[ -r "$f" ]] || return 1
    s=$(sed -n 's/^[[:space:]]*secret:[[:space:]]*//p' "$f" | head -1 | tr -d '"'"'"' \r')
    [[ -n "$s" && "$s" != "set-your-secret" ]] && printf '%s' "$s"
}

SECRET="${CLASH_SECRET:-}"
if [[ -z "$SECRET" ]]; then
    SECRET=$(_secret_from "$CLASH_CONFIG" || true)
fi

API_KIND=""       # socket | http
API_SOCK=""
API_URL=""
API_PORT="${CLASH_API_PORT:-9097}"
API_BODY=""
API_CODE=""

_http_ok() {
    curl -fsS --max-time 2 ${SECRET:+-H "Authorization: Bearer $SECRET"} \
        "${1%/}/version" >/dev/null 2>&1
}

_sock_ok() {
    [[ -S "$1" ]] || return 1
    curl -fsS --max-time 2 --unix-socket "$1" "http://localhost/version" >/dev/null 2>&1
}

_api_reset() { API_KIND=""; API_SOCK=""; API_URL=""; }

_api_discover() {
    if [[ -n "$API_KIND" ]]; then return 0; fi

    local s
    for s in \
        "${CLASH_API_SOCKET:-}" \
        "/run/clash-verge-service/users/$(id -u)/verge-mihomo.sock" \
        "/tmp/verge/verge-mihomo.sock" \
        "$DATA_DIR/verge-mihomo.sock"
    do
        [[ -n "$s" ]] || continue
        if _sock_ok "$s"; then
            API_KIND=socket
            API_SOCK="$s"
            return 0
        fi
    done

    local url="http://127.0.0.1:$API_PORT"
    if _http_ok "$url"; then
        API_KIND=http
        API_URL="$url"
        return 0
    fi
    return 1
}

# _api METHOD PATH [BODY] [TIMEOUT]
# Sets API_BODY / API_CODE; returns 0 for 2xx.
_api() {
    local method="$1" path="$2" body="${3-}" timeout="${4:-20}" code tmp
    local -a args
    tmp=$(mktemp "$_tmpdir/api.XXXXXX")

    args=(curl -sS --max-time "$timeout" -o "$tmp" -w '%{http_code}' -X "$method")
    if [[ "$API_KIND" == socket ]]; then
        args+=(--unix-socket "$API_SOCK")
        if [[ -n "$body" ]]; then args+=(-H 'Content-Type: application/json' --data-binary "$body"); fi
        args+=("http://localhost$path")
    else
        if [[ -n "$SECRET" ]]; then args+=(-H "Authorization: Bearer $SECRET"); fi
        if [[ -n "$body" ]]; then args+=(-H 'Content-Type: application/json' --data-binary "$body"); fi
        args+=("${API_URL:-http://127.0.0.1:$API_PORT}$path")
    fi

    if [[ -n "${CLASHCTL_DEBUG:-}" ]]; then
        printf 'DEBUG: %s\n' "${args[*]}" | sed 's/Bearer [^ ]*/Bearer ***/' >&2
    fi

    code=$("${args[@]}" 2>/dev/null) || code=000
    API_CODE="$code"
    API_BODY=$(cat "$tmp" 2>/dev/null || true)
    rm -f "$tmp"

    [[ "$code" == 2* ]]
}

_api_json() { _api GET "$1" "${2-}" "${3:-20}" >/dev/null && printf '%s' "$API_BODY"; }

_api_error() {
    err "API ${API_CODE:-?}: ${API_BODY:-no response}"
}

_require_api() {
    _api_discover || die "mihomo API is unreachable — is the core running?  Try: $PROG start"
}

_cfg() { _api_json /configs || return 1; }

_cfg_get() {
    local cfg
    cfg=$(_cfg) || return 1
    printf '%s' "$cfg" | _json_path "$1"
}

_mihomo_version() {
    local v
    v=$(_api_json /version 2>/dev/null | _json_path version 2>/dev/null || true)
    printf '%s' "${v:-?}"
}

# ── GUI lifecycle ─────────────────────────────────────────────────────────────

_gui_pid() { pgrep -x clash-verge 2>/dev/null | head -1 || true; }
_core_pid() { pgrep -x verge-mihomo 2>/dev/null | head -1 || true; }

_service_state() {
    if have systemctl; then
        systemctl is-active clash-verge-service 2>/dev/null || true
    else
        pgrep -f 'clash-verge-service' >/dev/null 2>&1 && echo active || echo unknown
    fi
}

# Populate DISPLAY/XAUTHORITY/DBUS for a GUI launched outside the desktop
# session (e.g. from tmux over SSH).
_gui_env_load() {
    if [[ -n "${DISPLAY:-}" && -n "${XAUTHORITY:-}" ]]; then return 0; fi
    if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then return 0; fi

    local p line
    for p in $(pgrep -u "$(id -u)" -x i3 2>/dev/null) \
             $(pgrep -u "$(id -u)" -x gnome-shell 2>/dev/null) \
             $(pgrep -u "$(id -u)" -x sway 2>/dev/null); do
        [[ -r "/proc/$p/environ" ]] || continue
        while IFS= read -r line; do
            case "$line" in
                DISPLAY=*)                  DISPLAY=${line#DISPLAY=} ;;
                XAUTHORITY=*)               XAUTHORITY=${line#XAUTHORITY=} ;;
                DBUS_SESSION_BUS_ADDRESS=*) DBUS_SESSION_BUS_ADDRESS=${line#DBUS_SESSION_BUS_ADDRESS=} ;;
                XDG_RUNTIME_DIR=*)          XDG_RUNTIME_DIR=${line#XDG_RUNTIME_DIR=} ;;
            esac
        done < <(tr '\0' '\n' < "/proc/$p/environ" 2>/dev/null)
        if [[ -n "${DISPLAY:-}" ]]; then return 0; fi
    done
    [[ -n "${WAYLAND_DISPLAY:-}" ]]
}

_gui_start() {
    local pid
    pid=$(_gui_pid)
    if [[ -n "$pid" ]]; then return 0; fi

    if [[ "$PLATFORM" == macos ]]; then
        open -a "$GUI_APP_NAME" >/dev/null 2>&1 || return 1
        return 0
    fi

    if ! _gui_env_load; then
        err "no graphical session found (DISPLAY unset); start Clash Verge from the desktop once"
        return 1
    fi

    local bin
    bin=$(command -v clash-verge 2>/dev/null || echo /usr/bin/clash-verge)
    [[ -x "$bin" ]] || { err "clash-verge binary not found"; return 1; }

    if have systemd-run && systemctl --user show-environment >/dev/null 2>&1; then
        systemctl --user reset-failed "$GUI_UNIT" >/dev/null 2>&1 || true
        local -a envargs=(
            "--setenv=DISPLAY=${DISPLAY:-:0}"
            "--setenv=XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
        )
        if [[ -n "${XAUTHORITY:-}" ]]; then envargs+=("--setenv=XAUTHORITY=$XAUTHORITY"); fi
        if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then envargs+=("--setenv=DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS"); fi
        if [[ -n "${WAYLAND_DISPLAY:-}" ]]; then envargs+=("--setenv=WAYLAND_DISPLAY=$WAYLAND_DISPLAY"); fi
        if systemd-run --user --unit="$GUI_UNIT" --collect "${envargs[@]}" "$bin" >/dev/null 2>&1; then
            return 0
        fi
    fi

    # Fallback for systems without a user systemd manager.
    if have setsid; then
        ( setsid "$bin" >/dev/null 2>&1 & ) || return 1
    else
        ( "$bin" >/dev/null 2>&1 & ) || return 1
    fi
}

_gui_stop() {
    local pid
    pid=$(_gui_pid)
    if [[ -z "$pid" ]]; then return 0; fi

    kill -TERM "$pid" 2>/dev/null || true
    local i
    for i in $(seq 1 40); do
        kill -0 "$pid" 2>/dev/null || return 0
        sleep 0.25
    done
    warn "GUI did not exit after SIGTERM; sending SIGKILL"
    kill -KILL "$pid" 2>/dev/null || true
    sleep 0.5
}

_wait_api() {
    local timeout="${1:-$START_TIMEOUT}" i
    for i in $(seq 1 "$timeout"); do
        _api_reset
        if _api_discover; then return 0; fi
        sleep 1
    done
    return 1
}

# ── verge.yaml key sync ───────────────────────────────────────────────────────

_set_yaml_key() { # file key value
    local file="$1" key="$2" val="$3"
    [[ -f "$file" ]] || return 0
    local tmp
    tmp=$(mktemp "$_tmpdir/yamlkey.XXXXXX")
    if "$PY" - "$file" "$key" "$val" "$tmp" <<'PY'
import re, sys
path, key, val, out = sys.argv[1:5]
with open(path, encoding="utf-8") as f:
    text = f.read()
pat = re.compile(rf"^{re.escape(key)}:.*$", re.MULTILINE)
if pat.search(text):
    text = pat.sub(f"{key}: {val}", text, count=1)
else:
    if text and not text.endswith("\n"):
        text += "\n"
    text += f"{key}: {val}\n"
with open(out, "w", encoding="utf-8") as f:
    f.write(text)
PY
    then
        chmod --reference="$file" "$tmp" 2>/dev/null || chmod 644 "$tmp"
        mv -f "$tmp" "$file"
    else
        rm -f "$tmp"
        warn "could not update $key in $file"
    fi
}

_sync_verge() { # key on|off|true|false
    local key="$1" state="$2" val
    case "$state" in
        on|true|1)   val=true ;;
        off|false|0) val=false ;;
        *)           val="$state" ;;
    esac
    _set_yaml_key "$VERGE_YAML" "$key" "$val"
}

# ── profiles (subscriptions) ──────────────────────────────────────────────────

_profile_json() { _yaml_to_json "$PROFILES_YAML"; }

_profile_current() { _profile_json | _json_path current; }

_profile_list() {
    local js
    js=$(_profile_json) || die "cannot read $PROFILES_YAML (PyYAML or ruby required)"
    PROFILE_JSON="$js" "$PY" - <<'PY'
import json, os, datetime
d = json.loads(os.environ["PROFILE_JSON"])
cur = d.get("current", "")
remotes = [(i, it) for i, it in enumerate(d.get("items", [])) if it.get("type") == "remote"]
if not remotes:
    print("No remote subscription profiles found.")
    raise SystemExit(0)
now = datetime.datetime.now()

print(f"{'':2} {'#':>2}  {'NAME':<28} {'PROFILE':<26} {'DATA':<26} {'EXPIRES':<18} UPDATED")
for idx, it in remotes:
    name = it.get("name") or it.get("uid")
    extra = it.get("extra") or {}
    used = int(extra.get("upload") or 0) + int(extra.get("download") or 0)
    total = int(extra.get("total") or 0)
    data = "n/a" if not total else f"{used/1e9:.1f}/{total/1e9:.1f} GB ({used*100/total:.0f}%)"
    exp = "n/a"
    if extra.get("expire"):
        dt = datetime.datetime.fromtimestamp(int(extra["expire"]))
        days = (dt - now).days
        exp = dt.strftime("%Y-%m-%d") + (f" ({days}d)" if days >= 0 else " (expired)")
    upd = it.get("updated")
    upd_s = datetime.datetime.fromtimestamp(int(upd)).strftime("%Y-%m-%d %H:%M") if upd else "never"
    mark = "*" if it.get("uid") == cur else " "
    print(f"{mark:2} {idx:>2}  {name[:28]:<28} {it.get('uid',''):<26} {data:<26} {exp:<18} {upd_s}")
print()
print("(*) = active.  Use: clashctl profile use <index|uid|name>")
PY
}

_profile_resolve() { # target -> uid on stdout
    local target="$1" js
    js=$(_profile_json) || return 1
    PROFILE_JSON="$js" "$PY" - "$target" <<'PY'
import json, os, sys
d = json.loads(os.environ["PROFILE_JSON"])
t = sys.argv[1]
items = d.get("items", [])
cur = d.get("current", "")
if t in ("", "current", "."):
    print(cur)
    raise SystemExit(0)
for it in items:
    if it.get("uid") == t:
        print(t)
        raise SystemExit(0)
rem = [it for it in items if it.get("type") == "remote"]
if t.isdigit():
    i = int(t)
    if 0 <= i < len(rem):
        print(rem[i]["uid"])
        raise SystemExit(0)
lt = t.lower()
for it in rem:
    if (it.get("name") or "").lower() == lt:
        print(it["uid"])
        raise SystemExit(0)
for it in rem:
    if lt in (it.get("name") or "").lower():
        print(it["uid"])
        raise SystemExit(0)
raise SystemExit(1)
PY
}

_profile_field() { # uid dotted.path
    local uid="$1" path="$2" js
    js=$(_profile_json) || return 1
    PROFILE_JSON="$js" "$PY" - "$uid" "$path" <<'PY'
import json, os, sys
d = json.loads(os.environ["PROFILE_JSON"])
uid, path = sys.argv[1], sys.argv[2]
for it in d.get("items", []):
    if it.get("uid") == uid:
        v = it
        for p in path.split("."):
            v = v.get(p) if isinstance(v, dict) else None
        print("" if v is None else v)
        raise SystemExit(0)
raise SystemExit(1)
PY
}

# Mutating edits of profiles.yaml.  Rewrites the file atomically; the cosmetic
# header comment is dropped, which Clash Verge tolerates.
_profiles_edit() { # subcommand args...
    _need_yaml_py
    local sub="$1"; shift
    PROFILES_YAML="$PROFILES_YAML" "$YAML_PY" - "$sub" "$@" <<'PY'
import json, os, sys, tempfile, yaml

path = os.environ["PROFILES_YAML"]
sub = sys.argv[1]
args = sys.argv[2:]

with open(path, encoding="utf-8") as f:
    d = yaml.safe_load(f) or {}
items = d.setdefault("items", [])

if sub == "set-current":
    uid = args[0]
    if not any(i.get("uid") == uid for i in items):
        raise SystemExit(f"unknown profile uid: {uid}")
    d["current"] = uid

elif sub == "update-meta":
    uid, updated, extra = args[0], int(args[1]), json.loads(args[2] or "{}")
    for i in items:
        if i.get("uid") == uid:
            i["updated"] = updated
            if extra:
                e = i.setdefault("extra", {})
                for k, v in extra.items():
                    if v is not None:
                        try:
                            e[k] = int(v)
                        except (TypeError, ValueError):
                            pass
            break
    else:
        raise SystemExit(f"unknown profile uid: {uid}")

elif sub == "add":
    uid, name, url, updated, extra = (
        args[0], args[1], args[2], int(args[3]), json.loads(args[4] or "{}"))
    if any(i.get("uid") == uid for i in items):
        raise SystemExit(f"profile already exists: {uid}")
    d["items"].append({
        "uid": uid,
        "type": "remote",
        "name": name,
        "file": f"{uid}.yaml",
        "url": url,
        "updated": updated,
        "extra": extra,
        "option": {"update_interval": 1440, "allow_auto_update": True},
    })

elif sub == "remove":
    uid = args[0]
    d["items"] = [i for i in items if i.get("uid") != uid]
    if d.get("current") == uid:
        rem = [i for i in d["items"] if i.get("type") == "remote"]
        d["current"] = rem[0]["uid"] if rem else ""

else:
    raise SystemExit(f"unknown edit command: {sub}")

fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".profiles.", text=True)
with os.fdopen(fd, "w", encoding="utf-8") as f:
    yaml.safe_dump(d, f, sort_keys=False, allow_unicode=True,
                   default_flow_style=False, width=4096)
os.chmod(tmp, 0o644)
os.replace(tmp, path)
PY
}

_userinfo_json() { # headers file -> json
    local hdr="$1" ui
    ui=$(awk 'BEGIN{IGNORECASE=1} /^subscription-userinfo:/{sub(/^[^:]*:[[:space:]]*/,""); v=$0} END{if (v!="") print v}' "$hdr")
    UI="$ui" "$PY" - <<'PY'
import json, os
out = {}
for part in os.environ.get("UI", "").split(";"):
    if "=" not in part:
        continue
    k, v = part.split("=", 1)
    try:
        out[k.strip()] = int(v.strip())
    except ValueError:
        pass
print(json.dumps(out))
PY
}

_validate_profile() { # file -> "nproxies ngroups nrules" or fail
    local f="$1"
    [[ -s "$f" ]] || return 1
    if head -c 512 "$f" | grep -qi '<html\|<!doctype'; then
        return 1
    fi
    local jf
    jf=$(mktemp "$_tmpdir/validate.XXXXXX")
    _yaml_to_json "$f" > "$jf" || return 1
    "$PY" - "$jf" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    d = json.load(f)
if not isinstance(d, dict):
    sys.exit(1)
proxies = d.get("proxies") or []
providers = d.get("proxy-providers") or {}
groups = d.get("proxy-groups") or []
rules = d.get("rules") or []
if not isinstance(proxies, list) or not (proxies or providers):
    sys.exit(1)
print(len(proxies), len(groups), len(rules))
PY
}

_expected_groups_json() {
    local jf
    jf=$(mktemp "$_tmpdir/groups.XXXXXX")
    _yaml_to_json "$1" > "$jf" || return 1
    "$PY" - "$jf" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as f:
    d = json.load(f)
print(json.dumps([g.get("name") for g in (d.get("proxy-groups") or []) if g.get("name")],
                 ensure_ascii=False))
PY
}

_download_profile() { # url out headers
    local url="$1" out="$2" hdr="$3"
    curl -fsSL --retry 2 --retry-delay 2 \
        --connect-timeout 15 --max-time "$UPDATE_TIMEOUT" \
        -A "$SUB_UA" -D "$hdr" -o "$out" "$url"
}

_new_uid() {
    "$PY" -c '
import secrets, string
print("".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(12)))
'
}

# ── status ────────────────────────────────────────────────────────────────────

cmd_status() {
    local cfg="{}" ver="{}" pjson="{}" api_desc="down"
    local prox_file="$_tmpdir/status-proxies.json"
    printf '{}' > "$prox_file"
    if _api_discover; then
        cfg=$(_api_json /configs || echo '{}')
        ver=$(_api_json /version || echo '{}')
        _api_json /proxies > "$prox_file" || printf '{}' > "$prox_file"
        if [[ "$API_KIND" == socket ]]; then
            api_desc="unix:$API_SOCK"
        else
            api_desc="$API_URL"
        fi
    fi
    pjson=$(_profile_json 2>/dev/null || echo '{}')

    local tun_dev="no"
    if ip link show Mihomo >/dev/null 2>&1; then tun_dev="yes"; fi

    local sys_mode="n/a" sys_detail=""
    if have gsettings; then
        sys_mode=$(gsettings get org.gnome.system.proxy mode 2>/dev/null | tr -d "'" || echo "n/a")
        if [[ "$sys_mode" == "manual" ]]; then
            local h p
            h=$(gsettings get org.gnome.system.proxy.http host 2>/dev/null | tr -d "'")
            p=$(gsettings get org.gnome.system.proxy.http port 2>/dev/null)
            sys_detail=" http://$h:$p"
        fi
    fi

    CFG="$cfg" VER="$ver" PROFILE_JSON="$pjson" PROXIES_FILE="$prox_file" \
    API_DESC="$api_desc" TUN_DEV="$tun_dev" SYS_MODE="$sys_mode" SYS_DETAIL="$sys_detail" \
    GUI_PID="$(_gui_pid)" CORE_PID="$(_core_pid)" SERVICE_STATE="$(_service_state)" \
    "$PY" - <<'PY'
import json, os, datetime

def jload(k):
    try:
        return json.loads(os.environ.get(k) or "{}")
    except Exception:
        return {}

cfg, ver = jload("CFG"), jload("VER")
try:
    with open(os.environ["PROXIES_FILE"], encoding="utf-8") as f:
        proxies = json.load(f).get("proxies", {})
except Exception:
    proxies = {}
profile = jload("PROFILE_JSON")
core_pid = os.environ.get("CORE_PID") or ""
gui_pid = os.environ.get("GUI_PID") or ""
svc = os.environ.get("SERVICE_STATE") or "unknown"
api = os.environ.get("API_DESC") or "down"

print()
if core_pid:
    print(f"  Core      running  mihomo {ver.get('version','?')}  (pid {core_pid})")
else:
    print("  Core      DOWN")
print(f"  API       {api}")
print(f"  GUI       {'running (pid ' + gui_pid + ')' if gui_pid else 'not running'}"
      f"   service: {svc}")

if cfg:
    tun = cfg.get("tun") or {}
    dev_up = os.environ.get("TUN_DEV") == "yes"
    addr = (tun.get("inet4-address") or ["?"])[0]
    print(f"  Mode      {cfg.get('mode','?')}")
    print(f"  TUN       {'on ' if tun.get('enable') else 'off'}  device={tun.get('device','?')}"
          f" stack={tun.get('stack','?')} addr={addr} link={'up' if dev_up else 'DOWN'}")
    if os.environ.get("SYS_MODE") != "n/a":
        print(f"  SysProxy  {os.environ.get('SYS_MODE')}{os.environ.get('SYS_DETAIL','')}")
    print(f"  Ports     mixed={cfg.get('mixed-port','?')} socks={cfg.get('socks-port','?')}"
          f" http={cfg.get('port','?')} bind={cfg.get('bind-address','?')}"
          f" allow-lan={cfg.get('allow-lan','?')}")

cur = profile.get("current", "")
item = next((i for i in profile.get("items", []) if i.get("uid") == cur), None)
print()
if item:
    name = item.get("name") or cur
    extra = item.get("extra") or {}
    used = int(extra.get("upload") or 0) + int(extra.get("download") or 0)
    total = int(extra.get("total") or 0)
    upd = item.get("updated")
    upd_s = datetime.datetime.fromtimestamp(int(upd)).strftime("%Y-%m-%d %H:%M") if upd else "never"
    exp = ""
    if extra.get("expire"):
        exp = "  expires " + datetime.datetime.fromtimestamp(int(extra["expire"])).strftime("%Y-%m-%d")
    usage = f"{used/1e9:.1f}/{total/1e9:.1f} GB" if total else "usage n/a"
    print(f"  Profile   {name}  [{cur}]  {usage}{exp}  updated {upd_s}")
else:
    print("  Profile   (none)")

groups = [(n, p) for n, p in proxies.items()
          if p.get("type") in ("Selector", "URLTest", "Fallback", "LoadBalance")]
if groups:
    print()
    print("  Groups")
    for n, p in groups:
        print(f"    {n:<22} {p.get('type',''):<9} -> {p.get('now','')}")
print()
PY
}

# ── core lifecycle ────────────────────────────────────────────────────────────

cmd_start() {
    if _api_discover; then
        ok "core already running (mihomo $(_mihomo_version))"
        return 0
    fi

    if [[ -n "$(_gui_pid)" ]]; then
        warn "GUI is running but the core is down — restarting the GUI to recover the service session"
        _gui_stop
    fi

    info "Starting Clash Verge..."
    _gui_start || die "could not start the Clash Verge GUI"

    if ! _wait_api "$START_TIMEOUT"; then
        err "core did not come up within ${START_TIMEOUT}s"
        err "check: journalctl -u clash-verge-service -n 40 --no-pager"
        err "       tail -40 $DATA_DIR/logs/latest.log"
        return 1
    fi
    ok "core is up (mihomo $(_mihomo_version))"
    local tun
    tun=$(_cfg_get tun.enable 2>/dev/null || true)
    if [[ "$tun" == "True" || "$tun" == "true" ]]; then
        ok "TUN is enabled"
    else
        warn "TUN is disabled (clashctl tun on)"
    fi
}

cmd_stop() {
    local force=0
    if [[ "${1:-}" == "--force" ]]; then force=1; fi

    if ! _api_discover && [[ -z "$(_core_pid)" ]]; then
        ok "core is already stopped"
        return 0
    fi

    local pid
    pid=$(_gui_pid)
    if [[ -n "$pid" ]]; then
        info "Quitting Clash Verge (pid $pid) — the service stops the core with it"
        _gui_stop
        local i
        for i in $(seq 1 20); do
            if [[ -z "$(_core_pid)" ]]; then
                ok "core stopped"
                return 0
            fi
            sleep 0.5
        done
        err "core is still running; the service may be supervising it"
        return 1
    fi

    if [[ "$force" == 1 ]]; then
        local cpid
        cpid=$(_core_pid)
        if [[ -z "$cpid" ]]; then ok "core is already stopped"; return 0; fi
        warn "killing core pid $cpid directly; the service may restart it"
        kill -TERM "$cpid" 2>/dev/null || true
        sleep 2
        return 0
    fi

    err "the core is running without a GUI owner; refusing to guess"
    info "start the GUI and run '$PROG stop', or use '$PROG stop --force' to kill the core process"
    return 1
}

cmd_restart() {
    if ! _api_discover; then
        warn "core is down — starting it instead of restarting"
        cmd_start
        return
    fi
    info "Restarting mihomo core in place..."
    if ! _api POST /restart "" 30; then
        _api_error
        return 1
    fi
    sleep 1
    if _wait_api 20; then
        ok "core restarted (mihomo $(_mihomo_version))"
    else
        err "core did not come back after restart"
        return 1
    fi
}

cmd_reload() {
    _require_api
    info "Reloading runtime config from disk..."
    if _api PUT "/configs?force=true" '{}' 30; then
        ok "config reloaded"
    else
        _api_error
        return 1
    fi
}

# ── mode / TUN / system proxy ─────────────────────────────────────────────────

cmd_mode() {
    _require_api
    local new="${1:-}" cur
    cur=$(_cfg_get mode 2>/dev/null || true)

    if [[ -z "$new" ]]; then
        say "Current mode: ${B}${cur}${R}"
        say "Usage: $PROG mode [rule|global|direct]"
        return 0
    fi

    case "$new" in
        rule|global|direct) ;;
        *) die "invalid mode '$new' (use rule, global or direct)" ;;
    esac

    if [[ "$new" == "$cur" ]]; then
        ok "mode is already '$cur'"
        return 0
    fi

    if _api PATCH /configs "{\"mode\":\"$new\"}"; then
        ok "mode: $cur -> $new"
    else
        _api_error
        return 1
    fi
}

cmd_tun() {
    _require_api
    local action="${1:-status}" cfg

    _tun_patch() { # key value
        local key="$1" val="$2" body
        cfg=$(_cfg) || return 1
        body=$(CFG="$cfg" "$PY" - "$key" "$val" <<'PY'
import json, os, sys
d = json.loads(os.environ["CFG"])
t = dict(d.get("tun") or {})
k, v = sys.argv[1], sys.argv[2]
if k == "enable":
    t["enable"] = v.lower() in ("1", "true", "on", "yes")
elif k == "mtu":
    t["mtu"] = int(v)
else:
    t[k] = v
print(json.dumps({"tun": t}))
PY
)
        _api PATCH /configs "$body"
    }

    case "$action" in
        status)
            cfg=$(_cfg) || { _api_error; return 1; }
            CFG="$cfg" "$PY" - <<'PY'
import json, os
c = json.loads(os.environ["CFG"])
t = c.get("tun") or {}
print(f"TUN        {'on' if t.get('enable') else 'off'}")
print(f"device     {t.get('device','?')}")
print(f"stack      {t.get('stack','?')}")
print(f"mtu        {t.get('mtu','?')}")
print(f"addr4      {', '.join(t.get('inet4-address') or []) or '-'}")
print(f"addr6      {', '.join(t.get('inet6-address') or []) or '-'}")
print(f"auto-route {t.get('auto-route')}   auto-detect {t.get('auto-detect-interface')}")
PY
            if ip link show Mihomo >/dev/null 2>&1; then
                ok "kernel device Mihomo is up"
            else
                warn "kernel device Mihomo is absent"
            fi
            ;;
        on|off)
            local want=false
            if [[ "$action" == on ]]; then want=true; fi
            if _tun_patch enable "$want"; then
                _sync_verge enable_tun_mode "$action"
                ok "TUN $action"
                sleep 1
                if [[ "$action" == on ]]; then
                    if ip link show Mihomo >/dev/null 2>&1; then
                        ok "device Mihomo is up"
                    else
                        warn "device Mihomo did not appear"
                    fi
                else
                    if ip link show Mihomo >/dev/null 2>&1; then
                        warn "device Mihomo is still present"
                    else
                        ok "device Mihomo removed"
                    fi
                fi
            else
                _api_error
                return 1
            fi
            ;;
        toggle)
            cfg=$(_cfg) || return 1
            if [[ "$(printf '%s' "$cfg" | _json_path tun.enable)" == "True" ]]; then
                cmd_tun off
            else
                cmd_tun on
            fi
            ;;
        stack)
            local st="${2:-}"
            case "$st" in
                system|gvisor|mixed|mips) ;;
                *) die "usage: $PROG tun stack <system|gvisor|mixed|mips>" ;;
            esac
            if _tun_patch stack "$st"; then ok "TUN stack -> $st"; else _api_error; return 1; fi
            ;;
        device)
            local dev="${2:-}"
            [[ -n "$dev" ]] || die "usage: $PROG tun device <name>"
            if _tun_patch device "$dev"; then ok "TUN device -> $dev"; else _api_error; return 1; fi
            ;;
        mtu)
            local mtu="${2:-}"
            [[ "$mtu" =~ ^[0-9]+$ ]] || die "usage: $PROG tun mtu <number>"
            if _tun_patch mtu "$mtu"; then ok "TUN mtu -> $mtu"; else _api_error; return 1; fi
            ;;
        *)
            die "usage: $PROG tun [on|off|toggle|status|stack <s>|device <d>|mtu <n>]"
            ;;
    esac
}

_sysproxy_ports() {
    local mixed http
    mixed=$(_cfg_get mixed-port 2>/dev/null || true)
    http=$(_cfg_get port 2>/dev/null || true)
    printf '%s %s\n' "${mixed:-7897}" "${http:-7899}"
}

cmd_sysproxy() {
    local action="${1:-status}"

    if [[ "$PLATFORM" == macos ]]; then
        die "system proxy control is not implemented for macOS in clashctl; use the Clash Verge GUI"
    fi
    have gsettings || die "gsettings not found (GNOME/GSettings is required for system proxy control)"

    local sp=org.gnome.system.proxy
    local mixed http
    read -r mixed http < <(_sysproxy_ports)

    _bypass_list() {
        local b=""
        if [[ -f "$VERGE_YAML" ]]; then
            b=$(sed -n 's/^system_proxy_bypass:[[:space:]]*//p' "$VERGE_YAML" | head -1 | tr -d '"' || true)
        fi
        [[ -n "$b" ]] || b="localhost,127.0.0.1,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12,::1,172.24.0.0/16"
        B="$b" "$PY" - <<'PY'
import os
items = [x.strip() for x in os.environ["B"].split(",") if x.strip()]
print("[" + ", ".join("'" + i.replace("'", "") + "'" for i in items) + "]")
PY
    }

    case "$action" in
        status)
            local mode host port detail=""
            mode=$(gsettings get "$sp" mode | tr -d "'")
            host=$(gsettings get "$sp.http" host | tr -d "'")
            port=$(gsettings get "$sp.http" port)
            if [[ "$mode" == manual ]]; then detail="  http://$host:$port"; fi
            say "System proxy: ${B}${mode}${R}${detail}"
            if [[ -f "$VERGE_YAML" ]]; then
                local v
                v=$(sed -n 's/^enable_system_proxy:[[:space:]]*//p' "$VERGE_YAML" | head -1)
                say "GUI setting:   enable_system_proxy=$v"
                if { [[ "$mode" == manual && "$v" != "true" ]] || [[ "$mode" != manual && "$v" == "true" ]]; }; then
                    warn "desynchronised: gsettings and verge.yaml disagree"
                fi
            fi
            ;;
        on|off|toggle)
            if [[ "$action" == toggle ]]; then
                if [[ "$(gsettings get "$sp" mode | tr -d "'")" == manual ]]; then
                    action=off
                else
                    action=on
                fi
            fi
            if [[ "$action" == on ]]; then
                gsettings set "$sp" use-same-proxy true
                gsettings set "$sp.http" host '127.0.0.1'
                gsettings set "$sp.http" port "$mixed"
                gsettings set "$sp.https" host '127.0.0.1'
                gsettings set "$sp.https" port "$mixed"
                gsettings set "$sp.socks" host '127.0.0.1'
                gsettings set "$sp.socks" port "$mixed"
                gsettings set "$sp" ignore-hosts "$(_bypass_list)"
                gsettings set "$sp" mode 'manual'
                _sync_verge enable_system_proxy true
                ok "system proxy on (127.0.0.1:$mixed)"
            else
                gsettings set "$sp" mode 'none'
                _sync_verge enable_system_proxy false
                ok "system proxy off"
            fi
            ;;
        *)
            die "usage: $PROG sysproxy [on|off|toggle|status]"
            ;;
    esac
}

# ── proxies ───────────────────────────────────────────────────────────────────

# Numbered group table — the index space for `use <n>`, `delay <n>`,
# `proxy list <n>` and `switch-auto --group <n>`.  Order: Selector groups first,
# then by name.  `cmd_proxies` and `_resolve_group` must both use this one list
# or the printed numbers stop matching what the resolver accepts.
_group_rows() {
    local prox_file="$_tmpdir/proxies.json"
    _api_json /proxies > "$prox_file" || { _api_error; return 1; }
    PROXIES_FILE="$prox_file" "$PY" - <<'PY'
import json, os
with open(os.environ["PROXIES_FILE"], encoding="utf-8") as f:
    d = json.load(f).get("proxies", {})
groups = [(n, p) for n, p in d.items()
          if p.get("type") in ("Selector", "URLTest", "Fallback", "LoadBalance")]
groups.sort(key=lambda x: (x[1].get("type") != "Selector", x[0]))
for i, (n, p) in enumerate(groups, 1):
    print(f"{i}\t{n}\t{p.get('type', '')}\t{p.get('now', '')}\t{len(p.get('all', []))}")
PY
}

cmd_proxies() {
    _require_api
    local rows
    rows=$(_group_rows) || return 1
    if [[ -z "$rows" ]]; then
        say "No proxy groups found."
        return 0
    fi
    ROWS="$rows" "$PY" - <<'PY'
import os
rows = [l.split("\t") for l in os.environ["ROWS"].splitlines() if l]
print(f"{'#':>3}  {'GROUP':<24} {'TYPE':<9} {'NOW':<34} NODES")
for idx, name, typ, now, n in rows:
    print(f"{idx:>3}  {name[:24]:<24} {typ:<9} {now[:34]:<34} {n}")
PY
}

_proxy_list_group() {
    local group="${1:-}" prox_file
    if [[ -z "$group" ]]; then
        cmd_proxies
        say ""
        info "usage: $PROG proxy list <group|#>   (then: $PROG use <group#> <node#>)"
        return 0
    fi
    _require_api
    group=$(_resolve_group "$group") || die "no such group index: $1   (see: $PROG proxies)"
    prox_file="$_tmpdir/group-proxies.json"
    _api_json /proxies > "$prox_file" || { _api_error; return 1; }
    PROXIES_FILE="$prox_file" GROUP="$group" "$PY" - <<'PY'
import json, os, re, sys
with open(os.environ["PROXIES_FILE"], encoding="utf-8") as f:
    d = json.load(f).get("proxies", {})
g = d.get(os.environ["GROUP"])
if not g:
    print(f"No such group: {os.environ['GROUP']}", file=sys.stderr)
    raise SystemExit(1)
now = g.get("now", "")
print(f"{g.get('name')} ({g.get('type')}) -> {now}")
print()
print(f"{'#':>3} {'':2} {'NODE':<44} {'TYPE':<10} {'DELAY':>8}")
for i, name in enumerate(g.get("all", []), 1):
    p = d.get(name, {})
    hist = p.get("history") or []
    delay = hist[-1].get("delay") if hist else None
    ds = f"{delay} ms" if delay and delay > 0 else "-"
    mark = "*" if name == now else " "
    typ = p.get("type", "?")
    if re.search(r"剩余流量|距离下次|套餐到期|官网|expire|traffic|reset", name, re.I):
        typ = "info"
    print(f"{i:>3} {mark:2} {name[:44]:<44} {typ:<10} {ds:>8}")
PY
}

# Resolve a group given either its name or the index printed by `proxies`.
_resolve_group() { # spec
    local spec="$1" rows
    [[ -n "$spec" ]] || return 1
    rows=$(_group_rows) || return 1
    GROUP_ROWS="$rows" SPEC="$spec" "$PY" - <<'PY'
import os
rows = [l.split("\t") for l in os.environ["GROUP_ROWS"].splitlines() if l]
spec = os.environ["SPEC"]
if spec in [r[1] for r in rows]:      # an exact name always wins over a number
    print(spec)
    raise SystemExit(0)
if spec.isdigit():
    i = int(spec)
    if 1 <= i <= len(rows):
        print(rows[i - 1][1])
        raise SystemExit(0)
    raise SystemExit(1)               # out of range
print(spec)                           # not a number: pass through as a name
PY
}

# Resolve a node in GROUP by name or by its index in the group's member list —
# the same numbering `proxy list GROUP` prints.
_resolve_member() { # group spec
    local group="$1" spec="$2" js
    [[ -n "$group" && -n "$spec" ]] || return 1
    js=$(_api_json "/proxies/$(_urlencode "$group")") || return 1
    MEMBERS="$js" SPEC="$spec" "$PY" - <<'PY'
import json, os, re, sys

INFO_RE = re.compile(r"剩余流量|距离下次|套餐到期|官网|expire|traffic|reset", re.I)
members = json.loads(os.environ["MEMBERS"]).get("all") or []
spec = os.environ["SPEC"]
if spec in members:                   # an exact name always wins over a number
    chosen = spec
elif spec.isdigit():
    i = int(spec)
    if not (1 <= i <= len(members)):
        raise SystemExit(1)
    chosen = members[i - 1]
else:
    print(spec)                       # not a number: pass through as a name
    raise SystemExit(0)

# "剩余流量：…" and friends are group members for display only; selecting one
# points the group at a non-node and silently breaks it.
if INFO_RE.search(chosen):
    print(f"{chosen} is a subscription-info entry, not a selectable node", file=sys.stderr)
    raise SystemExit(2)
print(chosen)
PY
}

_set_proxy() { # group node
    local group="$1" node="$2" body
    body=$(_json_name_body "$node")
    if _api PUT "/proxies/$(_urlencode "$group")" "$body"; then
        ok "$group -> $node"
    else
        _api_error
        return 1
    fi
}

# Populate a bash array from newline-separated stdin.
_read_lines() {
    local -n _arr="$1"
    _arr=()
    local line
    while IFS= read -r line; do
        if [[ -n "$line" ]]; then _arr+=("$line"); fi
    done
}

_choose_group() {
    local -a opts=()
    _read_lines opts < <(_api_json /proxies | "$PY" -c '
import json, sys
d = json.load(sys.stdin).get("proxies", {})
for n, p in d.items():
    if p.get("type") in ("Selector", "URLTest", "Fallback", "LoadBalance"):
        print(n)
')
    [[ ${#opts[@]} -gt 0 ]] || return 1
    if [[ -t 0 && -t 1 ]] && have fzf; then
        printf '%s\n' "${opts[@]}" | fzf --height=60% --reverse --prompt='group> '
        return
    fi
    local PS3="group> " opt
    select opt in "${opts[@]}"; do
        if [[ -n "${opt:-}" ]]; then printf '%s\n' "$opt"; return 0; fi
    done
    return 1
}

_choose_node() {
    local group="$1"
    local -a opts=()
    _read_lines opts < <(_api_json "/proxies/$(_urlencode "$group")" | "$PY" -c '
import json, sys
for n in json.load(sys.stdin).get("all", []):
    print(n)
')
    [[ ${#opts[@]} -gt 0 ]] || return 1
    if [[ -t 0 && -t 1 ]] && have fzf; then
        printf '%s\n' "${opts[@]}" | fzf --height=60% --reverse --prompt='node> '
        return
    fi
    local PS3="node> " opt
    select opt in "${opts[@]}"; do
        if [[ -n "${opt:-}" ]]; then printf '%s\n' "$opt"; return 0; fi
    done
    return 1
}

cmd_switch() {
    local group="${1:-}" node="${2:-}"
    _require_api

    if [[ -n "$group" ]]; then
        group=$(_resolve_group "$group") || die "no such group index: $1   (see: $PROG proxies)"
    else
        group=$(_choose_group) || die "no group selected"
    fi
    if [[ -n "$node" ]]; then
        node=$(_resolve_member "$group" "$node") \
            || die "cannot select that node in '$group' — see: $PROG proxy list '$group'"
    else
        node=$(_choose_node "$group") || die "no node selected"
    fi
    _set_proxy "$group" "$node"
}

cmd_use() {
    local group="${1:-}" node="${2:-}"
    [[ -n "$group" ]] || die "usage: $PROG use <group|#> [<node|#>]   (see: $PROG proxies)"
    _require_api
    group=$(_resolve_group "$group") || die "no such group index: $1   (see: $PROG proxies)"
    if [[ -z "$node" ]]; then
        _proxy_list_group "$group"
        info "now pick one: $PROG use <group#> <node#>"
        return 0
    fi
    node=$(_resolve_member "$group" "$node") \
        || die "cannot select that node in '$group' — see: $PROG proxy list '$group'"
    _set_proxy "$group" "$node"
}

cmd_delay() {
    _require_api
    local group="${1:-}" timeout="$DELAY_TIMEOUT"

    if [[ -z "$group" ]]; then
        group=$(_catch_all_group || true)
        if [[ -z "$group" ]]; then
            cmd_proxies
            say ""
            info "Usage: $PROG delay <group>"
            return 0
        fi
        info "No group given — testing the catch-all group (usage: $PROG delay <group|#>)"
    else
        group=$(_resolve_group "$group") || die "no such group index: $1   (see: $PROG proxies)"
    fi

    local enc_g enc_u max_wait results now gj
    enc_g=$(_urlencode "$group")
    enc_u=$(_urlencode "$DELAY_URL")
    max_wait=$(( timeout / 1000 + 12 ))

    say "Testing $group against $DELAY_URL (timeout ${timeout}ms)..."
    if ! _api GET "/group/$enc_g/delay?url=$enc_u&timeout=$timeout" "" "$max_wait"; then
        _api_error
        return 1
    fi
    results="$API_BODY"
    gj=$(_api_json "/proxies/$enc_g" || true)
    now=$(printf '%s' "$gj" | _json_path now || true)

    RESULTS="$results" NOW="$now" TIMEOUT_MS="$timeout" PROG="$PROG" \
        MEMBERS_JSON="$(printf '%s' "$gj" | _json_path all)" "$PY" - <<'PY'
import json, os, re

timeout = int(os.environ["TIMEOUT_MS"])
now = os.environ.get("NOW") or ""
try:
    members = json.loads(os.environ.get("MEMBERS_JSON") or "[]")
except Exception:
    members = []
idx = {n: i for i, n in enumerate(members, 1)}
d = json.loads(os.environ["RESULTS"] or "{}")
if not isinstance(d, dict) or not d:
    print("(no results — the controller returned nothing for this group)")
    raise SystemExit(1)

# Subscription-info entries are group members too ("剩余流量：…") but are never
# nodes; reporting them as 5000 ms "latencies" is pure noise.
INFO_RE = re.compile(r"剩余流量|距离下次|套餐到期|官网|expire|traffic|reset", re.I)
# DIRECT/REJECT are not proxies: their "delay" is this machine's own latency and
# would always sort first, so keep them out of the node ranking.
BYPASS = {"DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE", "DNS"}

def delay_of(val):
    """mihomo reports a FAILED test as the timeout value itself (delay == timeout).

    Treating that as a measurement is what made `delay` print "5000 ms" and
    "20/20 reachable" while 5 of those nodes were stone dead.
    """
    delay = val if isinstance(val, (int, float)) else (val or {}).get("delay", -1)
    if not isinstance(delay, (int, float)) or isinstance(delay, bool):
        return None
    if delay <= 0 or delay >= timeout:
        return None
    return int(delay)

ok_rows, dead_rows, info_rows, bypass_rows = [], [], [], []
for name, val in d.items():
    if INFO_RE.search(name):
        info_rows.append(name)
        continue
    if name.upper() in BYPASS:
        bypass_rows.append(name)
        continue
    delay = delay_of(val)
    if delay is None:
        dead_rows.append(name)
    else:
        ok_rows.append((delay, name))
ok_rows.sort()
dead_rows.sort()

def num(name):
    return f"{idx.get(name, 0) or '-':>3}"

def label(name):
    return f"{name[:44]:<44}" + ("*" if name == now else " ")

print(f"{'#':>3} {'NODE':<44}  {'DELAY':>9}")
for delay, name in ok_rows:
    print(f"{num(name)} {label(name)} {str(delay) + ' ms':>9}")
for name in dead_rows:
    print(f"{num(name)} {label(name)} {'TIMEOUT':>9}")

if info_rows:
    print()
    print("info entries (not nodes): " + ", ".join(info_rows))
if bypass_rows:
    print("not proxied (excluded from ranking): " + ", ".join(bypass_rows))

total = len(ok_rows) + len(dead_rows)
print()
print(f"{len(ok_rows)}/{total} reachable   (* = current selection: {now or 'unknown'})")
print("select one with: %s use <group#> <node#>" % os.environ.get("PROG", "clashctl"))
raise SystemExit(0 if ok_rows else 1)
PY
}

# Probe the delay of a proxy/group's CURRENT selection.  Prints the delay in
# ms on success; returns non-zero when the selection cannot reach the URL.
_probe_delay() { # name url [timeout_ms]
    local name="$1" url="$2" timeout="${3:-$DELAY_TIMEOUT}" delay
    local enc_n enc_u
    enc_n=$(_urlencode "$name")
    enc_u=$(_urlencode "$url")
    _api GET "/proxies/$enc_n/delay?url=$enc_u&timeout=$timeout" "" $(( timeout / 1000 + 8 )) || return 1
    delay=$(printf '%s' "$API_BODY" | _json_path delay)
    [[ "$delay" =~ ^[0-9]+$ ]] || return 1
    # mihomo returns the timeout value itself when the test failed; that is not
    # a latency and must not be accepted as a healthy node.
    (( delay > 0 && delay < timeout )) || return 1
    printf '%s' "$delay"
}

# ── real-path verification ────────────────────────────────────────────────────
#
# `/proxies/<x>/delay` and `/group/<x>/delay` make the *core* dial the URL
# through a node.  That proves the node is alive, but the request never crosses
# this machine's egress path: `mode`, the rule set, TUN and the fake-IP DNS are
# all bypassed.  So a drifted `mode: direct`, a wedged TUN or a rule pointing at
# DIRECT still yields a healthy "37 ms" while every real connection fails — the
# "switch-auto says verified, then test fails" bug.  These helpers are the only
# oracle switch-auto may call "verified": a real HTTP fetch from this machine,
# i.e. exactly the path `test` and ordinary applications use.

_catch_all_group() {
    local rules f
    rules=$(_api_json /rules 2>/dev/null || true)
    [[ -n "$rules" ]] || return 1
    f=$(mktemp "$_tmpdir/rules.XXXXXX")
    printf '%s' "$rules" > "$f"
    RULES_FILE="$f" "$PY" - <<'PY'
import json, os
try:
    with open(os.environ["RULES_FILE"], encoding="utf-8") as fh:
        rules = json.load(fh).get("rules", [])
except Exception:
    raise SystemExit(1)
for r in reversed(rules):
    if r.get("type") in ("Match", "Final"):
        name = r.get("proxy") or ""
        if name:
            print(name)
            raise SystemExit(0)
raise SystemExit(1)
PY
}

_mixed_port() {
    local mp
    mp=$(_cfg_get mixed-port 2>/dev/null || true)
    printf '%s' "${mp:-7897}"
}

_http_ok_code() {
    [[ "$1" =~ ^[0-9]+$ ]] || return 1
    (( 10#$1 >= 200 && 10#$1 < 400 ))
}

# _http_fetch URL [proxy_url] [connect_timeout] [max_time]
#   -> "code connect total err curl_exit"
# curl's -w line is printed on failure too (it carries %{errormsg}), so keep it:
# discarding it is what reduced every failure to "HTTP 0 connect -1.00s".  The
# curl exit code is kept as well so callers can tell a TIMEOUT (28) from a hard
# path failure — a slow host must not be reported as a broken local path.
_http_fetch() {
    local url="$1" proxy="${2:-}"
    local ct="${3:-${SWITCH_AUTO_CONNECT_TIMEOUT:-${TEST_CONNECT_TIMEOUT:-15}}}"
    local mt="${4:-${SWITCH_AUTO_MAX_TIME:-${TEST_MAX_TIME:-25}}}" out rc
    local -a cargs=(curl -o /dev/null -s -w '%{http_code} %{time_connect} %{time_total} %{errormsg}'
                    --connect-timeout "$ct" --max-time "$mt")
    [[ -n "$proxy" ]] && cargs+=(--proxy "$proxy")
    out=$("${cargs[@]}" "$url" 2>/dev/null) && rc=0 || rc=$?
    if [[ -z "$out" ]]; then
        printf '0 -1 -1 curl produced no result %s' "$rc"
    else
        printf '%s %s' "$out" "$rc"
    fi
}

# _e2e_verify -> 0 real path works, 1 only the proxy port works, 2 nothing
# works.  Sets E2E_KIND=direct|proxy|none, E2E_MSG (success summary), E2E_URL /
# E2E_CODE / E2E_ERR (first/representative failure).
#
# EVERY verify URL must pass, exactly as `test` requires: accepting "any target
# works" is how a half-broken path still got reported as verified.
_e2e_verify() {
    local -a urls=("${SWITCH_AUTO_VERIFY_URLS[@]}")
    E2E_KIND=none E2E_MSG="" E2E_URL="" E2E_HOST="" E2E_ERR=""
    local url res code total errtxt rc proxy summary timeouts=0

    for url in "${urls[@]}"; do
        res=$(_http_fetch "$url")
        read -r code _ total errtxt rc <<< "$res"
        if ! _http_ok_code "$code"; then
            # These links drop TLS/QUIC intermittently; one failed connection is
            # not evidence, so retry once before drawing any conclusion.
            res=$(_http_fetch "$url")
            read -r code _ total errtxt rc <<< "$res"
        fi
        if _http_ok_code "$code"; then
            summary="$(printf '%s' "$url" | sed 's#^[a-z]*://##; s#/$##') HTTP $((10#$code)) (${total}s)"
            E2E_MSG="${E2E_MSG:+$E2E_MSG, }$summary"
        else
            if [[ "$rc" == "28" ]]; then timeouts=$((timeouts + 1)); fi
            [[ -n "$E2E_URL" ]] || {
                E2E_URL="$url"
                E2E_HOST=$(printf '%s' "$url" | sed 's#^[a-z]*://##; s#/$##')
                E2E_ERR="$errtxt"
            }
        fi
    done
    if [[ -z "$E2E_URL" ]]; then
        E2E_KIND=direct
        return 0
    fi
    # A timeout is ambiguous (host slow vs path broken).  The proxy-port probe
    # would succeed simply because it answered faster, so do not draw the
    # "local path is broken" conclusion from it.
    if (( timeouts > 0 )); then
        return 2
    fi

    # 2) the same fetch through the mixed port: if every target passes there, the
    #    node and the rule set are fine and the local TUN/DNS path is what broke.
    proxy="http://127.0.0.1:$(_mixed_port)"
    local proxy_ok=1
    summary=""
    for url in "${urls[@]}"; do
        res=$(_http_fetch "$url" "$proxy")
        read -r code _ total errtxt rc <<< "$res"
        if _http_ok_code "$code"; then
            summary="${summary:+$summary, }$(printf '%s' "$url" | sed 's#^[a-z]*://##; s#/$##') HTTP $((10#$code)) (${total}s)"
        else
            proxy_ok=0
        fi
    done
    if (( proxy_ok )); then
        E2E_KIND=proxy
        E2E_MSG="$summary"
        return 1
    fi
    return 2
}

# The node delivered a request through the mixed port while no real request from
# this machine succeeded: mode/TUN/DNS/rules are broken, so no switch helps.
_local_path_failure() { # group node
    err "$1: the real request failed (${E2E_HOST:-probe}: ${E2E_ERR:-no response}),"
    err "  while the same fetch through the proxy port :$(_mixed_port) succeeded."
    err "  The node '${2:-current}' is delivering traffic, so the difference is the local"
    err "  path (mode / TUN / DNS / rule set) — switching nodes cannot fix that."
    err "  inspect: $PROG doctor   |   $PROG mode   |   $PROG tun status"
    err "  repair:  $PROG mode rule   |   $PROG tun on   |   $PROG restart"
}

cmd_switch_auto() {
    _require_api
    local all=0 dry=0 group_filter=""
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --all) all=1; shift ;;
            --dry-run) dry=1; shift ;;
            --group) group_filter="${2:-}"; shift 2 ;;
            -*) die "unknown option: $1" ;;
            *) group_filter="$1"; shift ;;
        esac
    done

    if [[ -n "$group_filter" ]]; then
        local group_spec="$group_filter"
        group_filter=$(_resolve_group "$group_filter") \
            || die "no such group index: $group_spec   (see: $PROG proxies)"
    fi

    case "$group_filter" in
        *[Rr]eject*|*直连*)
            die "refusing to auto-switch policy group '$group_filter' (DIRECT/REJECT bypass the rules)"
            ;;
    esac

    # Rules are bypassed in `direct` mode, so no group selection can affect real
    # traffic while the core's own delay probes still pass.  Repair the
    # documented drift before touching any group.
    local mode want
    mode=$(_cfg_get mode 2>/dev/null || true)
    if [[ "$mode" == "direct" ]]; then
        want=$(sed -n 's/^[[:space:]]*mode:[[:space:]]*//p' "$CLASH_CONFIG" 2>/dev/null | head -1 | tr -d '"'"'"' \r')
        case "$want" in rule|global) ;; *) want=rule ;; esac
        warn "mode is 'direct': rules and groups are bypassed, so no node switch can help"
        if _api PATCH /configs "{\"mode\":\"$want\"}"; then
            ok "mode: direct -> $want"
            mode="$want"
        else
            _api_error
            err "cannot restore mode '$want' — run: $PROG mode rule"
            return 3
        fi
    fi
    if [[ "$mode" == "global" ]]; then
        warn "mode is 'global': rules are bypassed; only the GLOBAL group matters (use --group GLOBAL)"
    fi

    local prox_file="$_tmpdir/auto-proxies.json"
    local rules_file="$_tmpdir/auto-rules.json"
    _api_json /proxies > "$prox_file" || { _api_error; return 1; }
    _api_json /rules > "$rules_file" || printf '{"rules":[]}' > "$rules_file"

    local groups catch_all
    groups=$(PROXIES_FILE="$prox_file" RULES_FILE="$rules_file" ALL="$all" FILTER="$group_filter" "$PY" - <<'PY'
import json, os, re

with open(os.environ["PROXIES_FILE"], encoding="utf-8") as f:
    proxies = json.load(f).get("proxies", {})
try:
    with open(os.environ["RULES_FILE"], encoding="utf-8") as f:
        rules = json.load(f).get("rules", [])
except Exception:
    rules = []

BLOCK_NAMES = {"DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE", "DNS"}
BLOCK_TYPES = {"Direct", "Reject", "RejectDrop", "Pass", "Compatible", "Dns"}
GROUP_TYPES = {"Selector", "URLTest", "Fallback", "LoadBalance", "Relay"}

def resolves_direct(name, depth=0):
    if depth > 8:
        return False
    p = proxies.get(name)
    if not p:
        return True
    t = p.get("type", "")
    if name.upper() in BLOCK_NAMES or t in BLOCK_TYPES:
        return True
    if t in GROUP_TYPES:
        now = p.get("now")
        if not now or now == name:
            return not now
        return resolves_direct(now, depth + 1)
    return False

def policy_group(name, p):
    # Groups that exist to bypass or block traffic must never be auto-switched.
    if re.search(r"reject|直连|direct", name, re.I):
        return True
    members = p.get("all") or []
    if not members:
        return True
    return resolves_direct(members[0])

filt = os.environ.get("FILTER") or ""
catch_all = ""
for r in reversed(rules):
    if r.get("type") in ("Match", "Final"):
        catch_all = r.get("proxy") or ""
        break

if filt:
    targets = [filt] if filt in proxies else []
elif os.environ.get("ALL") == "1":
    targets = [n for n, p in proxies.items()
               if p.get("type") in ("Selector", "URLTest", "Fallback")
               and n != "GLOBAL" and not policy_group(n, p)]
else:
    if catch_all and catch_all in proxies:
        targets = [catch_all]
    else:
        targets = [n for n, p in proxies.items()
                   if p.get("type") == "Selector"
                   and ("漏网之鱼" in n or "节点选择" in n)][:1]

print("\n".join(targets))
PY
)
    if [[ -z "$groups" ]]; then
        warn "no switchable group found (no MATCH rule? use --group or --all)"
        return 1
    fi
    catch_all=$(PROXIES_FILE="$prox_file" RULES_FILE="$rules_file" "$PY" - <<'PY'
import json, os
try:
    with open(os.environ["RULES_FILE"], encoding="utf-8") as f:
        rules = json.load(f).get("rules", [])
except Exception:
    rules = []
for r in reversed(rules):
    if r.get("type") in ("Match", "Final"):
        print(r.get("proxy") or "")
        break
PY
)

    local overall_best=999999 overall_node="" overall_group="" overall_verified=0 failed=0
    local enc_u
    enc_u=$(_urlencode "$DELAY_URL")
    local verify_url="${VERIFY_URL:-https://www.google.com/generate_204}"

    say "Delay-testing against $DELAY_URL"
    say ""

    while IFS= read -r group; do
        [[ -n "$group" ]] || continue
        local enc_g delay_file max_wait now now_desc label
        enc_g=$(_urlencode "$group")
        delay_file="$_tmpdir/auto-delay.json"
        max_wait=$(( DELAY_TIMEOUT / 1000 * 6 + 20 ))
        label="$group"
        if [[ "$group" == "$catch_all" ]]; then label="$group (catch-all)"; fi

        if ! _api GET "/group/$enc_g/delay?url=$enc_u&timeout=$DELAY_TIMEOUT" "" "$max_wait"; then
            warn "$label: delay test failed (HTTP ${API_CODE:-?})"
            failed=1
            continue
        fi
        printf '%s' "$API_BODY" > "$delay_file"

        local -a cands=()
        mapfile -t cands < <(PROXIES_FILE="$prox_file" GROUP="$group" DELAY_FILE="$delay_file" \
                             TIMEOUT_MS="$DELAY_TIMEOUT" "$PY" - <<'PY'
import json, os, re

with open(os.environ["PROXIES_FILE"], encoding="utf-8") as f:
    proxies = json.load(f).get("proxies", {})
with open(os.environ["DELAY_FILE"], encoding="utf-8") as f:
    delays = json.load(f)
timeout = int(os.environ.get("TIMEOUT_MS") or 5000)

BLOCK_NAMES = {"DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE", "DNS"}
BLOCK_TYPES = {"Direct", "Reject", "RejectDrop", "Pass", "Compatible", "Dns"}
GROUP_TYPES = {"Selector", "URLTest", "Fallback", "LoadBalance", "Relay"}
INFO_RE = re.compile(r"剩余流量|距离下次|套餐到期|官网|expire|traffic|reset", re.I)

def resolves_direct(name, depth=0):
    if depth > 8:
        return False
    p = proxies.get(name)
    if not p:
        return True
    t = p.get("type", "")
    if name.upper() in BLOCK_NAMES or t in BLOCK_TYPES:
        return True
    if t in GROUP_TYPES:
        now = p.get("now")
        if not now or now == name:
            return not now
        return resolves_direct(now, depth + 1)
    return False

def usable(name):
    p = proxies.get(name)
    if not p:
        return False
    t = p.get("type", "")
    if name.upper() in BLOCK_NAMES or t in BLOCK_TYPES:
        return False
    if INFO_RE.search(name):
        return False
    # NB: mihomo's /proxies never exposes node "server"/"port" (they are
    # secrets), so requiring p.get("server") silently rejected EVERY real node
    # and left only nested groups as candidates — which is why switch-auto
    # always "kept" the group and never fixed anything.
    if resolves_direct(name):
        return False
    return True

rows = []
for name, val in (delays.items() if isinstance(delays, dict) else []):
    delay = val if isinstance(val, (int, float)) else (val or {}).get("delay", -1)
    # delay == timeout is mihomo's "test failed" sentinel, not a latency.
    if not delay or delay <= 0 or delay >= timeout:
        continue
    if not usable(name):
        continue
    rows.append((delay, name))
rows.sort()
for delay, name in rows:
    print(f"{name}\t{delay}")
PY
)

        now=$(_api_json "/proxies/$enc_g" | _json_path now || true)
        now_desc="${now:-(none)}"

        # Is the current selection itself a group?  Then its own URLTest/Fallback
        # stays in charge: keep it whenever the real path works, and never
        # replace it with a pinned node on a noisy group-delay measurement.
        local now_type=""
        if [[ -n "$now" ]]; then
            now_type=$(PROXIES_FILE="$prox_file" NOW="$now" "$PY" - <<'PY'
import json, os
try:
    with open(os.environ["PROXIES_FILE"], encoding="utf-8") as f:
        p = json.load(f).get("proxies", {}).get(os.environ["NOW"], {})
    print(p.get("type", "") or "")
except Exception:
    print("")
PY
)
        fi

        if [[ ${#cands[@]} -eq 0 ]]; then
            warn "$label: no reachable non-DIRECT/REJECT candidate"
            failed=1
            continue
        fi

        local best_delay="${cands[0]##*$'\t'}"
        local current_line="" current_cdelay="" margin="${SWITCH_AUTO_MARGIN:-20}" line
        for line in "${cands[@]}"; do
            if [[ "${line%%$'\t'*}" == "$now" ]]; then
                current_line="$line"
                current_cdelay="${line##*$'\t'}"
                break
            fi
        done

        local keep_pref=0 keep_reason=""
        if [[ -n "$current_line" ]] && (( current_cdelay <= best_delay + margin )); then
            keep_pref=1
            keep_reason="${current_cdelay} ms; best ${best_delay} ms within ${margin} ms"
        fi
        case "$now_type" in
            Selector|URLTest|Fallback|LoadBalance|Relay)
                keep_pref=1
                keep_reason="${keep_reason:+$keep_reason; }a group, so its own auto-selection stays in charge"
                ;;
        esac

        if [[ "$dry" == 1 ]]; then
            say "  ${CYN}${label}${R}: current ${now_desc}"
            local n=0
            for line in "${cands[@]}"; do
                n=$((n+1))
                if (( n > 5 )); then break; fi
                say "    candidate ${line%%$'\t'*} (${line##*$'\t'} ms)"
            done
            if (( keep_pref )); then
                say "    would keep ${now} ${keep_reason:+(${keep_reason})}"
                if (( ${current_cdelay:-$best_delay} < overall_best )); then
                    overall_best=${current_cdelay:-$best_delay}
                    overall_node=$now
                    overall_group=$group
                fi
            else
                say "    would switch ${now_desc} -> ${cands[0]%%$'\t'*} (${best_delay} ms)"
                if (( best_delay < overall_best )); then
                    overall_best=$best_delay
                    overall_node=${cands[0]%%$'\t'*}
                    overall_group=$group
                fi
            fi
            continue
        fi

        say "  ${CYN}${label}${R}: current ${now_desc}"

        local prev="$now" prev_desc="$now_desc" prev_e2e_bad=0
        local success=0 tried=0 e2e_fail=0 cand cdelay vdelay

        # Stickiness: a working selection is left alone, and so is a nested group
        # that is in charge of its own children.  Prevents churn every run.
        # "Working" means a real request from this machine, not a core-side probe.
        if (( keep_pref )); then
            if _e2e_verify; then
                say "    keeping ${now} (${keep_reason}; this machine reaches ${E2E_MSG})"
                overall_verified=1
                if (( ${current_cdelay:-$best_delay} < overall_best )); then
                    overall_best=${current_cdelay:-$best_delay}
                    overall_node=$now
                    overall_group=$group
                fi
                continue
            fi
            prev_e2e_bad=1
            if [[ "$E2E_KIND" == proxy ]]; then
                _local_path_failure "$label" "$now"
                return 3
            fi
            warn "    current ${now} is within the margin but the real-path check failed (${E2E_HOST}: ${E2E_ERR:-no response}); switching"
        fi

        for line in "${cands[@]}"; do
            tried=$((tried+1))
            if (( tried > 5 )); then break; fi
            cand=${line%%$'\t'*}
            cdelay=${line##*$'\t'}

            # Pre-flight: the candidate's own delay probe.  Cheap and per-node,
            # but the CORE makes that request, so it only filters candidates —
            # it never proves that a connection from this machine works.
            if ! vdelay=$(_probe_delay "$cand" "$verify_url" "$DELAY_TIMEOUT"); then
                if ! vdelay=$(_probe_delay "$cand" "$DELAY_URL" "$DELAY_TIMEOUT"); then
                    warn "    ${cand}: ${cdelay} ms but the node probe failed; skipping"
                    continue
                fi
            fi

            if [[ "$cand" == "$prev" ]]; then
                if [[ "$prev_e2e_bad" == 1 ]]; then
                    continue
                fi
                if _e2e_verify; then
                    say "    keeping ${cand} (probe ${vdelay} ms; this machine reaches ${E2E_MSG})"
                    success=1
                    overall_verified=1
                    if (( vdelay < overall_best )); then
                        overall_best=$vdelay
                        overall_node=$cand
                        overall_group=$group
                    fi
                    break
                fi
                prev_e2e_bad=1
                e2e_fail=$((e2e_fail + 1))
                if [[ "$E2E_KIND" == proxy ]]; then
                    _local_path_failure "$label" "$cand"
                    return 3
                fi
                warn "    ${cand}: real-path check failed (${E2E_HOST}: ${E2E_ERR:-no response})"
                if (( e2e_fail >= 3 )); then
                    warn "    three candidates failed the real-path check; not cycling through more"
                    break
                fi
                continue
            fi

            say "    Trying ${cand} (${cdelay} ms, probe ${vdelay} ms)..."
            if ! _set_proxy "$group" "$cand" >/dev/null; then
                warn "    switch to ${cand} failed; reverting"
                if [[ -n "$prev" ]]; then _set_proxy "$group" "$prev" >/dev/null || true; fi
                continue
            fi

            # Post-flight: the switch only counts once a real request from this
            # machine succeeds — the same check `test` performs.
            if _e2e_verify; then
                say "    Switching ${label}: ${prev_desc} -> ${cand} (${cdelay} ms; this machine reaches ${E2E_MSG})"
                success=1
                overall_verified=1
                if (( cdelay < overall_best )); then
                    overall_best=$cdelay
                    overall_node=$cand
                    overall_group=$group
                fi
                break
            fi

            if [[ "$E2E_KIND" == proxy ]]; then
                warn "    ${cand}: node and rules work (proxy port OK) but the real path does not; reverting"
                if [[ -n "$prev" ]]; then _set_proxy "$group" "$prev" >/dev/null || true; fi
                _local_path_failure "$label" "$cand"
                return 3
            fi
            warn "    ${cand}: node probe ok (${vdelay} ms) but the real-path check failed (${E2E_HOST}: ${E2E_ERR:-no response}); reverting"
            if [[ -n "$prev" ]]; then _set_proxy "$group" "$prev" >/dev/null || true; fi
            e2e_fail=$((e2e_fail + 1))
            if (( e2e_fail >= 3 )); then
                warn "    three candidates failed the real-path check; not cycling through more"
                break
            fi
        done

        if [[ "$success" != 1 ]]; then
            warn "$label: no candidate passed the real-path check"
            failed=1
        fi
    done <<< "$groups"

    say ""
    if [[ -n "$overall_node" ]]; then
        if [[ "$dry" == 1 ]]; then
            say "Summary: best ${B}${overall_node}${R} in ${overall_group} (${overall_best} ms; dry-run, nothing switched)"
        elif [[ "$overall_verified" == 1 ]]; then
            say "Summary: selected ${B}${overall_node}${R} in ${overall_group} (${overall_best} ms; this machine's traffic verified by real HTTP fetches)"
        else
            say "Summary: best ${B}${overall_node}${R} in ${overall_group} (${overall_best} ms)"
        fi
    else
        if [[ "$failed" == 1 ]]; then
            say "Summary: nothing verified — the nodes answered the core probe but this machine's"
            say "         traffic did not; see the checks above"
        else
            say "Summary: no reachable non-DIRECT/REJECT nodes"
        fi
        return 1
    fi
    return "$failed"
}

# ── connectivity test ─────────────────────────────────────────────────────────

cmd_test() {
    local json=0 force_proxy=0
    local urls=()
    local connect_timeout="${TEST_CONNECT_TIMEOUT:-15}"
    local max_time="${TEST_MAX_TIME:-25}"

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --json) json=1; shift ;;
            --proxy) force_proxy=1; shift ;;
            --connect-timeout) connect_timeout="${2:?}"; shift 2 ;;
            --max-time) max_time="${2:?}"; shift 2 ;;
            -*) die "unknown option: $1" ;;
            *) urls+=("$1"); shift ;;
        esac
    done

    [[ ${#urls[@]} -gt 0 ]] || urls=("https://github.com" "https://www.gstatic.com/generate_204")

    local -a cargs=(curl -o /dev/null -s -w '%{http_code} %{time_connect} %{time_total} %{errormsg}'
                    --connect-timeout "$connect_timeout" --max-time "$max_time")
    if [[ "$force_proxy" == 1 ]]; then
        if _api_discover; then
            local mp
            mp=$(_cfg_get mixed-port 2>/dev/null || true)
            cargs+=(--proxy "http://127.0.0.1:${mp:-7897}")
        else
            warn "--proxy requested but the core is down; testing direct"
        fi
    fi

    local all_ok=0 entries="" url result code connect total name entry okv errmsg
    for url in "${urls[@]}"; do
        # Keep curl's -w line even on failure: it carries %{errormsg}, which is
        # the only clue when a request dies before the TCP connect (DNS, TLS).
        result=$("${cargs[@]}" "$url" 2>/dev/null || true)
        code=0; connect=-1; total=-1; okv=0; errmsg=""
        if [[ -n "$result" ]]; then
            read -r code connect total errmsg <<< "$result"
            if [[ "$code" =~ ^[0-9]+$ ]]; then
                code=$((10#$code))
            else
                code=0
            fi
            if (( code >= 200 && code < 400 )); then okv=1; else all_ok=1; fi
        else
            all_ok=1
            errmsg="curl produced no result"
        fi

        if [[ "$json" == 1 ]]; then
            entry=$("$PY" -c '
import json, sys
url, code, connect, total, okv, errmsg = sys.argv[1:7]
print(json.dumps({"url": url, "http_code": int(float(code or 0)),
                  "connect": float(connect or -1), "total": float(total or -1),
                  "ok": okv == "1", "error": errmsg}))
' "$url" "$code" "$connect" "$total" "$okv" "$errmsg")
            entries+="${entries:+,}$entry"
        else
            name=$("$PY" -c 'import sys, urllib.parse; print(urllib.parse.urlsplit(sys.argv[1]).hostname or sys.argv[1])' "$url" 2>/dev/null || echo "$url")
            if [[ "$okv" == 1 ]]; then
                printf "  %-28s HTTP %-3s  connect %6.2fs  total %6.2fs\n" "$name" "$code" "$connect" "$total"
            else
                printf "  %-28s %sFAIL%s HTTP %-3s  connect %6.2fs  total %6.2fs  %s\n" \
                    "$name" "$RED" "$R" "$code" "${connect:--1}" "${total:--1}" "$errmsg"
            fi
        fi
    done

    if [[ "$json" == 1 ]]; then
        printf '[%s]\n' "$entries"
        return "$all_ok"
    fi

    say ""
    if [[ "$all_ok" == 0 ]]; then
        ok "VPN is working correctly."
    else
        err "one or more targets unreachable — try: $PROG status  |  $PROG switch-auto"
        # Distinguish a broken local path from a dead node: that decides whether
        # switch-auto can help at all.
        local mp res c2 tmode
        tmode=$(_cfg_get mode 2>/dev/null || true)
        if [[ "$tmode" == "direct" ]]; then
            err "mode is 'direct' — every connection bypasses the rules and groups; run: $PROG mode rule"
        fi
        mp=$(_mixed_port)
        res=$(_http_fetch "${urls[0]}" "http://127.0.0.1:$mp" "$connect_timeout" "$max_time")
        c2=${res%% *}
        if [[ "$tmode" != "direct" ]] && _http_ok_code "$c2"; then
            err "direct/TUN traffic fails but the proxy port :${mp} works — the node is fine, the local path is not."
            err "  check: $PROG mode   |   $PROG tun status   |   $PROG doctor"
        fi
    fi
    return "$all_ok"
}

# ── connections / logs / traffic ──────────────────────────────────────────────

cmd_connections() {
    local action="${1:-list}"
    _require_api

    case "$action" in
        list|"")
            local js
            js=$(_api_json /connections) || { _api_error; return 1; }
            CONNS="$js" "$PY" - <<'PY'
import json, os
d = json.loads(os.environ["CONNS"] or "{}")
conns = d.get("connections") or []
if not conns:
    print("No active connections.")
    raise SystemExit(0)
print(f"{'NET':<5} {'HOST / DEST':<48} {'CHAIN':<28} PROCESS")
for c in conns[:40]:
    m = c.get("metadata") or {}
    host = m.get("host") or m.get("destinationIP") or "?"
    dest = f"{host}:{m.get('destinationPort','?')}"
    chain = " -> ".join(c.get("chains") or []) or "-"
    print(f"{m.get('network',''):<5} {dest[:48]:<48} {chain[:28]:<28} {m.get('process','') or '-'}")
if len(conns) > 40:
    print(f"... {len(conns)-40} more")
PY
            ;;
        close)
            local filter="${2:-}"
            if [[ "$filter" == "--all" || -z "$filter" ]]; then
                if _api DELETE /connections; then ok "all connections closed"; else _api_error; return 1; fi
                return
            fi
            local js ids
            js=$(_api_json /connections) || return 1
            ids=$(CONNS="$js" FILTER="$filter" "$PY" - <<'PY'
import json, os
d = json.loads(os.environ["CONNS"]).get("connections") or []
f = os.environ["FILTER"].lower()
for c in d:
    m = c.get("metadata") or {}
    blob = " ".join(str(x) for x in (m.get("host"), m.get("destinationIP"),
                                     m.get("process"), c.get("rule")) if x).lower()
    if f in blob:
        print(c["id"])
PY
)
            if [[ -z "$ids" ]]; then warn "no connections matched '$filter'"; return 1; fi
            local n=0 id
            while IFS= read -r id; do
                if _api DELETE "/connections/$id" >/dev/null; then n=$((n+1)); fi
            done <<< "$ids"
            ok "closed $n connection(s)"
            ;;
        *)
            die "usage: $PROG connections [list|close [filter|--all]]"
            ;;
    esac
}

cmd_log() {
    if have mihomosh && [[ -t 1 ]]; then
        exec mihomosh inspect log
    fi
    _require_api
    info "Streaming /logs (Ctrl-C to stop)..."
    if [[ "$API_KIND" == socket ]]; then
        curl -sN --unix-socket "$API_SOCK" "http://localhost/logs?level=info"
    else
        curl -sN ${SECRET:+-H "Authorization: Bearer $SECRET"} "${API_URL:-http://127.0.0.1:$API_PORT}/logs?level=info"
    fi
}

cmd_traffic() {
    if have mihomosh && [[ -t 1 ]]; then
        exec mihomosh inspect traffic
    fi
    die "traffic view needs mihomosh (install: eget SamuNatsu/mihomosh)"
}

# ── profiles (command surface) ────────────────────────────────────────────────

cmd_profile() {
    local action="${1:-list}"
    shift || true

    case "$action" in
        list|ls)
            _profile_list
            ;;
        use|switch)
            cmd_profile_use "${1:-}"
            ;;
        update)
            cmd_profile_update "${1:-current}"
            ;;
        show)
            local uid
            uid=$(_profile_resolve "${1:-}") || die "unknown profile: ${1:-}"
            _profile_list | grep -F "$uid" || true
            ;;
        add)
            cmd_profile_add "$@"
            ;;
        remove|rm)
            cmd_profile_remove "$@"
            ;;
        *)
            die "usage: $PROG profile [list|use <id>|update [id|all]|show <id>|add <url> [name]|remove <id>]"
            ;;
    esac
}

cmd_profile_use() {
    local target="${1:-}" uid name cur
    if [[ -z "$target" ]]; then
        _profile_list
        die "usage: $PROG profile use <index|uid|name>"
    fi
    uid=$(_profile_resolve "$target") || die "unknown profile: $target"
    cur=$(_profile_current)
    name=$(_profile_field "$uid" name 2>/dev/null || echo "$uid")

    if [[ "$uid" == "$cur" ]]; then
        ok "profile '$name' is already active"
        return 0
    fi

    _lock
    local gui_was=0
    if [[ -n "$(_gui_pid)" ]]; then gui_was=1; fi

    if [[ "$gui_was" == 1 ]]; then
        info "Stopping Clash Verge to change profiles..."
        GUI_RESTORE_PENDING=1
        _gui_stop
    fi

    info "Activating profile: $name [$uid]"
    _profiles_edit set-current "$uid"

    if [[ "$gui_was" == 1 ]]; then
        info "Restarting Clash Verge with the new profile..."
        _gui_start || die "could not restart the GUI"
        if ! _wait_api "$START_TIMEOUT"; then
            err "core did not start with profile $uid — revert with: $PROG profile use $cur"
            return 1
        fi
        GUI_RESTORE_PENDING=0
        ok "profile $name is active (mihomo $(_mihomo_version))"
    else
        ok "profile $name set; it will apply on the next '$PROG start'"
    fi
}

cmd_profile_update() {
    local target="${1:-current}"
    local all=0
    if [[ "$target" == "all" || "$target" == "--all" ]]; then all=1; fi

    _need_yaml_py
    _lock

    local -a uids=() names=() tmps=() extras=()
    local uid name url out hdr meta counts js

    if [[ "$all" == 1 ]]; then
        js=$(_profile_json) || die "cannot read $PROFILES_YAML"
        while IFS=$'\t' read -r uid name; do
            if [[ -n "$uid" ]]; then uids+=("$uid"); names+=("$name"); fi
        done < <(PROFILE_JSON="$js" "$PY" - <<'PY'
import json, os
d = json.loads(os.environ["PROFILE_JSON"])
for i in d.get("items", []):
    if i.get("type") == "remote":
        print(f"{i.get('uid')}\t{i.get('name') or i.get('uid')}")
PY
)
    else
        uid=$(_profile_resolve "$target") || die "unknown profile: $target"
        name=$(_profile_field "$uid" name 2>/dev/null || echo "$uid")
        uids+=("$uid"); names+=("$name")
    fi

    if [[ ${#uids[@]} -eq 0 ]]; then die "no remote profiles to update"; fi

    local expected_file="$_tmpdir/expected.txt"
    local active_uid
    active_uid=$(_profile_current)
    : > "$expected_file"

    # Download and validate everything before touching the running proxy.
    local i
    for i in "${!uids[@]}"; do
        uid="${uids[$i]}"; name="${names[$i]}"
        url=$(_profile_field "$uid" url 2>/dev/null || true)
        if [[ -z "$url" ]]; then err "$name: no subscription URL"; return 1; fi

        say "${B}Updating${R} $name [$uid]"
        out="$_tmpdir/$uid.yaml"; hdr="$_tmpdir/$uid.hdr"
        if ! _download_profile "$url" "$out" "$hdr"; then
            err "$name: download failed"
            return 1
        fi
        if ! counts=$(_validate_profile "$out"); then
            err "$name: downloaded file is not a valid Clash config"
            return 1
        fi
        meta=$(_userinfo_json "$hdr")
        read -r np ng nr <<< "$counts"
        say "  $np proxies, $ng groups, $nr rules"
        tmps+=("$out"); extras+=("$meta")
        if [[ "$uid" == "$active_uid" ]]; then
            _expected_groups_json "$out" >> "$expected_file"
        fi
    done

    local gui_was=0
    if [[ -n "$(_gui_pid)" ]]; then gui_was=1; fi
    local backup="$_tmpdir/backup"
    mkdir -p "$backup"

    if [[ "$gui_was" == 1 ]]; then
        info "Stopping Clash Verge to install the new profile(s)..."
        GUI_RESTORE_PENDING=1
        _gui_stop
    fi

    cp -f "$PROFILES_YAML" "$backup/profiles.yaml"
    local now installed=0
    now=$(date +%s)

    for i in "${!uids[@]}"; do
        uid="${uids[$i]}"
        if [[ -f "$PROFILES_DIR/$uid.yaml" ]]; then cp -f "$PROFILES_DIR/$uid.yaml" "$backup/$uid.yaml"; fi
        if ! mv -f "${tmps[$i]}" "$PROFILES_DIR/$uid.yaml"; then
            err "could not install $PROFILES_DIR/$uid.yaml"
            break
        fi
        chmod 644 "$PROFILES_DIR/$uid.yaml" 2>/dev/null || true
        if ! _profiles_edit update-meta "$uid" "$now" "${extras[$i]}"; then
            err "could not update profiles.yaml for $uid"
            break
        fi
        installed=$((installed+1))
    done

    if [[ "$installed" -ne ${#uids[@]} ]]; then
        err "install failed — rolling back"
        cp -f "$backup/profiles.yaml" "$PROFILES_YAML"
        for i in "${!uids[@]}"; do
            uid="${uids[$i]}"
            if [[ -f "$backup/$uid.yaml" ]]; then cp -f "$backup/$uid.yaml" "$PROFILES_DIR/$uid.yaml"; fi
        done
        if [[ "$gui_was" == 1 ]]; then _gui_start; GUI_RESTORE_PENDING=0; fi
        return 1
    fi

    if [[ "$gui_was" == 0 ]]; then
        GUI_RESTORE_PENDING=0
        ok "subscription file(s) updated; they will apply on the next '$PROG start'"
        return 0
    fi

    info "Restarting Clash Verge to regenerate the runtime config..."
    if ! _gui_start; then
        err "could not restart the GUI — rolling back"
        cp -f "$backup/profiles.yaml" "$PROFILES_YAML"
        for i in "${!uids[@]}"; do
            uid="${uids[$i]}"
            if [[ -f "$backup/$uid.yaml" ]]; then cp -f "$backup/$uid.yaml" "$PROFILES_DIR/$uid.yaml"; fi
        done
        return 1
    fi

    if ! _wait_api "$START_TIMEOUT"; then
        err "core did not start after the update — rolling back"
        _gui_stop
        cp -f "$backup/profiles.yaml" "$PROFILES_YAML"
        for i in "${!uids[@]}"; do
            uid="${uids[$i]}"
            if [[ -f "$backup/$uid.yaml" ]]; then cp -f "$backup/$uid.yaml" "$PROFILES_DIR/$uid.yaml"; fi
        done
        _gui_start
        GUI_RESTORE_PENDING=0
        return 1
    fi

    # Verify the new groups are actually present in the runtime config.
    local prox_file="$_tmpdir/verify-proxies.json"
    _api_json /proxies > "$prox_file" || printf '{}' > "$prox_file"
    if PROXIES_FILE="$prox_file" EXPECTED_FILE="$expected_file" "$PY" - <<'PY'
import json, os, sys
with open(os.environ["PROXIES_FILE"], encoding="utf-8") as f:
    have = set(json.load(f).get("proxies", {}))
want = []
with open(os.environ["EXPECTED_FILE"], encoding="utf-8") as f:
    for line in f:
        line = line.strip()
        if line:
            try:
                want += json.loads(line)
            except Exception:
                pass
missing = [w for w in want if w not in have]
if missing:
    print("missing groups: " + ", ".join(missing), file=sys.stderr)
    sys.exit(1)
PY
    then
        GUI_RESTORE_PENDING=0
        ok "subscription updated and applied"
    else
        GUI_RESTORE_PENDING=0
        warn "new profile is loaded but some proxy groups are missing; check the GUI"
    fi
}

cmd_profile_add() {
    local url="${1:-}" name="${2:-}"
    if [[ -z "$url" ]]; then die "usage: $PROG profile add <url> [name]"; fi
    _need_yaml_py
    _lock

    local uid out hdr counts extra
    uid=$(_new_uid)
    out="$_tmpdir/$uid.yaml"; hdr="$_tmpdir/$uid.hdr"
    say "Downloading subscription..."
    _download_profile "$url" "$out" "$hdr" || die "download failed"
    counts=$(_validate_profile "$out") || die "not a valid Clash config"
    if [[ -z "$name" ]]; then name="Subscription $uid"; fi

    mkdir -p "$PROFILES_DIR"
    mv -f "$out" "$PROFILES_DIR/$uid.yaml"
    chmod 644 "$PROFILES_DIR/$uid.yaml" 2>/dev/null || true

    extra=$(_userinfo_json "$hdr")
    if ! _profiles_edit add "$uid" "$name" "$url" "$(date +%s)" "$extra"; then
        rm -f "$PROFILES_DIR/$uid.yaml"
        die "could not add profile to profiles.yaml"
    fi
    ok "added profile '$name' [$uid] (${counts%% *} proxies)"
    info "run '$PROG profile use $uid' to activate it"
}

cmd_profile_remove() {
    local target="${1:-}" force="${2:-}" uid answer
    if [[ -z "$target" ]]; then die "usage: $PROG profile remove <uid|index|name> [--force]"; fi
    uid=$(_profile_resolve "$target") || die "unknown profile: $target"
    _need_yaml_py

    if [[ "$force" != "--force" ]]; then
        printf "Remove profile %s and its file? [y/N] " "$uid"
        read -r answer
        [[ "$answer" == [yY]* ]] || { say "cancelled"; return 1; }
    fi

    _profiles_edit remove "$uid"
    rm -f "$PROFILES_DIR/$uid.yaml"
    ok "removed profile $uid"
}

# ── doctor ────────────────────────────────────────────────────────────────────

cmd_doctor() {
    local fix=0
    if [[ "${1:-}" == "--fix" ]]; then fix=1; fi
    local fails=0 warns=0

    _check() {
        case "$1" in
            ok)   printf '  %sOK%s   %s\n' "$GRN" "$R" "$2" ;;
            warn) printf '  %sWARN%s %s\n' "$YEL" "$R" "$2"; warns=$((warns+1)) ;;
            fail) printf '  %sFAIL%s %s\n' "$RED" "$R" "$2"; fails=$((fails+1)) ;;
        esac
    }

    say "${B}clashctl doctor${R}"
    say ""

    if have curl; then _check ok "curl found"; else _check fail "curl not found"; fi
    _check ok "python: $PY"
    if [[ -n "$YAML_PY" ]]; then
        _check ok "PyYAML: $YAML_PY"
    else
        _check warn "PyYAML not found (profile editing disabled)"
    fi

    if [[ -d "$DATA_DIR" ]]; then _check ok "data dir: $DATA_DIR"; else _check fail "data dir missing: $DATA_DIR"; fi
    if [[ -r "$CLASH_CONFIG" ]]; then _check ok "runtime config: $CLASH_CONFIG"; else _check warn "runtime config missing"; fi
    if [[ -r "$PROFILES_YAML" ]]; then _check ok "profiles: $PROFILES_YAML"; else _check warn "profiles.yaml missing"; fi

    _api_reset
    if _api_discover; then
        local desc="unix:$API_SOCK"
        if [[ "$API_KIND" == http ]]; then desc="$API_URL"; fi
        _check ok "mihomo API reachable ($desc)"
        local mode tun
        mode=$(_cfg_get mode 2>/dev/null || true)
        tun=$(_cfg_get tun.enable 2>/dev/null || true)
        _check ok "mode=$mode tun=$tun"
    else
        _check fail "mihomo API unreachable (core down?)"
    fi

    if [[ -n "$(_core_pid)" ]]; then _check ok "core pid $(_core_pid)"; else _check warn "core process not running"; fi
    if [[ -n "$(_gui_pid)" ]]; then _check ok "GUI pid $(_gui_pid)"; else _check warn "GUI not running"; fi
    local svc
    svc=$(_service_state)
    if [[ "$svc" == active ]]; then _check ok "clash-verge-service: active"; else _check warn "clash-verge-service: $svc"; fi

    if ip link show Mihomo >/dev/null 2>&1; then _check ok "TUN device Mihomo present"; else _check warn "TUN device Mihomo absent"; fi

    if have gsettings; then
        local m
        m=$(gsettings get org.gnome.system.proxy mode 2>/dev/null | tr -d "'")
        _check ok "system proxy mode: $m"
    fi

    if have mihomosh; then
        _check ok "mihomosh: $(mihomosh --version 2>/dev/null | head -1)"
    else
        _check warn "mihomosh not installed (optional)"
    fi

    if [[ "$fix" == 1 ]]; then
        say ""
        say "Applying fixes..."
        _fix_mihomosh_config
        if _api_discover; then
            local tun mode
            tun=$(_cfg_get tun.enable 2>/dev/null || true)
            if [[ "$tun" == "True" ]]; then _set_yaml_key "$VERGE_YAML" enable_tun_mode true; fi
            if have gsettings; then
                mode=$(gsettings get org.gnome.system.proxy mode 2>/dev/null | tr -d "'" || true)
                if [[ "$mode" == manual ]]; then _set_yaml_key "$VERGE_YAML" enable_system_proxy true; fi
                if [[ "$mode" == none ]]; then _set_yaml_key "$VERGE_YAML" enable_system_proxy false; fi
            fi
            ok "verge.yaml synced with the running core"
        fi
    fi

    say ""
    if [[ "$fails" -gt 0 ]]; then
        err "$fails check(s) failed, $warns warning(s)"
        return 1
    fi
    ok "all checks passed ($warns warning(s))"
}

_fix_mihomosh_config() {
    local cfg="$MIHOMOSH_CONFIG" dir
    dir=$(dirname "$cfg")
    [[ -d "$dir" ]] || mkdir -p "$dir" || { warn "cannot create $dir"; return 1; }
    [[ -f "$cfg" ]] || : > "$cfg"

    local api="http://127.0.0.1:$API_PORT"
    CFG="$cfg" API="$api" SECRET="${SECRET:-}" MPATH="$CLASH_CONFIG" "$PY" - <<'PY'
import os, re, tempfile
path = os.environ["CFG"]
with open(path, encoding="utf-8") as f:
    text = f.read()

def setkey(text, key, val):
    pat = re.compile(rf"^#?\s*{re.escape(key)}:\s*.*$", re.MULTILINE)
    line = f"{key}: {val}"
    if pat.search(text):
        return pat.sub(line, text, count=1)
    if text and not text.endswith("\n"):
        text += "\n"
    return text + line + "\n"

text = setkey(text, "mihomo-path", os.environ["MPATH"])
text = setkey(text, "mihomo-api", os.environ["API"])
if os.environ.get("SECRET"):
    text = setkey(text, "mihomo-secret", os.environ["SECRET"])

fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), prefix=".mihomosh.", text=True)
with os.fdopen(fd, "w", encoding="utf-8") as f:
    f.write(text)
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
    chmod 600 "$cfg" 2>/dev/null || true
    ok "mihomosh config updated: $cfg"
}

# ── API escape hatch ──────────────────────────────────────────────────────────

cmd_api() {
    local method="${1:-GET}" path="${2:-/version}" body="${3-}"
    _require_api
    if _api "$method" "$path" "$body"; then
        if [[ -n "$API_BODY" ]]; then printf '%s\n' "$API_BODY"; fi
    else
        _api_error
        return 1
    fi
}

# ── help ──────────────────────────────────────────────────────────────────────

cmd_usage() {
    cat <<EOF
${B}clashctl${R} ${D}v$CLASHCTL_VERSION${R} — Clash Verge Rev / Mihomo control

${B}Core${R}
  status                     Overview: core, API, mode, TUN, sysproxy, profile, groups
  start                      Start the core (launches the Clash Verge GUI if needed)
  stop [--force]             Stop the core (quits the GUI, which owns the core)
  restart                    Restart the mihomo core in place (POST /restart)
  reload                     Reload the runtime config from disk (PUT /configs)

${B}Network${R}
  mode [rule|global|direct]  Show or set the proxy mode
  tun [on|off|toggle|status] Enable/disable TUN
  tun stack <system|gvisor|mixed|mips>
  tun device <name>          Rename the TUN device
  tun mtu <n>                Change the TUN MTU
  sysproxy [on|off|toggle|status]
                             Control the GNOME/GSettings system proxy

${B}Proxies${R}
  proxies                    List proxy groups with a # index and current selections
  proxy list <group|#>       List a group's nodes with # indices and last delays
  proxy use <group|#> <node|#>
                             Select a node by name or by index (also: use)
  switch [group|#] [node|#]  Interactive selector, or positional by name/index
  delay [group|#]            Delay-test every node in a group (default: the
                             catch-all group); failures print TIMEOUT, not
                             the probe timeout dressed up as a latency
  switch-auto [--all] [--dry-run] [--group G|#]
                             Switch the catch-all group (or --all) to the
                             fastest candidate whose NODE probe passes and
                             whose switch is confirmed by a real HTTP request
                             from this machine (the same path the test command
                             uses); never selects DIRECT/REJECT
  test [--json] [--proxy] [URL...]
                             Test connectivity (default: github + gstatic)

${B}Subscriptions${R}
  profile list               List subscription profiles (alias: subs)
  profile use <id|index|name> Switch the active profile
  profile update [id|all]    Download + install subscription(s) (alias: update)
  profile add <url> [name]   Add a new subscription
  profile remove <id>        Remove a subscription
  update [all]               Shorthand for 'profile update'

${B}Other${R}
  connections [list|close [filter|--all]]
  log                        Follow core logs (mihomosh or /logs)
  traffic                    Live traffic (needs mihomosh)
  doctor [--fix]             Diagnose and repair configuration (alias: check)
  api <METHOD> <PATH> [BODY] Raw external-controller request
  version                    Print version
  help                       This text

Groups and nodes can be addressed by name or by the index shown in
proxies / proxy list, e.g.  clashctl proxies  ->  clashctl use 17 3

Environment: CLASH_VERGE_DIR, CLASH_CONFIG, CLASH_SECRET, CLASH_API_SOCKET,
             CLASH_API_PORT, CLASHCTL_PYTHON, CLASH_START_TIMEOUT,
             CLASH_UPDATE_TIMEOUT, CLASH_SUB_UA, DELAY_URL, DELAY_TIMEOUT,
             VERIFY_URL, SWITCH_AUTO_MARGIN, SWITCH_AUTO_VERIFY_URL_1,
             SWITCH_AUTO_VERIFY_URL_2, SWITCH_AUTO_CONNECT_TIMEOUT,
             SWITCH_AUTO_MAX_TIME, TEST_CONNECT_TIMEOUT,
             TEST_MAX_TIME, NO_COLOR, CLASHCTL_DEBUG
EOF
}

# ── dispatch ──────────────────────────────────────────────────────────────────

cmd="${1:-help}"
shift || true

case "$cmd" in
    status)             cmd_status ;;
    start)              cmd_start ;;
    stop)               cmd_stop "$@" ;;
    restart)            cmd_restart ;;
    reload)             cmd_reload ;;
    mode)               cmd_mode "${1:-}" ;;
    tun)                cmd_tun "$@" ;;
    sysproxy|system-proxy) cmd_sysproxy "$@" ;;
    proxies|groups)     cmd_proxies ;;
    proxy)
        sub="${1:-list}"; shift || true
        case "$sub" in
            list|ls)   _proxy_list_group "${1:-}" ;;
            use)       cmd_use "${1:-}" "${2:-}" ;;
            delay|test) cmd_delay "${1:-}" ;;
            *)         die "usage: $PROG proxy [list <group>|use <group> <node>|delay <group>]" ;;
        esac
        ;;
    use)                cmd_use "${1:-}" "${2:-}" ;;
    switch)             cmd_switch "${1:-}" "${2:-}" ;;
    switch-auto|auto)   cmd_switch_auto "$@" ;;
    delay)              cmd_delay "${1:-}" ;;
    test)               cmd_test "$@" ;;
    connections|conns)  cmd_connections "$@" ;;
    log)                cmd_log ;;
    traffic)            cmd_traffic ;;
    profile|profiles|subs|subscriptions) cmd_profile "$@" ;;
    update)             cmd_profile_update "$@" ;;
    doctor|check)       cmd_doctor "$@" ;;
    api)                cmd_api "$@" ;;
    webui)
        die "the built-in web UI was removed; Clash Verge's own UI is the supported dashboard"
        ;;
    version|--version|-V)
        say "clashctl $CLASHCTL_VERSION"
        ;;
    help|-h|--help|"")
        cmd_usage
        ;;
    *)
        err "unknown command: $cmd"
        say ""
        cmd_usage
        exit 2
        ;;
esac
