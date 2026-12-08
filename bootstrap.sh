#!/usr/bin/env bash
#
# bootstrap.sh — provision a machine with mise.
#
# This script only seeds what mise needs and then hands over to
# `mise bootstrap`, which applies the declarative setup in mise*.toml:
# system packages, dotfile links, the login shell, mise's shell activation,
# tools, and finally bootstrap/post.sh for the imperative remainder.
#
#   ./bootstrap.sh              full setup for this platform
#   ./bootstrap.sh --gui        macOS: also install the GUI casks (env gui)
#   ./bootstrap.sh --no-brew    skip the Homebrew install
#   ./bootstrap.sh -n           preview: show what mise would change
#
# Platforms: macOS, Ubuntu, Raspberry Pi OS, WSL, Arch/Omarchy.
#
# The previous rotz/imperative script is kept as archived/bootstrap-rotz.sh.

set -o nounset -o pipefail

readonly DOTFILES_REPO="https://codeberg.org/iandol/dotfiles.git"
readonly DOTFILES_DIR="${HOME}/.dotfiles"
# The mise config lives in bootstrap/, not at the repo root: it is a project
# config of its own, so every mise command that reads it needs -C
# ~/.dotfiles/bootstrap.
readonly BOOTSTRAP_DIR="${DOTFILES_DIR}/bootstrap"
readonly MISE_INSTALLER="https://mise.run"
readonly HOMEBREW_INSTALLER="https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
readonly LINUXBREW_PREFIX="/home/linuxbrew/.linuxbrew"
readonly MISERC_LOCAL="${XDG_CONFIG_HOME:-${HOME}/.config}/mise/miserc.local.toml"

DRY_RUN=0
WITH_GUI=0
WITH_BREW=1
PLATFORM=""
MISE_EXTRA=()

if [[ -t 1 && -n "${TERM:-}" ]]; then
	readonly C_RESET=$'\e[0m' C_CYAN=$'\e[36m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m' C_RED=$'\e[31m'
else
	readonly C_RESET="" C_CYAN="" C_GREEN="" C_YELLOW="" C_RED=""
fi
info() { printf '%s%s%s\n' "${C_CYAN}" "$*" "${C_RESET}"; }
ok() { printf '%s%s%s\n' "${C_GREEN}" "$*" "${C_RESET}"; }
warn() { printf '%s%s%s\n' "${C_YELLOW}" "$*" "${C_RESET}" >&2; }
die() { printf '%s%s%s\n' "${C_RED}" "$*" "${C_RESET}" >&2; exit 1; }
step() { printf '\n%s==> %s%s\n' "${C_CYAN}" "$*" "${C_RESET}"; }
have() { command -v "$1" >/dev/null 2>&1; }
run() { if ((DRY_RUN)); then info "[dry-run] $*"; else "$@"; fi; }

usage() {
	cat <<'EOF'
bootstrap.sh — provision a machine with mise.

This script only seeds what mise needs and then hands over to `mise bootstrap`,
which applies the declarative setup in mise*.toml: system packages, dotfile
links, the login shell, mise shell activation, tools, and finally
bootstrap/post.sh for the imperative remainder.

  ./bootstrap.sh              full setup for this platform
  ./bootstrap.sh -n           preview: show what mise would change
  ./bootstrap.sh --self-update --upgrade
                              update mise, then every declared package, tool
                              and dotfile (safe to rerun; also git-pulls the
                              repo first)
  ./bootstrap.sh --gui        macOS: also install the GUI casks (env gui)
  ./bootstrap.sh --no-brew    skip the Homebrew install

Platforms: macOS, Ubuntu, Raspberry Pi OS, WSL, Arch/Omarchy.

The previous rotz/imperative script is kept as archived/bootstrap-rotz.sh.
EOF
	exit 0
}

detect_platform() {
	local arch
	arch="$(uname -m)"
	case "$(uname -s)" in
	Darwin) PLATFORM="macos" ;;
	Linux)
		if grep -qi microsoft /proc/version 2>/dev/null; then
			PLATFORM="wsl"
		elif [[ -f /etc/omarchy-release ]] ||
			grep -qi '^ID=omarchy' /etc/os-release 2>/dev/null ||
			command -v omarchy >/dev/null 2>&1; then
			PLATFORM="omarchy"
		elif [[ -f /etc/arch-release ]]; then
			PLATFORM="arch"
		elif grep -qi raspberry /proc/device-tree/model 2>/dev/null; then
			PLATFORM="rpi"
		elif [[ "${arch}" == aarch64 || "${arch}" == armv7l || "${arch}" == armv6l ]]; then
			PLATFORM="rpi"
		else
			PLATFORM="ubuntu"
		fi
		;;
	*) die "Unsupported platform: $(uname -s) $(uname -m)" ;;
	esac
}

