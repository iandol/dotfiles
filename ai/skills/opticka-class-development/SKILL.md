---
name: opticka-class-development
description: Use when adding an Opticka class or dichoptic task script.
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
environments: [matlab]
metadata:
  hermes:
    tags: [matlab, opticka, psychtoolbox, classdef]
    related_skills: [matlab-tests-opticka]
---

# Opticka class development

Add or change a class in Opticka — a stimulus, a manager, a path or tool class —
so it follows the framework contracts, integrates with `screenManager` and
`baseStimulus`, and can be verified without opening a PTB window.

## When to use

- Writing a new stimulus or manager class
- Wiring a manager into stimuli via `baseStimulus.animator`
- Changing `setup` / `animate` / `draw` / `reset` behaviour
- Writing a standalone script that opens a `screenManager` and drives stimuli
  by hand (custom test, alignment task, rig check)
- Showing different stimuli to each eye (dichoptic / stereo presentation)
- Changing an eyetracker manager or EDF analysis class — those carry their own
  EyeLink/EDF semantics: use `opticka-eyetracking` alongside this skill
- Building or resizing a uifigure dialog (`ui/menuN.m`, parameter editors) —
  row-height budgeting, two-column splitting and DPI-correct height caps are
  in `matlab-uifigure-dialogs`

## Procedure

1. **Read the nearest neighbour end to end first.** For a manager start from
   `stimuli/animationManager.m`; for a stimulus from `stimuli/discStimulus.m`
   or `imageStimulus.m`. Copy the header block, property blocks, constructor
   and static `demo()` structure instead of inventing a layout.
2. **Choose the base class.** Managers inherit `optickaCore`; stimuli inherit
   `baseStimulus`, which supplies `updateXY`, `setP`/`getP` and tick/delay logic.
3. **Constructor pattern** — every class uses it:
   ```matlab
   args = optickaCore.addDefaults(varargin,struct('name','myClass'));
   me = me@optickaCore(args);
   me.parseArgs(args,me.allowedProperties);
   ```
4. **Properties**: validate with `mustBe*`, document with `%>` Doxygen comments,
   and add every constructible option to `allowedProperties`. Unlisted options
   are dropped with a warning.
5. **Respect the API contract**: stimuli implement `setup(screenManager)`,
   `draw`, `animate`, `update`, `reset`; managers implement `setup(screen)`,
   `step` or `animate`, `reset`, and usually `update`.
6. **Let `setup()` take a screen struct as well as a `screenManager`**
   (`struct('fps',60,'ppd',40)`), so frames can be generated offline and the
   test suite stays CI-safe.
7. **Store runtime values on setup**: `ppd`, `screenVals`, `ifi`/`timeDelta`.
   Never re-query PTB inside `draw`/`animate`.
8. **Add a static `demo()`** (plus `demoAnimate()` if a window is required) so
   the class can be exercised by hand on the rig.
9. **Test with `matlab-tests-opticka`**; tag anything that opens a window
   `hardware`.

## Always-on rules and pitfalls

