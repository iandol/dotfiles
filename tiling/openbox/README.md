# Openbox desktop

A small floating X11 desktop for the machines in this repo, built to be used
from the keyboard. Openbox is the window manager; the bar, tray, notifications
and compositor come from polybar, dunst and picom. Everything is started by
`autostart` and configured by files in this folder.

The point of this setup is not to imitate i3 — Openbox cannot tile — but to
keep the *habits*: the same chords for terminal, launcher, desktops, focus and
closing, plus explicit half/quarter "tiles" for the windows you keep side by
side.

## Install

```sh
cd ~/.dotfiles/bootstrap && mise bootstrap          # packages + links
mise dot status                                     # 88 entries, all "ok"
```

`mise bootstrap` installs the apt packages listed in `mise.linux.toml` and
symlinks:

| repo source                      | target                              |
| -------------------------------- | ----------------------------------- |
| `tiling/openbox/rc.xml`          | `~/.config/openbox/rc.xml`          |
| `tiling/openbox/menu.xml`        | `~/.config/openbox/menu.xml`        |
| `tiling/openbox/autostart`       | `~/.config/openbox/autostart`       |
| `tiling/openbox/environment`     | `~/.config/openbox/environment`     |
| `tiling/openbox/picom.conf`      | `~/.config/picom/picom.conf`        |
| `bin/openboxKeys.py`             | `~/bin/openboxKeys`                 |
| `bin/openbox-xdgmenu.py`         | `~/bin/openbox-xdgmenu`             |

Then log in through the **Openbox** session in lightdm (it runs
`openbox-session`, which is what reads `autostart` and `environment`). To
replace a running window manager instead, `openbox --replace`.

Edit the files here, never the links under `~/.config`: `menu.xml` → *Help →
Edit this menu* opens the repo copy on purpose, because writing through the
symlink would replace it with a regular file and take the source of truth out
of git.

## Keyboard

Super (`W`) is the modifier, like `$mod` in the i3 config. Press
**W-S-slash** (Super+?, or W-F1) for this list from the live `rc.xml`; Enter
replays the selected binding.

| keys                | action                                                    |
| ------------------- | --------------------------------------------------------- |
| `W-Return`          | kitty in `$HOME`                                          |
| `W-S-space`         | rofi: apps / commands / windows in one list               |
| `W-r`               | rofi: run a command                                       |
| `W-S-o`             | file manager (`xdg-open $HOME`)                           |
| `W-S-m`             | desktop menu at the pointer                               |
| `W-S-v`             | list every window on every desktop                        |
| `W-S-slash`, `W-F1` | this keymap, in rofi                                      |
| `W-S-Delete`        | close window (`Alt-F4` too)                               |
| `W-f`               | maximise / restore                                        |
| `W-S-f`             | fullscreen                                                |
| `W-c`               | titlebar on / off                                         |
| `W-space`           | window menu                                               |
| `W-z`               | show desktop                                              |
| `W-S-t`             | sticky: show on all desktops                              |
| `W-m` / `W-C-m`     | move / resize with the arrows, Enter to finish            |
| `W-h` `W-j` `W-k` `W-l` | focus left / down / up / right                        |
| `W-arrows`          | same, with the arrow keys                                 |
| `W-Tab` / `W-S-Tab` | next / previous window (`Alt-Tab` too)                    |
| `W-S-arrows`        | **tile**: left / right / top / bottom half                |
| `W-S-hjkl`          | the same four halves on the home row                      |
| `W-C-1` … `W-C-4`   | **tile**: top-left, top-right, bottom-left, bottom-right  |
| `W-C-space`         | centre the window at 60%                                  |
| `W-1` `W-2` `W-3`, `W-q` `W-w` `W-e`, `W-a` `W-s` `W-d` | switch desktop `1 2 3` / `Q W E` / `A S D` (3×3 grid, same as i3/sway and aerospace.toml) |
| `W-S-` + any of those keys | move the window to that desktop, stay here         |
| `W-comma` / `W-period` | previous / next desktop                                |
| `W-S-c`             | reload `rc.xml` and `menu.xml`                            |
| `W-S-r`             | restart Openbox, keeping windows                          |
| `C-W-S-l`           | lock the screen (i3lock, same chord as i3)                |
| `W-S-Escape`        | log out (asks first)                                      |
| `Print` / `W-Print` | flameshot: whole screen / select a region                 |
| `XF86Audio*`        | volume, mute, mic mute, playerctl                        |

