# mise bootstrap

`bootstrap.sh` used to be a 570-line imperative script: platform detection,
`apt`/`snap`/`flatpak`/`brew` installs, a rotz clone + `rotz link`, `chsh`,
`git config`, znap, rbenv gems, font symlinks and a Homebrew installer. mise can
now declare almost all of it, so the script is a thin seed (~200 lines) around
one command:

```bash
cd ~/.dotfiles/bootstrap && mise bootstrap
```

Everything mise applies is idempotent and inspectable:

| Command | What it does |
| --- | --- |
| `./bootstrap.sh` | seed mise + Homebrew, clone/update the repo, then `mise bootstrap` |
| `./bootstrap.sh -n` | the same without changing anything |
| `./bootstrap.sh --self-update --upgrade` | update mise, every declared package, every tool and the dotfiles |
| `./bootstrap.sh --gui` | macOS: also install the GUI casks (`ENV=gui`) |
| `cd ~/.dotfiles/bootstrap && mise bootstrap status` | drift for every part |
| `cd ~/.dotfiles/bootstrap && mise bootstrap --only packages` | one part only |
| `cd ~/.dotfiles/bootstrap && mise dot apply` | dotfile links only |

## Updating an existing machine

`mise bootstrap` is a converge command: a part that already matches the config
is left alone, so re-running it is supported, not a fresh-machine-only action.

```bash
~/.dotfiles/bootstrap.sh --self-update --upgrade
```

`bootstrap.sh` first does `git pull --ff-only` on `~/.dotfiles`, then passes
`--self-update --upgrade` through to `mise bootstrap`, which:

- runs `mise self-update` and re-executes with the new version (the flag existing
  at all is why this is one command rather than three);
- installs anything missing, then upgrades every declared package —
  `apt-get update` + `apt-get install --only-upgrade`, `snap refresh`,
  `brew upgrade` for the declared formulae and casks;
- upgrades every declared tool with `mise upgrade` (no `--bump`, so ranges such
  as `java = "25"` stay at 25; `latest` entries fetch the newest release);
- re-applies the dotfile entries (a no-op unless the pull changed one);
- sets the login shell and shell activation;
- runs `bootstrap/post.sh` again: git config, znap, Ruby default gems, x-cmd,
  Flatpak remote + OBS, diff-so-fancy.

Hooks and the `bootstrap` task run on every bootstrap by design, so they are
written to be idempotent — but they are why a full run takes minutes and asks
for sudo, while `mise upgrade` alone does not.

What it does **not** do:

- bump `[tools]` version ranges (`mise upgrade --bump` rewrites the config) or
  move a pinned package version;
- upgrade Homebrew itself, or formulae/casks that the repo does not declare —
  that is still `brew update && brew upgrade`, your `brewUpAll` alias;
- restart services or reboot, so an upgraded `openssh-server` or `i3` takes
  effect on the next restart/logout;
- `--update` is only needed for `--from`/`--adopt` checkouts (it fast-forwards
  the reused checkout); this repo is a normal clone and `bootstrap.sh` already
  pulls it.

For a quick tools-only update that needs no sudo, the old command is still the
right everyday one:

```bash
mise self-update && mise upgrade
```

