---
name: opticka-performance-profiling
description: "Use when profiling Opticka/CageLab .mlapp UI or PTB tasks."
version: 1.0.0
author: Hermes Agent
license: MIT
metadata:
  hermes:
    tags: [opticka, matlab, psychtoolbox, performance, benchmarking]
    related_skills: [opticka-class-development, opticka-eyetracking, matlab-tests-opticka, matlab-optimize-performance]
---

# Opticka / PTB performance profiling

How to measure and improve frame-time performance of Opticka experiments
(`optickaBehaviourTest.m` state-machine tasks, `optickaTest.m` MOC tasks, and any
`runTask`/`runMOC` protocol), including how to run them head-less for benchmarking.

## When to Use

- The user asks to analyse, profile, benchmark or speed up an Opticka task or stimulus class
- The user reports dropped frames, frame-drop counts in `showTimingLog`, or "timing problems"
- You want a before/after comparison of an Opticka change, or ask whether a change is worth it
- You are asked to review an existing performance branch rather than implement it
- A task degrades over a long session (clean at the start, frame drops later)
- You need to run `optickaBehaviourTest.m` / `optickaTest.m` unattended in `matlab -batch`
- The user asks to profile or speed up Opticka or CageLab GUI startup, or to edit code inside `ui/opticka_ui.mlapp` or `~/Code/CageLab-Code/CageLab.mlapp`

Not for: writing Opticka unit/trace tests (use `matlab-tests-opticka`), or authoring new
state-machine protocols (use `opticka-core-protocols`).

## Frame the metric before measuring anything

Opticka tasks are **time-driven**: trial length comes from `task.trialTime` and the state
`time` values, and every `Screen('Flip')` is issued with an absolute `nextvbl`. A faster
`draw()` therefore **cannot shorten an experiment**, so a wall-clock "speedup" for these
scripts is meaningless. State this to the user up front and report instead:

