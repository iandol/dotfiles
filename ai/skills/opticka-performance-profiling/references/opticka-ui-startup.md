# Opticka UI startup profiling and .mlapp editing

How `o = opticka()` spends its time, how to measure it head-less, and how to edit
`ui/opticka_ui.mlapp` safely. Measurements are from R2026b on Linux/Xvfb; treat cold
numbers as Xvfb/software-rendering inflated but comparable between revisions.

## Harness and measurement rules

1. **Use a real X display via `xvfb-run` for full UI startup**, not the MATLAB MCP session.
   The MCP MATLAB is launched with `-nodesktop` and no `DISPLAY`:
   `java.awt.GraphicsEnvironment.isHeadless()` is true and `SplashScreen` throws
   `java.awt.HeadlessException`. `uifigure` still works headless, so isolated component
   microbenchmarks are fine in MCP, but `opticka()` itself is not.

   ```bash
   cd /home/cog5/Code/opticka
   timeout 300 xvfb-run -a matlab -batch \
     "addpath('ui'); run('/path/to/bench.m')" > bench.log 2>&1
   ```

   `bench.m` should `cd` to the repo and call `addOptickaToPath` only if a sentinel
   (`which('addOptickaToPath')`) is empty, so the setup path does not contaminate timing.
   One fresh process gives cold numbers; repeated `o = opticka()` in one process gives the
   warm path. Do not benchmark startup in an open MATLAB desktop if you care about Java
   cold-start costs.

2. **Back up MATLAB prefs before any pref code test.** `~/.matlab/R2026b/matlabprefs.mat`
   is shared by the MCP session and the desktop and `rmpref` writes immediately. Use:
   ```bash
   cp ~/.matlab/R2026b/matlabprefs.mat /path/scratch/matlabprefs_backup.mat
   ```
   Test new pref helpers on a throwaway group (`setpref('__perf_test', ...)`) and never
   call `rmpref('opticka')` on live prefs. Constructing/deleting an app can also reach
   `savePrefs` (quit path), so keep the backup for the whole session.

3. **Add temporary phase timers in `opticka.initialiseUI`** around: Java/splash creation,
   `opticka_ui(me)`, `getScreenVals`, `getTaskVals`+`loadCalibration`+`getEyetrackerSettings`,
   and the splash cleanup after the `fprintf`. The `Opticka UI took %.2fs` line is printed
   *before* `pause(0.1); delete(me.ss)`, so outer constructor time minus that line hides
   splash-disposal stalls. Remove the timers before committing.

4. **Profiler caveats.** Use `profile on/off` for call counts and line attribution, not
   absolute times for UI construction. R2026b `p.FunctionTable` is a struct array with
   fields `CompleteName`, `FunctionName`, `FileName`, `Type`, `Children`, `Parents`,
   `ExecutedLines`, `IsRecursive`, `TotalRecursiveTime`, `PartialData`, `NumCalls`,
   `TotalTime` — there is **no `SelfTime`**. `Children` entries are indices into `T` with
   `NumCalls`/`TotalTime`; `ExecutedLines` rows are `[fileLine, ?, time]` and sum close to
   `TotalTime` (use the line column to rank property assignments in `createComponents`).
   Profiling inflates 495-component creation ~2x (4.4 s profiled vs ~1.8 s unprofiled).
   `rendererinfo` shows up under `HTMLCanvasPlugin.createCanvas` (~5 s profiled).

## Measured startup anatomy (before → after)

Baseline on this host: cold 32.25 s total (`Opticka UI took 31.24 s`); warm 13.12 / 12.45 s
(`UI took 9.17 / 8.87 s`). Phase breakdown with fixes:

