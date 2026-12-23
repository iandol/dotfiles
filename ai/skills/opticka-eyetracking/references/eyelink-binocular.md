# EyeLink eye selection and binocular analysis

Condensed from the EyeLink Programmer's Guide (2026 HTML edition) and
`edf_data.h`. Facts here are checked against the installed docs, not memory.

## Eye identifiers

| Constant | Value | Meaning |
|---|---|---|
| `LEFT_EYE` | 0 | left eye; index 0 of per-eye arrays |
| `RIGHT_EYE` | 1 | right eye; index 1 |
| `BINOCULAR` | 2 | both eyes available |

`Eyelink('EyeAvailable')` returns one of these, or −1 when no eye data is
available (before recording / after the block ends).

**Different encoding, same-looking field:** `RECORDINGS.eye` (EDF header) is
1 = LEFT, 2 = RIGHT, 3 = LEFT and RIGHT. It is NOT the eye ID.

`FSAMPLE` rows: MATLAB row 1 = left, row 2 = right; `MISSING_DATA` is −32768.

## What changes in a binocular EDF

1. `FSAMPLE.gx/gy/pa/hx/hy` are populated in both rows.
2. Every eye event is duplicated: one `STARTFIX`/`ENDFIX`, `STARTSACC`/`ENDSACC`
   and `STARTBLINK`/`ENDBLINK` per eye, each with `IEVENT.eye` = 0 or 1.
   Message/button events also carry an `eye` field but with 0, so only trust it
   on eye-event types.
3. `RECORDINGS.eye` = 3 for the block.
4. Sample rate halves if the tracker is rate-limited (e.g. 1000 Hz monocular →
   500 Hz binocular on EyeLink 1000); always read `RECORDINGS.sample_rate`
   rather than assuming.

## Checklist: making a monocular-only class binocular-safe

Grep for these patterns before editing; each one assumes one eye.

- `gx(eyeUsed)` / `gx(eyeUsed+1)` — add the `eye + 1` convention and a
  `BINOCULAR` branch.
- `if eyeUsed == BINOCULAR; eyeUsed = LEFT_EYE; end` — replace with
  resolve-against-`EyeAvailable`, keeping the requested value.
- `active_eye = LEFT/RIGHT` — pair with `binocular_enabled`.
- `gx(:,100) == -32768` eye sniffing — replace with `RECORDINGS.eye` plus a
  whole-trace missing-data fallback.
- Fixation/saccade recorders that append to a single list — split per eye and
  keep a primary list for backward compatibility.
- Pupil conversion loops over all rows — mask `<= 0` before `sqrt`.
- Microsaccade detection with an unused `switch eye_used` — wire all three
  branches.

## Sample-rate detail when resampling times

`parseEvents` nudges every second sample by +0.5 ms when `sampleRate == 2000`
to recover the true 0.5 ms grid. Keep that block in a single helper when
refactoring; duplicating it is how the two branches drift apart.

## Microsaccade outputs

| Function | Columns |
|---|---|
| `microsacc` (per eye) | onset, offset, vpeak, dx, dy, dX, dY |
| `binsacc` (pairs L/R) | 14 = 7 right-eye + 7 left-eye, plus `monol`/`monor` lists |
| `saccpar` (pooled) | onset, offset, duration, delay, vpeak, dist, angle1, ampl, angle2 |

`binsacc` marks an event binocular only when the left and right detections
overlap in time; otherwise the event lands in `monol`/`monor`. Duration and
delay from `saccpar` are in SAMPLES — divide by the sampling rate. Angles are
radians (`atan2`), convert before storing with the rest in degrees.

## Real EDF fixture for tests

`tests/fixtures/eyelink/monocularLeft500hz.edf` is a real EyeLink II recording
(500 Hz, 24 start/stop blocks, 26 395 samples, 888 events, 22 Opticka trials,
LEFT eye only, right-eye row all `MISSING_DATA`). It covers what synthetic
structs cannot: `edfmex` itself, `RECORDINGS` (48 entries, `eye` 1), and the
`resolveEye` fallback when `BINOCULAR` is requested from a one-eye file. Locate
it from a test with `fileparts(mfilename('fullpath'))` and a `which` fallback;
keep the name under 90 characters so `edfmex` never sees a long path (see the
long-path pitfall in SKILL.md). Provenance and contents are documented in
`tests/fixtures/eyelink/README.md`. No binocular EDF is bundled: none was
available and `asc2edf` is not shipped with the SDK, so a binocular file has to
come from a real recording (the `OPTICKA_EYELINK_EDF` hook).