- **per-frame CPU cost** against the budget: 16.68 ms @ 60 Hz, 8.34 ms @ 120 Hz, 5.0 ms @ 200 Hz
- **dropped frames** (`tL.nMissed` after `tL.calculateMisses`, plus PTB's "missed deadline" count)
- **trial-transition latency** — work done in the inter-trial blank must fit inside the blank
- **growth with run length** — any cost that scales with sample count degrades late in a session

A 2x kernel win at 60 Hz with 12 stimuli will show *zero* change in `nMissed`; say so rather
than implying a timing benefit you did not observe.

## Procedure

1. **Read the hot path first.** For a task demo: `runTask`/`runMOC` in `core/runExperiment.m`,
then `stateMachine.update()`, `metaStimulus.draw/animate/update`, the per-stimulus `draw()`,
and `eyetrackerCore.getSample`/`isFixated`.
2. **Microbenchmark the primitives** before touching code — a small script that opens a
*windowed* PTB screen and times each hot call with a warm-up + N-repeat loop. This is far
more repeatable than end-to-end runs and it tells you which lever matters
(see `references/measured-hotspots.md` for the numbers to expect).
3. **Profile one real run** (`profile on` around `runTask`) for call counts, not for fine timings.
4. **Rank by cost x calls per frame.** Only change things that are called every frame or
per stimulus; `updateVariables` once per trial is irrelevant.
5. **Measure each change against the primitive**, run the affected unit tests
(`runtests('tests/<Class>StimulusTest.m')`), then confirm the task still completes
(frames, ticks, `nMissed`, data saved). Tests and microbenchmarks cover different states —
see the `isprop`-before-`setup()` pitfall below.
6. **Report kernel numbers as kernel numbers**, and state plainly which end-to-end claims you
could not verify.

## Reviewing an existing performance branch

When the task is to check a branch rather than write one:

1. **Read the actual diff.** Start with `git status --short --branch` and
   `git diff --stat master...<branch>`, then read every changed library file. Do not
   treat `bench/PERFORMANCE.md` as evidence; it is the author's summary, including
   claims explicitly marked unverified.
2. **Run the test files for every touched class, then diff the failures against `master`.**
   `tests/` has one `<Class>StimulusTest.m` per stimulus class plus `StateNodeTest.m` for the
   state machine — roughly 440 tests over 21 files, and it runs in about four minutes. Pass
   the whole set for the touched classes to `runtests({...})`. When a test fails, check the
   same file out on `master` and run it there before diagnosing: a failing test is only a
   regression if it passes on the base revision, and this is what separates a real
   property-contract break from a pre-existing failure. Run `checkcode` on touched files too,
   and distinguish new warnings from old ones.
3. **Classify each claim.** Separate (a) measured primitive/microbenchmark numbers,
   (b) a single completed task run, and (c) a true baseline-vs-optimised A/B. A
   successful single run proves the task completes; it does not prove a speedup.
4. **Check semantic equivalence.** Performance edits often replace history mirrors,
   caches or dispatch paths. Ask what changes when the cached value is mutated
   mid-state, when a growth array is seeded once, or when `feval` accepted a string
   but a direct call requires a function handle.
5. **If the A/B is missing, say so plainly.** Do not infer a speedup from the
   report or from one successful run; identify the missing evidence and the exact
   next run needed before calling the branch merge-ready.
6. **Close with a per-branch merge verdict.** For each branch: what it does, the measured
   gain, the risk, and merge / abandon / split — then the order to merge in and which
   branches are superseded. A list of diffs is not the deliverable the user asked for; they
   want the decision framed, with numbers, per branch.
7. **When the user wants one branch to evaluate, consolidate before recommending.** Siblings
   cut off `master` are not nested, so merging one silently loses the other's work: diff them
   both ways (`git diff --stat A B` and the file sets, `git ls-tree -r --name-only`), and
   prove any cherry-picked payload is identical with `git show <c> --format= -- <paths> |
   git patch-id --stable` rather than trusting matching commit messages. Preview the merge
   without touching the tree using `git merge-tree --write-tree --messages A B`; the usual
   conflict is an add/add docs file, which resolves cleanly when one side is a strict
   superset (`diff ours theirs | grep -c '^<'` returns 0). Merge with `--no-ff` so the layered
   history stays legible, then re-run the test set, the microbench and one end-to-end demo on
   the result — a conflict-free merge can still be broken.

## Measured hotspots (don't re-derive these)

| Hotspot | Cost | Why |
|---|---:|---|
| dynamic `*Out` property read (`st.angleOut`, `st.colourOut`) | **~11 µs each** vs 0.055 µs declared (**~200x**) | every stimulus class `addprop`s an `Out` twin for *every* public property — a fixation cross carries 75 properties |
| `metaStimulus.draw()` | 410 µs (2 stimuli) / 1.1 ms (11) | 4–6 dynamic reads per stimulus dominate, **not** the OpenGL call |
| `metaStimulus.update()` | 1.2 ms (2) / **62.8 ms** (11) | ~5.7 ms per stimulus; must run in the blank, never before a stimulus flip |
| eye-sample history append | 5 µs @1k samples → **89 µs @60k**, linear | `xAll = [xAll x]` per frame in all four tracker managers |
| `stateMachine.update()` | 9.5–9.8 µs floor (4.3 is `me.clockFcn()`, 1.8 the `withinFcn_` cell read, 1.1 the call) | per-frame in behavioural tasks; HSMs were 2.5–5x this until their per-stack cells were cached |
| HSM per-tick dispatch | flat HSM 23.7 µs / depth-3 48.9 µs before caching, 11.1 / 14.0 after | `st = me.stateList(k)` copies a full state struct (5 µs) — cache the handle cells per stack level |
| `KbCheck` | 59–65 µs/frame vs 14.5 µs for `KbQueueCheck` | polled every frame unless the state is key-excluded; **do not switch on cost grounds** — see `references/keyboard-input.md` |

Full table, mechanisms and the next-step designs: `references/measured-hotspots.md`.
Keyboard cost, the `KbQueue` blockers and the verdict: `references/keyboard-input.md`.
The `*Out` -> declared-property migration: option table, stage-1 recipe and measurements,
stage-2 setter/template shape and its recursion law, hook inventory, and the initialisation
break to fix before merging: `references/dynamic-property-migration.md`.

## Opticka UI / .mlapp startup

`o = opticka()` includes path checks, `opticka_ui` component creation, `loadPrefs`,
`getScreenVals` (which constructs `runExperiment`), `getTaskVals`, `loadCalibration` and
the splash screen — measure each phase before changing anything. Full harness, measured
cold/warm numbers, `.mlapp` editing recipe and remaining hotspots:
`references/opticka-ui-startup.md`.

Protocol loading (`OKProtocolLoad` -> `OKProtocolOpen` -> `opticka.loadProtocol`):
one `drawnow` in a synchronous callback costs 12-14 s cold / ~1.8 s warm profiled;
`meta.property.Description` help parsing costs ~7 s cold for the first stimulus
panel; `load(fileName,'tmp')` cost 0.60 s warm until `getFonts`/`setPaths` were
cached persistently per session and `runExperiment.set.stimuli` stopped
building a throwaway `metaStimulus` before overwriting it (now 0.29 s median).
See `references/opticka-protocol-load.md` for measured numbers, the
source-comment parser cache, buildTable level cache, load-only measuring recipe
and App Designer callback edit recipe.

The same App Designer startup issues affect `~/Code/CageLab-Code/CageLab.mlapp`
(~463 components): `loadPrefs` looping `fieldnames(app)` with per-key
`ispref`/`getpref` cost 19.5 s, `drawnow limitrate` in `checkStatus` cost 4.3 s
profiled, and `addOptickaToPath` ran every startup. Batching prefs, removing that
drawnow and guarding the path check cut 41.3/25.8 s (cold/warm) to 9.5/3.1 s,
and close `savePrefs` from 3.7 s to 0.14 s. Its per-line `appModel.mat` layout
and verification recipe are in `references/opticka-ui-startup.md` (CageLab section).

- Benchmark full UI startup with `xvfb-run -a matlab -batch "addpath('ui'); run('script')"`.
  The MATLAB MCP session is Java-headless (empty `DISPLAY`), so `SplashScreen` throws
  `HeadlessException` there even though `uifigure` works; the batch/Xvfb path is the UI path.
- Never test preference mutations against live prefs. `rmpref('opticka')`, `setpref` and
  `savePrefs` write immediately to `~/.matlab/<release>/matlabprefs.mat`, shared by the MCP
  session and the desktop. Back up that `.mat` first (scratch copy) and test new pref code
  against a throwaway group name, not the live `opticka` group.
- `ispref(group,name)` and `getpref(group,name)` each reload the whole prefs file
  (~38 ms/call; 139 calls cost 5.3 s at Opticka startup). Read the group once with
  `getpref(group)` into a struct and loop `fieldnames(allPrefs)` — never `fieldnames(app)`,
  which includes all 460+ components/private props (CageLab's such loop cost 19.5 s).
  Batch writes with `setpref(group, prefKeys, prefVals)` using cell arrays (CageLab
  savePrefs 3.7 s -> 0.14 s).
- A blocking `drawnow` or `drawnow limitrate` anywhere in a startup call chain flushes
  and paints the whole App Designer UI. In CageLab `checkStatus()` (called from
  `IPAddressValueChanged` during startup) `drawnow limitrate` cost 4.3 s profiled;
  removing it kept the status lamp repainting on callback return. Search the whole
  startup call chain for drawnow, not only the startup function itself.
- `rendererinfo()` costs ~8 s on a cold session even on a GPU-backed X display (it spins up
  a hidden web canvas); it is informational only here and `computer.gpu` is never read in
  the repo. Do not call it during UI startup; keep the field empty if compatibility matters.
- Hide a visible `SplashScreen` (`me.ss.Visible='off'`) before `delete(me.ss)`. Disposing a
  visible Java frame after `uifigure` creation can block for 6–12 s; hiding first makes the
  delete instant. First Java Swing frame creation is also ~1–1.4 s cold in a fresh batch.
- The constructor's `if ~exist('OKStartTask_image.png','file'); addOptickaToPath; end` is
  cwd-relative (the image lives in `ui/images`), so from the repo root it runs
  `rmpath`/`addpath`/`savepath` on every `opticka()` call (0.4–1.9 s). Guard on
  `which('opticka_ui')` plus a couple of runtime sentinels (`screenManager`,
  `metaStimulus`, `taskSequence`) instead.
- `.mlapp` is an OOXML zip: code is in `matlab/document.xml` CDATA and App Designer's
  editable code in `appdesigner/appModel.mat`. Edit and repack both in sync; App Designer
  regenerates from `appModel.mat`, so a document-only edit is lost on the next save.
- Profilers inflate App Designer component creation badly (profiled 3.3–4.4 s vs ~1.8 s
  unprofiled); use `tic`/`toc` phase timers or the Sampling Profiler for startup wall-clock
  claims. See the reference for the R2026b `FunctionTable` field layout (`SelfTime` is gone).

## Pitfalls

- **Guard the `strtok` parse with `isspace`, never with `tname == ' '`.** A transitionFcn
  returning `sprintf('breakfix\n')` (or a padded string, which `isempty`/`==` mishandle) is
  invisible to a space-only test, so the machine never transitions and just waits out its
  timer — a silent hang that no test catches. `any(isspace(tname))` costs 0.75 µs vs 3.65 µs
  for an unconditional `strtok`, and covers `\n`/`\t`; verify all return shapes (plain, `\n`,
  `\t`, leading space, `name  junk`, empty) against all three classes before calling it done.
- **Never assign a state struct to a local in a per-frame path.** `st = me.stateList(k)` and
  `cs = me.currentState` cost ~5 µs each (full struct copy); the chained
  `me.stateList(k).withinFcn` / `me.currentState.name` idiom does not copy and is 0.6–2.6 µs.
  Cache the `withinFcn`/`transitionFcn` cells per stack level on entry (as `stateMachineTree`
  does) and the HSM tick drops 3–4x. Cached cells go stale if `stateList` is edited mid-run —
  the same caveat the base class accepted when it cached `transitionFcn_`/`withinFcn_`.
- **Do not batch `me.log` writes through a local copy.** Under copy-on-write the write-back
  deep-copies every field array: 11.7 µs per entry as per-field assignments vs 1 141 µs
  batched. Generic "assign the struct once" advice is wrong for large struct properties.
- **A one-time seed is not a mirror.** Replacing a per-frame `xAllRaw = xAll` with
  `if isempty(me.xAllRaw); me.xAllRaw = me.xAll; end` freezes the raw history at the
  first sample while `xAll` keeps growing. Consumers that use the raw length for
  slicing then see stale or misaligned data. Either append the current sample to
  `xAllRaw`/`yAllRaw` as well, or leave them empty and update every consumer to fall
  back to the smoothed history; verify lengths and values, not only that the task
  completed.
- **Do not micro-optimise `metaStimulus` dispatch.** Hoisting its overloaded-`subsref`
  property reads measured ~2 % (410→401 µs). The cost lives in the children's dynamic
  property reads. Report it as a refuted hypothesis rather than a win.
- **`addprop` dynamic properties are ~200x a declared property read.** Converting the hot
  `*Out` values to declared properties is the single biggest lever — moving just three
  hook-free names cut the 11-stimulus `draw()` by 16.6 % — but a property declared on
  `baseStimulus` **cannot carry a per-subclass `SetMethod`**: MATLAB refuses a set method for
  an inherited property. Any name with a hook therefore needs its setter moved into
  `baseStimulus` as a `set.XOut` that calls an overridable template method. Stage the
  migration: declare the hook-free names first. Two laws govern the stage-2 setter move:
  the setter must live on `baseStimulus` as `set.XOut` delegating to an overridable
  `applyXOut`, and MATLAB suppresses re-entry **only** for an assignment written directly
  in the set-method body — an assignment inside the template it calls recurses until
  `Out of memory`, so guard with a depth counter. The setter bodies are also **nested
  functions inside `setup()`**, not methods: renaming `set_sizeOut` to `applyXOut` leaves a
  closure the base class cannot dispatch to, so every value is stored untransformed *without
  erroring* (ten of eleven test stimuli drew at the wrong size; only one threw). Speed cannot
  detect that — assert `sizeOut == size*ppd` and friends after `setup()` before claiming a
  stage-2 win. Recipe, laws, hook inventory and measurements:
  `references/dynamic-property-migration.md`.
- **Verify a scripted multi-file edit by running the classes, not by grepping for the guard.**
  A regex written for one spelling of a call misses its twin (`me.addprop([fn{j} 'Out'])` vs
  `addprop(me,[fn{j} 'Out'])`) or its aligned whitespace (`v = me.out.x;   end`), and a grep
  "assertion" then reports every file as broken (or clean) for the wrong reason when the
  inserted guard lands on the same line as the call. Count substitutions per file and print
  any file where the expected pattern count did not change, then instantiate every affected
  class and let the code throw.
- **A migrated `*Out` name changes what `isprop` answers before `setup()`.** A declared or
  Dependent property exists from construction, while the dynamic property it replaced only
  came into being inside `setup()`. Guards such as `if isprop(me,'sizeOut')` therefore take
  the "exists" branch on a fresh object and read an uninitialised value, and a getter that
  touches an absent struct field throws `Unrecognized field name`. Make every alias getter
  return `[]` for a missing field and add `~isempty` at the guards that gate pre-`setup()`
  behaviour (`getP`'s `isprop && ~isempty` fallback and `dotsStimulus`' `nDots` branch are
  the ones that matter). A property-value dump cannot catch this — it only samples objects
  *after* `setup()`. Run the per-class test files for every touched class before calling a
  batch finished; they are the only thing that exercises the pre-`setup()` contract.
- **Never put `update(stims)` before a stimulus flip.** 62.8 ms for 11 stimuli is 3.7 frames.
  `updateMOCTask()` spreading one stimulus update per blank frame is load-bearing design;
  tasks that call `update(stims)` wholesale do it in the 0.1 s `correct`/`incorrect` states.
- **Run MATLAB benchmark jobs one at a time.** Two concurrent `xvfb-run -a matlab
  -batch` UI or load benchmarks contend for CPU and memory: timings inflate by tens
  of percent and a script can hit its timeout without producing results (`sleep 2`
  between launches is not enough). Run baseline and candidate sequentially, and
  measure warm loads with a repeat loop inside one fresh process instead of
  relying on single cold/warm timings.
- **`cputime` is not a fine-grain timer.** It aggregates across MATLAB's threads, so a tight
  loop can report cpu > wall. Use `tic`/`toc` around a warm-up + N-repeat loop, or `timeit`.
- **`prctile` needs the Statistics toolbox.** Put a local `sort`-based percentile in any
  harness you ship, so the benchmark does not die at the metric-collection stage.
- **Assign a local function's output variable before reading it.** `function M = f(); for i...
  isfield(M,..)` fails with "Unrecognized function or variable 'M'" — a local function's
  output is undefined until assigned. Start such helpers with `M = struct();`.
- **Metric collection must never abort a run.** Create a `set_defaults()` struct of NaNs up
  front and wrap each block in `try/catch`. `timeLogger` field layouts differ between builds
  (`tL.t.vbl` vs `tL.vbl`), and one missing field otherwise costs you a whole run you already paid for.
- **Never grep a live `2>&1` pipe for a MATLAB error.** PTB writes to stdout continuously and
  shreds the message (you get "BENCH ERROR (behaviour rep PsychVulkanCore-ERROR..."). Redirect
  the whole run to a log file and grep the file.
- **Never run a bare `git stash pop`.** It applies `stash@{0}`, which in this repo is often a
  *pre-existing user stash*, dumping unrelated changes and merge conflicts onto your branch.
  Run `git stash list` first, and for a baseline-vs-optimised A/B swap library files with
  `git checkout master -- <paths>` then restore with `git checkout HEAD -- <paths>`.
  For a **whole-demo** A/B prefer `git worktree add /tmp/base <commit>`: the second checkout
  carries its own `bench/` scripts and `addOptickaToPath`, so nothing is swapped and
  uncommitted work cannot be clobbered (`git worktree remove --force` when done). Quote
  missed frames and loop-body CPU between the runs, never frame counts — trial timing varies,
  so a difference of a few dozen frames is not a gain.
  **Commit the change before any revision swap.** `git checkout <rev> -- <paths>` overwrites
  the working tree, so an uncommitted multi-file mechanical edit is destroyed and has to be
  regenerated; commit the transform first, then measure the parent revision.
- **A branch cut from `master` has no `bench/` harness.** The benchmark scripts live on the
  perf branch, so `git checkout master -b <branch>` leaves every `matlab -batch ...
  microbench` dying with `Unrecognized function or variable 'microbench'` — indistinguishable
  from a broken edit if you only read the tail of the log. Re-add them first:
  `git checkout <perf-branch> -- bench/microbench.m bench/bench_run.m`.
- **Give a large refactor its own branch off `master`, carrying only the subsystem's files.**
  Stack it on the previous perf branch and the review diff mixes unrelated churn; the user
  asked to see the change alone. Branch from `master` and cherry-pick the self-contained
  commit (or `git checkout <perf-branch> -- <paths>`), then keep the prototype as an
  explicitly labelled `WIP ... NOT MERGE-READY` commit rather than merging it — a review
  artefact the user can read with `git diff master`, not a decision taken for them.
- **`pkill -f "matlab -batch"` kills the tool call itself** — the pattern matches the shell's
  own command line. Use `pkill -f "[m]atlab -batch"` or kill by PID.
- **Do not migrate `checkKeys`/`getKeys` to `KbQueue` on cost grounds.** The win is ~45 µs/frame
  (0.35 % of a 60 Hz budget), and PTB makes keyboard queues mutually exclusive with
  `GetChar`/`CharAvail`/`FlushEvents` for the whole session — while `checkKeys` calls
  `FlushEvents()` on pause and `rfMapper` calls it four more times. Worse, on X11
  `GetKeyboardIndices` can list devices with empty names and `KbQueueCreate([])` then receives
  nothing at all. Prove the queue binds on the target rig with physical presses first;
  `references/keyboard-input.md` has the evidence, the audit list and the implementation shape.
- **Inject synthetic keys asynchronously from the polling loop.** A synchronous
  `system('xdotool keydown a; sleep 0.02; keyup a')` returns only after the key is released, so
  the poll you run afterwards measures nothing and both `KbCheck` and `KbQueueCheck` report zero.
  Fire the injector in the background and poll concurrently at the real frame rate, or you will
  conclude a working path is broken.

## Running the demos head-less for measurement

See `references/headless-harness.md` for the working `-batch` recipe: PTB preferences, the
`audioDevice = -1` silent path, cursor placement for the dummy eyetracker, the metric set to
collect, and the A/B revision-swap procedure.
