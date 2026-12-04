# bookends-zotero-sync

One-way sync of **Bookends → Zotero** using the CSL-JSON file Bookends keeps
current at `~/Dropbox/References/Core.json`.

Zotero has no native "watch a file and upsert" importer: its CSL-JSON support is
a one-shot import that creates new items with new keys every time. This script
does an incremental upsert through Zotero's **local API** instead
(`http://127.0.0.1:23119/api`, Zotero 10+), so item keys stay stable and your
Word/LibreOffice citations keep working.

## What it does

1. Reads `Core.json` (11–12k records).
2. Indexes Zotero's top-level items by DOI, title+year, and `Citation Key:`
   lines in Extra.
3. Matches each Bookends record — first by a stored citekey→itemKey map, then
   by `Citation Key:`, DOI, and normalized title+year.
4. Dry run by default: reports matched / missing / changed.
5. `--apply` creates only the missing items (in the `Core` collection, tagged
   `bookends-sync`, with `PMID`, `PMCID` and `Citation Key:` in Extra).
6. `--update` additionally overwrites changed bibliographic fields on matched
   items. Off by default: Bookends and Zotero disagree on cosmetic things
   (title case, `J. Neurophysiol.` vs `Journal of Neurophysiology`, initials
   with/without periods, `974-81` vs `974–981`), and those rewrites are not
   worth it on 11k items.

Deletions are never propagated. Items that exist only in Zotero are never
touched. There is no two-way mode — Bookends stays the source of truth, and
Zotero's Better BibTeX auto-export to `Zotero.json` still runs in parallel.

## Bookends side: Core.json must come from a `.txt` synced file

Bookends' synced-file feature decides the format from the **file extension at
creation**: `.bib` → BibTeX, `.txt` → CSL-JSON. A linked file named
`Core.json` is treated as BibTeX and, on every sync, Bookends rewrites it with
a BibTeX delta of only the changed records — truncating the JSON.

This library's link is currently in that broken state (`Sync Linked CSL-JSON
File` writes BibTeX). Fix once, in Bookends:

1. File → *Show Synced File in Finder* (or just move `Core.json` aside) and
   remove the old link.
2. File → *Create Synced Text File…* → name it **`Core.txt`**. Bookends then
   writes the full CSL-JSON library there and, on ⇧⌘L, rewrites it with all
   records.
3. Point the pipeline at `Core.txt` — either change `--file` here and the
   `tweakJSON` LaunchAgent argument, or make `Core.json` a symlink to it.

Also note: `processPandocJSON.plist` sets a PATH without `/usr/bin`, so
`tweakJSON` dies at `dirname` and its errors land in `syncError.log`. Add
`/usr/bin:/bin` to that plist's `PATH`.

## Requirements

- macOS (Bookends is macOS-only).
- Zotero 10+ running, with
  **Settings → Advanced → "Allow other applications on this computer to
  communicate with Zotero"** enabled (it already is on this machine).
- Python 3.9+ (stdlib only).

## Install

The script lives at `~/.dotfiles/bin/b2z`; the command is a symlink in `~/bin`:

```sh
~/.dotfiles/bin/b2z install    # macOS only; creates ~/bin/b2z -> ~/.dotfiles/bin/b2z
```

It refuses to run on non-macOS (`sys.platform != "darwin"`), replaces an old
symlink, and only refuses if `~/bin/b2z` is a regular file.

## First run

```sh
b2z sync                 # dry run — see counts and samples
b2z sync --apply         # create missing items
b2z sync --apply --limit 5   # smoke test
```

The first write triggers a Zotero dialog: **choose "Always Allow"**. The key is
stored in Zotero's profile and reused; "Allow" alone is single-use and would
re-prompt for every 50-item batch. Revoke later with *Clear Write
Authorizations* in Settings → Advanced.

## Regular use

```sh
b2z sync --apply                 # after adding refs in Bookends
b2z sync --apply --update        # force Bookends metadata onto Zotero too
b2z sync --apply --sync-keys --keys-file "$HOME/Library/Application Support/bookends-zotero-sync/renames-2026-12-04.json"   # apply citekey renames
b2z sync --apply --dedupe-keys   # fix pinned Citation Keys duplicated in Zotero
```

To run it automatically when `Core.json` changes, a LaunchAgent can watch the
file:

```xml
<!-- ~/Library/LaunchAgents/com.ian.b2z.plist -->
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>com.ian.b2z</string>
  <key>ProgramArguments</key>
  <array><string>/Users/ian/.dotfiles/bin/b2z</string><string>sync</string><string>--apply</string></array>
  <key>WatchPaths</key><array><string>/Users/ian/Dropbox/References/Core.json</string></array>
  <key>RunAtLoad</key><false/>
  <key>StandardErrorPath</key><string>/tmp/b2z.err</string>
  <key>StandardOutPath</key><string>/tmp/b2z.out</string>
</dict></plist>
```

Note `WatchPaths` fires when the file is written; Bookends rewrites it on
every library change, so this can run often. The script is idempotent.

## State and logs

- `~/Library/Application Support/bookends-zotero-sync/state.json` — citekey→itemKey
  map, cached local API key, Zotero server ID.
- `.../writes.jsonl` — every create/update with timestamp.
- `.../last-report.json` — last dry-run counts and missing citekeys.

Delete `state.json` to force a fresh match from scratch.

## Rollback

Everything created is tagged `bookends-sync` and lives in the `Core` collection:

```sh
# list what this tool created
sqlite3 -readonly ~/Documents/Zotero/zotero.sqlite \
  "select count(*) from itemTags t join tags g on g.tagID=t.tagID where g.name='bookends-sync';"
```

In Zotero: search `tag:bookends-sync`, select the ones you want to undo, delete
(they go to Trash).

## Limitations

- Item types absent from the Zotero library (currently `letter`, `artwork`,
  `film`, `patent`) fall back to a minimal item that carries only title,
  creators, date and Extra. Create one such item by hand in Zotero and re-run
  to get full field support.
- CSL-JSON carries no attachments, so PDFs are not synced.
- 14 Bookends records share a citekey with another record (e.g. two
  `bauman2018`); only the first is considered. Zotero cannot hold two items
  with the same pinned Citation Key.
- `--update` can overwrite edits you made inside Zotero. Use it deliberately.
- The local API is unauthenticated for reads; do not expose port 23119.