| Hotspot | Baseline | After | Mechanism / fix |
|---|---:|---:|---|
| `loadPrefs` per-pref `ispref`/`getpref` | **5.3 s** (139 calls) | 0.05–0.12 s | `configtools/private/prefutils('loadPrefs')` loads the whole `matlabprefs.mat` on every call (~38 ms); read group once with `getpref('opticka')` |
| `savePrefs` per-pref `setpref` | **~3.0 s** on quit | ~0.15 s goal | each `setpref` does load+save (~72 ms); collect names/values and call `setpref('opticka', prefKeys, prefVals)` once |
| constructor `addOptickaToPath` | **0.4–1.9 s every call** | skipped | `exist('OKStartTask_image.png','file')` is cwd-relative and false at repo root; guard on `which` sentinels |
| `rendererinfo()` in `runExperiment.initialise` | **8.25–8.6 s cold** (also real X `:0`) | 0 | hidden web-canvas init (`HTMLCanvasPlugin`); `computer.gpu` unused in repo; set `gpu=[]` |
| SplashScreen creation (first Java Swing frame) | 1.1–1.4 s cold / 0.02 s warm | same | cold JVM/Swing init in fresh batch; warm desktop likely cheap |
| SplashScreen delete while visible | **6–12 s stall** after `uifigure` | 0.00 s | `dispose` on visible JFrame blocks after UI creation; set `me.ss.Visible='off'` first, then `delete` |
| `createComponents` | ~1.8 s warm (4.4 s profiled; 5.8 s cold) | unchanged | 495 components / 2,512 property assignments; 47 % of profiled time is `.Prop=...` lines |
| `getScreenVals` | 2.12 s cold | 2.12 s cold | includes `optickaCore.initialiseGlobals()` creating `arduinoManager`+`audioManager`, then `runExperiment` + `initialise` (`Screen('computer')` ~0.11 s, `taskSequence.initialise`) |
| rest of `initialiseUI` | 0.04 s | 0.04 s | `getTaskVals`, `loadCalibration`, `getEyetrackerSettings`; `listfonts` ~0.6 ms, `properties(app)` loop ~0.1 s |

Final A/B on a fresh Xvfb process, three open/close cycles (identical script on
`master` worktree vs branch): baseline **32.5 / 12.8 / 12.2 s** -> optimised
**10.4 / 2.6 / 2.3 s** (~3.1x cold, ~5x warm). Phase breakdown of the final
cold run: `UI took 9.8 s` = splash 1.4 + UI build 5.9 + getScreenVals 2.2 +
rest 0.05; splash delete 0.01 s. Warm `getScreenVals` is 0.042 s (the per-widget
gv/gl reads are negligible; leave them alone). Cold `getScreenVals` breakdown:
`initialiseGlobals` 0.78 s (arduinoManager 0.40 + audioManager 0.38),
`runExperiment+initialise` 1.30 s (inside initialise: screenManager 0.49,
alyxManager 0.33, taskSequence 0.13, metaStimulus 0.05, ioManager 0.04,
PTB calls ~0.00), remaining UI getter writes ~0.09 s. Hot classes pay cold
class-load cost on first construction; the earlier note that Java/AWT
cleanup pollutes warm runs was caused by the visible-splash dispose stall,
which the hide-before-delete fix removes.

Patched `savePrefs` verified end-to-end: 0.16 s inside the function (0.38 s
including the 65-pref console log) vs ~3.0 s baseline, and all 65 stored
values/types round-trip identically except `OKAlyxRequest`, whose empty
Items cell is normalised to 0x0 char by CompactEditableComboBox's own
load path (same as the original savePrefs would store).

If A/B testing a baseline worktree, back up
`/usr/local/MATLAB/R2026b/toolbox/local/pathdef.m` first: the baseline
constructor's `addOptickaToPath` calls `savepath` and rewrites the user's
saved path to the worktree; restore it by running `addOptickaToPath` from
the real repo afterwards.

## Pref fix details

`prefutils` implements `loadPrefs` with `load(matlabprefs.mat)` on every `ispref`/`getpref`
and `setpref` with load + save on every call. `getpref('opticka')` (one group) returns a
struct of all prefs in ~59 ms; per-name `getpref` ~39 ms, `ispref` ~39 ms, `setpref` ~72 ms.
MATLAB accepts cell-array lists: `setpref('opticka', {'a','b'}, {1,2})` (verified working).

```matlab
% loadPrefs
allPrefs = getpref('opticka'); % once, not per name
...
if isfield(allPrefs, prfname)
    myhandle = app.(prfname);
    prf = allPrefs.(prfname);
```

```matlab
% savePrefs
if ispref('opticka'); rmpref('opticka'); end
prefKeys = {}; prefVals = {};
...
if ~isempty(prf)
    prefKeys{end+1} = prfname; %#ok<AGROW>
    prefVals{end+1} = prf;     %#ok<AGROW>
end
...
if ~isempty(prefKeys)
    setpref('opticka', prefKeys, prefVals);
end
```

