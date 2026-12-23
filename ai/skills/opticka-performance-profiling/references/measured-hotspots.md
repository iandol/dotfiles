# Measured hotspots — Opticka at 60 Hz (MATLAB R2026b, PTB 3.0.22, Radeon WX 4100, 1920x1200)

Numbers from a windowed-screen microbenchmark (warm-up + N repeats, mean per call). Re-measure
on the target machine before quoting them, but the *ratios* are structural and transfer.

## Property access — the dominant cost

| read | cost | ratio |
|---|---:|---|
| declared `st.ppd` | 0.055 µs | 1x |
| declared `st.mvRect(1)` | 0.064 µs | 1x |
| declared `st.texture` | 0.058 µs | 1x |
| **dynamic `st.angleOut`** | **10.96 µs** | **x198** |
| **dynamic `st.colourOut`** | **11.61 µs** | **x210** |

Mechanism: each stimulus class loops `properties(me)` in `setup()` and calls
`addprop(me,[fn 'Out'])`, attaching `SetMethod` hooks for `size`, `xPosition`, `colour`,
`alpha`, etc. A `fixationCrossStimulus` ends up with **75 properties**. Dynamic property
lookup is a slow path in MATLAB; a declared property is a struct-field read.

Consequence: `draw()` spends most of its time resolving `angleOut`/`colourOut`/`alphaOut`/
`maskshader`, not in `Screen('DrawTexture')`. Reducing the *number* of dynamic reads per
frame is the only cheap lever; converting them to declared properties means re-implementing
the `SetMethod` event logic as `set.property` methods (they drive `computeColour`/`setupFlash`).

## Object-graph dispatch

| call | 2-stimulus set (behavioural demo) | 11-stimulus set (MOC demo) |
|---|---:|---:|
| `draw()` | 410 µs | 1 135 µs |
| `animate()` | 102 µs | 678 µs |
| `update()` | 1 221 µs | **62 753 µs** |

`update()` is ~5.7 ms per stimulus: `computePosition` -> `setRect` -> `Screen('Rect',texture)`
plus the dynamic reads. For an 11-stimulus set that is 3.7 frames at 60 Hz.

## Eye-tracker sample history

Append cost grows linearly because the history is concatenated every sample:

| history length | cost per append |
|---|---:|
| 1 000 | 5.2 µs |
| 5 000 | 7.2 µs |
| 20 000 | 21.7 µs |
| 60 000 | 88.9 µs |

Extrapolates to ~160 µs/frame at 30 min @ 60 Hz (108k samples) and ~640 µs/frame at 2 h.
This is the classic "runs clean, then starts dropping frames late in the session" bug.

Present in `eyetrackerCore.getMouseSample`, `iRecManager.getSample`, `tobiiManager` and
`pupilCoreManager`. On the dummy/mouse path there is an *extra* full copy
`xAllRaw = xAll` per frame that carries no information (there is no unsmoothed signal).

**Fix design (not yet landed):** preallocate `xBuf_/yBuf_/pBuf_` with `nBuf_`/`capBuf_`,
double the capacity in one realloc (`me.xBuf_(me.capBuf_+grow) = 0`), materialise
`xAll` from the buffers only in `close()`, `saveData()`, `trackerDrawEyePositions()` and the
validation paths. Turns O(n) per frame into O(1), and O(n^2) total copying into O(n).
Touches all four tracker managers and the saved-data format — validate before merging.
Do **not** replace `xAll` with a capacity-sized array: `length(xAll)` would then report
capacity and saved/plot data would include trailing zeros. Keep `nSamples`, expose
`recent(n)` for validation/drawing, and materialise `xAll` only at snapshot boundaries;
`behaviouralRecord` copies `eT.xAll`/`yAll`/`pupilAll` per trial, so feed it a snapshot too.
Batch multiple raw samples (`xy` columns) in one append, and update tests that assert
`length(xAll)` after each sample to use the count or a snapshot API. A short 60 Hz A/B was
flat; a long session or 120/200 Hz is needed to show the gain.

## State machine

| version | cost per tick |
|---|---:|
| reading `me.currentState.transitionFcn`, `strtok` every tick, `feval(cell{jj})` | 29.9 µs |
| caching the handle cells at state entry, `strtok` only when the name has whitespace, `wcn{jj}()` | **18.3 µs** |

Supporting dispatch costs: `fh()` 4.3 µs, `feval(fh)` 4.0 µs, `feval(cell{1})` **8.0 µs**,
`strtok(...)` **8.4 µs**.

### Per-tick floor (tick mode, no-op withinFcn, min of 8 × 25k updates)

Measured on a *quiet* desktop MATLAB (no PTB window open): `stateMachine.update()` is
**9.5–9.8 µs**, made of `me.clockFcn()` **4.3 µs** (2.9 `GetSecs` + 1.4 property-read/dispatch),
reading the non-empty `me.withinFcn_` cell **1.8 µs**, the anonymous call itself **1.1 µs**,
and ~2 µs of the remaining property reads/writes. Treat that as the floor — there is nothing
left worth changing without altering the public API.