Use `bootstrap.sh --self-update --upgrade` when you also want packages, dotfiles
and the post-bootstrap steps converged: monthly, after changing `bootstrap/*.toml`,
or when a new machine's state has drifted. `mise bootstrap` on its own never
git-pulls the repo — only `bootstrap.sh` does that.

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
| `setup_zsh`'s znap clone, `setup_rbenv` (default gems), `setup_git`, x-cmd | `bootstrap/post.sh` | no declarative mise equivalent |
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
- **Git configuration, znap, Ruby default gems, x-cmd.** No declarative
  equivalent; they live in `bootstrap/post.sh`. mise's ruby does not read
  `~/.config/default-gems`, so `setup_ruby_gems` installs any missing gems from
  `package-managers/default-gems` into the active mise Ruby on every bootstrap —
  this is what restores `paru` (Pandoc's Ruby filters) after a Ruby upgrade.
- **Flatpak.** mise installs no Flatpak remotes. `post.sh` adds `flathub` to the
  **system** installation and installs the app list there — OBS, Pinta and
  Bitwarden on Ubuntu, OBS only on Raspberry Pi OS (Pinta has no Pi build) —
  after first checking both installations for an existing copy. The scope is
  pinned with `--system --noninteractive`, because a bare `flatpak install
  flathub …` asks which installation to use when the remote exists in both the
  system and user installations, which would block an unattended run. Add an app
  to `FLATPAK_APPS_UBUNTU` / `FLATPAK_APPS_RPI` in `bootstrap/post.sh`; mise's
  `flatpak:` package manager could declare them, but it cannot configure the
  remote a fresh machine lacks.
- **LaunchAgent loading.** The plists are still dotfile symlinks; mise's
  `[bootstrap.macos.launchd.agents]` would additionally `launchctl load` them,
  which is deliberately left manual.

## File map

Everything mise reads lives in `bootstrap/`, so the repository root stays tidy:

| File | Purpose |
| --- | --- |
| `bootstrap.sh` (root) | seed: platform detect, Xcode CLT / apt prerequisites, mise, Homebrew, repo clone, `mise trust`, `mise bootstrap` |
| `bootstrap/mise.toml` | shared dotfiles, `~/.ssh` directory, login shell, shell activation, `[tasks.bootstrap]` |
| `bootstrap/mise.linux.toml` | Linux dotfiles + apt packages common to Ubuntu and RPi (auto-loaded) |
| `bootstrap/mise.macos.toml` | macOS dotfiles, formulae, fonts, GUI casks (auto-loaded) |
| `bootstrap/mise.ubuntu.toml` | Ubuntu-only apt/snap/brew entries (`MISE_ENV=ubuntu`) |
| `bootstrap/mise.rpi.toml` | Raspberry Pi OS entries (`MISE_ENV=rpi`) |
| `bootstrap/mise.wsl.toml` | WSL entries (`MISE_ENV=wsl`) |
| `bootstrap/mise.hidpi.toml` | `~/.Xresources` at 150 dpi (`MISE_ENV=hidpi`) |
| `bootstrap/mise.elvish.toml` | elvish-only host, no zsh/bash links (`MISE_ENV=elvish`) |
| `bootstrap/mise.skills.toml` | skill-only dotfile links when the `skills` env is selected (`MISE_ENV=skills`) |
| `bootstrap/mise.windows.toml` | PowerShell profile (`bootstrap.ps1` still drives Windows) |
| `bootstrap/.miserc.toml` | `auto_env = true`, so the platform files load without a flag |
| `bootstrap/post.sh` | the imperative remainder, run by `[tasks.bootstrap]` |

The agent-skills config itself is *global*, not a bootstrap file: it lives in
`package-managers/mise.skills.toml` and `bootstrap/mise.toml` symlinks it to
`~/.config/mise/config.skills.toml`, the global env config mise reads only when
the `skills` environment is selected (see below).

### Why everything lives in `bootstrap/`

mise discovers a project config by walking down from the filesystem root to the
current directory — it never looks in subdirectories — so the config has to be
the *current directory* when mise runs, not a child of the repo root. There is
no `include` directive to pull a root file in:

```bash
cd ~/.dotfiles/bootstrap && mise bootstrap   # reads bootstrap/mise*.toml
```

Consequences of the move:

- `config_root` is now `~/.dotfiles/bootstrap`, so `[tasks.bootstrap]` runs
  `{{ config_root }}/post.sh` (the script is a sibling).
- Relative dotfile sources resolve against the config file's directory, so they
  would have become `bootstrap/shells/...`. Every source is therefore written
  as `~/.dotfiles/...`, which mise expands: the symlink targets are byte-for-byte
  what rotz created, and `mise dot status` reads the same.
- `.miserc.toml` moved with the configs, because `auto_env` and the environment
  files it enables are resolved from the directory mise runs in.

Running mise from `~/.dotfiles` itself now finds no project config; use `cd` as
above (or `./bootstrap.sh`).

> **Do not use `mise -C ~/.dotfiles/bootstrap` for this.** `-C` relocates the
> `mise.toml` search but not the `.miserc.toml` search, so `auto_env` stays off
> and `mise.linux.toml` / `mise.macos.toml` are silently dropped — `mise -C
> ~/.dotfiles/bootstrap dot status` reports 69 entries instead of 80, and
> `bootstrap packages` would skip every Linux/macOS package. `bootstrap.sh`
> therefore runs the command with a plain `cd`.

`.miserc.toml` must sit next to the config (not inside it) because `auto_env`
decides which config files mise discovers.

## Machine-local environments

`~/.config/mise/miserc.local.toml` is never tracked and is where a machine says
what it is:

```toml
# cog5, cog-WS1, cog6: HiDPI + agent skills
env = ["hidpi", "skills"]

# cagelab-dev: elvish only, no ~/.zshrc, ~/.bashrc, ...
env = ["elvish"]
```

`bootstrap.sh` merges this list with the platform environment it detects, so
running it on a HiDPI host selects `hidpi,ubuntu` and `~/.Xresources` stays at
150 dpi.

### Agent skills are opt-in per machine (`skills` env)

Nothing skill-related is declared in the base config. All agent skills —
ArtCraft (deckcraft, wordcraft), drawio-skill, find-skills,
firecrawl-research-index, and the MATLAB Agentic Toolkit (MCP server + 22
skills) — live in `package-managers/mise.skills.toml`, symlinked by
`bootstrap/mise.toml` as `~/.config/mise/config.skills.toml`. mise reads a
global `config.<env>.toml` only when that environment is selected, so hosts
without `skills` fetch, link and install none of them.

```toml
# ~/.config/mise/miserc.local.toml on a host that wants the skill set
env = ["skills"]
```

- `mise run skills-enable` — add `skills` to `miserc.local.toml` (idempotent).
- `mise run skills-disable` — remove `skills` from `miserc.local.toml` (idempotent);
  follow with `mise skills sync --global --prune` to unlink its skills from
  `~/.agents/skills`.
- `mise run skills-install` — the above, then `mise install` (skills auto-sync into
  `~/.agents/skills`). It also installs the MATLAB MCP server + 22 skills.
- `mise run matlab-update` — bumps the MATLAB MCP version / MATK tag inside
  `mise.skills.toml` and refreshes the copied tools catalog; no-ops on hosts
  without the env.
- Skill-only dotfile links (drawio category symlink, `~/bin/search_papers.sh`)
  live in `bootstrap/mise.skills.toml` as `[dotfiles]` entries (not group
  entries — an env file replaces a whole `[dotfile_groups.*]` table instead of
  merging).
- Retired: `mise run matlab-link` and `conf.d/matlab-agentic.toml`; hosts that
  still have the conf.d symlink can delete it — the content moved to
  `mise.skills.toml`.

## Existing machines

The dotfile entries were generated from the rotz `dot.yaml` files with the same
targets and sources, so rotz's existing symlinks already satisfy them:

```bash
cd ~/.dotfiles/bootstrap && mise dot status  # 80 entries up to date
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
