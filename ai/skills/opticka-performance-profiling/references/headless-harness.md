# Running Opticka demos head-less in `matlab -batch` for measurement

PTB works in `-batch` against the X display; the demos need four things fixed up before they
will complete unattended.

## 1. PTB preferences and a non-exclusive window

```matlab
Screen('Preference','SkipSyncTests',2);
Screen('Preference','VisualDebugLevel',0);
PsychDebugWindowConfiguration(0,0.7);   % transparent window: desktop stays usable
KbName('UnifyKeyNames');
```

A fullscreen window at `'windowed',[]` then behaves like the deployed demo without locking
the session. `PsychDebugWindowConfiguration` must be called before the window opens.

## 2. Audio: take the silent path

If `PsychPortAudio('Open',[])` blocks (a busy or pipewire default device does this), set

```matlab
myExp.audioDevice = -1;   % runExperiment: isempty||>=0 -> setup(aM); -1 -> silentMode
```

That is a supported `audioManager` code path (`silentMode`), not a hack: `aM.beep()` becomes a
no-op and the display loop is untouched. Probe devices first with
`PsychPortAudio('GetDevices')` and open a specific index in a *separate* short process — a
hung `Open` cannot be interrupted from inside the same MATLAB session.

## 3. Dummy eyetracker needs the cursor on the fixation point

`optickaBehaviourTest.m` uses `myExp.eyetracker.device='irec'` + `dummy=true`, so eye position
is `GetMouse(win)` mapped through `toDegrees` against `screen.xCenter`. The cursor must be
re-centred **after** `runTask` opens the PTB window; opening a fullscreen window can reset
the cursor, and `SetMouse` with a window handle uses window-relative coordinates. Use a
timer:

```matlab
mouseTimer = timer('ExecutionMode','fixedRate','Period',0.2, ...
    'BusyMode','drop','TimerFcn',@(~,~) center_dummy_mouse(myExp.screen));
start(mouseTimer);
cleanup = onCleanup(@() stop(mouseTimer)); %#ok<NASGU>

function center_dummy_mouse(s)
    if isa(s,'screenManager') && s.isOpen && ~isempty(s.win)
        [sw,sh] = Screen('WindowSize',s.win);
        SetMouse(round(sw/2),round(sh/2),s.win);
    end
end
```

`SetMouse` is the reliable mechanism; `xdotool mousemove` alone did **not** produce a
completed task. If fixation never registers, the task loops for ever and looks like a
hang — check the cursor before suspecting the state machine.

## 4. Capture output to a file

PTB prints continuously on stdout and will shred a MATLAB error message passed through
`2>&1 | grep`. Always `matlab -batch "..." > run.log 2>&1` and grep `run.log` afterwards.

## Metrics to collect per run

```
wall_total        GetSecs around runTask/runMOC
wall_loop         tL.screenLog.afterDisplay - tL.screenLog.beforeDisplay
frames            tL.tick
missed            tL.nMissed          (after tL.calculateMisses)
frame_ms_med/p95  diff(tL.t.vbl(1:tick))       % field is tL.t.vbl or tL.vbl - probe both
feval_*           sM.log.fevalEnter/Exit/Store (>0 entries)
sm_ms_per_loop    1000*sM.finalTime/max(1,sM.finalTick)
setup_s           wall_total - wall_loop
```

Build a `struct` of NaN defaults first and wrap each block in `try/catch`: the collector must
never abort a run you already paid for.

## A/B across revisions — do not use `git stash`

Swap only the files that carry the change, with explicit paths:

```bash
git checkout master -- core/stateMachine.m stimuli/metaStimulus.m
timeout 240 matlab -batch "addOptickaToPath; addpath(fullfile(pwd,'bench')); bench_run"
git checkout HEAD  -- core/stateMachine.m stimuli/metaStimulus.m
```

A bare `git stash pop` applies `stash@{0}` — in this repo that is often one of the user's old
stashes, which applies unrelated changes and leaves `UU` conflicts. If that happens, restore
with `git checkout HEAD -- <each conflicted path>`; the stash entry is kept on a failed pop, so
the user's work is not lost.

The stash form is also a trap once the change is **committed**: `git stash push <paths>` then
has nothing to stash and silently does nothing, so your "baseline" run measures the optimised
code. Confirm `git stash list` actually grew, or skip stash entirely and use the checkout form
above for every A/B.

Keep each MATLAB run under the `timeout` you give the shell, and budget ~20 s of interpreter
start-up per process; if you need many repetitions, run reps inside one process and interleave
the variants across processes instead.

## Writing the harness itself

- A literal apostrophe in a MATLAB string is doubled (`''`), never quadrupled —
  `fprintf('... ''''a'''' ...')` is a parse error that costs a whole run cycle.
- When a shell/Python heredoc emits the `.m` file, `\n` inside a non-raw Python string becomes a
  real newline inside your MATLAB literal → "Character vector is not terminated properly".
  Use raw strings and keep quoted words out of `fprintf` labels.
- Take multiple outputs with `[a,b] = f()`, not `x = f(); [a,b] = x()` — the latter tries to
  call a numeric result.

## Sanity checks before reporting

- The task ran to completion: a `finish` line with `Loops`/`totalTicks`, and the `.mat`/`.json`/
  `.tsv` files written.
- `wall_loop` is close to the task's designed duration (24 trials x 1.25 s ~ 30 s for MOC).
- A behavioural run that returns in a few hundred ms means states are timing out, not completing.
- Redirect run data away from the user's real `SavedData` tree (`sessionData.subjectName`,
  `sessionData.labName`) and clean up the benchmark folders afterwards.
