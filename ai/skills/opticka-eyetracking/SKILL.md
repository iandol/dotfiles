---
name: opticka-eyetracking
description: Use when editing Opticka eyetrackers or EDF analysis.
version: 1.0.0
author: Hermes Agent
license: MIT
platforms: [linux, macos, windows]
environments: [matlab]
metadata:
  hermes:
    tags: [matlab, opticka, eyelink, eyetracking, edf]
    related_skills: [opticka-class-development, matlab-tests-opticka]
---

# Opticka eye tracking

Work on the eyetracker stack — `eyetrackerCore` and its subclasses
(`eyelinkManager`, `tobiiManager`, `iRecManager`, `pupilCoreManager`) and the
EDF analysis classes (`eyelinkAnalysis`, `analysisCore`). This skill carries
the eye-selection semantics and EDF parsing traps; for classdef mechanics use
`opticka-class-development`, for test scaffolding `matlab-tests-opticka`.

## When to use

- Adding or changing eye selection (left / right / binocular) anywhere in the
  tracker stack
- Parsing EDF data, per-eye trials, fixations, saccades or microsaccades
- Any code that indexes `FSAMPLE.gx/gy/pa` or reads `FEVENT.eye`
- Recording-mode setup (`active_eye`, `binocular_enabled`) or calibration

## Procedure

1. **Read `eyetrackerCore` first.** `x`/`y`/`pupil`, `eyeUsed`, `fixation`,
   `isFixated` and the sample template are shared by every manager. Extend the
   base class once; do not fork per-manager eye handling. New base properties
   are inherited by `tobiiManager`, `iRecManager` and `pupilCoreManager` — grep
   those files for the name before adding it (a clashing property definition
   stops the subclass loading) and remember all four build their samples from
   `sampleTemplate`, so a template change reaches every manager at once.
2. **Use the three static IDs everywhere.** `LEFT_EYE = 0`, `RIGHT_EYE = 1`,
   `BINOCULAR = 2` — declare them as class constants in the manager/analysis
   class and index per-eye arrays as `eye + 1`. Never write bare `1`/`2`/`3`.
3. **Configure the recording mode before `Eyelink('Openfile')`**, so the block
   header records the right eye(s); re-apply it in `trackerSetup` (calibration
   and recording can run in separate tracker sessions).
