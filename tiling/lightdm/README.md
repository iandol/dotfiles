# LightDM login screen

Two files, because LightDM's greeter is a pluggable program and the two
candidates configure in completely different ways. Pick one.

| | unity-greeter (installed) | lightdm-gtk-greeter (optional) |
| --- | --- | --- |
| config | GSettings override, no config file | `/etc/lightdm/lightdm-gtk-greeter.conf` |
| GUI editor | none | `lightdm-gtk-greeter-settings` |
| layout control | minimal (no panel) | panel, position, per-monitor, cursor size |
| packages | none | one apt package |

Both are just GTK3 apps, so both take a normal GTK **theme**, an **icon theme**
and a **background image**. Neither needs a "LightDM theme" package: the themes
on gnome-look that advertise LightDM are almost all for `lightdm-webkit2-greeter`
(unmaintained HTML/CSS greeters, not in this distribution's repositories).
`lightdm-slick-greeter` is not packaged here either.

## Preview without touching the live session

```sh
unity-greeter --test-mode          # opens the greeter in a window on your desktop
lightdm --test-mode --debug        # runs whichever greeter lightdm is configured with
```

Both use the system configuration, so install the files below first.

## Option A — unity-greeter (no new packages)

This version reads GSettings only; `/etc/lightdm/unity-greeter.conf` does
nothing (there is no `.conf` path in the binary at all).

```sh
sudo install -m644 tiling/lightdm/unity-greeter.gschema.override \
     /usr/share/glib-2.0/schemas/99_unity-greeter.gschema.override
sudo glib-compile-schemas /usr/share/glib-2.0/schemas
```

Set the keys you care about in that file first — the useful ones:

| key | meaning |
| --- | --- |
| `background` | image path readable by user `lightdm`, or a colour |
| `font-name` | points, e.g. `'Ubuntu 11'` |
| `xft-dpi` | **the HiDPI fix**; default 96, use `150.0` here |
| `theme-name` / `icon-theme-name` | any installed GTK / icon theme |

Check the result without logging out with `unity-greeter --test-mode`.

Revert:

```sh
sudo rm /usr/share/glib-2.0/schemas/99_unity-greeter.gschema.override
sudo glib-compile-schemas /usr/share/glib-2.0/schemas
```

## Option B — lightdm-gtk-greeter (more control, one package)

```sh
sudo apt install lightdm-gtk-greeter lightdm-gtk-greeter-settings
sudo install -m644 tiling/lightdm/lightdm-gtk-greeter.conf \
     /etc/lightdm/lightdm-gtk-greeter.conf
printf '[Seat:*]\ngreeter-session=lightdm-gtk-greeter\n' |
    sudo tee /etc/lightdm/lightdm.conf.d/60-greeter.conf
sudo systemctl restart lightdm
```

`lightdm-gtk-greeter-settings` is a GUI for the same file. Revert by deleting
`/etc/lightdm/lightdm.conf.d/60-greeter.conf` and restarting lightdm; the
installed `unity-greeter` takes over again.

## Switching themes

```sh
sudo apt install arc-theme papirus-icon-theme     # or numix-gtk-theme etc.
```

Then change one line: `theme-name=Arc-Dark`, `icon-theme-name=Papirus-Dark`.
Available in this distribution's repositories right now: `arc-theme`,
`numix-gtk-theme`, `numix-icon-theme`, `papirus-icon-theme`,
`breeze-icon-theme`. Switching is a one-key edit plus a greeter restart — there
is nothing to "enable" and no lightdm-specific theme format.

## This machine

`/etc/lightdm/lightdm.conf.d/50-autologin.conf` sets `autologin-user=cog5`,
`autologin-session=i3`, so the greeter is normally skipped and only appears
after a logout or a crashed session. If you want to see the login screen every
time, remove `autologin-user` (or raise `autologin-user-timeout`).

If the greeter ever breaks: `Ctrl+Alt+F3` gives a text console, fix or delete
the file, `sudo systemctl restart lightdm`. With autologin enabled a broken
greeter still blocks login, so keep that route in mind rather than logging out
first.
