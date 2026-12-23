# File and text sharing from the shell (`transfer`, `cl1p`)

Both helpers exist twice — `fn transfer` / `fn cl1p` in `shells/elvish/aliases.elv` and their
bash/zsh twins in `shells/aliases` — so a change goes in both.

## `transfer` — ephemeral file upload

Endpoints verified working from this host:

| backend | request | response | notes |
|---|---|---|---|
| `uguu` (default) | `curl -sS -F "files[]=@FILE" 'https://uguu.se/upload?output=text'` | bare URL; a plain `GET` returns the file | ~3 h, 128 MB |
| `temp.sh` | `curl -sS -F "file=@FILE" 'https://temp.sh/upload'` | URL | ~3 d, 4 GB; the link is a download page (a `GET` returns HTML, a form POST downloads) |

- uguu answers with rotating hostnames (`n.`, `d.`, `h.uguu.se`); all serve the file.
- Stdin upload: bash `-F "files[]=@-;filename=NAME"`; elvish `-F 'files[]=@-'`.
- `temp.sh` rejects `-T` (405); it only accepts the multipart POST.

**When a helper returns nothing, suspect the service, not the code.** Upload a 6-byte file by hand,
`curl` the URL back and diff the content before touching the function. Services in this space die
quietly: one answers 200 with HTML, another 403s the proxy exit IP, another accepts the upload and
returns an error string instead of a URL. Validate the answer — `re:match '^https?://' $url` in
elvish, `case "$url" in https://*)` in bash — and print the raw response when it does not match.

Probed and **not** usable from this host: `transfer.sh` (connect timeout — retired), `0x0.st`
(HTTP 500, "uploads disabled … AI botnet spam"), `x0.at` (403, "your IP is banned"),
`bashupload.com` (TLS reset through the proxy), `oshi.at` (certificate for a parked domain),
catbox/litterbox (`Invalid uploader`), pixeldrain (API key required), `file.io` (returns HTML).
Re-probe rather than trusting this list — it is one command per service and the field churns.

## `cl1p` — text paste with a token

- Token file `~/.cl1papitoken`, sent as the `cl1papitoken` header; check it exists before reading it
  (a missing file used to raise mid-function).
- POST: `curl -H "Content-Type: text/html; charset=UTF-8" -H "cl1papitoken: $key" -X POST --data "$content" https://api.cl1p.net/$name`
- Read back: `curl https://api.cl1p.net/<name>`, or `https://cl1p.net/<name>` in a browser.
- Test without publishing: rewrite the host to a local echo server that prints method, path, headers
  and body (sandbox recipe in SKILL.md), and assert on what arrives.