# Existing machine-local env selections (hidpi, elvish, ...) must survive the
# platform environment being added, so merge them rather than replacing them.
existing_envs() {
	local shell_env="${MISE_ENV:-}"
	if [[ -f "${MISERC_LOCAL}" ]]; then
		local file_env
		file_env="$(sed -n 's/^[[:space:]]*env[[:space:]]*=[[:space:]]*\[\(.*\)\].*/\1/p' "${MISERC_LOCAL}" |
			tr -d '" ' | tr ',' '\n' | grep -v '^$' | paste -sd, -)"
		shell_env="${shell_env:+${shell_env},}${file_env}"
	fi
	printf '%s' "${shell_env}"
}

platform_envs() {
	local envs
	envs="$(existing_envs)"
	case "${PLATFORM}" in
	ubuntu) envs="${envs:+${envs},}ubuntu" ;;
	rpi) envs="${envs:+${envs},}rpi" ;;
	wsl) envs="${envs:+${envs},}wsl" ;;
	omarchy) envs="${envs:+${envs},}omarchy" ;;
	arch) envs="${envs:+${envs},}arch" ;;
	esac
	if [[ "${PLATFORM}" == macos ]] && ((WITH_GUI)); then
		envs="${envs:+${envs},}gui"
	fi
	printf '%s' "${envs}"
}

# ---------------------------------------------------------------------------
# Seed steps — the tools mise itself needs to run
# ---------------------------------------------------------------------------
seed_macos() {
	if ! xcode-select -p >/dev/null 2>&1; then
		step "Xcode Command Line Tools are required"
		run xcode-select --install || true
		die "Rerun bootstrap.sh after the Command Line Tools installation finishes."
	fi
}