## Synthetic EDF fixture for tests

`eyelinkAnalysis` only touches `me.raw.FSAMPLE`, `me.raw.FEVENT`,
`me.raw.RECORDINGS` and `me.raw.HEADER`, so a struct is a complete stand-in:

- `raw.FSAMPLE.time` — 1×N ms, `INT32`-like; `gx/gy/pa/hx/hy` — 2×N, second row
  either real values or all −32768 for a monocular file.
- `raw.FEVENT` — 1×M struct array with at least `time`, `type`, `sttime`,
  `entime`, `gstx/gsty`, `genx/geny`, `gavx/gavy`, `eye`, `message`,
  `codestring`. Build messages with `codestring = 'MESSAGEEVENT'` and
  `type = 24`, `DISPLAY_COORDS 0 0 1919 1079` before the first `TRIALID`, then
  `END_FIX`, `TRIAL_RESULT 1`.
- `raw.RECORDINGS` — struct array with `eye` (1/2/3), `state` (1 start),
  `sample_rate`.

Build the event list in a cell (`ev{end+1} = mkEvent(...)`, then
`raw.FEVENT = [ev{:}]`): growing a `struct([])` with `ev(k) = ...` raises
"subscripted assignment between dissimilar structures". Each trial needs its own
`STARTSAMPLES` … `ENDSAMPLES` pair or `fillSampleData` gets an empty sample
index (the fallback at `TRIAL_RESULT` needs `startsampletime`).

Inject with `eA.setRaw(raw)` (runs eye detection); then `eA.parseSimple` for
event/sample assertions (`parse` asserts the NystromHolmqvist2010 toolbox).

Assertions that catch the real bugs: both eyes' `gx/gxL/gxR` populated;
`fixationsL`/`fixationsR` counts match the synthetic events (not double the
count in `fixations`); `eyeUsedResolved == BINOCULAR`; a right-eye-only file
degrades to `RIGHT_EYE`; `normaliseEye('both') == 2` and `normaliseEye(3)`
warns rather than silently meaning something.

## Running the tests from an agent session

```bash
# anything touching PTB, screenManager or an eyetracker needs a display
xvfb-run -a -s "-screen 0 1024x768x24" matlab -batch \
  "addOptickaToPath; addpath('tests'); runOptickaTests('excludeTag','hardware');"
```

`runOptickaTests` returns nothing — `r = runOptickaTests(...)` aborts with
"Too many output arguments", it throws if any test fails, and otherwise prints
`===== ALL TESTS PASSED (N passed, M skipped) =====`. Use
`runtests('tests/Foo.m')` or `runtests({'tests/A.m','tests/B.m'})` when you
need a `TestResult` array to inspect.

Capture the log: MATLAB progress bars emit backspaces, and a pipeline's exit
status is the last command's, so `matlab -batch ... | tail` turns a failed run
into a quiet success.

```bash
matlab -batch "..." > "$SCRATCH/ci.log" 2>&1; echo "exit=$?"
tr -d '\b' < "$SCRATCH/ci.log" | grep -a -E "ALL TESTS PASSED|tests failed|FAIL |Failure Summary"
```

`matlab -batch` also runs `startup.m`, so PTB lines such as "Couldn't open
default X11 display connection" at the top of the log are noise, not a test
failure.

## Is a failure mine or pre-existing?

Back up, stash only your own files, re-run the failing suite, then restore and
re-run your own suite to prove the restore:

```bash
git diff > "$SCRATCH/wip.patch"
git stash push -m wip -- <changed files>
# run the failing suite
matlab -batch "..."
git stash pop
# re-run your suite
```

A failure that reproduces on the stashed tree is environmental (a stale `jenv`
JDK path, a flaky C++/HTTP layer) — report it with the exact message instead of
"fixing" it in your branch.
