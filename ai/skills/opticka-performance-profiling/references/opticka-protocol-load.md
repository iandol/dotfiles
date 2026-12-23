# Opticka protocol loading (App Designer)

Trigger path: `OKProtocolLoad` button -> `opticka_ui.OKProtocolOpen` callback ->
`opticka.loadProtocol(true)` in `ui/opticka.m`. Measure with a fresh
`xvfb-run -a matlab -batch` process that constructs `o = opticka()`, sets
`o.ui.OKProtocolsList.Value = '<name>.mat'` (after `refreshProtocolsList`) and
calls `o.loadProtocol(true)`. `loadProtocol` resets the list Value at the end,
so the UI test must set it again before every load; otherwise it opens
`uigetfile` and blocks/errors in batch.

Actual callback handle can be benchmarked after `o = opticka()` with:
`h = o.ui.OKProtocolLoad; cb = h.ButtonPushedFcn;
cb(h, struct('Source', h));` (two args; one arg errors).

## Measured hotspots and fixes

Baseline on master (Xvfb, fresh process, immediate loads after UI construction):
ColourGrating 22.48 s first / 2.75 s second, fNIRS 5.79 s, PupillaryReflex
3.41 s, FixationOnly 3.11 s, Dichoptic_SSVEP 3.60 s. After fixes: 2.30 s
first / 1.27 s warm, 1.24 / 0.97 / 0.92 / 1.04 s. Actual callback: 2.31 s
cold, 1.29 s warm. Baseline profile line times inside `loadProtocol` (4.28 s
warm, 24.1 s cold): `drawnow` line 1154 = 1.79 s warm / 14.15 s cold;
`editStimulus` = 0.87 warm / 8.12 cold; `load(fileName,'tmp')` 0.58/0.74;
`getTaskVals` 0.44/0.71; `clearStimulusList` 0.21; `getScreenVals` 0.08.

1. **Never `drawnow` inside a synchronous App Designer callback to update a
   status label.** `loadProtocol` called `drawnow` after setting the status
   Text/Pointer; the first call flushes the entire 495-component web figure
   (~13 s in Xvfb software rendering; also a cached initial render); warm calls
   still cost ~1.8 s profiled because the UI has changed. `drawnow limitrate`,
   `drawnow nocallbacks` and `drawnow update` all still cost 12-13 s cold.
   Removing it also means `ui/opticka.m` no longer imports initial render cost.
2. **`figure(app.OKRoot)` in the `OKProtocolOpen` callback forces a synchronous
   repaint of all protocol-updated controls on every load (~0.41-0.53 s after
   initial render; ~13 s if initial paint is still pending).** Skip it for the
   `OKProtocolLoad` list-button branch; keep it for the menu/toolbar open dialog
   branch. Edit both `matlab/document.xml` and
   `appdesigner/appModel.mat` `code.Callbacks` (struct array with `.Name` and
   `.Code`; `.Code` is a cellstr of lines including leading tabs) when changing
   an App Designer callback, then repack the .mlapp.
3. **`baseStimulus.makePanel` tooltips: `meta.property.Description` and
   `.DetailedDescription` trigger MATLAB's help parser for every property.**
   For gratingStimulus's 96 properties that is 196 `getH1OrHelp` calls = 7.1 s
   cold (4.30 s + 2.79 s on two lines), cached only per MATLAB session. The
   properties are just the Doxygen `%>` (and occasional `%`) comment lines above
   each property declaration. `baseStimulus.getPropertyDocumentation(mc)` now
   parses the defining class's M-file directly with a persistent per-class
   `containers.Map` cache (`parseClassPropertyDocs`); parsing 3 class files costs
   ~0.17 s profiled cold / ~0.05 s warm, and matched all 93 non-empty tooltip
   strings for gratingStimulus exactly. Handle leading `%>` by keeping text
   after `%` (includes `>`), regular `%` lines by trimming; find top-level
   `properties` blocks only via attribute keyword regex (methods contain
   `properties(me)` calls). Fallback is empty tooltip if class file missing.
4. **`taskSequence.buildTable` called `num2str(...,'%2.3g ')` once per trial
   for vector-valued variables** (ColourGrating `colourBoth` = 1x5 levels of
   6-element colour vectors, 1000 rows -> 0.30 s profiled of 0.42 s
   randomiseTask). Cache formatted values per variable/level using
   `me.outMap(i,j)` (5 calls instead of 1000); keep fallback for rows with
   outMap=0/NaN. Warm getTaskVals dropped 0.44->0.26 s profiled.
