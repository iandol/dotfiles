---
name: opticka-core-protocols
description: Author Opticka CoreProtocols state-machine protocols.
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
environments: [matlab]
metadata:
  hermes:
    tags: [matlab, opticka, psychtoolbox, behavioral-task, state-machine]
    related_skills: [opticka-class-development, matlab-tests-opticka, cagelab-task-development]
---

# Opticka core protocols

Author or change a protocol under `CoreProtocols/`: a `<Name>.mat` holding the
stimulus set plus a `.m` state-machine file that `runExperiment.runTask()`
executes. This is a different job from writing a class (see
`opticka-class-development`) and from CageLab `+cltasks` tasks (see
`cagelab-task-development`).

## When to use

- Creating a new core task/protocol (state machine + protocol .mat)
- Changing trial flow, fixation/reward logic or stimulus animation in an
  existing protocol
- Wiring an `animationManager` from a state file

## Protocol anatomy

- `CoreProtocols/<Name>.mat` loads a variable named `tmp`, an `opticka` GUI
  object. The task lives in `tmp.r` (`runExperiment`): `tmp.r.stimuli` is a
  `metaStimulus`, `tmp.r.task` a `taskSequence`, and `tmp.r.stateInfoFile`
  points at the state-machine `.m` file.
- The state file is loaded inside `runTask()` **after** the PTB screen is
  open. It is executed with `run()` normally and `runDeployed()` in compiled
  builds.
- The file is a script, not a function. It must leave a cell array named
  `stateInfoTmp` in the caller workspace with columns
  `name | next | time | entryFcn | withinFcn | transitionFcn | exitFcn`.
- State files may be named `<Name>StateInfo.m` (most existing protocols) or
  `<Name>.m`; only the path saved in `stateInfoFile` matters.

## Procedure

1. **Inspect the nearest protocol and its .mat before editing.** Pick a
   protocol with the same trial shape (`DotDirectionStateInfo.m` for a
   fixation-to-stimulus task, `FixationTrainingAnimatedStateInfo.m` for an
   animated stimulus and timeout state). Load the .mat headlessly and print
   the stimulus classes, names and properties; do not guess what the GUI
   saved.
2. **Copy the state skeleton.** Keep the pause/prefix/fixate/stimulus,
   correct/incorrect/breakfix and timeout states, then adapt the functions.
   Preserve `bR.correctStateName`/`breakStateName`, `sM.skipExitStates` and
   the calibration/drift/offset/override/flash/grid utility states.
3. **Configure fixation first.** Set `tS.fixX/fixY`, `firstFixInit`,
   `firstFixTime`, `firstFixRadius`, `strict`, and call
   `eT.updateFixationValues(...)` once at load. At stimulus entry reset the
   window for the stimulus phase with the pursuit-specific hold time and
   radius. Call eyetracker methods as `eT.method(...)`: master keeps them on
   the tracker class, not on `runExperiment`.
4. **Handle stimuli explicitly.** `hide(stims)` in prefix, `show(stims{2})`
   for the fixation cross, `hide(stims{2}); show(stims{1})` for the stimulus.
   Keep `stims.stimulusSets` consistent for the GUI (`{[2],[1,2]}` etc.), but
   do not rely on set indexing for trial logic.
5. **Configure the animation manager in the state file.** Create it before
   the function cells, configure its path, then `setup(pM, s)` so the path is
   generated at the screen frame rate. In the stimulus `withinFcn`, call
   `step(pM)`, copy `pM.x/pM.y` to the stimulus with `updateXY`, and move the
   eyetracker window with `eT.moveFixationWindow(pM.x,pM.y)`.
6. **Define the reward criterion.** Use `testHoldFixation` when the task is
   fixation/pursuit-like; set `strict=false` for cumulative in-window time.
   The state `time` must be the maximum stimulus duration; the hold time is
   the cumulative criterion. A correct trial transitions as soon as the hold
   time is reached, so choose a hold time slightly below the intended trial
   duration (e.g. 9 s of a 10 s pursuit trial) if the trial should last ~10 s.
7. **Verify parsing headlessly before touching the rig.** Run the state file
   in a stub workspace: `s=struct('fps',60,'ppd',40)`, a two-stimulus
   `metaStimulus`, a stub eyetracker exposing `updateFixationValues`, and
   `sM=struct()`. Assert `stateInfoTmp` has the expected state names and the
   animation manager reports the expected `nFrames`/duration.

## Always-on rules and pitfalls

- **Never name the animation manager `aM`.** `runExperiment` already puts the
  `audioManager` in the state-file workspace as `aM`; reusing the name makes
  `beep(aM,...)` fail or worse, replaces the audio manager. Use `pM`, `animM`
  or another unused name.
