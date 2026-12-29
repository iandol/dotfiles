---
name: elvish-config
description: Use when editing Elvish rc, aliases, updaters or startup.
version: 2.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos]
metadata:
  hermes:
    tags: [Elvish, Shell, Aliases, Functions, Startup, Performance, Dotfiles]
    category: devops
    related_skills: [mise-tool-management]
---

# Elvish shell: config, functions, updaters and startup

## When to use

Editing, extending, profiling or debugging the user's Elvish setup:

- `~/.dotfiles/shells/elvish/rc.elv` — interactive startup, integrations, prompt/completion.
- `~/.dotfiles/shells/elvish/aliases.elv` — alias/helper module loaded with `use aliases`.
- `~/.dotfiles/shells/aliases` — bash/zsh twin sourced by both shells.

Sources live in `~/.dotfiles/shells/elvish/` and are linked to `~/.config/elvish/` by
mise (see `mise-tool-management`). Edit the repo file, never the linked
copy.

Syntax highlighting for Elvish in the Winc editor lives in a separate plugin repo,
`~/Code/winc-elvish/plugins/elvish` (`grammars/elvish.syntax` and `elvish-transcript.syntax`);
load the `winc-plugin-development` skill before touching it.

- `aliases.elv` is sourced by the interactive rc. A prompt-callable helper needs both a
  plain `fn name { ... }` **and** `edit:add-var name~ $name~`; do not duplicate those
  `edit:add-var` calls in `rc.elv`.
- `edit:` bindings (`edit:abbr`, `edit:command-abbr`, `edit:current-command`) exist only in a
  real interactive session; non-interactive runs report them as unknown variables.
- The codebase-memory graph has no Elvish parser: search for a known `fn` name first. An
  empty result means the parser missed it — read the file with `search_files`/`read_file`
  instead of concluding the function is missing.

## Edit → verify loop

Elvish has no `source`, no lint tool, and a whole-file compile check is misleading because of
`edit:` refs. Verify in four steps, cheapest first.

1. **Compile just the changed block.** Extract the block and prepend the file's `use` lines
   plus stubs for local helpers, then `-compileonly`:

   ```sh
   D=$(mktemp -d)
   { printf 'use re; use str; use path; use file; use math; use platform; use os\n'
     printf 'use github.com/iandol/elvish-modules/cmds\n'
     printf 'fn msg { |@t| echo $@t }\nfn header2 { |@t| echo $@t }\n'
     sed -n '<first>,<last>p' ~/.dotfiles/shells/elvish/aliases.elv; } > $D/block.elv
   elvish -compileonly $D/block.elv && echo VALID
   ```

   `elvish -compileonly <whole file>` only confirms nothing *new* broke: every
   `set edit:abbr[...]` line errors because the namespace is absent outside interactive mode.

2. **Run the block.** Concatenate block + call lines into one script; `eval (slurp < f)` is
   the wrong tool because it evaluates in a **fresh scope**, so `fn` definitions do not leak
   out and the call fails with "external commands don't accept elvish options".

   ```sh
   cat $D/block.elv > $D/run.elv
   printf '\nupdateElvish &check=$true\n' >> $D/run.elv
   elvish $D/run.elv
   ```

3. **Sandbox anything that installs.** A non-interactive shell cannot answer sudo
   ("interactive authentication is required"), so rewrite the destination and drop sudo in a
   throwaway copy before running the write path:

   ```sh
   sed -e 's|var bin = /usr/local/bin/elvish|var bin = '$D'/elvish|' \
       -e 's|sudo mv -vf ./elvish $bin|mv -vf ./elvish $bin|' $D/block.elv > $D/install.elv
   ```

   Then exercise check → install → re-check against the sandbox binary and compare versions.

   Anything that **posts** needs the same treatment — never aim a real upload at a public
   service. Point the URL at a local echo server in the throwaway copy and assert on what
   arrives:

   ```sh
   sed -e "s|~/.cl1papitoken|$D/token|g" -e 's|https://api.cl1p.net/|http://127.0.0.1:8477/|g' \
       $D/block.elv > $D/post.elv
   printf 'test-token' > $D/token
   ```

   Start the server with `terminal(background=true)` (the tool refuses `&` in a foreground
   command) and have it print method, path, headers and body. Kill the real server process,
   not the shell wrapper the tool reports — after `kill <session pid>` the python child can
   survive; confirm with `pgrep -af <script>` and kill that pid.

