# Repo path bootstrap (`addOptickaToPath`)

How Opticka's `addOptickaToPath.m` decides what reaches the MATLAB path, and how to
change or verify it without disturbing the installation `pathdef.m`.

## The whitelist

`addOptickaToPath` adds the repository root plus these folders and nothing else:

```
analysis  calibration  communication  communication/omniplex
communication/omniplex/nex  communication/omniplex/ReadPLX
core  CoreProtocols  data  eyetracker  stimuli  tools  ui
```

Deliberately off-path: `tests/` (the runner adds it), `ci/` (the hardware runner and
the workflow add it), `help/`, `docs/`, `ui/resources`, `ui/images`,
`communication/arduino` (sketch code), `tools/photodiode` (firmware) and
`stimuli/lib` (jars and Java sources — loaded with `javaaddpath`, not the MATLAB
path).

Why a whitelist rather than `genpath` plus exclusions:

- `genpath` includes `.git` (every object folder) and silently skips `+pkg`,
  `@class` and `private` folders.
- Substring exclusions over-match: `contains(p,'/doc')` also drops `/docs`.
- The list is the reviewable artifact, and a new code folder is one line.

Cost: a new code folder is invisible until listed. The script warns
(`addOptickaToPath:missingFolder`) when a listed folder is absent, which catches
renames in the other direction.

## Verify a change without breaking the user's path

1. Sandbox the logic: `scratch/pathSandbox/opticka` containing the 13 folders, a copy
   of the function, fake sibling toolboxes (`Palamedes`, `matlab-jzmq`,
   `Psychtoolbox/PsychBasic`) and empty `help/ docs/ tests/ ci/ stimuli/lib/src`, plus a
   `pathdef.m` at the sandbox root so `savepath` writes there instead of the install.
2. In `matlab -batch`, filter `strsplit(path,pathsep)` by the sandbox prefix and assert
   the entry count; run twice for idempotency (count unchanged, all entries unique);
   `which` one function per folder; confirm the excluded folders are absent; delete one
   whitelisted folder to see the warning identifier.
3. Only then run on the real repo, after `cp -p` of the installation `pathdef.m`.
   `savepath` clears the read-only bit, rewrites and restores it, so a restore is
   `chmod u+w pathdef.m; cp -p backup pathdef.m; chmod 444 pathdef.m`.

## API traps

- `addpath` takes char vectors only; a string array throws
  `catdirs: All arguments must be character vectors`. Build
  `c = cellstr(addPath); addpath(c{:})`. `isfolder` *does* accept a string array, so
  use it for the existence check.
- `savepath` writes to an existing `pathdef.m` in the **current folder**, else the
  first one on the path. Anything that changes folder mid-script (a project open, a
  `cd` in a startup file) redirects the write, so probe with
  `savepath('<scratch>/pathdef.m')` rather than a bare call.
- Strip stale entries before adding: match the repository root with
  `regexpi` + `regexptranslate('escape',…)` and `rmpath` the whole set. That also
  removes folders a previous install added and the whitelist has since dropped.
- Restore the `tests` folder after `savepath`, so it is on the path for this session
  but not persisted.

## Checking the result

```matlab
p = strsplit(path,pathsep);
q = startsWith(string(p), root);
sort(erase(string(p(q)), string(root) + filesep))
which('screenManager'); which('edfmex'); which('nexAddEvent');
```

Then run real tests that touch both the root and a nested folder:

```bash
matlab -batch "addpath('tests'); runOptickaTests('TaskSequenceTest'); runOptickaTests('RunExperimentTest');"
```

`runOptickaTests` lives in `tests/` and calls `addOptickaToPath` itself, so it needs
`addpath('tests')` first and re-adds its own folder afterwards.

## Editing tab-indented MATLAB through the patch tool

`\t` escapes in a JSON patch payload can land as literal backslash-t. After patching a
tab-indented file, check `grep -n '\t' file.m` (expect no hits) and re-apply with real
tab characters if it does.