- **Never call `updateFixationValues()` per frame.** It calls
  `resetFixation()`, zeroing `fixStartTime`, `fixLength`, `fixBuffer` and
  `fixN`; a moving-window task would restart its hold timer every frame. Use
  `eyetrackerCore.moveFixationWindow(eT,x,y)`, which changes only
  `fixation.X/Y`. If that method is absent on the branch, add it as a
  two-line setter (no reset) before writing the protocol, and assert the
  timers are unchanged in tests.
- **Do not put local helper functions in a core state file.** `run()` keeps
  them callable from anonymous function handles, but `runDeployed()` only
  evals the script body, so compiled protocols break. Put logic in class
  methods or a standalone function file; keep state files to anonymous calls.
- **`tS.useTask=false` does not remove the task object — it still drives
  trial count.** `updateTask()` is still called from correct/incorrect exits
  and indexes `me.task`; the .mat must still carry a `taskSequence`.
  `useTask=false` only stops task variables being applied to stimuli.
  For a task with `nVars==0`, `task.minTrials` must be 1 (one condition per
  block) so `nRuns = minTrials * nBlocks = nBlocks`, letting the UI
  `OKnBlocks` value (copied into `task.nBlocks` by `getTaskVals`) set total
  trials. If `minTrials` returns 0 for `nVars==0`, then `nRuns==0`; the first
  `updateVariables(me,[],[],true)` calls `taskSequence.updateTask`, whose
  `totalRuns > nRuns` guard sets `taskFinished=true`, and `checkTaskEnded`
  stops the run after one trial. Keep `minTrials==1` and a no-variable
  `updateTask` regression test.
- **A Lissajous target only starts at the fixation point when `delta=0`.**
  With `delta~=0` the first point is offset by `A.sin(delta)` and may already
  be outside a small fixation window. Either set `delta=0` or place the
  fixation cross at `pM.lissajous.x(1)/y(1)`.
- **`testHoldFixation` non-strict mode is cumulative, not continuous.** An
  excursion adds the previous segment to `fixBuffer` and restarts the current
  segment; leaving the window does not return `breakfix` (only exclusion or
  init failure does), so a subject that never pursues times out to
  `incorrect`. `fixLength + fixBuffer` is only meaningful while currently
  inside the window; when outside, `fixLength` is stale and the true total is
  `fixBuffer`.
- **Save `stateInfoFile` as an absolute path.** A bare filename such as
  `SmoothPursuit.m` exists while the GUI loads the protocol (it cds to the
  protocol folder), but `runTask()` later calls `exist(me.stateInfoFile,'file')`
  from whatever directory is current and silently falls back to
  `DefaultStateInfo.m`. The GUI loader's fallback tries the protocol folder
  only for a path that does not exist, so an absolute path is both portable
  and reliable: if the repo moves, the loader replaces it with
  `<protocol-folder>/SmoothPursuit.m`.
- **Check other branches/worktrees before writing a missing framework
  feature.** `git log --all --oneline -- '*lissajous*'` and
  `git worktree list` can reveal a complete feature on another branch. Backport
  the minimal subset into the current branch rather than reimplementing it;
  protocol files alone cannot run if the manager lacks the required mode.
- **Clear only the function cells at the end.** `clearvars -regexp '.+Fcn'`
  removes the anonymous-function collections without deleting the configured
  animation manager or the runtime handles captured by them.

## Verification

- Run the state file in a stub workspace and inspect `stateInfoTmp` row by
  row. This catches syntax errors, missing variables and wrong state names
  without opening a window.
- Verify the animation path numerically before the rig: assert frame count,
  duration, `speedActual`, extents and first/last positions. A 2:3 Lissajous
  at 10 deg peak-to-peak, 10 deg/s, 10 s and 60 Hz gives 600 frames, 10.000 s
  and a 76.45 deg arc.
- For a protocol without variables, verify trial counting without a screen:
  load the `.mat`, assert `task.nVars==0`, `task.nBlocks==expected`,
  `task.minTrials==1` and `task.nRuns==expected`; call `task.initialise(true)`
  then loop `task.updateTask(1,i*1000,'ok')` until `taskFinished` and assert
  exactly `nRuns` responses. After a UI `loadProtocol(true)`, the
  `o.ui.OKnBlocks.Value` should show the same `nBlocks`. `runExperiment.isTask`
  and `isRunTask` are private (`GetAccess=private`), so inspect public task
  properties rather than `o.r.isTask`.
- A full windowed run is `hardware`-tagged and belongs on the rig; never claim
  it passed from a headless parse.

The worked smooth-pursuit protocol — exact parameters, state functions,
stub-parse test and a moving-window eyetracker simulation — is in
`references/smooth-pursuit-protocol.md`.