Supporting numbers: declared/dynamic-free property read 0.05 µs, double property write 0.05 µs,
logical property write 0.09 µs. An **empty** cell property read is 0.5 µs, a cell holding an
anonymous handle is **1.8 µs**.

### Assigning a state struct to a local is the HSM killer

| idiom (per stack level) | cost |
|---|---:|
| `st = me.stateList(k); x = st.withinFcn;` | **7.5 µs** (5.0 copy + 2.5 field) |
| `x = me.stateList(k).withinFcn;` (chained) | 2.6 µs |
| cached cell per stack level, `x = stackW{k};` | **~0.1 µs** after one 1.8 µs read |

Same law for `me.currentState`: the full struct read is 5.0 µs, but the chained
`me.currentState.name` is **0.64 µs** — MATLAB skips the copy for chained access, so
`runExperiment`'s per-frame `sM.currentState.name` reads are already fine (0.9 µs with
`matches`); do not "optimise" them, and never assign `currentState` to a local in a frame loop.

All three classes now share one inherited cache — `stackWithinFcns`, `stackTransFcns`,
`stackLen` on `stateMachine` (protected), filled by `cacheStackFcns(stackIdx)` and cleared
by `clearStackFcns()`. A flat machine is just a one-element stack. Cost of that choice: the
nested cell read `me.stackWithinFcns{1}` is 1.8 µs vs 0.8 µs for a flat cell property, so the
flat machine's tick goes 9.6 → 10.2 µs (~6 %) in exchange for one cache name and no
subclass duplication — keep the naming unless a flat tick of 0.5 µs actually matters.

HSM dispatch before/after hoisting the per-level `withinFcn`/`transitionFcn` cells into
the stack cache (the design `stateMachineTree` already used):

| machine | before | after |
|---|---:|---:|
| flat `stateMachine` | 9.6 | 9.6 |
| `stateMachineHSM` flat (stack depth 1) | 23.7 | **11.1** |
| `stateMachineHSM` nested depth 3 | 48.9 | **14.0** |
| `stateMachineHSM` nested + transitionFcn polling | 55.1 | **18.9** |
| `stateMachineTree` flat + transitionFcn polling | 15.1 | **12.9** |
| `stateMachineTree` nested + transitionFcn polling | 18.7 | **16.5** |

`tests/stateMachineHSM.m` (Option 1) is the file that lags: it is a `tests/`-only reference
class used by `HSMOption1Test`/`HSMCompareTest`/`HSMBenchmarkTest`, so the win shows up in the
benchmark comparisons, not in the shipped `stateMachineTree`.

### The `strtok` guard must test for whitespace, not for a space

`strtok` on a short char is **3.65 µs**; `any(isspace(tname))` is 0.75 µs and
`any(tname == ' ')` is 0.27 µs. Use `any(isspace(tname))`: `any(tname == ' ')` is blind to
`\n` and `\t`, so a `transitionFcn` returning `sprintf('breakfix\n')` (or a padded *string*
return, which `isempty` and `==` both mishandle) silently never transitions — the machine
sits in the state until its timer expires. Verified: with the space-only guard all three
classes stayed in state `A` on a `'B\n'` return; with `any(isspace(...))` all 18 return-shape
cases (plain, `\n`, `\t`, leading space, `name  junk`, empty) transitioned correctly.

### Do not batch the log write under copy-on-write

A 10-field `me.log` entry write against `logSize = 1e4` arrays costs **11.7 µs** as the
current one-field-at-a-time assignment. Copying `me.log` to a local, editing and writing it
back costs **1 141 µs** — MATLAB must deep-copy all 15 field arrays on the write-back. The
per-field idiom is correct; leave it alone (and note `testCase` style batching advice does not
transfer to struct properties).

## Keyboard

| call | cost |
|---|---:|
| `KbCheck()` | 59–61 µs |
| `KbQueueCheck()` | **14.5 µs** (4.1x) |
| `optickaCore.getKeys` full, current path | 70.6 µs |
| `KbQueueCreate`+`Start`+`Stop`+`Release` | 0.76–0.87 ms, once per run |

Saving ~45 µs/frame is 0.35 % of a 60 Hz budget, 0.71 % at 120 Hz, 1.18 % at 200 Hz —
second-order next to the dynamic-property cost above, so it only matters on a high-refresh
display or once everything else is cut. Switching is additionally blocked by PTB's
keyboard-queue / `GetChar` mutual exclusion and by queue device binding; evidence, audit list
and the implementation shape are in `references/keyboard-input.md`.

## End-to-end reference runs

- MOC (`optickaTest.m`, 24 trials): **1 828 frames / 30.1 s (60.7 fps), 4 missed frames**,
  38/1 828 PTB missed deadlines.
- Behavioural (`optickaBehaviourTest.m`, 1 block / 3 trials): **1 243 frames / 21.27 s,
  1 242 state-machine ticks**, clean shutdown.

At 60 Hz both builds miss the same ~4 frames, so a dropped-frame A/B is not demonstrable on
a 60 Hz display with these stimulus counts. Use a 120/200 Hz display or a 150+ sprite stress
set (`metaStimulus.drawBatch` already targets that case).