4. **Load the real rc end-to-end** (the only check that sees `edit:` and installed modules
   together). Copy `aliases.elv` or `rc.elv`, append the calls plus `exit`, and run under a
   pty — without the pty elvish is non-interactive and `edit:` is missing; without `exit` the
   shell waits forever:

   ```sh
   cat ~/.dotfiles/shells/elvish/aliases.elv > $D/rc.elv
   printf '\nupdateElvish &check=$true\nupdateXRay &check=$true\nexit\n' >> $D/rc.elv
   timeout 120 script -qec "elvish -rc $D/rc.elv" /dev/null < /dev/null | tr -d '\r'
   ```

## Startup (rc.elv)

Source of truth: `~/.dotfiles/shells/elvish/rc.elv`, linked to `~/.config/elvish/rc.elv`;
same config has macOS (`darwin/arm64`) and Linux branches. Homebrew is configured before the
terminal integrations (`/opt/homebrew` on Apple Silicon, `/usr/local` on Intel/macOS). The
external modules are `cmds`, `python`, `mamba`, `bang-bang`, `x` (x-cmd) and local `aliases`;
`epm:install` secures the package repos at startup, `epm:upgrade` is the explicit update path.

Startup order:

1. Core modules (`re`, `str`, `epm`, `path`, `math`, `platform`, `doc`, `md`, `os`,
   `runtime`, `unix`), banner, `msg`.
2. `epm:install` + external module imports.
3. Environment (`HOSTNAME`, `DF`, XDG vars), one `uname` pair, REPL helper names
   (`edit:add-vars`).
4. **mise activation** via `cmds:cached-code mise mise activate elvish`, `edit:add-var mise~`.
5. PATH and venvs: MATLAB/Java discovery (`unset-env MATLAB_JAVA`; `JAVA_HOME` fallback under
   `try/catch` on macOS, Linux JVM paths), `GEM_HOME`, python venv dir, mamba root.
6. **Homebrew** env (prefix detection, `HOMEBREW_*`, MANPATH/INFOPATH, bin/sbin prepend).
7. **Kitty integration** (`KITTY_INSTALLATION_DIR` guard): OSC 7 cwd + OSC 133 prompt marks
   via `edit:before-readline` / `edit:after-readline`, plus `after-chdir`; calls
   `kitty --version` only for the startup banner.
8. Ghostty integration (guarded by `$E:TERM == xterm-ghostty`).
9. Lua paths.
10. Misc integrations: `fd`/`fzf` env, `EDITOR`/`VISUAL` (nvim or vim), cached completions
    for `rotz`, `dua`, `mihomosh`, `zoxide`; `python:deactivate`.
11. General environment (`PAPERSIZE`, `PROCESSOR`, `PLATFORM`).
12. **Carapace** (`CARAPACE_BRIDGES="bash,zsh"`, `CARAPACE_EXCLUDES="systemctl,x"`,
    `CARAPACE_MERGEFLAGS=1`, `eval (carapace _carapace elvish | slurp)` via `cached-code`).
    Keep it after the native completion generators.
13. `x-cmd` init from `(path:dir $runtime:rc-path)/lib/x.elv` (guard on `lib/x.elv`);
    intentionally after Carapace.
14. `use aliases` — the alias module exposes its functions to the REPL with `edit:add-var`
    inside the module.
15. Key bindings.
16. **Starship** prompt (`cached-code starship init elvish --print-full-init`); fallback is
    `use github.com/muesli/elvish-libs/theme/powerline`. Starship must stay last so it owns
    the prompt.
