# Stimulus ↔ animationManager contract

Opticka stimuli can delegate XY position to an `animationManager`. This file
covers property access, setup order, angle conventions, and how to test the
whole path without a PTB window.

## Branch compatibility first

This is the current `baseStimulus` contract (`applyAnimator` /
`syncAnimator` / `rewindAnimator`). Older branches may not have those methods;
check `methods(baseStimulus)` or `grep -n applyAnimator stimuli/baseStimulus.m`
before assigning `stim.animator`. On a branch that still calls
`me.mvRect = update(me.animator)` inside each stimulus's `animate()`, attaching
an animator breaks. Either backport the whole animator contract, or leave
`stim.animator` empty and drive the manager manually from the protocol/state
file:

```matlab
step(am);
updateXY(stim, am.x, am.y, true);
```

## Properties

- `baseStimulus.animator` — public, transient. Assign before setup:
  `stim.animator = animationManager('type','lissajous')`.
- `doAnimator` — dynamic runtime flag created by `addRuntimeProperties` during
  stimulus setup; `updateRuntimeProperties` sets it true only when
  `isa(me.animator,'animationManager')`. Stimuli branch on it in `animate()`.

## Stimulus side

`baseStimulus` owns the contract, so each stimulus only branches on
`doAnimator`. In `setup()`, after `computePosition`/`setRect`:

```matlab
if me.doAnimator
    me.animator.setup(me.sM);   %> screenManager, never the stimulus
    me.syncAnimator();          %> land on the path start for the first draw
end
```

In `animate()`, the animator replaces `doMotion`:

```matlab
if me.doAnimator
    me.applyAnimator();          %> step + updateXY + optional angle
elseif me.doMotion == 1
    me.mvRect = OffsetRect(me.mvRect, me.dX_, me.dY_);
end
```

In `update()`, as the first line, so every trial restarts the path:

```matlab
me.rewindAnimator();            %> rewind to frame 1 and move there
```

`applyAnimator` copies `animator.angle` only when `animator.orientToPath` is
true, so attaching an animator never clobbers a grating's or bar's own
orientation. `syncAnimator`/`rewindAnimator` are no-ops until the animator has
a position (e.g. a rigid body before its first step); `syncAnimator` also
returns early when the stimulus is not set up.

Wired stimuli: every stimulus with an `animate()` method — apparentMotion,
aprilTag, bar, checkerboard, colourGrating, disc, dotline, dots, example,
fixationCross, gabor, grating, image, logGabor, movie, ndots, polarBoard,
polarGrating, revcor, spot, targetInducer. `ndotsStimulus` additionally
recomputes `pixelOrigin` from the new position after each step.
`plaidStimulus` is a legacy class without the `setup`/`animate` contract and
`metaStimulus` is a container, so neither takes an animator.

## Manager side

- `animate(me)` advances one frame (`step()`); for `'lissajous'` it steps the
  path and sets `x`, `y`, `tick`, `timeStep` and `angle`.
- `nFrames` proxies the path length; `rewind()` returns to frame 1 (and sets
  `x`/`y` to the first position) without discarding the generated path;
  `reset()` clears it.
- `orientToPath` sets `angle` to the tangent each frame (default false, so
  images stay upright).
- Setup order: attach animator → `setup(stim, screen)` → the animator generates
  the path at `screenVals.fps` → `syncAnimator()` → first `draw` is on-path.
- `stim.reset()` calls `reset(animator)` when `doAnimator`; the next
  `stim.setup()` regenerates the path.

## Headless test recipe (no window)

```matlab
sM = screenManager('verbose',false);          %> constructed, not opened
am = animationManager('type','lissajous');
am.lissajous.size = 10; am.lissajous.speed = 10;
setup(am, struct('fps',60,'ppd',40));

img = imageStimulus('filePath','moon.png','size',2,'verbose',false);
setP(img,'ppd',sM.ppd);
setP(img,'sM',sM);                            %> protected fields via setP
setP(img,'isSetup',true);
img.addprop('angleOut'); img.addprop('xPositionOut'); img.addprop('yPositionOut');
img.addprop('doAnimator'); img.doAnimator = true;
img.animator = am;

for i = 1:10
    img.animate();                            %> real animate/updateXY path
    assert(abs(img.xFinalD - am.x) < 1e-12);
end
```

This runs the production `animate()` and `updateXY()` code without a texture or
window. Keep the full `setup(stim, screen)` test `hardware`-tagged.
