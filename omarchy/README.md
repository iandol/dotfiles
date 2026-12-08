# Omarchy-only dotfiles

This directory is the `omarchy` dotfile group. It is selected only on an
Omarchy host via `bootstrap/mise.omarchy.toml`:

```toml
[bootstrap]
dotfile_groups = ["omarchy"]
```

Files placed here mirror `$HOME`. For example:

```text
omarchy/.config/nvim/init.lua   ->  ~/.config/nvim/init.lua
omarchy/.config/hypr/...        ->  ~/.config/hypr/...
omarchy/.zshrc                  ->  ~/.zshrc
```

The `common` and `nvim` groups are deliberately not selected on Omarchy, so
the shared dotfiles and the normal Neovim configuration are not deployed.
This README is excluded from the deployed tree by `exclude = ["README.md"]`.
