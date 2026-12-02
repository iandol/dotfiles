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

```sh
sudo install -m644 tiling/lightdm/lightdm-gtk-greeter.conf /etc/lightdm/
lightdm --test-mode --debug        # preview inside the current session
sudo systemctl restart lightdm     # apply; ends every open session
```

Revert:

```sh
sudo rm /etc/lightdm/lightdm-gtk-greeter.conf
```

Every value that matters also comes from
`/usr/share/lightdm/lightdm-gtk-greeter.conf.d/01_ubuntu.conf`, so a missing
`/etc` file simply gives the distro's default look. `lightdm-gtk-greeter-settings`
is a GUI editor for the same file if you would rather click than type.

## Keys used here

| key | meaning |
| --- | --- |
| `background` | image readable by user `lightdm` (home dirs are 755, so a dotfiles path works) |
| `user-background` | `false` keeps that image for every user instead of each user's own wallpaper |
| `theme-name` / `icon-theme-name` | any installed GTK / icon theme |
| `cursor-theme-size` | pixels — the 24 px default is a speck on a 4K panel |
| `font-name` | points, follows `xft-dpi` |
| `xft-dpi` | **the HiDPI fix**; the greeter runs before `~/.xprofile`, so it never inherits the session dpi and falls back to 96 |
| `panel-position`, `indicators`, `clock-format` | the bar across the top |
| `active-monitor` | `#cursor` draws the login box on the monitor under the pointer |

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
