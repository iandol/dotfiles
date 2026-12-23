# Dot Files

> [!TIP]
> The main repository is: [codeberg.org/iandol/dotfiles](https://codeberg.org/iandol/dotfiles) -- other repo clones may be a few commits behind...


## Bootstrap a new machine

```bash
git clone https://codeberg.org/iandol/dotfiles.git ~/.dotfiles
~/.dotfiles/bootstrap.sh
```

My dotfiles work on **macOS, Ubuntu, Raspberry Pi OS and WSL**.
The script installs `mise`, then `mise bootstrap` does the rest:
system packages, Homebrew, dotfile links (shell configs included), `zsh` as login shell,
tools, and the post-setup steps in `bootstrap/post.sh`.

Useful flags:

```bash
~/.dotfiles/bootstrap.sh -n       # preview what would change, change nothing
~/.dotfiles/bootstrap.sh --self-update --upgrade   # update mise, packages, tools, dotfiles
~/.dotfiles/bootstrap.sh --gui    # macOS: also install the GUI casks
~/.dotfiles/bootstrap.sh --no-brew
```

Re-running bootstrap is safe — it only changes what differs — so keep an
existing machine up to date with `~/.dotfiles/bootstrap.sh --self-update
--upgrade` (pull, update mise, upgrade declared packages and tools, re-apply
dotfiles). For a quick tools-only update without sudo, `mise self-update &&
mise upgrade` is still the everyday command.

On a fresh Ubuntu/RPi it installs `git`/`curl`/`build-essential` first with
`sudo apt`; on macOS it stops and asks you to install the Xcode Command Line
Tools if they are missing. Afterwards, log out and back in (or start a new
terminal). Machine-specific choices such as the HiDPI `Xresources` or an
elvish-only host go in `~/.config/mise/miserc.local.toml` — see
[docs/mise-bootstrap.md](docs/mise-bootstrap.md).

I work on macOS / Ubuntu / Raspberry Pi OS / occasionally Windows 11 (WSL or
msys2), so need to tweak my dotfiles for each. The provisioning above replaced my
imperative `bootstrap.sh` and my old dotfile manager [`rotz`](https://github.com/volllly/rotz):
the `dot.yaml` files are untouched and still usable through
[archived/bootstrap-rotz.sh](archived/bootstrap-rotz.sh), and
[makeLinks.sh](./archived/makeLinks.sh) was my older manual solution.

My *favourite interactive shell* is [**_Elvish_**](https://elv.sh) — with a fallback to `zsh`. `elvish` is a simple and elegant shell programming language, easier with far less legacy complexity and cruft compared to POSIX shells. Nice interactive features out-of-the-box. My elvish modules are here: [iandol/elvish-modules](https://github.com/iandol/elvish-modules).

My preferred terminal is [Kitty](https://sw.kovidgoyal.net/kitty/overview/): many helpful features, cross-platform and fast. Installed with my `installKitty` `elvish`/`zsh` alias for macOS and Linux.

## Main shell tools: 

* [`mise-en-place`](https://mise.jdx.dev): cross-platform packager manager to install most core tools (see [config.toml](package-managers/mise.toml) for the package list).
* [`brew`](https://brew.sh) for a few packages not available in `mise` (note mise can bootstrap brew packages for us); casks are awesome (especially for installing fonts for macOS AND Linux)! 
* [`x` X-Cmd 文](https://www.x-cmd.com) as an all-in-one shell helper (it is fast and a great way to discover/test new shell tools). I love that it makes everything discoverable. Note: x-cmd integrates with `brew` and `pixi` as well as offering its own packages.
* [`yazi`](https://github.com/sxyazi/yazi) amazing tabbed and fast file manager!
* [`starship`](https://starship.rs) for the prompt.
* [`carapace`](https://github.com/carapace-sh/carapace-bin) awesome cross-shell command completion (`x-cmd` also has completion, but I prefer `carapace`).  
* [`neovim`](https://neovim.io) for most editing *in* the terminal (I use the lazy.nvim plugin manager), though my vim skills are really basic. I stick to VSCode for GUI editing (though it is sloooow on the RPi). [`sinelaw/fresh`](https://github.com/sinelaw/fresh) is a great non-modal terminal alternative to nvim.
* [`tssh`](https://github.com/trzsz/trzsz-ssh) to upgrade the OpenSSH client (+ `tsshd` to replace `mosh`).
* [`eza`](https://github.com/eza-community/eza) to replace/improve `ls`.
* [`bat`](https://github.com/sharkdp/bat) to replace/improve `cat`.
* [`zoxide`](https://github.com/ajeetdsouza/zoxide) to replace/improve `cd`.
* [`fd`](https://github.com/sharkdp/fd) to `find` files.
* [`ripgrep`](https://github.com/BurntSushi/ripgrep) to `grep`.
* [`sd`](https://github.com/chmln/sd) to `sed` with simpler syntax.
* [`lazygit`](https://github.com/jesseduffield/lazygit) to visually `git`.
* [`dua`](https://github.com/byfd/dua) to `du`.
* [`jq`](https://stedolan.github.io/jq/) and [yq](https://github.com/mikefarah/yq) to json/yaml.
* [`pandoc`](https://github.com/jgm/pandoc), [`typst`](https://github.com/typst/typst) or [`quarto`](https://quarto.org) for academic writing.

## Window Managers

I also love to use tiling window managers for both my macOS and Linux desktops. For macOS I use Aerospace and it still remains the best TWM for macOS, though Rift, OmniWM & Spaceman are possible alternatives. On Linux I use `i3` as I need X11 compatibility, though keep `sway` and `openbox` (not strictly tiling, but helps other login users confused by `i3`) as alternatives. My key mapping is largely standardised between macOS and Linux. Sketchybar provides the bar for Aerospace and i3bar / polybar for `i3`.

* https://github.com/nikitabobko/AeroSpace + https://github.com/FelixKratz/SketchyBar
* https://github.com/acsandmann/rift
* https://github.com/OmniNull/OmniWM
* https://github.com/anomalyco/spaceman
* https://github.com/i3/i3
