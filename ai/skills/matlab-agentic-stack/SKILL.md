---
name: matlab-agentic-stack
description: Set up and maintain the MATLAB MCP server + skill stack.
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos]
metadata:
  hermes:
    tags: [matlab, mcp, mise, skills, agentic]
    category: devops
    related_skills: [native-mcp, mise-tool-management, matlab-tests-opticka]
---

# MATLAB agentic stack (MCP server + toolkit skills)

## When to use

- installing or upgrading the MATLAB MCP Server / MATLAB Agentic Toolkit on a host
- adding a toolkit skill group, or judging whether an old MATLAB skill is still worth keeping
- a `matlab` MCP tool is discovered but fails when called (`Unable to resolve the name ...`)

## Pieces and where they live

| piece | installed as | lands in |
| --- | --- | --- |
| MCP server binary | mise `github:` tool in a conf.d bundle | `~/.local/share/mise/shims/matlab-mcp-server` |
| toolkit skills | one mise `[skills.<name>]` per `SKILL.md` | `~/.agents/skills/matlab/<skill>` (symlinks) |
| MATLAB add-ons (`.mltbx` / mpm packages) | `matlab.addons.install` or `mpminstall(folder)` | `<add-on root>/<name>@<version>/` (this host: `~/MATLAB Add-Ons`) |
| Hermes wiring | `mcp_servers.matlab` + `skills.external_dirs` | `~/.hermes/config.yaml` |

The MathWorks installer (`matlab/agentic-toolkit-installer`) is **not** needed: it exists
to write MCP and skill config for Codex / Claude Code / Copilot, which Hermes does not
use. Take the artefacts directly and let mise own the versions. `--non-interactive`
would only be a config writer for those other agents.

## Procedure

1. **mise** — needs >= 2026.12.3 for `[skills]` (`mise skills --help` shows `upgrade`
   when supported; otherwise `mise self-update --yes`). Put the bundle in the dotfiles as
   `package-managers/mise.<feature>.toml` and symlink it into `~/.config/mise/conf.d/`;
   see `mise-tool-management` for the conf.d and declared-skills mechanics.
2. **MCP server tool entry** — a raw GitHub asset keeps its asset name, so rename it:

   ```toml
   [tools]
   "github:matlab/matlab-mcp-server" = { version = "0.16.2", matching = "matlab-mcp-server-", rename_exe = "matlab-mcp-server" }
   ```

3. **Skills** — one `[skills.<name>]` per directory that holds a `SKILL.md`, pinning the
   toolkit release tag. Enumerate before writing the block:

   ```bash
   gh api repos/matlab/matlab-agentic-toolkit/git/trees/main?recursive=1 \
     --jq '.tree[].path|select(endswith("/SKILL.md"))'
   ```

   ```toml
   [skills.matlab-read-documentation]
   source = "github:matlab/matlab-agentic-toolkit"
   path = "skills-catalog/matlab-core/matlab-read-documentation"
   ref = "MATK-2026.12.a"
   ```

   Point `[settings.skills] dir` at `~/.agents/skills/matlab` so OpenCode reads the
   skills natively and Hermes gets the `matlab` category through
   `skills.external_dirs: ["~/.agents/skills"]`.
4. **Install and link**: `mise install` then `mise skills sync --global` (or rely on
   `auto_sync`). Fetches land once per commit in `~/.local/share/mise/skills/...`.
5. **MATLAB add-ons** — the two `.mltbx` come from different releases:
   `MATLABMCPServerToolbox.mltbx` from the MCP server release (session sharing) and
   `matk-matlab-core.mltbx` from the toolkit release (desktop tools). Install without a
   desktop:

   ```bash
   matlab -batch "matlab.addons.install('/path/MATLABMCPServerToolbox.mltbx')"
   ```

   Install each file in its own `-batch` call; a combined statement can stop before the
   second one and look like a silent success.
6. **startup.m path fix** (see Pitfalls) — append a guarded `addpath` over the add-on
   folders in the user `startup.m` (`~/Documents/MATLAB/startup.m`).
7. **Hermes entry** — see below.
8. **Verify** — `mise which matlab-mcp-server`; `native-mcp`'s
   `scripts/mcp_stdio_probe.py --list`; one real tool call; `hermes mcp test matlab`.

