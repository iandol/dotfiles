# Worked example: smooth-pursuit core protocol

A moving-window Lissajous pursuit task: central fixation, then a target
tracks a 2:3 Lissajous path for 10 s while a 4 deg fixation window follows it.
This is the reference implementation pattern for any moving-window task.

## Stimuli and protocol .mat

`CoreProtocols/<Name>.mat` must contain two stimuli in `tmp.r.stimuli`:

1. the pursuit target — a small high-contrast disc/spot (0.8–1.5 deg)
2. the fixation cross

`DotDirection.mat` is a usable starting point: `stims{1}` is a
`dotsStimulus`, `stims{2}` a `fixationCrossStimulus`. Replace stimulus 1 with
a disc and save under the new protocol name. Keep the `taskSequence` even if
`tS.useTask=false`.

Headless inspection:

```matlab
cd('/path/to/opticka'); addpath(genpath(pwd));
load('CoreProtocols/DotDirection.mat','tmp');
disp(class(tmp)); disp(class(tmp.r.stimuli));
for i = 1:tmp.r.stimuli.n
    fprintf('%d %s %s\n',i,class(tmp.r.stimuli{i}),tmp.r.stimuli{i}.name);
end
disp(tmp.r.stateInfoFile);
```

## Settings block

```matlab
tS.useTask          = false;   % task variables ignored, task object still present
tS.name            = 'smooth pursuit';
tS.tOut            = 1;
tS.pursuitDuration = 10;      % s
tS.pursuitSpeed    = 10;      % deg/s tangential
tS.pursuitSize     = 10;      % deg peak-to-peak
tS.pursuitA        = 2;
tS.pursuitB        = 3;
tS.pursuitDelta    = 0;       % start at fixation point
tS.pursuitRadius   = 4;       % deg moving window
tS.pursuitHoldTime = 9;       % cumulative in-window seconds for reward
tS.pursuitTimeout  = tS.pursuitDuration;

stims.stimulusSets  = {[2],[1]};  % 1 fixation only, 2 target only
stims.fixationChoice = 2;
```

## Animation manager configuration

Do this in the state file before the function cells. `pM` avoids the
`aM` audioManager collision.

```matlab
pM = animationManager('type','lissajous','verbose',false,'name','Smooth Pursuit');
pM.orientToPath = false;
pM.lissajous.a = tS.pursuitA;
pM.lissajous.b = tS.pursuitB;
pM.lissajous.delta = tS.pursuitDelta;
pM.lissajous.size = tS.pursuitSize;
pM.lissajous.speed = tS.pursuitSpeed;
pM.lissajous.totalTime = tS.pursuitDuration;
pM.lissajous.xPosition = 0;
pM.lissajous.yPosition = 0;
pM.lissajous.flipY = true;
pM.lissajous.useScreenFPS = true;
setup(pM, s);   % one frame per refresh at screen fps
```

With 2:3, size 10, speed 10, duration 10 at 60 Hz the expected values are
`nFrames=600`, `duration=10.000`, `speedActual=10.000`, `arcLength=76.45`,
first position `(0,0)`, extents `+/-5 deg`.

## Key state functions

```matlab
% stimulus entry: rewind to path start, show target, seed moving window
stimEntryFcn = {
    @()rewind(pM);
    @()updateXY(stims{1}, pM.x, pM.y, true);
    @()eT.updateFixationValues(pM.x, pM.y, [], tS.pursuitHoldTime, tS.pursuitRadius, false);
    @()show(stims{1});
    @()hide(stims{2});
    @()doSyncTime(me);
    @()doStrobe(me,true);
};

% every frame: step path, move target and window together
stimFcn = {
    @()step(pM);
    @()updateXY(stims{1}, pM.x, pM.y, true);
    @()eT.moveFixationWindow(pM.x, pM.y);
    @()draw(stims);
    @()drawPhotoDiodeSquare(s,[1 1 1]);
};

% cumulative in-window criterion; state timeout is the failure path
maintainFixFcn = {
    @()testHoldFixation(eT,'correct','breakfix')
};
```

State table row:

```matlab
'stimulus'  'incorrect'  tS.pursuitTimeout  stimEntryFcn  stimFcn  maintainFixFcn  stimExitFcn;
```

## Headless state-file parse test

The state file needs only a few things at load: `stims`, `s`, `eT`, `sM`,
`bR` and `tS`. Stub them in a scratch function and run the protocol file:

```matlab
s = struct('fps',60,'ppd',40);
stims = metaStimulus();
stims.stimuli = {discStimulus('size',0.8), fixationCrossStimulus('size',0.8)};
eT = stubET();          % class with updateFixationValues(~,varargin)
bR = struct(); tS = struct(); sM = struct();
run('CoreProtocols/SmoothPursuit.m');
disp(stateInfoTmp);
fprintf('frames=%d duration=%.2f\n',pM.nFrames,pM.lissajous.duration);
```

`stubET` must be on the MATLAB path. The parse test does not need a PTB
window and catches table/syntax errors before the rig.

## Moving-window simulation

To exercise `moveFixationWindow` + `testHoldFixation` without hardware,
subclass `eyetrackerCore`:

```matlab
classdef testET < eyetrackerCore
    properties (SetAccess = protected, GetAccess = public)
        type = 'test'
    end
    properties
        calibration = struct()
    end
    methods
        function setSample(me,t,x,y)
            me.currentSample = struct('time',t,'valid',true);
            me.x = x; me.y = y;
        end
        % implement the remaining abstract methods as no-ops
    end
end
```

Set `e.isDummy = true` (it satisfies the `isFixated` guard); `isConnected`
is read-only. Set `e.fixation` with `strict=false`, `radius=4`, `time=9`,
then per frame: step the path, `moveFixationWindow`, `setSample`, and call
`testHoldFixation`. Assert that `moveFixationWindow` leaves
`fixStartTime/fixLength/fixBuffer` unchanged while `updateFixationValues`
zeroes them.

## Reward timing

`testHoldFixation` returns `correct` as soon as cumulative in-window time
reaches `fixation.time`. It does not wait for the state timeout. With a 10 s
state and a 9 s hold criterion, perfect tracking rewards at ~9 s; poor
tracking reaches 10 s and the state's `next='incorrect'` fires. This keeps
trials near 10 s while tolerating brief pursuit errors.