Openbox numbers desktops 1–9 internally, in the order of `<desktops><names>`
in `rc.xml`; the keys follow the desktop *names* (`W-q` is desktop 4, "Q"),
the same labels i3 and sway use. Bindings that moved to make room for the
grid carry a comment noting their old chord in `rc.xml`.

Why halves are real: `MoveResizeTo` sets the window *frame* to a percentage of
the monitor's **usable** area, so a half is exactly half of the space left by
the bar, decorations included, and `100%` stops at the bar rather than sliding
under it. `Unmaximize` runs first, so a binding always works on a maximised
window.

### Mouse

* Drag the titlebar to move; double-click it to maximise; wheel over it to shade.
* `Super`+left-drag anywhere in a window moves it; `Super`+right-drag resizes
  (the floating-modifier trick from i3, so you never have to hit the titlebar).
* Right-click the desktop for the menu; the wheel over the desktop switches
  desktops.

## Menu

Right-clicking the background (or `W-S-m`) opens a small menu: Terminal,
rofi, **Applications**, Places, Windows, System, Help.

`Applications` is a *pipe menu*: Openbox runs `openbox-xdgmenu`, which reads
`/usr/share/applications` and `~/.local/share/applications`, groups entries by
freedesktop category and prints menu XML. Install or remove an app and the menu
follows; there is no static menu list to maintain. `openbox-xdgmenu --list`
prints what it will show, `--no-cache` regenerates the cached XML in
`~/.cache/openbox-xdgmenu.xml`.

`System` carries the things that otherwise need a terminal: obconf (theme and
desktop settings), lxappearance (GTK theme, fonts, icons), restart the bar,
lock, log out, reboot, shut down.

## Bar and system tray

`polybar` draws `~/.config/polybar/config.ini` (shared with the i3 setup):
workspaces on the left, title in the middle, and on the right the filesystem,
volume, keyboard layout, RAM, CPU, network and **systray**. The tray comes from
polybar's `internal/tray` module, so nm-applet and blueman icons appear there
without a separate tray daemon.

The bar is a proper EWMH panel: it sets `_NET_WM_STRUT_PARTIAL` and Openbox
keeps maximised and tiled windows out of its strip. `Restart the bar` in the
System menu re-runs `launch.sh`, which kills the old instance first.

## Look

* Window decorations: `obconf` (it rewrites `rc.xml` with 2-space indentation
  and normalised action elements but keeps the comments, so `git diff -w` shows
  the real change; still prefer editing the repo copy and reloading with
  `W-S-c`).
* GTK themes, fonts and icons: `lxappearance`.
* Fonts and DPI: `~/.Xresources` (deployed by mise; 150 dpi on HiDPI hosts) is
  merged at login by `autostart`; Openbox font sizes in `rc.xml` are in
  **points**, so they scale with it. Polybar is the exception — it cannot read
  Xft.dpi, and `dpi = -1` in `polybar.ini` makes it follow the X server's
  resolution instead, which is why one bar config looks right on both the 4K
  and the standard-DPI machines.
* Shadows and fading: `picom.conf`; restart with
  `pkill picom; picom -b --config ~/.config/picom/picom.conf`.

## Troubleshooting

```sh
openbox --reconfigure                     # reload (same as W-S-c)
openbox --debug                           # running log in the terminal
openbox --debug --config-file rc.xml      # syntax check without touching the session
```

An invalid action or keybind is reported on stderr by `--debug` and otherwise
ignored silently, so validate a big edit that way before reloading. A full
config and menu check can also be done on a spare display:

```sh
Xvfb :99 -screen 0 1920x1080x24 &
DISPLAY=:99 openbox --config-file ./rc.xml --debug
```

If the desktop comes up bare — no bar, no wallpaper — `autostart` did not run:
Openbox only runs it through `openbox-session`, not through a bare `openbox`
started from another session. Log in with the Openbox session instead, or run
`openbox --replace` after `~/.config/openbox/autostart`.

If tray icons are missing, check `nm-applet`/`blueman-applet` are running: they
are launched by XDG autostart (which needs `python3-xdg`), not by `autostart`.