seed_linux() {
	# Homebrew on Linux needs these before its installer will run, so they
	# cannot be left to the mise packages step that comes later.
	local missing=()
	have git || missing+=(git)
	have curl || missing+=(curl)
	have file || missing+=(file)
	have gcc || missing+=(build-essential)
	have cc || missing+=(build-essential)

	# Arch/Omarchy: use pacman, never apt. `--needed` makes this idempotent.
	if [[ "${PLATFORM}" == omarchy || "${PLATFORM}" == arch ]]; then
		have pacman || die "pacman is required on ${PLATFORM}"
		step "Installing bootstrap prerequisites with pacman"
		run sudo pacman -S --needed --noconfirm git curl file base-devel ||
			die "Could not install bootstrap prerequisites"
		return 0
	fi

	((${#missing[@]})) || return 0

	step "Installing bootstrap prerequisites: ${missing[*]}"
	run sudo apt-get update || warn "apt-get update failed"
	run sudo apt-get install -y ca-certificates "${missing[@]}" || die "Could not install bootstrap prerequisites"
}

ensure_mise() {
	local mise_bin="${HOME}/.local/bin/mise"
	if ! have mise && [[ -x "${mise_bin}" ]]; then
		export PATH="${HOME}/.local/bin:${PATH}"
	fi
	if have mise; then
		ok "mise ready ($(command -v mise))"
		return 0
	fi
	step "Installing mise"
	have curl || die "curl is required to install mise"
	run bash -c "curl -fsSL '${MISE_INSTALLER}' | sh" || die "mise installation failed"
	[[ -x "${mise_bin}" ]] || die "mise was not installed to ${mise_bin}"
	export PATH="${HOME}/.local/bin:${PATH}"
	ok "mise installed"
}

install_homebrew() {
	((WITH_BREW)) || { info "Skipping Homebrew (--no-brew)"; return 0; }
	[[ "${PLATFORM}" == wsl ]] && { info "Skipping Homebrew under WSL"; return 0; }
	case "${PLATFORM}" in
	omarchy | arch)
		info "Skipping Homebrew on Arch-based ${PLATFORM}"
		return 0
		;;
	esac

	local prefixes prefix
	if [[ "${PLATFORM}" == macos ]]; then
		prefixes=(/opt/homebrew /usr/local)
	else
		prefixes=("${LINUXBREW_PREFIX}")
	fi
	for prefix in "${prefixes[@]}"; do
		if [[ -x "${prefix}/bin/brew" ]]; then
			eval "$("${prefix}/bin/brew" shellenv)"
			ok "Homebrew already installed (${prefix})"
			return 0
		fi
	done

	step "Installing Homebrew"
	# The user's zsh/bash configs `eval "$(brew shellenv)"`, so a real brew is
	# expected on PATH; mise then installs missing formulae into the prefix.
	run bash -c "NONINTERACTIVE=1 /bin/bash -c \"\$(curl -fsSL '${HOMEBREW_INSTALLER}')\"" ||
		warn "Homebrew installation failed; mise will install its own bottle prefix"
	for prefix in "${prefixes[@]}"; do
		[[ -x "${prefix}/bin/brew" ]] && eval "$("${prefix}/bin/brew" shellenv)"
	done
}

setup_dotfiles() {
	if [[ -d "${DOTFILES_DIR}/.git" ]]; then
		step "Updating dotfiles"
		run git -C "${DOTFILES_DIR}" pull --ff-only || warn "Could not update ${DOTFILES_DIR}"
	else
		step "Cloning dotfiles"
		run git clone "${DOTFILES_REPO}" "${DOTFILES_DIR}" || die "Could not clone ${DOTFILES_REPO}"
	fi

	step "Trusting mise config in ${BOOTSTRAP_DIR}"
	local file
	for file in "${BOOTSTRAP_DIR}"/mise*.toml "${BOOTSTRAP_DIR}/.miserc.toml"; do
		[[ -f "${file}" ]] || continue
		# Trusting only records the path; it must happen even for --dry-run,
		# otherwise mise silently ignores an untrusted config and previews
		# nothing at all.
		mise trust "${file}" >/dev/null || warn "Could not trust ${file}"
	done
}

# ---------------------------------------------------------------------------
main() {
	while (($#)); do
		case "$1" in
		-n | --dry-run) DRY_RUN=1 ;;
		--gui) WITH_GUI=1 ;;
		--no-brew) WITH_BREW=0 ;;
		--self-update | --upgrade | --update) MISE_EXTRA+=("$1") ;;
		-h | --help) usage ;;
		*) die "Unknown option: $1 (try --help)" ;;
		esac
		shift
	done

	cd "${HOME}" || die "Cannot change to ${HOME}"
	detect_platform
	printf '\n--->>> Bootstrap on %s (%s)\n' "$(uname -srm)" "${PLATFORM}"

	case "${PLATFORM}" in
	macos) seed_macos ;;
	ubuntu | rpi | wsl | omarchy | arch) seed_linux ;;
	esac

	ensure_mise
	install_homebrew
	setup_dotfiles

	local envs args=()
	envs="$(platform_envs)"
	export MISE_ENV="${envs}"
	# Omarchy/Arch must not load mise.linux.toml (apt + i3/sway). Omarchy's
	# mise.omarchy.toml is the complete platform layer.
	if [[ "${PLATFORM}" == omarchy || "${PLATFORM}" == arch ]]; then
		export MISE_AUTO_ENV=false
	fi
	args=(bootstrap --yes)
	((DRY_RUN)) && args=(bootstrap --dry-run)
	((${#MISE_EXTRA[@]})) && args+=("${MISE_EXTRA[@]}")

	step "mise bootstrap (MISE_ENV=${MISE_ENV:-none})"
	# Run *inside* bootstrap/, not with `mise -C`: -C moves config discovery but
	# not .miserc.toml discovery, so auto_env would be off and mise.linux.toml /
	# mise.macos.toml silently skipped.
	(
		cd "${BOOTSTRAP_DIR}" || exit 1
		mise "${args[@]}"
	) || die "mise bootstrap reported errors; rerun: cd ${BOOTSTRAP_DIR} && MISE_ENV=${MISE_ENV} mise bootstrap"

	printf '\n--->>> Done. Restart your terminal (or log out) to pick up the new shell and tools.\n'
}

# Allow `source bootstrap.sh` for testing the helpers without running a bootstrap.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
	main "$@"
fi
