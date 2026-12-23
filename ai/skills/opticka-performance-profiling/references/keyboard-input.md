# Keyboard input: `KbCheck` vs `KbQueue` in Opticka

Evaluation of replacing the polled `KbCheck` path behind `optickaCore.getKeys` /
`runExperiment.checkKeys` with a `KbQueue`. **Verdict: do not switch on cost grounds.**
The numbers are real but second-order; two hard blockers sit on top of them.

## Surface to audit

| call site | role |
|---|---|
| `optickaCore.getKeys(device)` (`core/optickaCore.m`) | `KbCheck` + `persistent oldKeys` bounce suppression -> `[pressed,name,keys,shift]` |
| `runExperiment.checkKeys` | **every frame** of `runTask`; quit/pause/control-table keys; calls `FlushEvents()` on the pause path |
| `runMOC` main loop | every frame; "press any key to quit" |
| warm-up loops in `runMOC`/`runTask` | once per run, to discard stale presses |
| `rfMapper` | per-frame, plus four `FlushEvents('keyDown')` calls |
| `screenManager` close | `KbReleaseWait; while ~KbCheck()` |

## Measured cost

| call | cost |
|---|---:|
| `KbCheck()` | 59.1 - 61.2 us |
| `KbQueueCheck()` | **14.5 - 14.7 us** (4.1x) |
| `optickaCore.getKeys` full, current path | 70.6 us |
| `KbQueueCreate`+`Start`+`Stop`+`Release` | 0.76 - 0.87 ms, **once per run** |

Saving ~45 us/frame is **0.35 % of budget at 60 Hz, 0.71 % at 120 Hz, 1.18 % at 200 Hz**.
For scale: one dynamic `*Out` property read is ~11 us and the 11-stimulus MOC `draw()` is
~1 135 us/frame. Keyboard polling is an order of magnitude below the real levers; it only
matters on a high-refresh display or after everything else is cut.

## Blocker 1 - PTB mutual exclusion (fatal as-is, verified)

```
KbQueueCreate: Keyboard queue for device NaN already in use by GetChar() et al.
Use of GetChar/CharAvail/FlushEvents and keyboard queues is mutually exclusive!
```

Once anything calls `GetChar`/`CharAvail`/`FlushEvents`, `KbQueueCreate` fails **for the rest
of the session**. Opticka calls `FlushEvents()` in `checkKeys` (pause) and four times in
`rfMapper`. A switch therefore requires replacing every `FlushEvents` with `KbQueueFlush` (or
removing it) - five call sites, two of them on pause/error paths that almost never run, which
is exactly where a latent break hides.

## Blocker 2 - the queue may not bind to any device

On Linux/X11 with XTEST-injected keys: `GetKeyboardIndices` returned
`[3 4 7 9 10 11 12 13]` with **empty names**, `KbQueueCreate([])` + `Start` + `Flush` then
reported `pending=0, firstPress=0, lastPress=0` (no events at all), and `KbQueueCreate(3)`
failed at `KbQueueStart` with *"non-existent keyboard queue for deviceIndex 12"*.

Under identical injection the polled `KbCheck` path **did** see the keys (8/8), because
`KbCheck` reads `XQueryKeymap` (server key state) while the queue uses a different event
transport. So the display and the injection were fine - the queue binding was unusable.
**Validate queue binding on the rig that will run the experiment, with physical key presses,
before writing any code that depends on it.**

## What a queue would actually buy

Not speed: a queue cannot miss a press that starts *and ends* between two polls, which
`KbCheck` at 60 Hz can in principle do. That is a data-integrity argument, and it is the only
one worth the audit. It cannot be settled with synthetic events alone.

## If it is pursued

1. `optickaCore.initKeys(dev)` - `KbQueueCreate` + `KbQueueStart` + `KbQueueFlush`, called
after `ListenChar(-1)` in `runTask` and `runMOC`.
2. In `getKeys`, preserve the current bounce semantics:
   `keys = firstPress > 0 & ~prevDown;  prevDown = lastPress > lastRelease;`
3. `KbQueueStop` + `KbQueueRelease` in **every** cleanup path, including errors - a leaked
   queue poisons the next run with the same "already in use" error.
4. Replace all `FlushEvents` with `KbQueueFlush` (audit the five sites above).
5. Keep `KbCheck` as an automatic fallback behind a `useKbQueue` flag (default off) until it
   is validated on real hardware. Do not ship the queue path default-on while it is untested.

## Measuring it correctly

- **Inject keys asynchronously.** `system('xdotool keydown a; sleep 0.02; keyup a')` returns only
  after the key is released, so polling afterwards sees nothing and *both* methods report zero.
  Fire the injector in the background (`system('bash -c "for i in ...; do xdotool ...; done" &')`)
  and poll concurrently at the real frame rate.
- **Run the queue test before any `FlushEvents`/`GetChar` in the same MATLAB session**, otherwise
  `KbQueueCreate` fails for reasons unrelated to what you are testing. Separate processes are
  safest when comparing the two paths.
- Count detected presses with a down-edge test, not by summing `firstPress`, which stays
  populated after release.
