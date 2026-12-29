#!/usr/bin/env bash
#
# bootstrap/post.sh — the part of machine setup that mise cannot declare yet.
#
# Run by `[tasks.bootstrap]` at the end of `mise bootstrap` (and therefore by
# ./bootstrap.sh). Every step is idempotent: the bootstrap task runs on every
# invocation, whether or not anything changed.
#
# Declared in mise*.toml instead:
#   packages, dotfile links, login shell, shell activation, directories
#
# Kept here:
#   git configuration, zsh plugin manager, x-cmd, Ruby default gems,
#   diff-so-fancy fatpack, Flatpak remote + apps, LightDM greeter wallpaper,
#   macOS Finder flag

set -uo pipefail

DOTFILES="${HOME}/.dotfiles"
ZNAP_DIR="${HOME}/.local/share/znap"
ZNAP_REPO="https://github.com/marlonrichert/zsh-snap.git"
XCMD_INSTALLER="https://get.x-cmd.com/x7"
DIFF_SO_FANCY_FATPACK="https://raw.githubusercontent.com/so-fancy/diff-so-fancy/master/third_party/build_fatpack/diff-so-fancy"

if [[ -t 1 && -n "${TERM:-}" ]]; then
	C_RESET=$'\e[0m' C_CYAN=$'\e[36m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m'
else
	C_RESET="" C_CYAN="" C_GREEN="" C_YELLOW=""
fi
step() { printf '\n%s==> %s%s\n' "${C_CYAN}" "$*" "${C_RESET}"; }
ok() { printf '%s%s%s\n' "${C_GREEN}" "$*" "${C_RESET}"; }
warn() { printf '%s%s%s\n' "${C_YELLOW}" "$*" "${C_RESET}" >&2; }
have() { command -v "$1" >/dev/null 2>&1; }

detect_platform() {
	case "$(uname -s)" in
	Darwin) PLATFORM="macos" ;;
	Linux)
		if grep -qi microsoft /proc/version 2>/dev/null; then
			PLATFORM="wsl"
		elif grep -qi raspberry /proc/device-tree/model 2>/dev/null; then
			PLATFORM="rpi"
		else
			PLATFORM="ubuntu"
		fi
		;;
	*) PLATFORM="unknown" ;;
	esac
}

# ---------------------------------------------------------------------------
# git — replaces setup_git()
# ---------------------------------------------------------------------------
setup_git() {
	have git || { warn "git is not installed; skipping git configuration"; return 0; }
	step "Configuring git defaults"

	# Only fill in the identity when it is missing: bootstrap must not clobber
	# a real per-machine name/email on every run.
	[[ -n "$(git config --global --get user.name 2>/dev/null)" ]] ||
		git config --global user.name "iandol"
	[[ -n "$(git config --global --get user.email 2>/dev/null)" ]] ||
		git config --global user.email "iandol@machine"

	have nvim && git config --global core.editor "nvim"
	git config --global init.defaultBranch main
	git config --global core.autocrlf input
	git config --global core.eol lf
	git config --global pull.ff only
	git config --global alias.last 'log -1 HEAD'
	git config --global alias.unstage 'reset HEAD --'
	git config --global alias.history 'log -p --'
	git config --global alias.st 'status'
	git config --global alias.br 'branch'
	git config --global alias.bl 'branch -v -a'
	git config --global alias.co 'checkout'
	git config --global alias.dt 'difftool'
	git config --global alias.dta 'difftool -d'
	git config --global alias.dtl 'difftool HEAD^'
	git config --global difftool.prompt false

	if [[ "${PLATFORM}" == "macos" ]]; then
		git config --global credential.helper osxkeychain
	else
		git config --global credential.helper 'cache --timeout=86400'
	fi

	# delta is a mise tool on every platform, so it is always preferred; the
	# diff-so-fancy fallback only matters on a host without mise shims.
	if have delta; then
		git config --global core.pager "delta --line-numbers"
		git config --global interactive.diffFilter "delta --color-only --features=interactive"
		git config --global delta.features "decorations"
		git config --global delta.navigate "true"
	elif have diff-so-fancy; then
		git config --global core.pager "diff-so-fancy | less --tabs=4 -RFX"
		git config --global interactive.diffFilter "diff-so-fancy --patch"
	fi

	git config --global color.ui true
	git config --global color.diff-highlight.oldNormal "red bold"
	git config --global color.diff-highlight.oldHighlight "red bold 52"
	git config --global color.diff-highlight.newNormal "green bold"
	git config --global color.diff-highlight.newHighlight "green bold 22"
	git config --global color.diff.meta "11"
	git config --global color.diff.frag "magenta bold"
	git config --global color.diff.func "146 bold"
	git config --global color.diff.commit "yellow bold"
	git config --global color.diff.old "red bold"
	git config --global color.diff.new "green bold"
	git config --global color.diff.whitespace "red reverse"
}