- **UI-component parents are version-gated: read the release-specific doc page.**
  `uiradiobutton`/`uitogglebutton` accepted only a `ButtonGroup` parent until
  R2026b, which added figures, tabs, panels and grid layouts (with
  `uiselectiongroup` for exclusivity). `uiradiobutton(grid,…)` therefore throws
  *parent must be a buttongroup* on R2025b and older, while the same code works
  on R2026b — the `parent` paragraph of older docs ("the button group must be
  parented to … Tab, Panel, ButtonGroup, or GridLayout") describes where the
  **group** goes, not the button. Check
  `mathworks.com/help/releases/R20xxy/matlab/ref/<fn>.html` and its Version
  History before relying on a component API. Parent radio buttons to a
  `uibuttongroup` instead: it works on every release and, unlike a plain grid,
  keeps them mutually exclusive (grid-parented radios are independent until you
  add a selection group, so `find(cellfun(@(r) r.Value, hw))` can return several
  indices). A button group never arranges its children, so size the grid row for
  the button count and set each `Position` yourself — and compute those from the
  known row height, because a container managed by a grid reports a **stale
default** `.Position` until it has been laid out (positioning against it puts the
  buttons outside the group, where they are silently clipped).
- **`verbose` is abstract in `optickaCore`.** Redeclare it as a bare
  `verbose = false` — a typed or validated declaration fails with *"Using size
  and validation functions on an inherited property is not supported"*. Add
  `"verbose"` to `allowedProperties`.
- **A typed property converts the value BEFORE any `set.` method runs.** With
  `verbose (1,1) logical`, assigning the numeric `1` reaches `set.verbose` as
  `true`, so a guard such as `if ~islogical(value); error(...); end` inside the
  setter is dead code and `obj.verbose = 1` succeeds silently. Express the
  contract in the property declaration (type + size + `mustBe*`) rather than
  hand-written checks in the setter, and when testing rejection assign a value
  that cannot be converted — `[true false]` raises
  `MATLAB:validation:IncompatibleSize`, while `1` never raises.
- **Do not reach for a toolbox function in library code.** `nanmedian`,
  `nanmean`, `nanstd`, `prctile` are Statistics Toolbox; a lab or CI install
  with base MATLAB only fails at *call* time with *Undefined function*. Use the
  base flag form instead — `median(x,'omitnan')`, `mean(x,'omitnan')`,
  `std(x,'omitnan')` — and grep for `nan(median|mean|std|var|max|min)` before
  calling an analysis class portable.
- **A class-typed property cannot default to `[]`.** Use
  `lissajous lissajousPath = lissajousPath.empty()`; `= []` fails at class load
  with *"Value must be of type X or be convertible to X"*. MATLAB property
  syntax is `name class = default`, so this declares the property `lissajous`
  of type `lissajousPath` — the reversed-looking order is correct, not a typo.
- **Never default a handle-object property to a constructed instance.** MATLAB
  evaluates property default expressions once, so every instance would share
  that object. Default to `ClassName.empty()` and create the real object lazily
  in the constructor (`if isempty(me.prop); me.prop = ClassName(...); end`).
- **A typed handle property is never `[]`.** An unset `sM screenManager`
  behaves as a 0×0 object: `isa(me.sM,'screenManager')` is true, but
  `me.sM.screenVals` errors with *"Intermediate dot '.' indexing produced a
  comma-separated list with 0 values"*. Guard with
  `isscalar(me.sM) && isa(me.sM,'screenManager')`.
- **Validated numerics reject device zeros.** `fps double {mustBePositive} = []`
  accepts the empty default but throws when assigned a `0` from
  `Screen('NominalFramerate')`; test `> 0` before assigning.
- **`parseArgs` masks constructor validation.** It catches setter errors and
  warns (*"Propery invalid"*), leaving the default — an invalid constructor
  argument never throws. Test validation by assigning the property directly.
- **Validate struct-typed properties with a `set.<prop>` method.** For
  `calibration`, `fixation` and similar structs, a `set.calibration(me,in)`
  method normalises the fields the class cares about. Assigning the property
  inside its own set method does NOT recurse, and field-level assignment
  (`obj.calibration.eyeUsed = x`) still routes through the setter with the
  whole struct, so normalisation on assignment is safe. Emit a `warning`
  rather than an `error` for bad values — an error is swallowed by `parseArgs`
  and the entire struct is dropped back to the default.
- **Method names shadow functions inside a classdef.** Call another object's
  same-named method with dot notation (`me.path.setup(screen)`,
  `me.path.step()`), never `setup(...)`/`step(...)`, or it can resolve to the
  current class's method.
- **A stimulus `setup()` must receive the `screenManager`, not the stimulus.**
  `me.animator.setup(me.sM)`; passing `me` hands the animator an unopened
  default screen.
- **The manager's bookkeeping is not the simulation.** `me.bodies` is only a
  record: adding, moving or removing a body has to be mirrored on `me.world`
  (`addBody`, `translate`, `removeBody`) or dyn4j keeps simulating a body the
  manager no longer knows about. `rmBody` originally dropped the record only,
  so a "removed" wall kept colliding; remove from the world before deleting the
  struct, and have the test assert `world.getBodyCount()`/`containsBody()`
  rather than just `nBodies`. Watch index bounds too — `id < nBodies` silently
  refuses to remove the last body.
- **`assume*` in a test helper can hide the regression the test exists for.**
  In `AnimationManagerTest`, `makeAM` wraps construction in
  `try/catch → assumeTrue(testCase,false,...)`; when the dyn4j version guard
  throws, the version test was *filtered* rather than failed, and CI ignores
  filtered tests. Rethrow the error identifiers that mean "the thing under
  test is broken" (`animationManager:dyn4jVersion`, `...:dyn4jJarMissing`) and
  reserve the assumption for a genuinely absent environment
  (`assumeTrue(testCase, usejava('jvm'))`). Verify by temporarily breaking it
  and checking the summary reads *Failed*, not *Incomplete*. The full
  regression-proof loop (de-fix -> confirm the new tests fail -> restore ->
  green), plus the shadow-copy, teardown and batch-run traps, is in
  `references/regression-test-verification.md`.
- **Guard `javaaddpath` with a version check, not a name check.** Re-adding a
  jar already on the class path makes MATLAB attempt `clear java`; if another
  instance holds objects from that jar it refuses and warns *"Objects of
  org/dyn4j/geometry/MassType class exist - not clearing java"* on every second
  construction. Testing only for `contains(javaclasspath('-all'),'dyn4j')` is
  worse than useless: a stale jar from another checkout or an earlier session
  satisfies it and silently wins the class lookup. Load only when the version
  Java reports is wrong, then verify:
  `if ~strcmp(loadedJarVersion(), required); javaaddpath(jar,'-begin'); end`
  and throw with recovery instructions (restart MATLAB — a JVM cannot unload
  classes) if it still mismatches. Add a test that constructs the class twice
  inside `verifyWarningFree`, and one asserting the loaded version equals the
  bundled one. A JVM *path* failure instead (*"Unable to find a supported and
  valid Java distribution at specified path"*) is the MATLAB `jenv` setting,
  not Opticka: clear it before the JVM loads (`jenv -clear` falls back to
  `JAVA_HOME`), then confirm
  `javaMethod('getVersion','org.dyn4j.Version')` matches `dyn4jVersion`.
- **A private method whose first argument is a foreign object does not
  resolve.** Calling `helper(am, 'name')` from a test/class method, where `am`
  is an `animationManager`, gives *"Undefined function 'helper' for input
  arguments of type 'animationManager'"* even though `meta.class` lists
  `helper`: MATLAB dispatches an unqualified call on its first argument unless
  the current class owns the name as a method of that object. Make such helpers
  `Static` (call them class-qualified) or inline the two or three lines.
- **`me.bodies` records are structs, so helper mutations vanish.**
  `setupBody` calls `updateMassType` which assigns `thisBody.velocity`, but the
  struct is passed by value: the update never reaches the stored body (and
  `addBody`'s `av` argument is ignored). Bodies therefore start with zero
  linear velocity — use `editBody(name,[],[],vx,vy)` after `setup()` to give one
  a velocity, and do not write tests that assume `stimulus.speed`/`angle`
  produce motion.
- **Frame timing comes from the screen, not a literal.** Use `screenVals.fps`
  for frame counts and `screenVals.ifi` (or `timeDelta`) for timing; both are
  refreshed by `screenManager.open()`, so read them in `setup()`.
- **A per-frame moving fixation window must not call `updateFixationValues()`.**
  That method calls `resetFixation()` and zeroes `fixStartTime`, `fixLength`,
  `fixBuffer` and `fixN`, restarting the hold timer on every frame. Add a
  `moveFixationWindow(x,y)` method that assigns only `fixation.X/Y`; test that
  the timers are unchanged across the move.
- **A read-only setup flag belongs in `SetAccess = private, GetAccess = public`.**
  `isSetup` declared under `properties (Access = protected)` is unreadable from a
  state file or test (`obj.isSetup` errors). Put it with the other read-only
  runtime outputs (`x`, `y`, `nFrames`).
- **Search all branches/worktrees before reimplementing a missing feature.**
  `git log --all --oneline -- '*lissajous*'` and `git worktree list` can reveal
  a complete implementation on another branch; port the minimal subset rather
  than rewriting it from scratch.

- **In any stereo mode PTB reports the PER-EYE rect, not the window rect.**
  For split-screen stereo (`stereoMode` 4/5) `Screen('Rect')` and
  `Screen('WindowSize')` return the view size — half the physical width — while
  the onscreen window is still full size. `screenManager.setScreenSize` must
  therefore take `Screen('Rect',win)` whenever `stereoMode > 0`, not the
  user-supplied `windowed` rect: keeping the full rect puts `xCenter` on the
  seam and clips every stimulus at the half-way line. A 2° target at ppd 36
  then shows up as a 36×72 px fragment hard against the split.
- **`switchChannel` is a no-op in mono mode, so clear the background per
  channel only when `stereoMode > 0`.** In mono both "eyes" share one buffer:
  filling background for channel 1 after drawing channel 0's stimulus erases it,
  and the frame shows only the second stimulus. In stereo, one fill per channel
  is correct.
- **A ring is `Screen('FrameOval', win, colour, rect, penWidth)`.** PTB renders
  it as a gluDisk between an inner and outer radius with one polygon slice per
  circumferential pixel, so the outline is smooth, the OUTER edge stays exactly
  `size`, and `penWidth` grows inwards. `stimuli/annulusStimulus.m` wraps this
  for use as a normal stimulus; never fake a ring by overdrawing a
  background-coloured inner disc, which only works over a uniform background.
- **`fixationCrossStimulus` paints its centre junction dot in `colour`, not
  `colour2`.** With `showDisk=false` the disk is off but the small `gluDisk` at
  the crossing still uses `colour`; leaving that at the screen background punches
  a background-coloured hole exactly at the alignment point. Set `colour` to the
  cross colour (and `colour2` to the same).
- **`makeArgs` uses `cell2struct`, so a duplicated name-value pair is a hard
  error.** `parseArgs`/`addDefaults` convert pairs with
  `cell2struct(values, names, 2)`, which throws on repeated field names. Any
  pass-through argument cell (e.g. `opts.extraArgs`) that repeats one of the
  dedicated options kills the constructor with a bare `cell2struct` error and
  no hint about which name clashed. Merge by dropping the whole duplicated
  PAIR — `keep = repelem(~ismember(names, extraNames), 2)` — not just the name,
  or the name/value alignment shifts and a numeric value lands in the field
  list.
- **A per-eye viewport is narrow: never hardcode instruction-text x in degrees.**
  In split-screen stereo the text origin is the per-eye rect, so a fixed
  `drawText(txt, -8, y)` clips off the left of a small window. Start at
  `sM.screenVals.leftInDegrees + 0.5` (the left edge of that eye's view) and
  keep strings short — a 400 px per-eye view at ppd 38 is only ~10.5 deg wide.
- **Move a procedural grating with `updateXY(x,y,true)`.** `draw()` renders
  `me.mvRect`, and `updateXY` recentres it on `xFinal`/`yFinal`, so this is the
  correct (and only cheap) way to reposition a grating by keyboard or per
  trial; `animate()` only re-offsets `mvRect` when `speed > 0`. Verified at
  pixel level: a 0.5 deg offset is 19 px at ppd 38, and the patch centroid
  moves by exactly that.
- **`draw()` renders from the `<prop>Out` cache, not the public property.**
  `setup()` adds a dynamic `<prop>Out` twin of every non-ignored property and
  `draw()` passes those twins to PTB, so assigning `contrast`, `sf`, `phase` or
  `sigma` alone changes nothing on screen — set the `*Out` twin too (grating
  `contrast` has no set-method, so `stim.contrastOut = c` is a plain
  assignment). These are shader uniforms evaluated every draw, so the next
  frame shows the change with no rebuild; `colour` is the exception because it
  is baked into the procedural texture and needs `updateShader`/`setup`, which
  is far too slow for a display loop.
- **Verify which copy of the file you are running.** `addOptickaToPath` adds an
  explicit whitelist (repo root first, then the code folders), so a stray copy
  in the repo root outranks the real file in `tools/` and the run exercises the
  OLD one — its `arguments` block then rejects the options you just added; a
  copy in a non-whitelisted folder is not on the path at all. Print
  `which('MyTask')` inside the batch command and, while verifying,
  `addpath('tools','-begin')`; the durable fix is to delete the duplicate. Same
  for any class moved between folders.
- **Adding a code folder means editing `addOptickaToPath`.** The path is an
  explicit `pathFolders` whitelist, not a recursive `genpath`, so a new folder's
  functions stay unfindable (*"Unrecognized function …"*) even though the files
  are plainly there. Add the relative folder to `pathFolders`; `tests/`, `ci/`,
  `help/`, `docs/` and `stimuli/lib` are deliberately off-path, so the runner,
  the hardware runner and the workflow `addpath` those themselves. Design and the
  safe verification recipe are in `references/repo-path-bootstrap.md`.
- **Never name the `metaStimulus` container `all` in a script that also calls `all()`.**
  A variable shadows the built-in for the whole function workspace, and
  `metaStimulus` overloads `()` to return `me.stimuli` (a cell), so a guard like
  `if ~isempty(cc) && isnumeric(cc) && all(cc > 0)` fails with
  *"Conversion to logical from cell is not possible"* at a caret that points
  harmlessly at `isnumeric(cc)`. Same trap for `any`, `size`, `max`, `find`.
  Use `stims` (the state-file convention) and, in nested functions, unique local
  names (`hudTxt`, `hudW`) because nested workspaces are shared.
- **Resolve PTB key names from `KbName('KeyNames')`, not a hardcoded alias list.**
  The 256-entry table is the ground truth for the current platform: names are
  layout-specific (`'[{'`, `']}'`, `',<'`, `'.>'`, `'-_'`, `'=+'`, `'less'`),
  and `KbName` errors on any name containing a comma because it parses the
  string as a key LIST. Match a symbol against short table names instead —
  `r = find(contains(nm,'[') & cellfun(@numel,nm) <= 2)` — and exclude
  `^F\d+$` or `'1'` also binds F1. A name lookup returns a cell when one name
  maps to several keys; flatten with `[v{:}]` before filtering. Validate real
  presses with `xdotool keydown/keyup` (XTEST updates the physical key state
  `KbCheck` reads; `xdotool key --window` sends synthetic events it ignores)
  and hold each key ~0.2 s, since a press shorter than a frame is never seen.
- **`Screen('TextBounds', win, txt)` is the way to size a HUD backdrop.**
  Draw the text first in a cell, take the max `RectWidth`/`ppd`, then
  `sM.drawRect(rect, [0 0 0 0.55])` in degrees — hardcoding a width in degrees
  breaks as soon as ppd or the font changes.
- **`baseStimulus.delete` sits in a private methods block.** Calling
  `delete(stim)` from a script or test errors *"Cannot access method 'delete' in
  class 'baseStimulus'"*; use `clear stim` instead — the handle destructor still
  runs.
- **Pausing and rewinding a movie does not restart it.** While a PTB movie is
  paused, `Screen('GetMovieImage')` still hands out the preloaded frame queue
  one texture per call — at display refresh rate — so a clip plays 2-3x too
  fast and then freezes on its last frame, and stays frozen when `update()` is
  never dispatched. `movieStimulus.update()` must pause, rewind AND re-arm
  playback, `draw()` must re-issue `Screen('PlayMovie',mv,1)` on the first
  frame of each presentation, and `blockFirstFrame` trades exact frame-0 onset
  against one blocking fetch (~20 ms for 1080p). Semantics, `-1` recovery and
  the H.264 seek offset are in `references/movie-stimulus-animation.md`.
- **PTB mex arguments must be numeric, not logical.** `me.blocking || firstFrame`
  yields a logical and `Screen('GetMovieImage',...)` rejects it with a bare
  `Usage:` error; wrap flag arguments in `double(...)`.
- **`metaStimulus` draws in cell order — treat the cell as a z-order.** What has
  to appear IN FRONT of moving stimuli (the front of a carton the bodies drop
  into, a tunnel mouth, any foreground occluder) goes *after* them in the
  `stimuli` cell; what must sit behind goes before. Split composite static art
  (two images of the same object at the same size/position) around the movers
  and the bodies look genuinely inside it. Recipe in
  `references/animation-manager-physics.md`.

## Dichoptic and standalone task scripts

When the deliverable is a script rather than a class — open a `screenManager`,
build a couple of stimuli by hand, poll the keyboard, return a result — follow
`references/standalone-task-script.md` for the skeleton, key handling and
end-to-end test hook, and copy `templates/headlessTaskDriver.m` as the starting
point for the synthetic-key/screenshot driver. For per-eye presentation (stereo
modes, buffer ids, draw order, the per-eye rect) use
`references/dichoptic-presentation.md`.

## Stimulus ↔ animator wiring

When a manager drives stimulus position the contract is
`animate(stim.animator)` → read `animator.x`/`y` (degrees) → `updateXY(...)`.
The full wiring, angle conventions, setup order and a headless test recipe are
in `references/stimulus-animator-contract.md`.

## Movie stimuli

Movie playback pacing is its own problem: a paused GStreamer movie still hands
out its frame queue at display refresh rate, so pausing/rewinding is not a
restart. The `update`/`draw` rules, frame-timestamp measurement, the MOC blank
frame dispatch trap and the H.264 two-frame seek offset are in
`references/movie-stimulus-animation.md`.

## Path and trajectory classes

Constant-speed motion along a curve needs arc-length resampling, closed-loop
frame counts, and cusp-aware tests. See `references/path-animation-maths.md`.

## Communication and IO managers (LSL, device backends)

A manager wrapping an external acquisition/IO library (LSL, serial, reward,
stimulator) lives in `communication/`, inherits `optickaCore`, and implements
the strobe/IO contract that `runExperiment.configureIO` binds to: `open`,
`close`, `prepareStrobe`, `sendStrobe`, `triggerStrobe`, `resetStrobe`. Add it
to `ioManager.get.type` and a `strobe.device` branch in
`core/runExperiment.m`; default the stream/output name from the experiment
`name` when there is one so two rigs on one network cannot collide.

- **Check the external dependency in the constructor**, not at first use:
  locate the toolbox entry point (`exist('lsl_loadlib','file')`, mex on path)
  and throw a class-ID error with the install hint
  (`ClassName:missingDependency`). Optional sibling toolboxes are added in
  `addOptickaToPath` as both root and `bin/` when they ship mex + a shared
  library (liblsl-Matlab).
- **Namespace names and source IDs away from other toolboxes.** Never reuse
  Titta's `Tobii_*` stream names or `TittaLSL:Tobii_*` source IDs (its receiver
  rejects anything else); prefix Opticka streams (`Opticka` or the session name)
  and generate IDs as `Opticka:<stream>@<uuid>`.
- **One copy of a shared native library per process.** Two LSL bindings loading
  their own liblsl map two libraries into MATLAB and break discovery/timing;
  when TittaLSL is on the path, load liblsl through a temp shim symlinked to
  Titta's library so every mex maps the same file.
- **No per-frame timers in the display loop.** Buffer received samples and drain
  them from the task loop (`peek`/`consume` by count or time range); make
  timer-driven reception opt-in.

liblsl-Matlab build/API quirks, the TittaLSL evaluation, and the LSLManager API
and Titta-compatible 37-channel gaze layout are in
`references/labstreaminglayer.md`.

## Rigid-body physics demos

A dyntest-style playground (many bodies, static obstacles, keyboard control of
the material) is not a stimulus-animator job. `addBody` only records a body,
`setup(world,sM)` builds the dyn4j world, and `step(world,1,true)` advances one
fixed `timeDelta`. The recipe — body setup order, non-square obstacles from
images, waking bodies before setting velocity, frame-rate-independent impulses
and which properties can be changed live — is in
`references/animation-manager-physics.md`. Before shipping a many-body scene,
check it against `references/performance-budget.md`: the dyn4j step is almost
never the hot spot; `updateXY()` per body (~75 us), per-element property
assignment on handles and per-line `Screen('DrawText')` (~2.3 ms) are.

## Core protocol state files

When the deliverable is a `CoreProtocols` `.m` state machine plus its `.mat`
protocol rather than a class, use `opticka-core-protocols`. The class-level
traps that matter there: never name the animation manager `aM` (that is the
`runExperiment` audioManager), never move a fixation window per frame with
`updateFixationValues()`, and keep local helper functions out of state files
because `runDeployed()` does not load them.

## Verify without a window

- Generate and inspect the numbers first: `setup(obj,struct('fps',60,'ppd',40))`,
  then assert extents, arc length, loop closure and monotonic timing with plain
  MATLAB. Geometry bugs show up here, before any PTB dependency.
- **Diff Code Analyzer output against `HEAD` to prove an edit is clean.**
  `git show HEAD:path/file.m > $TMPDIR/orig.m`, run `checkcode(...,'-struct')`
  on both copies, and compare the line/message pairs. An existing file arrives
  with `mustBeInRange` suggestions and dead `%#ok` suppressions, so only the
  diff tells you whether you added a warning. Under `matlab -batch` with no
  display the first output is a `startup.m` `Screen('Preference', …)` error;
  it is non-fatal — judge the run by your own printed output.
- To exercise a stimulus's `animate`/`updateXY` path headlessly, inject a
  constructed `screenManager` and the runtime dynamic properties — recipe in
  `references/stimulus-animator-contract.md`.
- If MATLAB cannot render figures in the current session, `writematrix` the
  generated arrays and plot them with matplotlib; inspect the image before
  claiming the geometry is right.
- Anything that calls `Screen('OpenWindow')` is `hardware`-tagged and is run on
  the rig, never assumed to pass in CI.
- **`Screen('GetImage')` defaults to the FRONT buffer — ask for `'backBuffer'`.**
  With no buffer name it reads the front buffer, which comes back uniformly
  zero on software GL (Xvfb + Mesa llvmpipe); after a `Flip()` the back buffer
  already holds the *previous* frame, so an unnamed `GetImage` looks broken
  when drawing is fine. Read in this order: draw → `sM.finishDrawing()` →
  `Screen('GetImage', win, [], 'backBuffer')` → `Flip()`. Confirm the presented
  frame independently with `import -window root shot.png` (ImageMagick) after
  the `Flip`. Measure against `ppd`: a `size`-degree object must be `size*ppd`
  px across, and a 2° ring at ppd 36 has a ~226 px perimeter and a 72 px bbox.
