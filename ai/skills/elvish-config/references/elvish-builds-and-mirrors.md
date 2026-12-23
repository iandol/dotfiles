# Elvish builds, mirrors and version metadata

How Elvish binaries are published, and how to tell whether an installed copy is current without
downloading the archive.

## Artifact layout

```
<base>/<os>-<arch>/                       os = linux|darwin|freebsd|openbsd|netbsd|windows
    elvish-HEAD.tar.gz                    nightly HEAD build
    elvish-HEAD.sha256sum                 sha256 of the binary inside   <- version check
    elvish-HEAD.tar.gz.sha256sum          sha256 of the archive         <- download check
    elvish-v0.21.0.tar.gz                 released tag
    elvish-v0.21.0.sha256sum              binary hash for the tag
    elvish-v0.21.0.tar.gz.sha256sum       archive hash for the tag
```

- `<base>` is `https://dl.elv.sh` (upstream) or a mirror such as
  `https://mirrors.tuna.tsinghua.edu.cn/elvish`.
- Both HEAD and released archives extract to a file named **`elvish`** (not `elvish-HEAD`, not
  `elvish-v0.21.0`); the rename branch some scripts carry is dead code. Check both names anyway.
- Sidecar content is `<64-hex>  <filename>` — `sha256sum -c` works if the download keeps its
  published filename.

## What identifies the remote version

| Source | Gives |
|---|---|
| `elvish-HEAD.sha256sum` | exact binary identity — compare with `sha256sum /usr/local/bin/elvish` |
| `Last-Modified` of the archive | UTC publish time; matches the `dev.0.<YYYYMMDDHHMMSS>` stamp inside `elvish -version` (upload is ~2 min after the build) |
| `dl.elv.sh/INDEX` | plain list of artifact URLs, **no versions for HEAD**, rewritten only when a build is published — do not use as a change feed |
| GitHub API | rate-limits unauthenticated calls per exit IP and does not track HEAD builds — do not build a check on it |

`elvish -version` prints e.g. `0.22.0-dev.0.20250308121232-49937be09a7e+official`: base version,
build timestamp, commit, and channel suffix. The timestamp is the cheapest human-readable
"remote version" once you have `Last-Modified`.

## Mirror behaviour

- TUNA can be unreachable through the user's mihomo TUN proxy: DNS answers with a Fake-IP
  (`198.18.x.x` / an odd IPv6 address) and both curl and wget die with
  `TLS connect error: ... unexpected eof while reading`. That is a routing problem, not a stale
  mirror — never conclude the mirror is down for everyone.
- Any helper that hard-codes one mirror dies with it. Probe each base with `curl -sSIL`, report the
  status per mirror, and fall back to `dl.elv.sh`. A probe code of `000` means "unreachable from
  here", not "404".
- HEAD builds can lag or freeze for long stretches while releases stand still; compare hashes and
  dates, never assume HEAD is newer than `vX.Y.Z`.

## GitHub-release helpers (Xray, v2raya, clash-verge)

`updateXRay` follows the same probe → verify → skip-if-current pattern, but its metadata comes from
the GitHub REST API and the asset names are not uniform:

| platform | Xray-core | v2raya |
|---|---|---|
| linux amd64 | `Xray-linux-64.zip` | `installer_debian_x64_<v>.deb` |
| linux arm64 | `Xray-linux-arm64-v8a.zip` | `installer_debian_arm64_<v>.deb` |
| macos amd64 | `Xray-macos-64.zip` | `v2raya_darwin_x64_<v>` |
| macos arm64 | `Xray-macos-arm64-v8a.zip` | `v2raya_darwin_arm64_<v>` |

- `Xray-linux-64.zip` is **amd64**: "64" never means arm64, and the arm64 assets say so
  explicitly. Getting this backwards fails silently — the zip still downloads and unzips.
- Xray's sidecar is `<asset>.dgst` and holds several digests; anchor the regex on
  `SHA2-256=[ ]*([0-9a-f]{64})` or the 512-bit line can be matched instead.
