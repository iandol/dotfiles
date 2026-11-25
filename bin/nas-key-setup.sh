#!/usr/bin/env bash
# Install this Mac's public key on the Synology NAS so that yazi's
# `sftp://nas` (see ~/.config/yazi/vfs.toml) works with key auth, no password.
#
#   nas-key-setup            # default route
#   nas-key-setup --lan      # force the physical LAN interface
#   nas-key-setup --iface en8
#
# `--lan` matters when something (Tailscale, a VPN client) holds a /32 host route
# for the NAS: traffic then leaves via the tunnel, and the NAS sees — and may
# auto-block — the tunnel address instead of this machine's LAN address.
#
# Prerequisites on the NAS (DSM):
#   Control Panel > Terminal & SNMP > Enable SSH service
#   Control Panel > User & Group > Advanced > User Home > Enable user home service
set -uo pipefail

HOST="${NAS_HOST:-10.10.47.188}"
PORT="${NAS_PORT:-22222}"
USER="${NAS_USER:-Ian}"
KEY="${NAS_KEY:-$HOME/.ssh/iansync}"
IFACE=""

usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
	case "$1" in
		--lan)     IFACE="${NAS_IFACE:-auto}"; shift ;;
		--iface)   IFACE="${2:-}"; [[ -n "$IFACE" ]] || { echo "--iface needs a name" >&2; exit 2; }; shift 2 ;;
		-h|--help) usage; exit 0 ;;
		*) echo "unknown argument: $1 (try --help)" >&2; exit 2 ;;
	esac
done

if [[ "$IFACE" == "auto" ]]; then
	# Interface holding an address in the same /16 as the NAS.
	IFACE="$(ifconfig -a | awk -v h="$HOST" '
		function oct(s, n) { split(s, a, "."); return a[n] }
		/^[a-z0-9]+:/ { iface = $1; sub(":", "", iface) }
		/inet / {
			if (oct($2, 1) == oct(h, 1) && oct($2, 2) == oct(h, 2)) { print iface; exit }
		}')"
	[[ -n "$IFACE" ]] || { echo "no local interface shares a subnet with ${HOST}; use --iface <name>" >&2; exit 1; }
fi

SSH_OPTS=(-o IdentitiesOnly=yes -o NumberOfPasswordPrompts=2)
[[ -n "$IFACE" ]] && SSH_OPTS+=(-o "BindInterface=${IFACE}")

[[ -f "${KEY}.pub" ]] || { echo "missing public key: ${KEY}.pub" >&2; exit 1; }

echo "Installing ${KEY}.pub on ${USER}@${HOST}:${PORT}${IFACE:+ via ${IFACE}} …"

if ! out="$(ssh-copy-id ${SSH_OPTS[@]+"${SSH_OPTS[@]}"} -i "${KEY}.pub" -p "${PORT}" "${USER}@${HOST}" 2>&1)"; then
	printf '%s\n' "${out}" >&2
	if grep -qiE 'connection reset|kex_exchange_identification|connection refused|timed out' <<<"${out}"; then
		cat >&2 <<EOF

Not a credential problem: the NAS accepted the TCP connection and dropped it
before sending an SSH banner. Either DSM Auto Block is refusing this source
address, or the route to ${HOST} does not lead where you think it does.

  If this Mac is on the NAS's LAN:   nas-key-setup --lan
  Check the path:                    route get ${HOST}
    A /32 host route via utun* means a VPN/tunnel carries this traffic, so DSM
    sees — and blocks — the tunnel address, not your LAN address.
EOF
	fi
	exit 1
fi

printf '%s\n' "${out}"

# ssh-copy-id already sets ~/.ssh perms; this is belt-and-braces. Non-fatal:
# sshd silently ignores keys when the home dir is group/other-writable, and the
# fix for that has to happen over a password session, not this one.
if ssh ${SSH_OPTS[@]+"${SSH_OPTS[@]}"} -i "${KEY}" -o IdentitiesOnly=yes -o BatchMode=yes \
	-p "${PORT}" "${USER}@${HOST}" \
	'chmod 700 ~/.ssh 2>/dev/null; chmod 600 ~/.ssh/authorized_keys 2>/dev/null; echo "key auth OK on $(hostname)"'; then
	echo
	echo "Verify from here:  ssh -i ${KEY} -p ${PORT} ${USER}@${HOST} true"
	echo "SFTP is a separate DSM service: point yazi's vfs.toml [sftp.nas] at the"
	echo "SFTP port (File Services > FTP > SFTP), which is not always this one."
else
	cat >&2 <<EOF

The key was copied but key authentication still fails. Usual causes, check on
the NAS (DSM or a password SSH session):

  ls -ld ~ ~/.ssh ~/.ssh/authorized_keys    # must not be writable by group/others
  chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys

Also confirm Control Panel > User & Group > Advanced > User Home is enabled,
otherwise non-admin accounts have no home directory for the key.
EOF
	exit 1
fi