Keep the original widget-type switch in both functions: `uieditfield` stores char (or
`num2str(prf)`), `uinumericeditfield` numeric, `uicheckbox` logical, `uidropdown` /
`compacteditablecombobox` / `uidiscreteknob` `{Items, Value}`, `uimenu` `Checked` (`on`/`off`),
`uirockerswitch` `'on'`/`'off'`. Preserve the `isempty(prf)` skip in `savePrefs`.

Note `uiPrefsList` has a missing separator (`'OKSaveFolder''OKSessionProtocol'`) that
concatenates into one bogus pref name; fix only if intentional (it changes which prefs
exist).

### Preference recovery if a test clears the group
If `rmpref('opticka')` was run, reconstruct values from the baseline `loadPrefs` log
(entries are `name « value »`; parse into a JSON/struct), instantiate the exported app
headless, assign widgets by `handle.Type`, then call `app.savePrefs()`. Verify
`numel(fieldnames(getpref('opticka')))` (65 fields for the stock set). A backed-up
`matlabprefs.mat` is the fastest restore.

## Editing `ui/opticka_ui.mlapp`

`.mlapp` is OOXML (zip) with entries (keep order/compression):
`[Content_Types].xml`, `_rels/.rels`, `matlab/document.xml`, `metadata/appScreenshot.png`,
`appdesigner/appModel.mat`, and `metadata/*.xml`. `matlab/document.xml` is WordprocessingML
containing one CDATA block with the full class source:

```xml
<w:t><![CDATA[classdef opticka_ui < matlab.apps.AppBase ... ]]></w:t>
```

`appdesigner/appModel.mat` has variables `appData`, `code`, `components`:
- `code.EditableSectionCode` — 1×N cell row of source lines for custom editable sections
  (including `loadPrefs`/`savePrefs`, custom properties). `code.Callbacks` — 1×M struct array
  with `Name`/`Code`; `code.StartupCallback` — startup (`opticka_Start`).
- `components` — the App Designer component/layout model; App Designer regenerates
  `createComponents` from this on save. Do **not** hand-edit generated `createComponents`
  in `document.xml` alone: it will be overwritten. Prefer edits in editable methods.

Recipe:
1. Keep `ui/opticka_ui_original.mlapp` untouched in scratch; extract entries with Python
   `zipfile`. Replace the CDATA content with edited source.
2. Update `code.EditableSectionCode` in `appModel.mat` using MATLAB: find line indices for
   each changed method, replace with `splitlines(fileread(newcode))` (convert to `cellstr`;
   concatenate as column then transpose back to row), save `appData`, `code`, `components`.
3. Rezip all entries preserving each `ZipInfo`'s `compress_type`, `date_time`,
   `external_attr`, `create_system`; write to a temp path then `os.replace` the `.mlapp`.
4. Verify in fresh `xvfb-run -a matlab -batch` (never trust a stale compiled class):
   `app = opticka_ui();` loads (warns if no opticka arg) and full `o = opticka()` runs;
   check `Load Prefs in ~0.1 secs`; check `git status` and restore original if broken.

R2026b also exports `opticka_ui_exported.m` + `.xml` (class extends `matlab.apps.App`,
`AppConfigFilename='./opticka_ui_exported.xml'`, layout in XML). It is useful for reading
layout/code and as an oracle for restoring widget values, but those files are untracked
generated artifacts; do not replace the repo `.mlapp` with them without checking minimum
MATLAB release compatibility.

## Remaining levers not yet changed

- `getScreenVals` cold 2.12-2.2 s is dominated by cold construction of the
global singleton managers and `runExperiment.initialise` objects (numbers
above); not changed because `audioManager`/`arduinoManager` are shared globals
used by tasks and `screenManager`/`alyxManager` are needed by the UI object.
Warm calls are 0.042 s.
- `createComponents` ~1.8 s warm: 47 % profiled time is 2,512 property assignments.
  Microbenchmark: constructor PV pairs speed up `uilabel` ~2.6x (5.5 → 2.1 ms/item),
  `uieditfield` slightly slower (0.8x), `uimenu` unchanged; property/items sets dominate.
  Any change to generated code fights App Designer regeneration — evaluate carefully.
- SplashScreen cold Swing creation (~1.1–1.4 s in fresh batch) is hidden on a warm desktop
  JVM; consider making splash optional/skippable only if cold batch startup matters.