- v2raya's sidecar is `<asset>.sha256.txt` with a bare hex digest; `v2raya --version` prints four
  components (`2.2.7.5`), so compare against the tag with a regex, not by string equality of tags.
- Unauthenticated `api.github.com` allows 60 requests/hour **per exit IP** and the user's proxy
  exit is usually already spent. Prefer `gh api repos/<owner>/<repo>/releases/latest` (the CLI is
  authenticated), fall back to `curl -fsSL .../releases/latest`, and treat a map without
  `tag_name` as failure.
- `unzip -o <zip> -d <dir> xray geoip.dat geosite.dat` installs only the binary and the two data
  files; the archives also carry README/LICENSE that do not belong in `/usr/local/bin`.
- clash-verge is not installed by this helper (dmg/AppImage); report its release only.

`cmds:gh-latest` is now a three-line wrapper over `cmds:gh-api 'repos/<o>/<r>/releases/latest'`. Add
new metadata helpers the same way — never repeat the `has-external gh → try → curl → try` dance,
and return `[]` (not an exception) on failure so callers test `has-key`/`count`.

List endpoints are **newest-first**, so "the current prerelease" is the first `prerelease: true`
entry. uBlock's Chromium dev build used to need
`curl … | jq 'map(select(.prerelease)) | sort_by(.published_at) | last | .assets[]' | from-json`;
that sort was a no-op. Prefer `cmds:gh-api` plus an elvish filter, then `cmds:asset-url` for the
asset — authenticated, no `jq` dependency, and it still works when the anonymous quota is spent.

## GitHub Actions artifacts (nightly.link, mpv)

A nightly downloader URL is only stable if the artifact **name** is stable. mpv's `build.yml` names
every artifact after the build, so the fixed `.../master/mpv-macos-26-arm.zip` that `updateMPV` used
to fetch can never resolve again — and neither can any hard-coded replacement:

```
mpv-v0.42.0-dev-gfe753a782-43295607237-macos-26-arm
mpv-v0.42.0-dev-gfe753a782-43295607237-macos-15-arm
mpv-v0.42.0-dev-gfe753a782-43295607237-macos-15-intel
mpv-v0.42.0-dev-gfe753a782-43295607237-macos-27-arm
```

Resolve the name each run:

1. `gh api 'repos/<o>/<r>/actions/workflows/<wf>.yml/runs?branch=master&status=success&per_page=1'`
   → `workflow_runs[0].id`
2. `gh api 'repos/<o>/<r>/actions/runs/<id>/artifacts'` → `.artifacts[].name`
3. keep names matching `-macos-([0-9]+)-arm$` (or `-intel`), then build
   `https://nightly.link/<o>/<r>/workflows/<wf>/<branch>/<name>.zip`

Ranking matters: mpv's macos-27 build is compiled `-target arm64-apple-macosx27.2`, i.e. it needs
macOS 27 to run. Prefer 26, then 15, then whatever remains.

Fallback with no API quota: `GET https://nightly.link/<o>/<r>/workflows/<wf>/<branch>` returns an
index page whose hrefs end in the current `<artifact>.zip` (each name appears twice — plain link and
`.zip`). Match the tail with `[^"<>/ ]*?`; a character class that allows `/` matches the
`owner/repo/workflows/...` prefix too, and the rebuilt URL then carries the path twice.

- **nightly.link answers `404` to `HEAD` and `200` to `GET`** (`application/zip`, ~48 MB). Probing
  with `curl -I` makes a working URL look dead — probe with `curl -sS -o file` or
  `-w '%{http_code}'`.
- The artifact zip can wrap a tarball: mpv's holds one `mpv.tar.gz` that unpacks to `mpv.app`, so
  `unzip -p x.zip | tar xzf -`. With macOS bsdtar `tar -xf -` also works (it sniffs gzip); GNU tar
  refuses compressed stdin (`Archive is compressed. Use -z option`), which is why the explicit `z`
  is the portable form.
- Version identity: the artifact name's version segment equals the first token of `mpv --version`
  (`v0.42.0-dev-gfe753a782`), so compare those strings and skip the download when they are equal.

