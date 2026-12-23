# Verifying a MATLAB regression test

How to prove a new test actually covers a bug fix, and the traps that make a
"passing" run prove nothing. Applies to any MATLAB/Opticka class fix; the
playback-specific measurements live in `movie-stimulus-animation.md`.

## Prove the test fails on the broken code

A regression test that passes before and after the fix is decoration. Before
reporting the fix:

1. Back up the fixed file and record its hash:
   `cp file.m $TMPDIR/fixed.m` then `sha256sum`.
2. Recreate the pre-fix version by undoing just the fix in a shadow copy
   placed earlier on the path, or by
   `git show HEAD:path/file.m > path/file.m`.
3. Run the new tests and read each failure: it must be the assertion you wrote,
   not an unrelated error (a missing asset, a bad property name).
4. Restore the fixed file, compare the hash, re-run everything green.

Expect only the *discriminating* tests to fail. Supporting tests ("the counter
increments", "the first frame is t=0") often pass on the broken code because
the broken path still produces them; that is fine as long as one test per bug
fails.

## Shadow copies of a class

- **Anything that re-runs path setup undoes the shadow.** `addOptickaToPath`
  removes and re-adds the repo paths, so MATLAB re-resolves the class to the
  repo copy mid-run and the tests silently exercise the FIXED class. Guard such
  helpers with `if isempty(which('myClass')); addOptickaToPath; end`, or de-fix
  the repo file itself for the check.
- **A class that resolves bundled assets from `mfilename('fullpath')` breaks
  when shadowed.** Moved to another folder its default asset path points at the
  new folder; copy the assets beside the shadow copy or de-fix in place, or the
  run fails for a reason unrelated to the fix.

## Test-case resource lifetime

**A helper that returns an `onCleanup` closes the resource immediately.**
`sM = openTestScreen(testCase)` (capturing only the first output) destroys the
unrequested cleanup object when the helper returns, so the PTB window is closed
before the first assertion. Register teardown on the test case instead:

```matlab
function sM = openTestScreen(testCase)
	sM = screenManager; sM.windowed = [0 0 800 600]; sM.disableSyncTests = true;
	open(sM);
	testCase.addTeardown(@() close(sM));
end
```

## Batch runs

```bash
set -o pipefail; matlab -batch "addOptickaToPath; r = runtests('tests/MyTest.m'); disp(r); failed = r([r.Failed]); if ~isempty(failed); fprintf('%s\n', failed.Name); error('TESTS FAILED'); end" 2>&1 | tail -40
```

- **`| tail` hides the exit status** and a post-test error (a typo like an
  Octave-only `table2str`, called *after* the run) aborts the summary and the
  failure check while the tests themselves already passed. Print `disp(r)` plus
  an explicit `any([r.Failed])`/`error` line inside MATLAB; judge nothing from
  the shell status alone.
- **`runtests(file,'Name',pattern)` is not a portable substring filter.** Recent
  releases accept a wildcard/cell form but silently select **zero** tests for a
  plain substring (`0 Passed, 0 Failed`). Either filter the suite yourself
  (`matlab.unittest.TestSuite.fromFile` + `Tags`/`selectIf`) or run the whole
  file and print `r([r.Failed]).Name`.

## Assertions that discriminate

- **Counts do not catch pacing bugs.** 23 frames delivered in 0.38 s and 23
  delivered over 0.92 s both "count 23". Assert the interval distribution
  (`median(diff(vbl)) ≈ 1/fps`, static tail ≈ 0) as well as the total.
- **State the property, not the implementation.** "every presentation starts at
  t=0 and the delivered frames per second equal the file fps" survives an
  internal rewrite; "`needPlayMovie` is true" only documents today's flag (keep
  one such test as a cheap unit probe, but not as the only evidence).
- The complementary trap — `assume*` inside a helper turns a real break into a
  filtered test — is in the SKILL.md pitfalls; verify by temporarily breaking
  the code and checking the summary reads *Failed*, not *Incomplete*.