4. **Write the eye mode into the EDF** as `EYE_USED <0|1|2> <NAME>` right after
   the preamble text (the C templates in the Programmer's Guide do the same).
   Offline analysis then reads intent instead of guessing from missing data.
5. **Resolve request vs. availability, don't coerce.** `Eyelink('EyeAvailable')`
   reports what the tracker provides; store it (e.g. `eyeAvailable`) and
   intersect: BINOCULAR requested but one eye recorded → analyse that eye;
   LEFT requested but only RIGHT recorded → fall back to RIGHT with a warning.
6. **For EDF work, detect the recording's eyes before parsing** — mirror the
   same resolution from `RECORDINGS.eye`, with a missing-data fallback over the
   whole `FSAMPLE.gx` trace, and demultiplex events on `FEVENT.eye`.
7. **Test against synthetic `edfmex`-shaped structs**, not binary fixtures
   (recipe and field lists in `references/eyelink-binocular.md`). Inject them
   with `eyelinkAnalysis.setRaw()`, which also runs eye detection; use
   `parseSimple` for CI-safe tests (no NystromHolmqvist2010 dependency) and
   `parse` only where microsaccade/full-saccade output is asserted.
8. **Run the suite headless and judge it by the log, not the console.**
   `xvfb-run -a -s "-screen 0 1024x768x24" matlab -batch "addOptickaToPath;
   addpath('tests'); runOptickaTests('excludeTag','hardware')"` —
   `runOptickaTests` takes no output arguments (it throws on failure and prints
   `ALL TESTS PASSED (N passed, M skipped)`), so use `runtests` when you need a
   `TestResult` array. Redirect to a file, check the exit code, and read the
   de-backspaced log back with `read_file`/`search_files`; shortening the
   output first hides the summary and masks failure. Commands in
   `references/eyelink-binocular.md`.

## Always-on rules and pitfalls

- **`LEFT_EYE`/`RIGHT_EYE`/`BINOCULAR` are 0-BASED indices into the per-eye
  arrays.** `fs.gx[eye]` in C is `sample.gx(eye+1)` in MATLAB; the old code did
  `gx(eyeUsed+1)` AND forced `BINOCULAR → LEFT_EYE` precisely because
  `BINOCULAR` (2) would have indexed row 3. Handle the three values explicitly
  instead of clamping to one eye.
- **`RECORDINGS.eye` is a different encoding — 1 = LEFT, 2 = RIGHT, 3 = BOTH**
  (from `edf_data.h`). Feeding it into code that expects eye IDs makes BOTH look
  like "binocular ID 3".
- **Binocular EDFs contain one fixation/saccade/blink event PER EYE.**
  `ENDFIX`/`ENDSACC` carry `evt.eye`; without demultiplexing, left and right
  events interleave into one list and every saccade count, first-saccade time
  and fixation position is silently wrong. Store per-eye lists and pick a
  documented primary eye for the back-compatible summary fields.
- **Binocular is not `active_eye = BINOCULAR`.** The current Programmer's Guide
  uses `active_eye = LEFT|RIGHT` for monocular and
  `binocular_enabled = YES|NO` for binocular. Some firmware rejects
  `binocular_enabled` — check the return code of `Eyelink('Command', ...)` and
  fall back to `active_eye = BINOCULAR` only then.
- **Never infer the recorded eye from a single sample column.** Testing
  `gx(:,100) == -32768` misreads the eye whenever the subject blinks at that
  column. Use `RECORDINGS.eye`, or the fraction of `MISSING_DATA` across the
  whole trace.
- **`edfmex` always returns a 2×N `FSAMPLE`**, even for monocular files: the
  non-recorded eye is `-32768` (`MISSING_DATA`) throughout. Both rows are
  always safe to index.
- **Mask `MISSING_DATA` before any arithmetic.** `sqrt(-32768)` in pupil
  conversion returns complex, and the −32768→0 jump generates a huge velocity
  spike that `microsacc`/`vecvel` report as a saccade at every blink. Mask only
  values `> 0` for pupil conversion; interpolate or drop missing gaze before
  velocity estimation.
- **The binocular microsaccade path already exists but was never wired up.**
  `microsacc` (7-column), `binsacc` (pairs L/R events) and `saccpar` (pools to
  9 columns: onset, offset, duration, delay, peak velocity, distance, angle1,
  amplitude, angle2) live inside `eyelinkAnalysis`; the binocular `switch`
  branch fed them all-NaN coordinates. The two outputs have different column
  layouts — convert with separate helpers, do not reuse the monocular struct
  mapping.
- **New per-trial fields must be added to `trialsTemplate`.** `parseEvents`
  builds every trial via `cell2struct` from that list; a field that exists on
  only some trials makes `me.trials(i) = thisTrial` throw *"subscripted
  assignment between dissimilar structures"*.
- **Check a candidate EDF's eye mode before trusting its name.** `edf2asc -y
  file.edf` then `grep '^START' file.asc` prints `LEFT`/`RIGHT`/`BOTH` per block,
  and `edfmex`'s `RECORDINGS.eye` gives 1/2/3. The `~/Downloads/Liurui`
  recordings labelled as binocular are all **monocular LEFT** (every `START …
  LEFT SAMPLES EVENTS`) and the five copies are byte-identical (same md5). A
  real monocular-LEFT fixture is bundled at
  `tests/fixtures/eyelink/monocularLeft500hz.edf`, and a real **binocular** one
  at `tests/fixtures/eyelink/binocular500hz.edf` (`RECORDINGS.eye = 3`, events
  split 416/114 between the eyes, `EYE_USED 2 BINOCULAR` written by the
  manager). Use those before hand-rolling synthetic structs.
- **Gaze the tracker never acquired is not always `MISSING_DATA`.** Some EDFs
  return **~1e8** for `FSAMPLE.gx/gy` (both eyes, pupil 0) where `edf2asc`
  prints `.`; only −32768 was masked, so those samples reached the analysis as
  ~10⁸ pixel coordinates and produced nonsense means, SDs and velocities (and
  silently zero microsaccades). `eyelinkAnalysis.load` now maps anything beyond
  `NO_DATA_LIMIT` (1e7) onto `MISSING_DATA` in `normaliseSentinels`, which runs
  before eye detection; `cleanTrace` then interpolates them before `vecvel`.
  Any new loader that reads `FSAMPLE` directly must do the same.
- **CI has no EyeLink SDK, so `edfmex` cannot load there.** The mex links the
  unversioned `libedfapi.so` (`objdump -p eyetracker/edfmex.mexa64 | grep
  NEEDED`); without it MATLAB raises `MATLAB:mex:ErrInvalidMEXFile` and every
  real-EDF test dies. SR Research publish the library in a **public** apt repo
  (`https://apt.sr-research.com`, suite `release_2026`, key
  `SRResearch_key.gpg`, package `eyelink-edfapi`); the GitHub workflow installs
  it, so the EDF tests run there for real. Two traps: the package declares
  `Depends: libgcc1`, the pre-gcc-10 name modern Ubuntu no longer ships, so a
  plain `apt-get install` cannot resolve it — use `apt-get download
  eyelink-edfapi` then `dpkg -i --force-depends`; and the .sources file must be
  named `*.sources` (deb822) or apt parses it as a one-line list. The shipped
  `libedfapi.so` is byte-identical to the SDK build the mex is linked against.
  Tests that read a real EDF start with `assumeTrue(testCase,
  edfmexLoadable(), …)` so developer machines without the library skip instead
  of failing; the probe calls the mex once and treats only load-time errors as
  "missing".