# ---------------------------------------------------------------------------
# zsh — replaces setup_zsh()'s plugin-manager half (the login shell is
# declared as [bootstrap.user] login_shell = "zsh")
# ---------------------------------------------------------------------------
setup_zsh() {
	local legacy dir
	legacy=(
		"${HOME}/.oh-my-zsh"
		"${HOME}/.antigen"
		"${HOME}/.zplug"
		"${HOME}/.zi"
		"${HOME}/.zinit"
		"${HOME}/.local/share/zinit"
	)
	for dir in "${legacy[@]}"; do
		if [[ -e "${dir}" ]]; then
			warn "Removing legacy zsh plugin manager ${dir}"
			rm -rf "${dir}"
		fi
	done

	# ~/.zshrc also clones znap on first start; do it here so the first shell
	# after bootstrap does not have to.
	if [[ -d "${ZNAP_DIR}/.git" ]]; then
		ok "znap already installed"
	else
		step "Installing znap (zsh-snap)"
		mkdir -p "$(dirname "${ZNAP_DIR}")"
		git clone --depth 1 "${ZNAP_REPO}" "${ZNAP_DIR}" || warn "znap installation failed"
	fi
}

# ---------------------------------------------------------------------------
# Ruby default gems — replaces rbenv-default-gems
# ---------------------------------------------------------------------------
# mise's ruby does not read ~/.config/default-gems (that is an rbenv plugin
# convention), so gems installed into one Ruby vanish on the next Ruby upgrade.
# Pandoc's .rb filters (paru) and the CLI gems in the list depend on these, so
# reinstall any that are missing into the active mise Ruby.
DEFAULT_GEMS_FILE="${DOTFILES}/package-managers/default-gems"