17. Ensure shim dirs are prepended.

### Generated-code cache and Carapace overlap

`cmds:cached-code` caches generated integration code — completions from `rotz`, `dua`,
`mihomosh`, `zoxide`, `mise`, Carapace, plus Starship's prompt init — under
`$XDG_CACHE_HOME/elvish/completions` (default `~/.cache/elvish/completions`), one
`<tool>.elv` per tool. Freshness keys on the resolved binary's mtime (`os:stat` has no mtime
field, so `stat -L -f %m` on macOS / `stat -L -c %Y` on Linux is used; Windows treats an
existing cache as fresh). Clear manually with:

```sh
rm -r ~/.cache/elvish/completions
```

`starship init` is **not** a completion generator — it installs the prompt and the
`after-command` hook; keep it. Generated completion files are plain Elvish eval'd at top
level: never move the `eval` inside a helper function, because Elvish `eval` uses the current
lexical scope and the completion functions would vanish with it.

`carapace --list` is authoritative for the installed build. Carapace's Elvish integration
registers `edit:completion:arg-completer[...]` for every command in that list, so a native
completer defined earlier is dead code (Carapace is initialised after the native generators).
Native generators for commands Carapace already completes are therefore commented out. If
native completion is preferred for a command, add it to `CARAPACE_EXCLUDES`
(comma-separated) rather than maintaining both.

#### Carapace completes nothing at all (all commands, e.g. `git c`)

Carapace loads **every** file in `~/.config/carapace/specs` on each invocation and aborts
spec loading for the entire run if *one* of them cannot be read. The shim then prints
nothing, `from-json` yields no candidates, and the REPL shows an empty completion menu with
no error anywhere — Tab just does nothing, for `git` and every other command.
`carapace _carapace elvish` still succeeds (it does not read specs), so a working completion
cache proves nothing.

- Diagnose with `carapace --list >/dev/null`; any stderr or an empty list is the fault. It
  names the offending file, e.g.
  `Error: open ~/.config/carapace/specs/dot.yaml: no such file or directory`.
- Cause is usually an old `ln -sfv "$DF/completions/"* specs/` glob that linked non-spec
  files into `specs/` — `bridges.yaml` (belongs at `~/.config/carapace/bridges.yaml`; in
  `specs/` it registers a bogus `bridges` completer) and `dot.yaml`, a rotz link manifest
  deleted from the repo while its dangling symlink survived. Only real `*.yaml` specs belong
  in `specs/`.
- Fix by removing the offending entry — do not recreate the deleted file — then delete
  `~/.cache/elvish/completions/carapace.elv` so the shim is regenerated without stale
  spec-derived completer names.
- `cmds:cached-code` cannot catch this: freshness compares the carapace binary's mtime with
  the cache file, so a spec-dir breakage leaves the cache valid. After any carapace or spec
  change, re-check `carapace --list`.
- Verify end-to-end in a real pty against the live rc (non-interactive elvish has no
  `edit:`), counting the completer's returned values:

  ```elvish
  var @c = ($edit:completion:arg-completer[git] git c)
  echo (count $c)   # compare with `carapace git elvish git c`
  ```

  The completer returns *multiple values*, so `var x = (...)` fails with an arity error —
  use `var @x = (...)`. Call it with an empty trailing word (`kitten ''`, not `kitten`) when
  probing a bare command.

### Profiling startup

Run the real rc under a pty, with a copy that appends `exit`:

```sh
D=$(mktemp -d)
cp ~/.dotfiles/shells/elvish/rc.elv "$D/rc.elv"
printf '\nexit\n' >> "$D/rc.elv"
KITTY_INSTALLATION_DIR=/tmp/kitty-fake TERM=xterm-kitty \
  timeout 90 script -qec "elvish -rc $D/rc.elv" /dev/null < /dev/null
```