- **A failed mex load invalidates MATLAB's class cache mid-suite.** The next
  test class is then re-read from disk, so if `tests/` is not on the path the
  runner reports `Unrecognized function or variable 'SomeTest'` and aborts — a
  symptom that looks like a missing file, not a path problem.
  `addOptickaToPath` (called from every test class's setup) used to strip
  `tests/`; it now restores it when the runner had added it. When you see that
  error, find the *first* error in the log, not the last.
- **`edfmex` aborts MATLAB on long paths — fixed by rebuilding the mex.** The
  upstream source copied the name into `char FileName[200]` and told
  `mxGetString` the buffer was as long as the input, so ~100+ character paths
  hit the stack canary and killed the process (no exception, no catch). The
  rebuilt `eyetracker/edfmex.mexa64` sizes the buffer to the input; the patched
  source and `buildEdfmex.m` live in `~/Code/edfmex/source` (a clone of
  UT-VisionMotionDecision/edfmex). Rebuilding needs four fixes beyond the buffer:
  a Linux branch in `makeHeader.m`; the real `libedfapi.so` path **plus a
  `loadlibrary` alias** (without one the library registers as `libedfapi` and
  `calllib('edfapi',…)` fails with *Library was not found*); a
  **comment-stripped** copy of `edf_data.h`, because the generator's regexes turn
  quotes in the 5.1.607 doxygen comments into fields like `coordinate` that do
  not exist; and dropping the generated `mxFEVENTappend()+mxIOEVENTappend()` for
  IO events, or the rebuild silently gains ~100 button/input records in `FEVENT`.
  `makeHeader.m` closes its functions implicitly — adding a helper with a
  trailing `end` makes MATLAB reject the whole file. Verify a rebuild against a
  known file: same `FSAMPLE`, same 888 `FEVENT` with identical type histogram,
  same `RECORDINGS` — only `hdata` may differ. `load` still routes names over 90
  chars through a short symlink, so the unpatched macOS/Windows binaries cannot
  crash MATLAB.
- **`edfmex`'s arguments are `(file, startRec, endRec, loadSample, loadEvent,
  consistencyCheck)`.** `edfmex(f,1,0)` means *records 1..end*, not
  "samples on, events off"; passing flag-like values there silently loads
  everything (or errors with `Index exceeds array bounds` when a struct is
  skipped but still indexed).
- **`eyelinkAnalysis.raw` is read-only, so tests cannot assign it.** Keep an
  injection method (`setRaw(raw)`) that stores the struct, resets `isParsed`
  and runs eye detection; tests then call `parseSimple`/`parse` on it. A
  synthetic `FEVENT` must include a `time` field (edfmex always emits one) or
  `parseEvents` errors on `evt.time`.
- **Grow synthetic event arrays through a cell.** `ev = struct([]);
  ev(k) = mkEvent(...)` fails with *"subscripted assignment between dissimilar
  structures"*; use `ev{end+1} = ...` and `raw.FEVENT = [ev{:}]` so every event
  is built by the same constructor and field order matches.
- **`parse()` needs the NystromHolmqvist2010 toolbox** (`assert` on
  `runNH2010Classification.m`); `parseSimple` covers event/sample parsing and
  is the right entry point for CI tests.
- **Constructing `eyelinkManager` needs a display** (`EyelinkInitDefaults` →
  `GrayIndex`), so run those tests under `xvfb-run`, as the CI workflow does.
- **`sampleTemplate` is `GetAccess = ?optickaCore`.** Tests and scripts cannot
  read `eT.sampleTemplate` (*"No public property"*); assert on what `getSample`
  returns, or on `eA.raw.FSAMPLE`. New per-eye fields belong in the template so
  every manager keeps returning one sample shape.
- **After a per-eye refactor, smoke-test the presentation entry points too.**
  `plotRaw`, `plot`, `parseROI` and `parseTOI` are separate code paths with
  their own per-eye indexing — run each on a synthetic binocular instance
  (figures need a display) before declaring the upgrade done; parsing can pass
  while plotting still references a stale single-eye variable.
- **Private static helpers are invisible outside the class.** A
  `methods (Static, Access = private)` fixture builder cannot be called from a
  debug script (*"Unable to resolve the name"*), which stalls debugging — make
  synthetic-data builders public static methods or local functions.
- **Docs are installed locally**: `/usr/share/EyeLink/Docs/EyeLinkProgrammersGuide-html`
  (grep the HTML — it converts to text cleanly), the PDF beside it, and
  `/usr/include/EyeLink/edf_data.h` / `eyelink.h` for `LEFT_EYE`, `MISSING_DATA`
  and the exact struct fields. Check them before trusting memory about SR
  constants.

## Depth

- `references/eyelink-binocular.md` — encoding table, `edfmex` struct fields,
  the code-site checklist for the monocular→binocular upgrade, the microsaccade
  layouts, and a synthetic-fixture recipe for tests.