setup_ruby_gems() {
	local line gemname missing=()

	have gem || { warn "ruby/gem is not installed; skipping Ruby default gems"; return 0; }
	[[ -f "${DEFAULT_GEMS_FILE}" ]] || return 0

	while IFS= read -r line || [[ -n "${line}" ]]; do
		gemname="${line%%#*}"
		gemname="${gemname//[[:space:]]/}"
		[[ -n "${gemname}" ]] || continue
		gem list --installed --exact "${gemname}" >/dev/null 2>&1 ||
			missing+=("${gemname}")
	done < "${DEFAULT_GEMS_FILE}"

	((${#missing[@]})) || { ok "Ruby default gems already installed"; return 0; }

	step "Installing Ruby default gems: ${missing[*]}"
	for gemname in "${missing[@]}"; do
		gem install --no-document "${gemname}" || warn "Could not install Ruby gem ${gemname}"
	done
}

# ---------------------------------------------------------------------------
# x-cmd — not in the mise registry; a self-updating shell framework
# ---------------------------------------------------------------------------
install_xcmd() {
	local xbin="${HOME}/.x-cmd.root/bin/x"
	if [[ -x "${xbin}" ]]; then
		ok "x-cmd already installed"
		return 0
	fi
	step "Installing x-cmd"
	if have curl; then
		bash -c 'eval "$(curl -fsSL "$1")"' _ "${XCMD_INSTALLER}" || warn "x-cmd installation failed"
	elif have wget; then
		bash -c 'eval "$(wget -qO- "$1")"' _ "${XCMD_INSTALLER}" || warn "x-cmd installation failed"
	fi
}

# ---------------------------------------------------------------------------
# diff-so-fancy fatpack — only on hosts without Homebrew (rpi, wsl)
# ---------------------------------------------------------------------------
install_diff_so_fancy_fatpack() {
	have diff-so-fancy && return 0
	[[ -x "${HOME}/bin/diff-so-fancy" ]] && return 0
	have brew && return 0
	have curl || return 0
	step "Installing diff-so-fancy"
	mkdir -p "${HOME}/bin"
	if curl -fsSL "${DIFF_SO_FANCY_FATPACK}" -o "${HOME}/bin/diff-so-fancy"; then
		chmod +x "${HOME}/bin/diff-so-fancy"
	else
		warn "Could not install diff-so-fancy"
	fi
}

# ---------------------------------------------------------------------------
# Flatpak apps (system installation)
# ---------------------------------------------------------------------------
# mise's `flatpak:` manager can install these, but it cannot configure the
# flathub remote, and a fresh machine has none — so the remote and the first
# install live here. Always pin the installation: `flatpak install flathub ...`
# asks which installation to use when the remote exists in both the system and
# user installations, which blocks an unattended bootstrap.
#
# Pinta and Bitwarden are Ubuntu-only; Pinta has no Raspberry Pi build.
FLATPAK_APPS_UBUNTU=(
	com.obsproject.Studio
	com.github.PintaProject.Pinta
	com.bitwarden.desktop
)
FLATPAK_APPS_RPI=(
	com.obsproject.Studio
)

setup_flatpak() {
	local apps=("$@")
	local remote="flathub"
	local url="https://dl.flathub.org/repo/flathub.flatpakrepo"
	local app missing=()

	have flatpak || return 0
	((${#apps[@]})) || return 0

	for app in "${apps[@]}"; do
		if flatpak info --system "${app}" >/dev/null 2>&1; then
			ok "Flatpak ${app} already installed (system)"
		elif flatpak info --user "${app}" >/dev/null 2>&1; then
			ok "Flatpak ${app} already installed (user)"
		else
			missing+=("${app}")
		fi
	done
	((${#missing[@]})) || return 0

	step "Flatpak: ${remote} remote and ${missing[*]}"
	sudo flatpak remote-add --if-not-exists --system "${remote}" "${url}" || {
		warn "Could not add the flathub remote"
		return 0
	}
	for app in "${missing[@]}"; do
		sudo flatpak install --system --noninteractive -y "${remote}" "${app}" ||
			warn "Could not install ${app} via flatpak"
	done
}


# ---------------------------------------------------------------------------
# LightDM greeter wallpaper
# ---------------------------------------------------------------------------
# [bootstrap.files] cannot own this one: it reads the source as UTF-8 text, and
# a JPEG fails with "failed to read source ... stream did not contain valid
# UTF-8" (verified, mise 2026.12.6). The conffile next to it *is* declarative;
# only the binary needs this step.
#
# The greeter's background= is one literal path — no ~, no relative form — and
# the greeter runs as user lightdm after chdir to /var/lib/lightdm, so a
# dotfiles path cannot be used. Copy the image to the path the conffile names.
GREETER_CONF="/etc/lightdm/lightdm-gtk-greeter.conf"
GREETER_WALLPAPER_SRC="${DOTFILES}/terminals/ristretto.jpg"
GREETER_WALLPAPER_DST="/usr/share/lightdm/backgrounds/ristretto.jpg"

install_greeter_wallpaper() {
	local src="${GREETER_WALLPAPER_SRC}" dst="${GREETER_WALLPAPER_DST}"

	# The guard is the conffile, which [bootstrap.files] writes earlier in the
	# run: hosts without the greeter have neither and are skipped.
	[[ -f "${GREETER_CONF}" ]] || return 0
	[[ -f "${src}" ]] || { warn "Greeter wallpaper source missing: ${src}"; return 0; }

	if cmp -s "${src}" "${dst}"; then
		ok "LightDM greeter wallpaper already installed"
		return 0
	fi

	step "Installing LightDM greeter wallpaper"
	# Explicit -d/-m rather than `install -Dm644`: the directory is read by user
	# lightdm, and -D takes its mode from the umask.
	sudo install -d -m 0755 "$(dirname "${dst}")" &&
		sudo install -m 0644 "${src}" "${dst}" ||
		warn "Could not install ${dst}; the greeter keeps its default background"
}

# ---------------------------------------------------------------------------
# macOS — replaces setup_macos()'s chflags (Xcode CLT is checked by bootstrap.sh)
# ---------------------------------------------------------------------------
setup_macos() {
	chflags nohidden "${HOME}/Library" 2>/dev/null || true
}

main() {
	detect_platform
	case "${PLATFORM}" in
	macos) setup_macos ;;
	ubuntu) setup_flatpak "${FLATPAK_APPS_UBUNTU[@]}" ;;
	rpi) setup_flatpak "${FLATPAK_APPS_RPI[@]}" ;;
	esac

	setup_git
	setup_zsh
	setup_ruby_gems
	install_xcmd
	install_greeter_wallpaper
	case "${PLATFORM}" in
	ubuntu | rpi | wsl) install_diff_so_fancy_fatpack ;;
	esac

	ok "post-bootstrap steps complete (${PLATFORM})"
}

# Allow `source post.sh` for testing the helpers without running every step.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
	main "$@"
fi