To attribute time, wrap one section at a time in `time { ... }` in the copy; keep `msg`
labels distinct so numbers are easy to associate. `time &on-end={|d| ... } { ... }` gives the
duration in seconds. Never instrument the live rc file; compare block totals, not just total
startup. A warm Linux run is roughly 0.3–0.4 s; the first run after a tool update or cache
clear pays the generator cost once. On macOS, network-backed probes are the usual outlier —
keep the rc free of network calls.

### Startup rules

- **No network in RC.** Cloning, release checks and package upgrades are explicit commands
  (`epm:upgrade`, `update*`). The rc should only read local state.
- **`use` is cached per process, not across shells.** A large `aliases.elv` is recompiled on
  every new shell; keep top-level work small and defer heavy modules until called.
- **Avoid `eval (external-command | slurp)` on the hot path when output is large or the tool
  is slow.** Completion generation is the main example; `cached-code` stores the generated
  text and keys freshness on the binary's mtime.
- **`epm:install` is an installer, not an updater.** `&silent-if-installed` only suppresses
  the message; keep modules installed and use `epm:upgrade` explicitly.
- **Process spawns are not free.** `brew --prefix`, `/usr/libexec/java_home`, `uname`,
  `kitty --version` and each completion generator are separate processes. Cache values that
  cannot change during a session; avoid calling the same command twice.
- **Prefer builtins for file checks.** `path:is-regular` / `path:is-dir` or `os:stat`;
  `cmds:if-external` for optional commands; `has-env`/`set-env` for environment variables.
- **Keep guards explicit.** Kitty depends on `KITTY_INSTALLATION_DIR`; Ghostty on
  `TERM=xterm-ghostty`; Carapace on the external command; `x-cmd` on the presence of
  `lib/x.elv` next to `$runtime:rc-path`.
- **Respect interactive-only APIs.** `edit:`, `edit:abbr`, `edit:completion:*` and
  `edit:add-var` exist only in an interactive session; `-compileonly` is not meaningful for
  the rc — test with `-rc` under a pty.

## Download/update helpers

The user's own module `github.com/iandol/elvish-modules/cmds` owns the generic building
blocks (`cmds:http-probe`, `cmds:sha256`, `cmds:remote-sha`, `cmds:hash-short`,
`cmds:first-version`, `cmds:gh-latest`, `cmds:asset-url`, `cmds:gh-api`). Edit the module
source at `~/Code/elvish-modules/cmds.elv`, not the copy (bump its `#   Version:` header and
`-compileonly` it), then make the installed clone at
`~/.local/share/elvish/lib/github.com/iandol/elvish-modules/` see it (two separate git clones
of the same repo; `use` resolves the installed one). Roll out with elvish's own package
manager, not by hand: `git -C <installed> reset --hard origin/main` if it drifted, then
`elvish -c 'use epm; epm:upgrade'`, which pulls every epm-registered module (`epm:list` shows
which). Keep updaters in `aliases.elv` thin and call `cmds:*` — do not re-implement these
locally, and do not pipe `curl` into `jq` for release metadata: `cmds:gh-api` is authenticated
and already returns the parsed structure.

`~/.dotfiles/shells/aliases` (sourced by both bash and zsh) carries twins of the installers
(`updateElvish`, `updateFFMPEG`) with the same probe → compare → verify → install flow and
the same read-only/force options (`--check`, `--force`, plus `--version TAG` /
`--channel=release|snapshot`). When the logic changes, change both files; the shell version
cannot use `cmds`, so it inlines the probe and has a `_sha256` helper that calls
`command sha256sum`/`command shasum` (the file aliases `sha256sum` to
`shasum --algorithm 256`, so always prefix with `command`). zsh does not word-split unquoted
expansions: build the mirror list as a bash/zsh array and iterate `"${bases[@]}"`.

Rule: identify the remote build **before** fetching the archive, and never trust the download.