## Hermes `mcp_servers` entry

```yaml
  matlab:
    command: "/home/<user>/.local/share/mise/shims/matlab-mcp-server"
    args:
      - "--matlab-root=/usr/local/MATLAB/R2026b"
      - "--matlab-display-mode=nodesktop"
      - "--initial-working-folder=/home/<user>"
      - "--disable-telemetry=true"
      - "--extension-file=/home/<user>/.local/share/matlab-agentic/toolkit/tools-catalog/matlab-core/tools.json"
    timeout: 300
    connect_timeout: 120
    trust: full
```

- `--extension-file` adds `read_matlab_desktop` / `control_matlab_desktop` (7 tools total;
  5 without it). Copy `tools-catalog/matlab-core/` out of a checked-out toolkit tag once,
  because mise stores skill directories only.
- `--matlab-session-mode` defaults to `auto`: attach to a shared session if one exists,
  else start a new MATLAB. `existing` needs `shareMATLABSession()` in the running MATLAB
  and the MCP Server Toolbox add-on.
- `trust: full` suits a local server whose whole job is running code the user asked for;
  switch to `untrusted` when every `evaluate_matlab_code` should be approved first.

## Pitfalls

- **"package root folders are on the MATLAB path, but the associated packages are
  not installed."** The add-on folders exist (with `resources/mpackage.json`) but the
  mpm database is empty, so adding them to `path` emits the warning — and
  `matlab.addons.installedAddons` may not list them either. Check `mpmlist`; when it
  reports no packages, register each folder (DryRun first, then for real):

  ```matlab
  mpminstall('<add-on root>/<name>@<version>', DryRun=true, Prompt=false)
  mpminstall('<add-on root>/<name>@<version>', Prompt=false)
  ```

  After registration MATLAB adds the package roots itself: verified in a
  `matlab -nostartup -batch` session, where `which('matlab_mcp.mcpEval')` resolves and
  both `~/MATLAB Add-Ons/*@*` entries are on `path`. The `startup.m` block below is
  therefore a fallback for an unregistered install, not a fix for a MATLAB path bug.
- **Add-ons register but are not on the path in `-batch`.** Before registration
  (`mpmlist` empty) R2026b leaves `~/MATLAB Add-Ons/*` off `path`, so extension tools
  fail at call time with `Unable to resolve the name 'matk.internal.readMATLABDesktop'`
  (and `shareMATLABSession` is unresolved in the desktop too). If `mpminstall` cannot be
  used, fix in `startup.m`, which every MATLAB start reads including MCP launches:

  ```matlab
  addonRoot = fullfile(getenv('HOME'), 'MATLAB Add-Ons');
  for addonDir = dir(fullfile(addonRoot, '*@*'))'
  	if addonDir.isdir
  		addpath(fullfile(addonDir.folder, addonDir.name));
  	end
  end
  clear addonRoot addonDir
  ```

  Glob the version suffix (`*@*`) so an add-on upgrade does not break the path.
- **`mise run` does not put `mise` itself on PATH under launchd or non-interactive
  ssh.** The task appends `~/.local/bin:/opt/homebrew/bin:/usr/local/bin` after
  mise's tool path. Append, do not prepend: a stale
  `~/.local/bin/matlab-mcp-server` otherwise runs while `mise which` still prints
  the new install path (seen on the mac: `mise which` said 0.17.0, `--version`
  said 0.16.2).
- **Agent entries must point at the mise shim, not a copied binary.** `matlab:update`
  only rewrites the mise bundle; if `mcp_servers.matlab.command` in `~/.hermes/config.yaml`
  or the `matlab` server in `~/.config/opencode/opencode.json` names a copied
  `~/.local/bin/matlab-mcp-server`, that copy stays frozen at whatever version was
  downloaded (seen: v0.16.2 while mise was at 0.17.0 -> 0.18.0). Point both at
  `~/.local/share/mise/shims/matlab-mcp-server` and move the stray copy out of `~/.local/bin`.
  Hermes rejects direct file-tool edits to `config.yaml`; use
  `hermes config set mcp_servers.matlab.command <path>` and read it back with
  `hermes config get mcp_servers.matlab`. OpenCode v2 validates `mcp.servers.<name>`, and
  `opencode debug config` confirms what it parsed even when `opencode mcp list` is silent.
