---
name: matlab-tests-opticka
description: Opticka's MATLAB test suite conventions, trace tests, setter-validation gotchas and CI guards; framework mechanics live in matlab-write-tests.
version: 2.0.0
platforms: [linux, macos, windows]
environments: [matlab, ci]
metadata:
  hermes:
    tags: [matlab, unit-testing, opticka, ci, github-actions]
    related_skills: [matlab-write-tests, matlab-run-tests, matlab-write-performance-tests, opticka-class-development]
---

# Opticka MATLAB tests

The project layer for Opticka's `tests/` suite: how tests are laid out here, the
trace and setter-validation patterns that only make sense against Opticka
classes, and the CI guards for a Psychtoolbox codebase. Framework mechanics are
deliberately not repeated — use the MathWorks skills for those.

## Which skill to use

| Task | Skill |
| --- | --- |
| Write/structure a test class, parameters, fixtures, qualification levels, baselines, App Designer tests | `matlab-write-tests` |
| Run suites, coverage, `buildfile.m`, CI templates | `matlab-run-tests` |
| Performance tests (`matlab.perftest`, `TestCase.performance`) | `matlab-write-performance-tests` |
| Opticka layout, `addOptickaToPath`, trace-based tests, setter-validation error IDs, hardware/CI guards, matlab-actions workflow | this skill |

Read the MathWorks skill first when the question is "how does matlab.unittest
work"; read this one when the question is "how do we test Opticka".

## Skeleton (Opticka flavour)

```matlab
classdef HSMOption1Test < matlab.unittest.TestCase

	properties
		%> shared state visible to test methods and anonymous fcn handles
		traceStore cell = {}
	end

	methods (TestClassSetup)
		function setupPath(testCase)
			addOptickaToPath;          %> runs once, before all tests in the class
		end
	end

	methods (TestMethodSetup)
		function resetState(testCase)
			testCase.traceStore = {};  %> runs before EACH test method
		end
	end

	methods (Test)
		function testSomething(testCase)
			verifyEqual(testCase, actual, expected, 'message');
		end
	end

	methods (Access = private)
		function appendTrace(testCase, s)
			testCase.traceStore{end+1} = s;
		end
	end
end
```

Qualification levels (`verify*` vs `fatalAssert*`) and the full set of
`verify*` functions are in `matlab-write-tests`.

## Trace-based testing (state machines, callbacks)

When the code under test calls anonymous function handles, record execution
order in a `traceStore` property:

```matlab
entryFcn = { @() testCase.appendTrace('enter A') };
exitFcn  = { @() testCase.appendTrace('exit A')  };
% ... build the state machine, run it ...
verifyEqual(testCase, testCase.traceStore, {'enter A','exit A'}, ...
	'execution order mismatch');
```

**Critical**: the anonymous functions must call `testCase.appendTrace(...)`,
never a local `logTrace` function — anonymous closures capture by value, so the
handle-class `testCase` is what actually accumulates state.

## Testing invalid property assignments

You cannot write `@() (obj.prop = val)` — invalid MATLAB syntax. Define one
helper after the classdef `end`:

```matlab
function setProp(obj, prop, value)
	%> Trigger a property setter for testing validation errors
	obj.(prop) = value;
end
```

```matlab
function testDistanceInvalid(testCase)
	obj = someClass('verbose', false);
	verifyError(testCase, @() setProp(obj, 'distance', 0), '', 'distance=0 should error');
end
```

### Error identifiers to expect

| Source | Example | Error ID |
| --- | --- | --- |
| `assert(cond)` (no message) | `assert(x > 0)` | `'MATLAB:assertion:failed'` |
| `assert(cond, 'msg')` (with message) | `assert(x > 0, 'must be positive')` | `''` (empty / no identifier) |
| `mustBeMember` property validator | `prop {mustBeMember(prop,{'a','b'})}` | `'MATLAB:validators:mustBeMember'` |
| `mustBePositive` / `mustBeInteger` | `n {mustBePositive}` | `'MATLAB:validators:mustBe<Name>'` |

### Class-level `mustBeMember` fires before the setter

```matlab
properties
	srcMode char {mustBeMember(srcMode,{'A','B'})} = 'A'
end
methods
	function set.srcMode(me, value)
		% never runs for invalid values
	end
end
```

The validator rejects the value **before** the setter is entered, so to test
that the old value survives, use try/catch:

```matlab
function testInvalidPropertyPreservesOld(testCase)
	obj = someClass('verbose', false);
	obj.srcMode = 'A';
	try obj.srcMode = 'INVALID'; catch, end
	verifyEqual(testCase, obj.srcMode, 'A', 'invalid value preserves previous');
end
```

## Running the Opticka suite

```matlab
runtests('tests/HSMOption1Test.m');                     %> one file
runtests('HSMOption1Test/testFlatModeIdenticalToBase'); %> one method
```

Opticka's own runner already handles path setup and tag filtering:

```matlab
runOptickaTests('myTest', 'excludeTag', 'hardware')
```

