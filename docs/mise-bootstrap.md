# mise bootstrap

`bootstrap.sh` used to be a 570-line imperative script: platform detection,
`apt`/`snap`/`flatpak`/`brew` installs, a rotz clone + `rotz link`, `chsh`,
`git config`, znap, rbenv gems, font symlinks and a Homebrew installer. mise can
now declare almost all of it, so the script is a thin seed (~200 lines) around
one command:

```bash
mise -C ~/.dotfiles bootstrap
```

Everything mise applies is idempotent and inspectable:

| Command | What it does |
| --- | --- |
| `./bootstrap.sh` | seed mise + Homebrew, clone/update the repo, then `mise bootstrap` |
| `./bootstrap.sh -n` | the same without changing anything |
| `./bootstrap.sh --gui` | macOS: also install the GUI casks (`ENV=gui`) |
| `mise -C ~/.dotfiles bootstrap status` | drift for every part |
| `mise -C ~/.dotfiles bootstrap --only packages` | one part only |
| `mise -C ~/.dotfiles dot apply` | dotfile links only |

## What moved to mise

| Old (`bootstrap.sh` / rotz) | Now | Notes |
| --- | --- | --- |
| `setup_ubuntu`, `setup_rpi`, `setup_wsl` + `apt_install` | `[bootstrap.packages]` `apt:` entries in `mise.linux.toml` + `mise.{ubuntu,rpi,wsl}.toml` | Per-package `apt-get`, `--ignore-missing` workarounds gone |
| `snap_install`, `snap install --classic/--edge` | `snap:` entries with `classic = true` / `channel = "edge"` | `mise.ubuntu.toml`, `mise.rpi.toml` |
| `brew_install`, `install_homebrew` + formula lists | `brew:` entries in `mise.macos.toml` | mise pours bottles itself; real Homebrew is still installed first because the shell configs `eval "$(brew shellenv)"` |
| `brew_install_cask`, macOS app list | `brew-cask:` entries, each tagged `env = "gui"` | replaces the interactive "Install GUI applications?" prompt |
| `link_brew_fonts` (sudo symlinks into `/usr/local/share/fonts`) | `brew-cask:font-*` on Linux | mise installs Linux font casks into `${XDG_DATA_HOME:-~/.local/share}/fonts`; no sudo |
| `install_diff_so_fancy_fatpack` | still `post.sh` | only rpi/wsl need it now |
| Flatpak remote + OBS | still `post.sh` | mise does not manage Flatpak remotes, and the remote has to exist before an app |
| rotz `dot.yaml` (`global:`/`linux:`/`darwin:` links) | `[dotfiles]` in `mise.toml`, `mise.linux.toml`, `mise.macos.toml` | 80 entries; targets/sources are the same paths rotz used, so existing symlinks report `applied` |
| rotz `installs:` hooks | `[tasks.bootstrap]` | one idempotent script instead of per-file shell hooks |
| rotz handlebars host gating (`cagelab-dev`) | `mise.elvish.toml` + `env = ["elvish"]` in `miserc.local.toml` | `enabled = false` on the zsh/bash entries |
| rotz host selectors for `~/.Xresources` | `mise.linux.toml` (100 dpi) + `mise.hidpi.toml` (150 dpi) | HiDPI hosts select `hidpi` locally |
| `setup_zsh`'s `/etc/shells` + `chsh` | `[bootstrap.user] login_shell = "zsh"` | mise resolves the name after packages are installed |
| `detect_platform` | still in `bootstrap.sh` (and `post.sh`) | mise has no OS-distro selector; `auto_env` covers linux/macos only |
| `setup_zsh`'s znap clone, `setup_rbenv`, `setup_git`, x-cmd | `bootstrap/post.sh` | no declarative mise equivalent |
| `git config --global ...` | `bootstrap/post.sh` | identity is now only filled in when missing (bootstrap no longer overwrites a real name/email) |
| Xcode CLT check, Homebrew installer, apt seed | `bootstrap.sh` | a seed is unavoidable: mise, git and curl must exist first |
| `install_mise_tools` (`mise install`) | built-in `tools` step | `~/.config/mise/config.toml` is a dotfiles entry; mise applies it first and re-reads, so `[tools]` installs in the same run |