- **`hermes mcp test` counts tools, it does not call them** — a discovered tool can still
  fail. Probe one call (native-mcp `scripts/mcp_stdio_probe.py`) before reporting success;
  this is what separates a wiring fault from a missing MATLAB-side package.
- **The gateway is a systemd user unit with a filtered environment**, so the MCP server
  never sees `DISPLAY`. Use `--matlab-display-mode=nodesktop`; in that mode the desktop
  tools are valid but only report a `desktopNote` and an empty `editor` target.
- **`startup.m` runs on every MCP MATLAB start.** A Psychtoolbox-heavy startup costs
  seconds per cold start and prints display errors in a headless session; keep the add-on
  block cheap and guard anything that needs a display.
- **Skill-group budget**: 161 skills across 24 groups is roughly 17 KB of permanent
  system-prompt index (descriptions clip at `skills.index_desc_limit`, default 60 chars).
  The four groups core/programming/software-development/data-import (22 skills) cover
  everyday work; add signal-processing, image-processing or parallel-computing only when
  the work needs them.
- **Licensing**: MathWorks permits an MCP server per user, not shared or centralised use.
  One `matlab` server entry per Hermes install, not one per conversation.

## Keeping vendor skills vs your own

- A **vendored copy of a MathWorks skill** is superseded once the catalog ships that
  group — remove it, its `[dotfiles]` entries, and the symlinks. Check the frontmatter
  first: `license: MathWorks ...` + `author: MathWorks` marks a copy, not a project skill.
- Keep a skill that carries **project conventions** (Opticka, CageLab) or detail the
  catalog lacks — setter-validation error identifiers, trace-based testing of state
  machines, a working `matlab-actions` workflow. `matlab-tests-opticka` is in that
  class even though `matlab-write-tests` / `matlab-run-tests` overlap it.
- Removing a skill that a hub installed and that was later moved into the dotfiles:
  delete its entry in `~/.hermes/skills/.hub/lock.json` (and `.usage.json`) as well as
  the directory and `[dotfiles]` lines, or `hermes skills update` reinstalls it over your
  symlink. Confirm with `hermes skills list` and `mise dot status` (should report no
  drift).

## Upgrading

Use the dotfiles task; it is the single source of truth for both versions:

```bash
mise run matlab:update              # bump MCP + skills, sync, verify
MATLAB_UPDATE_CHECK=1 mise run matlab:update   # report only; exit 1 if stale
```

The task resolves the latest MCP release with `mise latest` (git tags as the
no-auth fallback) and the latest toolkit tag with `git ls-remote`, rewrites
`version` on the MCP tool and every skill `ref` in
`~/.dotfiles/package-managers/mise.skills.toml` (the opt-in `skills` mise config
environment — the MATLAB toolkit is part of it), runs `mise install` +
`mise skills sync --global`, refreshes the copied `tools-catalog/matlab-core`
tree from the new toolkit tag, and verifies the shim and skill count. It refuses
to run on hosts where the `skills` config environment is not selected. It leaves
the dotfiles change uncommitted so the bump is reviewable. No `gh` login is
needed on the host (the mac is unauthenticated).

Schedule it with `mise run matlab:schedule`, which installs a weekly Sunday
03:00 job with the native scheduler: a systemd user timer on Linux
(`tools/matlab/matlab-update.{service,timer}`, `Persistent=true`) or a launchd
LaunchAgent on macOS (`org.ian.matlab-update.plist`, log at
`~/Library/Logs/matlab-update.log`). Both call
`tools/matlab/matlab-update.sh`, which locates mise itself. Remove it with
`mise run matlab:unschedule`.

Manual fallback:

1. Bump `version` on the tool and `ref` on every skill entry, in the dotfiles file.
2. `mise install && mise skills sync --global`; `mise skills ls` shows the new commit.
3. Re-download both `.mltbx` from the matching releases and re-run
   `matlab.addons.install` when the toolkit release notes say the add-on changed
   (the task prints the catalog VERSION so a change is visible).
4. Restart the Hermes gateway or `/reload-mcp` so Hermes re-discovers the tools;
   the skill index refreshes with the prompt. A running gateway keeps the old
   server process until then.