Per-file docstrings call `addpath('tests')` first because `addOptickaToPath`
strips `tests/` from the path. A runner that calls `addOptickaToPath` must
re-add its own folder afterwards (`addpath(testDir)` right after the call),
otherwise it works on the first call and becomes unfindable for every call
after it.

### Tag filtering

Do not rely on the legacy `-IncludeTag` / `-ExcludeTag` flags: recent releases
reject them (*"Unmatched parameter name '-ExcludeTag' must be a string scalar
or character vector that can represent a field name"*), and
`runtests(f,'Tag','CI')` is rejected too. Build the suite and filter it:

```matlab
suite = matlab.unittest.TestSuite.fromFile('tests/MyTest.m');
isHW  = cellfun(@(c) any(strcmp(c,'hardware')), {suite.Tags});
results = run(suite(~isHW));        %> CI-safe subset
```

`suite.Tags` is a cell array of cell arrays of char, so `{suite.Tags}` plus
`cellfun` is the reliable filter regardless of release.

### Batch mode (no display)

```bash
matlab -batch "addOptickaToPath; runtests('tests/')"
```

### JUnit XML for CI

```matlab
import matlab.unittest.plugins.XMLPlugin
runner = matlab.unittest.TestRunner.withTextOutput;
runner.addPlugin(XMLPlugin.producingJUnitFormat('test-results/junit'));
runner.run(matlab.unittest.TestSuite.fromFolder('tests/'));
```

## GitHub Actions

`.github/workflows/matlab-tests.yml`:

```yaml
name: MATLAB Tests
on:
  push:
    branches: [master]
    paths: ['core/**', 'tests/**']
  pull_request:
    branches: [master]
    paths: ['core/**', 'tests/**']

jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v6
      - uses: matlab-actions/setup-matlab@v3
        with:
          release: latest
          cache: true
      - uses: matlab-actions/run-tests@v3
        with:
          select-by-folder: tests
          junit-results: test-results/junit
          code-coverage: true
          code-coverage-source: core
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: matlab-test-results
          path: test-results/
```

- `setup-matlab@v3` installs MATLAB on the runner and needs a licence
  (MathWorks account or MATLAB Online; `release` picks the version).
- `run-tests@v3` runs a folder/file/named tests with JUnit and Cobertura
  coverage output; `run-command@v3` runs arbitrary batch code instead.
- Runners: `ubuntu-latest`, `windows-latest`, `macos-latest`. Tests execute in
  `-batch` mode, so anything needing a PTB screen, figures or hardware fails —
  guard it (below).

### Skipping hardware/display tests in CI

```matlab
methods (Test)
	function testRequiresDisplay(testCase)
		assumeFalse(testCase, isempty(getenv('GITHUB_ACTIONS')), ...
			'Skipping display test in CI');
		% ... test that needs PTB ...
	end
end
```

or tag them and filter the suite:

```matlab
methods (Test, Tags = {'hardware'})
	function testEyeTracker(testCase)
	end
end
```

```matlab
suite = matlab.unittest.TestSuite.fromFolder('tests');
isHW  = cellfun(@(c) any(strcmp(c,'hardware')), {suite.Tags});
results = run(suite(~isHW));
```

Use a dedicated tag for each optional external application (e.g. `labrecorder`
for tests that need LabRecorderCLI), and exclude it explicitly in the workflow
alongside hardware tests:

```matlab
runOptickaTests('excludeTag', {'hardware','labrecorder'})   %> cell array works
```

Put the CLI lookup + `assumeTrue` in `TestClassSetup` as well, so a local run on
a machine without the application reports skipped tests rather than failures.

## Integration tests against a live external app (LabRecorder)

To prove an LSL producer against a real consumer (not just liblsl loopback),
launch LabRecorderCLI in RCS mode, select streams over TCP, start/stop, then
parse the XDF it wrote. Protocol details, the no-toolbox Java socket harness,
the "timestamps after stop are dropped" rule and the XDF wire format are in
`references/labrecorder-integration-tests.md`; a ready XDF reader (numeric +
`string` streams) is `scripts/readXdfMini.m` (copy it into `tests/private/`).

Set `LABRECORDER_RCS_PORT` to drive an already-running LabRecorder (GUI or
CLI) instead of spawning a CLI: attach mode never launches or kills a
process, chooses the output with RCS `filename {root:…} {template:…}`, and
detects completion by polling RCS (`select none` then `start`) because there
is no log to watch. A GUI only listens for RCS when its config enables it —
see the reference for the config path that avoids the "Config file not found"
dialog.

- **Cover the producer interfaces the user actually relies on**, not just
  plain numeric markers: record a continuous stream over ~5 s, live strobed
  words via `sendStrobe` / `prepareStrobe`+`triggerStrobe` / `sendTTL`, and a
  `cf_string` text stream with timestamped messages. Build the recording in
  0.5 s segments (push queued chunks with past timestamps, send live events at
  segment boundaries, pause the remainder per segment), and verify each live
  strobe timestamp against a `[getLSLTime before, after]` window.
- **Preserve the XDF for the user.** The per-test temp folder is deleted in
  teardown, so copy the verified XDF to
  `fullfile(l.paths.savedData,'<TestName>')` (`~/OptickaFiles/SavedData/...`)
  and print its full path at the end of the test — the user opens the file
  after the run.

## Converting a legacy function test

1. Rename `myTest.m` (function) to `MyTest.m` (class, PascalCase).
2. `classdef MyTest < matlab.unittest.TestCase`.
3. `assert(cond,'msg')` → `verifyTrue` / `verifyEqual` with the message last.
4. Shared state (traces, counters) → properties.
5. Setup → `TestClassSetup` (once) or `TestMethodSetup` (per test).
6. Test-case helpers → private methods; helpers that do not need `testCase`
   stay as local functions outside the classdef.
7. Anonymous handles must call `testCase.appendTrace(...)`, not a local function.

## Opticka conventions

- Tests live in `tests/`; file naming PascalCase + `Test` (`HSMOption1Test.m`);
  methods `test<DescriptiveName>`.
- Use `addOptickaToPath` in `TestClassSetup`; remember `tests/` is stripped
  from the path by default.
- Tab indentation and Doxygen-style `%>` comments, per AGENTS.md.
- Helper functions for tests go in `tests/private/*.m`; functions there are
  callable from test class files in `tests/` but cannot be added to the path —
  `addpath('tests/private')` is silently ignored. To debug one, call it through
  a temporary wrapper function in `tests/`.
- Tests that need PTB/`GetSecs` run locally but need `assume` guards or the
  `hardware` tag for CI.
- **`verbose` is abstract in `optickaCore`**: subclass it as a bare
  `verbose = false` with no type or validator, and list `"verbose"` in
  `allowedProperties`; `verbose logical = false` errors with *"Using size and
  validation functions on an inherited property is not supported"*.
- **A typed handle property is never `[]`**: `properties (Access = protected);
  sM screenManager; end` starts as a 0×0 `screenManager`, so
  `isa(me.sM,'screenManager')` is true while `me.sM.screenVals` errors
  (*"Intermediate dot '.' indexing produced a comma-separated list with 0
  values"*). Guard with `isscalar(me.sM) && isa(me.sM,'screenManager')` before
  reading fields.
- **A validated numeric property still rejects device values**:
  `fps double {mustBePositive} = []` accepts the empty default, but assigning
  a device-reported `0` throws — test `> 0` before assigning values from
  `Screen('NominalFramerate')` and the like.
- **Let `setup()` accept a plain struct as well as a `screenManager`**:
  accepting a struct of `fps`/`ppd` (or a `screenVals` struct) lets tests and
  offline analysis generate data without opening a PTB window, keeping the
  suite CI-safe.

## Pitfalls

- **Anonymous closures** capture by value at creation; for mutable shared state
  use `testCase.appendTrace(...)` so the handle property is mutated.
- **Local functions after `classdef ... end`** are plain functions, not methods —
  fine for analysis helpers that do not need `testCase`.
- **`verifyEqual` over `isequal`**: the former prints diagnostics on failure.
- **String vs char**: `verifyEqual(testCase,'A',"A")` fails; normalise with
  `string(...)`/`char(...)`.
- **`assume` vs `verify`**: `assume` filters (not failed), `verify` fails,
  `fatalAssert` stops the whole file.
- **No PTB in CI**: `GetSecs`, `Screen` etc. are absent from MATLAB-only
  runners; tag or guard those tests.
- **Package resolution**: use `matlab.unittest.TestSuite.fromFolder(...)` and
  `matlab.unittest.TestRunner.withTextOutput` — bare `TestSuite.fromFolder`
  fails with "Unable to resolve the name" when the package is not imported.
  `runtests()` needs no prefix because it is a top-level function.
- **runtests results object**: `~all(results)` does not work on the
  `TestResult` array — use `any([results.Failed])`.
- **Private helper methods need `testCase.`**: call `testCase.makePath(...)`,
  never a bare `makePath(...)`. A bulk rename with `replace_all` also rewrites
  `function p = makePath(...)`, so restore the signature.
- **Negative tolerances**: `verifyLessThan(testCase,x,0.01*median(dTheta))`
  always fails for negative data (e.g. `unwrap(atan2(...))` on a clockwise
  path); wrap the tolerance in `abs(...)`.
- **Double-quoted `sprintf` returns a string scalar, not char.**
  `sprintf("select name='%s'", x)` produces a string; concatenating it with
  `char(10)`/`newline` then passing to `unicode2native` throws *"First argument
  must be a text scalar"*, and `java.io.OutputStream.write` expects int8 bytes.
  Use single-quoted format strings or `char(cmd)` before concatenation.
- **A Java `Socket` cannot retry `connect()` after a failed attempt.** In a
  wait-for-port loop construct a new `java.net.Socket()` on every iteration;
  reusing one that threw leaves it closed/unusable.
