# Standalone Opticka task script

Use this when the deliverable is a **script** that opens a `screenManager`, builds
stimuli directly and polls the keyboard — not a `CoreProtocols` state machine
(`opticka-core-protocols`) and not a `+cltasks` task (`cagelab-task-development`).
Typical: a custom alignment / psychophysics test, a rig check, a demo with a
result to return.

## Shape

```matlab
function [x, y, out] = MyTask(opts)
	arguments
		%> every tunable lives here, one comment each, so the user can edit
		%> parameters at the top of the file and call with no arguments
		opts.stereoMode (1,1) double = 4
		opts.bgColour  (1,3) double = [0.5 0.5 0.5]
		opts.stimColour (1,3) double = [0 0 0]   % black, or [1 1 1] white
		opts.keyFcn = []                        % override for testing
	end
	if isempty(opts.keyFcn); opts.keyFcn = @() KbCheck(-1); end
	sM = screenManager('screen', max(Screen('Screens')), ...
		'stereoMode', opts.stereoMode, 'backgroundColour', [opts.bgColour 1]);
	cleaner = onCleanup(@() cleanupTask(sM)); %#ok<NASGU>
	open(sM);
	...
end
```

- The user asks for **"parameters at the top of the function"**: an `arguments`
  block (or a defaults struct at the top) that they can edit in place, not
  constants scattered through the body. Document each one.
