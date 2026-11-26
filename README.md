# Dot Files

> The main repository is: [codeberg.org/iandol/dotfiles](https://codeberg.org/iandol/dotfiles)

I work on macOS / Ubuntu / Raspberry Pi OS / occasionally Windows 11 (WSL or msys2), so need to tweak my dotfiles for each. A new machine is provisioned with [`mise bootstrap`](https://mise.jdx.dev/bootstrap.html):

```bash
git clone https://codeberg.org/iandol/dotfiles.git ~/.dotfiles && ~/.dotfiles/bootstrap.sh
```

`bootstrap.sh` only seeds mise and Homebrew, then `mise bootstrap` installs the
system packages, links the dotfiles, sets the login shell and installs the tools
declared in `bootstrap/mise*.toml`. See [docs/mise-bootstrap.md](docs/mise-bootstrap.md)
for what moved where. The previous [`rotz`](https://github.com/volllly/rotz)
setup (`dot.yaml` files) is untouched and still usable through
[archived/bootstrap-rotz.sh](archived/bootstrap-rotz.sh); [makeLinks.sh](./archived/makeLinks.sh) was my older manual solution.

My *favourite interactive shell* is [**_Elvish_**](https://elv.sh) — with a fallback to `zsh`. `elvish` is a simple and elegant shell programming language, easier with far less legacy complexity and cruft compared to POSIX shells. Nice interactive features out-of-the-box. My elvish modules are here: [iandol/elvish-modules](https://github.com/iandol/elvish-modules).

My preferred terminal is [Kitty](https://sw.kovidgoyal.net/kitty/overview/): many helpful features, cross-platform and fast. Installed with my `installKitty` `elvish`/`zsh` alias for macOS and Linux.

I am currently testing mise (`curl -fsSL https://mise.run | sh`) to replace pixi.

## Main shell tools: 

* [`pixi`](https://pixi.sh/latest/): cross-platform packager manager to install most core tools (see [pixi-global.toml](package-managers/pixi-global.toml) for the package list). _Note: Lua from pixi is static, which doesn't work well when remote debugging._
* [`brew`](https://brew.sh) for packages not available in `pixi`; casks are awesome (especially for installing fonts for macOS AND Linux)! 
* [`x` X-Cmd 文](https://www.x-cmd.com) as an all-in-one shell helper (it is fast and a great way to discover/test new shell tools). I love that it makes everything discoverable. Note: x-cmd integrates with `brew` and `pixi` as well as offering its own packages.
* [`yazi`](https://github.com/sxyazi/yazi) amazing tabbed and fast file manager!
* [`starship`](https://starship.rs) for the prompt.
* [`carapace`](https://github.com/carapace-sh/carapace-bin) awesome cross-shell command completion.  
* [`neovim`](https://neovim.io) for most editing *in* the terminal (I use the lazy.nvim plugin manager), though my vim skills are really basic. I stick to VSCode for GUI editing (though it is sloooow on the RPi).  
* [`tssh`](https://github.com/trzsz/trzsz-ssh) to upgrade the OpenSSH client (and `tsshd` to replace `mosh`).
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