- **One download call in every updater:** `curl -fsSL --max-time 300 -o <file> <url>` —
  `updateFFmpeg`, `updateuBlock`, `updateMPV`, `updateXRay` and `updateElvish`; the bash/zsh
  twin already does this. When one helper is fixed, grep the file for bare `wget` and convert
  every sibling in the same commit, not just the reported function: the user expects the
  whole updater set to behave consistently. Bare `wget` defaults to a 900 s read timeout and
  20 retries, so a flaky mirror looks like a hang; `--max-time` is a wall-clock cap and works
  on macOS without coreutils `timeout`. Pair sidecar lookups with `cmds:remote-sha …
  &timeout=30`, and do not add `-k`/`--no-check-certificate` — TLS verification should fail
  loudly. `updateTeX` is not a downloader (`tlmgr`); leave it out of the sweep.
- `&check=$true` validates metadata and option parsing but never executes the download path;
  after changing the call, fetch one representative asset with the same flags and confirm the
  file type/size before claiming the updater works.
- Probe with `curl -sSIL` (final status + `Last-Modified`); one HEAD request reveals whether
  the URL exists and when it was published.
- Compare the publisher's sha256 sidecar against `sha256sum` of the *installed binary*: equal
  hash means byte-identical build, so skip the download entirely. This is exact, unlike dates.
- Verify the archive against its own `.sha256sum` before extracting, and re-hash the installed
  binary afterwards; on mismatch print a loud warning instead of claiming success.
- Try mirrors in order and fall back (tuna first, upstream `dl.elv.sh` second), printing one
  probe line per mirror so an unreachable mirror is visible rather than fatal.
- GitHub-release helpers (Xray/v2raya) need `gh api` first: the unauthenticated 60/hour quota
  is per exit IP and normally exhausted. Asset names per platform live in
  `references/elvish-builds-and-mirrors.md`; `from-json` is a stdin filter, not a function.
- Actions artifacts put the build in the artifact **name**
  (`mpv-v0.42.0-dev-<sha>-<run>-macos-26-arm`), so a hard-coded downloader URL dies with the
  next run — resolve the name from the API (or the index page) on every invocation. Some
  downloaders answer `404` to `HEAD` and `200` to `GET`, so probe with `GET`. Recipe:
  `references/elvish-builds-and-mirrors.md`.
- Prefer the publisher's documented automation endpoint over scraping its page. Build servers
  usually expose a stable *redirect* URL whose `Location` carries the build id; read it
  without a body via `curl -sS -o /dev/null -w '%{redirect_url}' "$url"`. These endpoints
  commonly answer `404` to `HEAD`, so a `curl -I` probe makes a live build look dead.
- When the installed binary's own version string cannot equal the published one, persist the
  build id next to the binary at install time (`/usr/local/bin/.<tool>-build`) and compare
  that on the next run; keep a prefix test against `-version` as the fallback so a
  Homebrew/apt copy is still recognised as current. Suffixed build strings (ffmpeg's
  `9.0.2-https://…`, snapshots' `8.0.git-…`) make exact comparison useless, and without a
  marker every run re-downloads the whole archive set.
- Expose `&check=$true` (report only) and `&force=$true` (reinstall) in every such helper;
  the user runs these on several machines and wants a read-only mode.

Elvish specific endpoints, artifact names and what is *not* available:
`references/elvish-builds-and-mirrors.md`.

## Writing helpers (both files)

- **Usage block by default.** A helper that takes arguments prints a short usage block when
  called with none or the wrong count; the user asks for this explicitly and notices
  immediately when it is missing. State the invocation, what comes back, and where the
  token/credential lives — e.g. `token: ~/.cl1papitoken`. In Elvish that means `|@args|` +
  `(count $args)`; in bash `[ $# -ne 2 ]` and `return 1`.
- **One variable for the install target** (`var bin = /usr/local/bin/x` in Elvish,
  `local bindir=/usr/local/bin/x` in bash) so the sandbox copy is one `sed` away from a
  sudo-free test, and the post-install version check reads that path rather than whatever is
  on `PATH`. Keep the destination out of concatenated message strings as well: in
  `"…"$E:HOME"/Downloads/x"` the path straddles quote boundaries, no single `sed` can rewrite
  it, and a test copy then quietly writes to the real directory. Compute it once into a
  variable and interpolate that.
- Keep the twins behaviourally equal but respect the language: Elvish functions have no exit
  status — `return` just leaves the function, so a usage error cannot signal failure there
  the way `return 1` does in bash. Say so rather than pretending the two are identical.

## Bash/zsh twin specifics (`shells/aliases`)

- **Aliases are expanded when a shell parses a function body**, so `cat`, `sha256sum`, `ping`,
  `grep`, `ls` or `wget` written inside a function become the file's alias (`cat`→`bat`,
  `sha256sum`→`shasum --algorithm 256`, …) at definition time. Call `command cat`,
  `command sha256sum`. Non-interactive test shells (`bash -c 'source …'`) do not expand
  aliases, so this only bites in the real session — a token file piped through bat's headers
  is the symptom.