- A struct-based `arguments` block (`opts.foo`) accepts **both** call styles —
  `MyTask('foo',1)` and `MyTask(foo=1)` — and rejects unknown names with a clear
  message. The signature must declare the struct (`function MyTask(opts)`);
  pairing `opts.foo` entries with `varargin` in the signature is a parse error
  (*"Input arguments blocks and function line must contain the same input
  arguments"*).
- Return the primary quantity as the first outputs (`[x, y] = …`) plus a results
  struct with the full record, and print a one-block summary if `nargout == 0`.

## Screen and stimuli

1. `open(sM)`, then `setup(stim, sM)` per stimulus — `setup` needs the
   **screenManager**, never the stimulus.
2. `sM.ppd`, `sM.screenVals.ifi`, `sM.xCenter/yCenter` are only valid after
   `open`. Read them then; do not re-query PTB in the loop.
3. Degree-based positioning goes through `stim.updateXY(x, y, true)` — the third
   argument means "these are degrees", and it updates `mvRect` for rect stimuli.
   The angle/`speed` properties are for animators, not manual control.
4. Do not call `stim.update()` in the loop: `update` re-derives the position from
   the `xPosition`/`yPosition` *property*, discarding `updateXY` moves.

## Keyboard loop

```matlab
KbName('UnifyKeyNames');           % requires PsychDefaultSetup first;
                                   % KbName errors if PTB is not initialised
RestrictKeysForKbCheck([moveKeys shiftKeys acceptKey exitKey]);
ListenChar(-1); HideCursor; Priority(MaxPriority(sM.win));
```

- Poll `KbCheck` once per frame. It reports *state*, not events, so OS key
  repeat is a non-issue, but a press shorter than one frame is missed.
- **Bind EVERY code that carries a character, not one name per key.** After
  `UnifyKeyNames` the names for `< > { }` are platform- *and* layout-specific:
  macOS answers `'<'`, Linux/Windows answer the shifted pair `',<'` / `'.>'`,
  brackets are `'[{'` / `']}'`, some layouts add a dedicated ISO
  `'less'`/`'greater'`, and the unshifted names `'comma'`, `'period'`,
  `'bracketleft'` are remapped away on Linux so `KbName('comma')` throws.
  Resolve a list of aliases per character, keep every code that answers, and
  fire if any is freshly pressed. A single-name binding is silently dead: on a
  keymap that has a `less` keysym, `KbName('less')` returns the ISO key's code
  while a physical shift+comma sends the comma key's code. Add every resolved
  code to `RestrictKeysForKbCheck` or the presses never reach `KbCheck`.
  `KbName` can also answer with a **cell** for an ambiguous or prefix-matching
  name (e.g. `KbName('[{')` on some Linux keymaps), so a numeric test on the
  result dies with *Conversion to logical from cell is not possible*: flatten
  first (`if iscell(cc); cc = [cc{:}]; end`) before rejecting codes outside
  `1..256` or using them to index `keyCode`.
- Headless `KbName` warns and answers `1` for every name, so key resolution can
  only be trusted when run under a real `DISPLAY` (xvfb-run counts).
- Discrete press + held movement in one handler: on a fresh press (`prevKeys`
  edge) add one `stepSize`; while held past `holdDelay` add `holdSpeed * dt`.
- Use **measured** `dt = GetSecs() - lastTime`, clamped to `[0, 1]`; never a hard
  `1/60`. Under Xvfb the loop can run faster than the nominal refresh rate, and
  on a 165 Hz rig much faster still — a hardcoded frame time makes the same
  hold travel a different distance.
- Reset held timers when the key is up, and clamp the resulting position to a
  sane `maxOffset` so a stuck key cannot walk the stimulus off screen.

## Injectable key source — the end-to-end test hook

Make the poll a parameter (`opts.keyFcn`) instead of a hard `KbCheck` call. It
must return `[keyIsDown, secs, keyCode]` like `KbCheck`. A scripted handle then
drives the whole real task — window, drawing, movement, exit — with no human:

```matlab
function [down, secs, kc] = keys()      % nested, keeps a frame counter
	frame = frame + 1;
	kc = false(1,256);
	if frame >= 60 && frame <= 180; kc(KbName('RightArrow')) = true; end
	if frame >= 280; kc(KbName('ESCAPE')) = true; end
	down = any(kc); secs = GetSecs();
end
```

The same hook can call `system('import -window root shot.png')` on a chosen
frame to grab a live screenshot from inside the running task, so the visual
state mid-trial is verified rather than inferred. Assert the returned offset is
in the expected band (step count × `stepSize`, plus `holdSpeed` × time past
`holdDelay`) — exact equality is not meaningful because `dt` is measured.

- **Press, then release.** The instruction screen consumes key state until a
  press AND its release, so a handle that returns `down = frame >= N` (fine for
  the exit case) deadlocks there forever. Drive presses as windows:
  `down = (frame >= a && frame <= b)`.
- **A two-frame press is exactly one discrete step.** Fresh press → one
  `stepSize`; the following frames are still inside `holdDelay` and step by 0;
  release resets the timer. To exercise hold-to-move, press for more frames
  than `holdDelay / ifi` (~25 frames at 60 Hz).
- **Size key slots from the press length, never hardcode them.** For a sequence
  of injected keys use `slotPeriod = pressFrames + gap`,
  `key = keys{1 + floor((n-1)/slotPeriod)}`,
  `press = mod(n-1,slotPeriod) < pressFrames`. A slot shorter than
  `pressFrames` silently truncates every hold, and the run then "proves" that
  continuous movement is broken while the task is fine.
- **Share the input block across presentation modes.** When a task presents two
  things (e.g. a cross in align mode, gratings in grating mode), keep one
  arrow/shift/`holdDelay` handler and branch only where the movement is applied.
  Duplicating the handler per mode makes `stepSize`/`holdSpeed`/fine control
  drift apart.
- `showInstructions = false` for the driver: the instruction screen's own
  polling consumes frame numbers and shifts every later slot.
- **Validate the real `KbCheck` path as well, with `xdotool keydown`/`keyup`.**
  A scripted `keyFcn` bypasses `KbName`, `RestrictKeysForKbCheck` and `KbCheck`
  entirely, so it passes while a real key is dead. Under Xvfb inject at the X
  server level: `xdotool keydown braceleft; sleep 0.12; xdotool keyup
  braceleft`, launched from `system('(sleep 8; …) &')` so MATLAB is already
  inside the loop when the events land. Hold the key — plain `xdotool key`
  presses and releases inside one frame interval and `KbCheck`, being state
  rather than events, misses it, which reads as a broken binding. Cross-check
  what a keysym actually produces with a probe that prints
  `KbName(find(kc))` per fresh press before trusting the assertion.

## Live adjustment while the task runs

Letting the experimenter change a parameter mid-run (`<`/`>` contrast,
`{`/`}` background luminance) is a little state, not a new mode:

1. Add `contrastStep`/`bgStep` to the `arguments` block and clamp the result to
   `[0 1]`.
2. Keep one running scalar initialised from what is *actually* applied —
   `stim.contrastOut`, not `opts.gratingContrast`, because a pass-through
   name-value cell may have overridden it. Use `NaN` for a parameter that has
   no meaning in the current mode.
3. Stimuli change through their `*Out` twin (see the cache rule in `SKILL.md`);
   the background is `sM.backgroundColour = [v v v]`, which `drawBackground()`
   re-reads every frame.
4. Step on a **fresh press only** (`keyCode(k) && ~prevKeys(k)`) and place that
   handler BEFORE the line that assigns `prevKeys = keyCode`; afterwards the
   edge is gone and the key reads as held forever.
5. Write the new value back into `opts` so `out.parameters` and the closing
   summary print the truth, and append `[time value…]` to an adjustment log so
   the analysis knows what was displayed.

## Cleanup

```matlab
function cleanupTask(sM)
	try Priority(0); end
	try ListenChar(0); end
	try ShowCursor; end
	try RestrictKeysForKbCheck([]); end
	try if isa(sM,'screenManager') && sM.isOpen; close(sM); end; end
end
```

Register it with `onCleanup` immediately after constructing `sM` so an error
mid-setup still restores the display. Guard the `close` with `isOpen` so an
explicit `close(sM)` before returning does not collide with the cleanup path.

## Returning numbers

Opticka/PTB screen coordinates are **+X right, +Y down**. State the convention
in the help text and in the summary line, and keep the sign consistency in the
results struct (`offsetY` down-positive) rather than silently negating.

## Running it headlessly

- Write the commands to a `.m` file and call
  `matlab -batch "run('/abs/path/script.m')"`. A multi-line command string in
  `-batch` is rejected (*"No MATLAB command specified"*).
- Call the MATLAB binary by absolute path (`/usr/local/MATLAB/R2026b/bin/matlab
  -batch "..."`): `matlab` is often not on `PATH` in a non-login shell.
- **Check the `Screen` binary before trusting Xvfb.** Stock PTB `Screen`
  segfaults on Mesa llvmpipe inside `PsychOSSetVBLSyncLevel` (it queries a
  GLX swap-interval slot that only software drivers leave NULL). Compare
  `sha256sum <ptb>/PsychBasic/Screen.mexa64` with the repo's
  `ci/ptb/Screen.mexa64.sha256`: a match means the software-rasteriser fix is
  already installed and windows open under Xvfb; no match means expect the
  whole MATLAB process to die on the first `OpenWindow`.
- Put the window under `xvfb-run -a -s "-screen 0 1024x768x24"` (or a private
  `Xvfb :99` + `export DISPLAY=:99`) and use `windowed [0 0 800 600]` +
  `disableSyncTests true`.
- **Start a private `Xvfb` as its own long-lived background process**, e.g.
  `Xvfb :99 -screen 0 1280x1024x24 -nolisten tcp` in its own terminal job. A
  `(Xvfb :99 &)` inside a compound command dies with that command; MATLAB then
  fails on the *first* `Screen` call (`PsychError_system`, `InitCGDisplayIDList`)
  and the error surfaces later as a confusing failure inside
  `screenManager.updateFontValues`. Health-check `DISPLAY=:99 xdpyinfo` before
  launching — one second against a ~40 s MATLAB start.
- **Name the buffer: `Screen('GetImage', win, [], 'backBuffer')`.** The default
  is the front buffer, which reads back all zeros on software GL (Xvfb +
  llvmpipe), and after a `Flip()` the back buffer already holds the previous
  frame — so an unnamed `GetImage` looks broken when the drawing is fine. Read
  draw → `sM.finishDrawing()` → `GetImage(...,'backBuffer')` → `Flip()`. For an
  independent check of what was actually presented, `import -window root
  shot.png` after the `Flip`. Assert against `ppd`: a patch centroid must shift
  by `degrees × ppd` px (±1 px quantisation), a `t` px frame on a `w×h` viewport
  has `2wh·t − 4t²` coloured px, and a `size`-degree disc is `size × ppd` px
  across.
- Do not assert on the 4th output of `flip()` under Xvfb — the missed-frame
  count can come back negative. Log it; assert on frames and duration.
- Analyse the PNGs with the pixi python (`~/.pixi/bin/python3`, has numpy/PIL),
  not the agent's sandbox interpreter, which often has neither.