## What stayed out of mise

- **Platform/distro detection.** mise's `auto_env` distinguishes `linux` from
  `macos` and the architecture, not Ubuntu from Raspberry Pi OS. `bootstrap.sh`
  detects the distro and selects `ubuntu` / `rpi` / `wsl`, merging them with the
  machine's existing environments (`hidpi`, `elvish`, `gui`).
- **A real Homebrew installation.** mise's `brew`/`brew-cask` managers do not
  need Homebrew and do not install it. The shell configs and aliases expect
  `/opt/homebrew/bin/brew` (or the Linuxbrew prefix) to exist, so `bootstrap.sh`
  installs Homebrew first and lets mise fill in missing formulae.
- **Git configuration, znap, rbenv default gems, x-cmd.** No declarative
  equivalent; they live in `bootstrap/post.sh`.
- **LaunchAgent loading.** The plists are still dotfile symlinks; mise's
  `[bootstrap.macos.launchd.agents]` would additionally `launchctl load` them,
  which is deliberately left manual.

## File map

| File | Purpose |
| --- | --- |
| `bootstrap.sh` | seed: platform detect, Xcode CLT / apt prerequisites, mise, Homebrew, repo clone, `mise trust`, `mise bootstrap` |
| `mise.toml` | shared dotfiles, `~/.ssh` directory, login shell, shell activation, `[tasks.bootstrap]` |
| `mise.linux.toml` | Linux dotfiles + apt packages common to Ubuntu and RPi (auto-loaded) |
| `mise.macos.toml` | macOS dotfiles, formulae, fonts, GUI casks (auto-loaded) |
| `mise.ubuntu.toml` | Ubuntu-only apt/snap/brew entries (`MISE_ENV=ubuntu`) |
| `mise.rpi.toml` | Raspberry Pi OS entries (`MISE_ENV=rpi`) |
| `mise.wsl.toml` | WSL entries (`MISE_ENV=wsl`) |
| `mise.hidpi.toml` | `~/.Xresources` at 150 dpi (`MISE_ENV=hidpi`) |
| `mise.elvish.toml` | elvish-only host, no zsh/bash links (`MISE_ENV=elvish`) |
| `mise.windows.toml` | PowerShell profile (`bootstrap.ps1` still drives Windows) |
| `.miserc.toml` | `auto_env = true`, so the platform files load without a flag |
| `bootstrap/post.sh` | the imperative remainder, run by `[tasks.bootstrap]` |

`.miserc.toml` must sit next to the config (not inside it) because `auto_env`
decides which config files mise discovers.

## Machine-local environments

`~/.config/mise/miserc.local.toml` is never tracked and is where a machine says
what it is:

```toml
# cog5, cog-WS1, cog6: HiDPI
env = ["hidpi"]

# cagelab-dev: elvish only, no ~/.zshrc, ~/.bashrc, ...
env = ["elvish"]
```

`bootstrap.sh` merges this list with the platform environment it detects, so
running it on a HiDPI host selects `hidpi,ubuntu` and `~/.Xresources` stays at
150 dpi.

## Existing machines

The dotfile entries were generated from the rotz `dot.yaml` files with the same
targets and sources, so rotz's existing symlinks already satisfy them:

```bash
mise -C ~/.dotfiles dot status     # 80 entries up to date
```

Nothing has to be unlinked. `mise dot apply` replaces a conflicting regular file
only with `--force`, so a machine that still has real files in the way reports
them instead of clobbering them.

To keep using rotz, `archived/bootstrap-rotz.sh` and the `dot.yaml` files are
untouched.

## Opt-in GUI casks

The old script asked before installing the ~30 GUI applications. That is now a
config environment: `./bootstrap.sh --gui` (macOS) selects `gui`, and each app
entry declares `env = "gui"`. Without it they show as `skipped`.