5. **`clearVariableList` in `loadProtocol` recreated an empty `taskSequence`
   just before the protocol replaces `me.r.task`**; add `resetTask` optional
   arg (default true for UI callers) and pass false from `loadProtocol`.

## Further load(fileName,'tmp') optimisations (0.60 -> 0.29 s warm)

Profiling `S=load(fileName,'tmp')` alone (no UI, Xvfb, warm after one load):
0.601 s unprofiled / 0.787 s profiled. Measure in one fresh process: time the
first load cold, then 5 warm `S=load(f,'tmp'); clear S` loops and report the
median and range; run MATLAB batches sequentially, never two at once
(contention inflates timings and can hit the timeout). Breakdown before fixes:
`optickaCore.optickaCore` 0.405 s over 6 constructions (of which `getFonts`
0.255 s: `listfonts` calls into Java ~40 ms each!), `runExperiment.loadobj`
0.325 (line 3345 `initialise('notask noscreen nostimuli')` 0.183,
`lobj = runExperiment` 0.069, `rebuild()` 0.070), `opticka.loadobj` 0.086
(`opticka('initUI',false)`), `metaStimulus` constructor 0.148 s called twice
from `runExperiment.set.stimuli` (which created a fresh metaStimulus and
immediately overwrote it with the loaded one), `alyxManager` 0.105
(`setSecrets`/`getSecret` 0.033), `ioManager` 0.065, `setPaths` 0.103.

Fixes:
- `optickaCore.getFonts`: persistent session cache for the chosen sans/mono
  fonts around `listfonts()`.
- `optickaCore.setPaths`: persistent session cache of optickaRoot, PTB
  root/config/version, HOME, OptickaFiles folders (mkdir checks done once).
  setPaths dropped 0.103 -> 0.037 s profiled.
- `runExperiment.set.stimuli`: early `return` when `in` is already a
  metaStimulus; eliminates 2 wasted metaStimulus constructions.

The font/path caches are persistent for the MATLAB session; restart MATLAB (or
`clear functions`) if the install root, PTB root, HOME or fonts change mid-session.

After: `load` warm median **0.292 s** (range 0.20-0.38 over 5 loads; FixationOnly
0.057 s), profiled 0.442 s; cold 2.33 -> 2.06 s. Remaining warm load
profile: `runExperiment.loadobj` 0.142 (initialise 0.084: alyxManager 0.054
including 3 getSecret vault calls 0.028, ioManager 0.017; constructor 0.032;
rebuild 0.022), 4 optickaCore constructions 0.077, `opticka.loadobj` 0.037,
`alyxManager` 0.054, `screenManager` property setters 0.017, taskSequence
set.nVar 0.010, stimulus colour/alpha setters 0.022. Skipping alyxManager/
ioManager creation in the legacy loadobj was not done because directly
loaded `tmp.r` may expect those objects when run outside the UI.
`RunExperimentTest` CI suite (39 tests) and `TaskSequenceTest` (20) pass.

## Remaining (after fixes)

Warm profiled `loadProtocol` 2.21 s: `editStimulus`/`makePanel` 0.96 s (App
Designer dynamic component creation: 38 component creations + 24 labels +
4 gridlayouts; numbers/indexing), `load` 0.57 s (legacy `runExperiment.loadobj`
0.18 s + `opticka.loadobj` 0.06 s + constructors), `getTaskVals` 0.26 s
(randomiseTask 0.23 incl. cell2table 0.095), `clearStimulusList` 0.11 s,
`getScreenVals` 0.08 s, `propertiesToVariables` 0.06 s. Cold first load 2.79 s
profiled: editStimulus 1.23 (makePanel 1.16; property docs parser 0.23;
component creation 0.45), load 0.71, getTaskVals 0.48. Direct
`matlab.ui.control.*` constructors are not a drop-in replacement (PV pairs
rejected; parent grid layout error), so makePanel remains on
`uieditfield`/`uilabel`/`uicheckbox`/`uidropdown`.

Separate observation: in Xvfb the **initial render** of the 495-component
`opticka_ui` figure after construction costs ~13 s (first `drawnow` or
`figure(OKRoot)`), independent of protocol loading; this was not addressed by
the protocol-load change. After forcing initial render, repeated optimized
loadProtocol was 2.48 / 1.42 / 1.09 s (before callback figure removal).
