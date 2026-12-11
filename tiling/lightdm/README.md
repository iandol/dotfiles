# LightDM login screen

Configuration for `lightdm-gtk-greeter`, the greeter installed on this machine.

`lightdm` ships no greeter of its own: the package depends on
`lightdm-gtk-greeter | lightdm-greeter`, so one must be installed, and
`greeter-session` is then set by the greeter package's own drop-in
(`/usr/share/lightdm/lightdm.conf.d/60-lightdm-gtk-greeter.conf`). Installing
the package is all it takes to select it; the file here only changes how it
looks.

`lightdm-gtk-greeter` is an ordinary GTK3 app, so its appearance is a **GTK
theme** + an **icon theme** + a **background image**. There is no "LightDM
theme" package: the LightDM-labelled themes on gnome-look are almost all for
`lightdm-webkit2-greeter` (unmaintained, and not packaged in this
distribution). `lightdm-slick-greeter` is not packaged here either.

## Install, preview, revert

`mise bootstrap` installs both files; no manual command is needed:

- the conffile is `[bootstrap.files."/etc/lightdm/lightdm-gtk-greeter.conf"]` in
  `bootstrap/mise.linux.toml` — declarative, so `mise bootstrap files status`
  reports drift;
- the wallpaper is `install_greeter_wallpaper()` in `bootstrap/post.sh`, because
  `[bootstrap.files]` reads its source as UTF-8 text and fails on a JPEG
  (`stream did not contain valid UTF-8`). It is guarded on the conffile, which
  mise writes earlier in the same run, so a host without a greeter skips it.

```sh
cd ~/.dotfiles/bootstrap && mise bootstrap --only files,task   # greeter bits only
cd ~/.dotfiles/bootstrap && mise bootstrap                     # everything
lightdm --test-mode --debug        # preview inside the current session
sudo systemctl restart lightdm     # apply; ends every open session
```

Without mise, from the repo root, the two files are just copies:

```sh
sudo install -m644 tiling/lightdm/lightdm-gtk-greeter.conf /etc/lightdm/
sudo install -d -m755 /usr/share/lightdm/backgrounds
sudo install -m644 terminals/ristretto.jpg /usr/share/lightdm/backgrounds/
```

Revert:

```sh
sudo rm /etc/lightdm/lightdm-gtk-greeter.conf
sudo rm /usr/share/lightdm/backgrounds/ristretto.jpg
```

Every value that matters also comes from
`/usr/share/lightdm/lightdm-gtk-greeter.conf.d/01_ubuntu.conf`, so a missing
`/etc` file simply gives the distro's default look. `lightdm-gtk-greeter-settings`
is a GUI editor for the same file if you would rather click than type.

## Keys used here

| key | meaning |
| --- | --- |
| `background` | absolute system path (`/usr/share/lightdm/backgrounds/`), installed from `terminals/ristretto.jpg`; see below for why it cannot be a dotfiles or relative path |
| `user-background` | `false` keeps that image for every user instead of each user's own wallpaper |
| `theme-name` / `icon-theme-name` | any installed GTK / icon theme |
| `cursor-theme-size` | pixels — the 24 px default is a speck on a 4K panel |
| `font-name` | points, follows `xft-dpi` |
| `xft-dpi` | **the HiDPI fix**; the greeter runs before `~/.xprofile`, so it never inherits the session dpi and falls back to 96 |
| `panel-position`, `indicators`, `clock-format` | the bar across the top |
| `active-monitor` | `#cursor` draws the login box on the monitor under the pointer |

## Why `background` is a system path

`background=` takes one literal path — there is no `~` expansion, no `$HOME`
expansion, and no relative-path base. `background_config_initialize()` copies
the value with `g_strdup()`, and `background_new()` hands it straight to
`gdk_pixbuf_new_from_file()`
([src/greeterbackground.c](https://github.com/Xubuntu/lightdm-gtk-greeter/blob/master/src/greeterbackground.c)).

A relative path would therefore resolve against the process working directory,
which is not yours: LightDM's session child calls `chdir(home_directory)` before
`execve()`
([src/session-child.c](https://github.com/canonical/lightdm/blob/main/src/session-child.c)),
and the greeter runs as user `lightdm`, home `/var/lib/lightdm` —
`drwxr-x---`, unreadable to anyone else. `lightdm --test-mode` instead runs from
*your* shell's cwd, so a relative path would appear to work in the preview and
then fail at the real login screen. That is the worst failure mode available
here: silent, and only visible at the login box.

Two further reasons not to point `background` into `~/.dotfiles`:

- it must be readable by user `lightdm` at greeter time, so it depends on the
  home directory's traverse bit — `/home/cog5` is 755 on this machine, but that
  is a per-machine accident, not something the repo can promise;
- a dotfiles path re-introduces the user name this file is trying not to
  hard-code.

Copying the image to a system path fixes all three and keeps the tracked config
identical on every machine; `mise bootstrap` performs that copy (see
[Install](#install-preview-revert)). A missing file is not fatal: the greeter
logs `[Background] Failed to load background: ...` and keeps the default
background.

## Where greeter-session comes from

`lightdm --show-config` prints the merged daemon config and a legend of which
file each value came from. The load order is the legend order, later wins:

```
/usr/share/lightdm/lightdm.conf.d/*.conf     (packages)
/etc/lightdm/lightdm.conf.d/*.conf           (admin)
/etc/lightdm/lightdm.conf                    (admin, beats both)
```

Use it when `greeter-session=` seems ignored: the answer is in the `Sources:`
block, not in the file you edited.

## Switching themes

```sh
sudo apt install arc-theme papirus-icon-theme     # or numix-gtk-theme etc.
```

Then change one line: `theme-name=Arc-Dark`, `icon-theme-name=Papirus-Dark`.
Available in this distribution's repositories: `arc-theme`, `numix-gtk-theme`,
`numix-icon-theme`, `papirus-icon-theme`, `breeze-icon-theme`. A theme that is
not installed falls back to Adwaita; it does not break the greeter.

## This machine

`/etc/lightdm/lightdm.conf.d/50-autologin.conf` sets `autologin-user=cog5`,
`autologin-session=i3`, so the greeter is normally skipped and only appears
after a logout or a crashed session. To see the login screen every time,
remove `autologin-user` (or raise `autologin-user-timeout`).

If the greeter ever breaks: `Ctrl+Alt+F3` gives a text console, delete or fix
the config, `sudo systemctl restart lightdm`. With autologin enabled a broken
greeter still blocks login, so keep that route in mind rather than logging out
first.