- Check with `bash -n shells/aliases`, `zsh -n shells/aliases` and
  `shellcheck -s bash shells/aliases`. The file disables SC2148 at the top; a helper that
  takes options but is also called bare needs `# shellcheck disable=SC2120` above it;
  backticks inside a single-quoted `printf` raise SC2016 — intentional when mirroring
  Elvish's Markdown-style hint.
- `case` patterns are globs, not regexes. A guard written `[0-9]*_)` matches a string
  **ending** in `_`, so it rejects every real build id (`1789931100_9.0.2`) and reports
  "unexpected redirect target" on a correct URL — the trailing `*` is required: `[0-9]*_*`.

## Gotchas that break edits

- `var @x = [a b]` builds a list **containing one list**. Write `var x = [a b]`; `@` splices
  values (`var @x = $@other`). Symptoms: "cannot concatenate string and list", loop variable
  is a list.
- A capture in **argument position splices**: `each {|l| ...} (re:find p $s)` passes one arg
  per match and dies with an arity error on a 1-arg function. Assign first
  (`var @m = (...)`), then `each {|l| ...} $m`.
- `re:find` returns **zero values** when nothing matches, so `var m = (re:find …)` itself dies
  with `assignment right-hand-side must be 1 value, but is 0 values` — bind
  `var @m = …` whenever the pattern may miss, which is every loop that scans candidate names.
- `break` inside `try` raises a flow exception that your own `catch e` will catch and report
  as a failure. Set a flag and `break` at the top of the loop body instead.
- `catch e { }` binds an exception object: print `(to-string $e)`, never concatenate it.
- No `str:slice`; truncate with a regex capture, e.g. `re:find '^(.{12})'`. No negative list
  indexing; use `$m[(- (count $m) 1)]`.
- **`elif` / `else` must share a line with the preceding `}`.** Elvish ends the `if` command
  at a newline; `if ... { }` followed by a newline and `elif ...` tries to execute `elif` as
  an external command (`unknown exec: "elif"`). Write `} elif ... {` and `} else {`, even when
  the branches span lines. Inside `cmds:if-external` the wrapper prints the whole lambda as
  `Could't run: "{...}"` — the `unknown exec` line at the bottom is the real cause.
- `path:is-regular` (or `os:stat`) decides whether a file exists — `cmds:is-path` returned
  false for an existing file. `str:split $sep $s` yields a stream: index it only after
  assignment.
- Elvish has **no optional positional arguments**: `|in? name?|` is bash syntax and fails to
  parse (`argument name must be string literal`, `duplicate argument name ''`). Take `|@args|`
  and check `(count $args)`, so a bare call prints usage instead of raising an arity error.

More repros, plus the `str:` / `path:` / `os:` surface actually available in this build:
`references/elvish-language-pitfalls.md`.

Upload/paste helpers (`transfer`, `cl1p`) — verified endpoints and the probe-then-verify
recipe for when a service silently changes: `references/shell-file-sharing.md`.