## FFmpeg static builds (ffmpeg.martin-riedl.de)

The site documents exactly one automation endpoint per (os, arch, channel, tool):

```
https://ffmpeg.martin-riedl.de/redirect/latest/{macos,linux}/{amd64,arm64}/{snapshot,release}/{ffmpeg,ffprobe,ffplay}.zip
```

- It answers **307**, not 200, and the `Location` is the immutable build directory:
  `…/download/linux/amd64/1789931100_9.0.2/ffmpeg.zip`. The path segment `<unixtime>_<version>`
  **is** the build id: `1789931100_9.0.2` for releases, `1793455460_N-128220-gbea9d176f7` for
  snapshots.
- Read it without downloading anything:
  `curl -sS --max-time 30 -o /dev/null -w '%{redirect_url}' "$url"`. **`HEAD` on `/redirect/…`
  returns 404**, so an `-I` probe makes a live build look missing.
- Resolve once to the `/download/…` directory, then fetch the three tools from that same directory
  instead of re-resolving each redirect — that guarantees one build. Each file has a
  `…/<tool>.zip.sha256` sidecar (`<hex>  <file>`) worth verifying before unzipping.
- The zips each hold a single file (`ffmpeg`, `ffprobe`, `ffplay`, mode 0755) and install with
  `unzip -oq x.zip -d /usr/local/bin`.
- **The binaries do not report the build's version.** Release prints
  `ffmpeg version 9.0.2-https://www.martin-riedl.de`; snapshot prints
  `ffmpeg version 8.0.git-https://www.martin-riedl.de` (no commit id, no `N-` number). Exact
  comparison can never succeed — a snapshot would re-download ~100 MB on every run — so the build id
  is written to `/usr/local/bin/.ffmpeg-build` after a successful install and compared next time;
  `str:has-prefix` of `-version` against the release version stays as the fallback that recognises
  a Homebrew/apt copy.
- The site retires macOS Intel snapshot builds (Jan 2026) and Intel release builds (Jan 2027), so a
  failed redirect on `macos/amd64/snapshot` is expected, not a bug.
- `updateFFmpeg` exposes `&channel=release|snapshot` (release default), `&check`, `&force`; the
  bash twin takes the long forms `--channel=`, `--check`, `--force`. Both replace the old
  evermeet.cx path (macOS-only, snapshot-only, needed `jq` and `7z`).

## The repo helper

The generic pieces live in the user's own module, not in `aliases.elv`:

| function | purpose |
|---|---|
| `cmds:http-probe URL` | map `[code lmt]` — final status + `Last-Modified`, no body |
| `cmds:sha256 FILE` | file digest via `sha256sum`, `shasum -a 256` on macOS |
| `cmds:remote-sha URL [&pattern=…]` | digest from a checksum sidecar |
| `cmds:hash-short HASH` | 12 characters + ellipsis for log lines |
| `cmds:first-version TEXT` | first dotted version in a string |
| `cmds:gh-latest OWNER/REPO` | latest release map (`gh api` first, curl fallback) |
| `cmds:asset-url SRC PATTERN` | `browser_download_url` of the first matching asset |
| `cmds:gh-api PATH` | any REST path as a map **or a list**, per endpoint (`gh api` first, curl fallback, `[]` on failure) |

`updateElvish` in `~/.dotfiles/shells/elvish/aliases.elv` implements the flow on top of them:

```
updateElvish                          # probe tuna, fall back to dl.elv.sh, install only if changed
updateElvish &check=$true             # report local vs remote, never install
updateElvish &force=$true             # reinstall even when byte-identical
updateElvish &version=v0.21.0         # pin a released tag instead of HEAD
updateElvish &source=dl|tuna|<url>    # choose or add a mirror
```

It downloads to a `path:temp-dir`, verifies the archive hash, extracts, renames to `elvish`,
installs to `/usr/local/bin/elvish`, then re-hashes the installed binary and warns when the result
differs from the published sidecar. Extend this function rather than writing a second installer.
