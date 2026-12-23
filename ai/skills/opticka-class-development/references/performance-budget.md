# Performance budget of a many-body animation loop

Measured with demo2D (imageStimulus sprites + 2 cartons), 1920x1200 @ 60 Hz
on a real GPU (DisplayPort, Xorg) and, earlier, on Xvfb + llvmpipe. Numbers
are per frame unless stated.

## Where the time goes (150 balls, before)

| phase | ms | note |
|---|---|---|
| dyn4j `world.step(1)` | 1.0 | almost never the bottleneck |
| `updateBodyPositions` | 14.5 | 97 us **per body** |
| `draw(metaStimulus)` | 4.9 | 33 us **per sprite** |
| HUD (4 x `DrawText`) | 11.1 @ 4 lines | ~2.3 ms **per text line** |
| `flip` (vsync wait) | 11.8 | |

After the fixes: 5.3 ms of work, 60 Hz locked, **0 dropped frames in 898**.

## Fix 1 - never call `updateXY()` in a per-body loop

`baseStimulus.updateXY(x,y,true)` costs ~75 us. An `arguments` block plus the
`<prop>Out` **dependent** setters: `xPositionOut` alone is 27 us per write
because the setter multiplies by `ppd` and re-enters the property. Nothing a
frame needs goes through it - `draw()` reads `mvRect`, `xFinal`/`yFinal` and
`angleOut`. Write those directly:

```matlab
xpx = xd*pxPerDeg + xCenter;  ypx = yd*pxPerDeg + yCenter;
s.xFinal = xpx; s.yFinal = ypx; s.xFinalD = xd; s.yFinalD = yd;
if s.isRect
	r = s.mvRect; hw = (r(3)-r(1))/2; hh = (r(4)-r(2))/2;
	s.mvRect = [xpx-hw ypx-hh xpx+hw ypx+hh];   % == CenterRectOnPointd
end
if hasAngle; s.angleOut = ang; end          % keep the running angle in the
```

`xPositionOut` ends up as **pixels** (`xPosition` is never written by
`updateXY`), so if something downstream needs it, keep a `syncStimuli()` method
that calls the real `updateXY()` on demand rather than every frame.
`isprop(stim,'angleOut')` costs 14 us - cache it once per body at setup.

## Fix 2 - do not assign into a handle object's property per element

`me.x(a) = xd` on a handle class re-copies and re-validates the whole property
for every body. Accumulate into locals and assign once at the end of the loop
(`xv = zeros(1,n)` ... `me.x = xv;`).

## Fix 3 - batch the MATLAB->JVM bridge (the big one for 100+ bodies)

Each call into Java from MATLAB costs ~17 us, so `getWorldCenter()`,
`getLinearVelocity()` and `getAngularVelocity()` per body are ~52 us/body, and
per-body sync saturates at ~65 us/body no matter how lean the MATLAB side is.
`stimuli/lib/opticka-physics.jar` (`src/opticka/PhysicsSync.java`, built with
`build-physics-jar.sh`, bytecode target 8) reads every body in **one** call and
returns a row-major `double[]`:

```matlab
st = reshape(opticka.PhysicsSync.read(me.bodyList_),5,n);  % x, y, vx, vy, av
```

with `me.bodyList_ = java.util.ArrayList()` filled once at setup. 150 bodies:
14.5 ms -> 1.8 ms. Keep the per-body loop as the fallback (`exist('opticka.PhysicsSync','class') == 8`),
so a checkout without the jar still runs. `getTransform()` + `getTranslationX/Y`
is **not** cheaper than `getWorldCenter()` (two calls, ~21 us each).

## Fix 4 - batch the sprite draw

`Screen('DrawTexture')` is only ~5.5 us, but `imageStimulus.draw` costs 32 us:
the rest is reading the *dynamic* properties (`angleOut`, `alphaOut`,
`colourOut`, `maskshader` - ~6 us each; `addprop` properties are several times
slower than declared ones). `metaStimulus.drawBatch(alpha)` sends a homogeneous
un-tinted `imageStimulus` set with one `Screen('DrawTextures')` call, using
`imageStimulus.batchArgs()` (which applies the same delayTicks/offTicks/tick
bookkeeping as `draw()`); it falls back to `draw()` unless every stimulus
passes `imageStimulus.canBatch()`. 150 sprites: 4.9 ms -> 2.1 ms. One global
alpha per batch, by design - sets needing per-stimulus alpha keep using `draw()`.

Watch the property visibility: `maskshader`, `delayTicks`, `offTicks` are
**protected** in `imageStimulus`/`baseStimulus`, so a batch helper must live
inside the class (`canBatch`, `batchArgs`), not in `metaStimulus`.

## Fix 5 - cache text, it is the most expensive draw call in the frame

`Screen('DrawText')` is ~2.3 ms per line on a software renderer (glyph raster +
texture upload); `Screen('TextBounds')` ~0.8 ms. A four-line HUD therefore cost
more than the whole simulation. Render the block into an
`Screen('OpenOffscreenWindow')` only when the strings change and blit it:

```matlab
Screen('BlendFunction',win,'GL_ONE','GL_ONE');      % additive: black adds nothing
Screen('DrawTexture',win,hudTex,[],dstRect);         % 0.05 ms
Screen('BlendFunction',win,'GL_SRC_ALPHA','GL_ONE_MINUS_SRC_ALPHA');
```

**Quantise the displayed numbers**: an fps string with one decimal changes every
frame, so the cache never hits. Sample `round(fps)` and the body count every 30
frames and the string becomes stable (a 9 ms re-render every 30 frames still
fits the budget; every 10 frames it does not).

## Measuring the render path without the vsync cap

`Screen('Flip', win, [], [], 1)` is the `dontsync` form: it does not wait for
the vblank, so the loop runs as fast as the render path allows and the
uncapped frame rate exposes headroom that a 60 Hz display hides. Pass the
fourth positional argument (`when = []`, `dontclear = []`, `dontsync = 1`).
With one 6-degree `imageStimulus` in an 800x600 window this gives ~77 fps on
a software renderer against 60 fps locked; when the number stops improving
the CPU, not the frame, is the limit.

`Screen('DrawingFinished', win)` separately measures the cost of flushing the
batch *without* a swap, which isolates GL submission from presentation.

Plain `imageStimulus.draw()` costs ~32 us per stimulus and that number does
**not** change with the batching work: `drawBatch()` is additive (it skips the
dynamic-property reads), `draw()` is untouched. Verify by benching an older
copy at the front of the path (`git show <rev>:stimuli/imageStimulus.m` into a
temp dir, `addpath(dir,'-begin')`, separate MATLAB process because class
definitions are cached).

## Frame-drop accounting from PTB timestamps

`flip()` returns `[vbl, when, flipTime, missed]`; use `vbl` and count intervals
longer than 1.5 refresh periods:

```matlab
iv = diff(vbl)*1000;
drop = iv > 1.5*ifi*1000;
```

On a vsync-locked display the loop can still *report* fps < 60 because drops
pull the mean down; report `sum(drop)` as the headline number.

**Warm the loop before measuring.** The first ~3 frames carry JIT compilation,
the first 150 texture batches and the first JNI call (69 ms on the first
`updateBodyPositions` call), which reads as 2-3 dropped frames. Run ten
un-timed frames of the loop body first, then start recording; without that,
demo2D showed 2-3 drops at frames 3-4 and 0 for the remaining 896.

**Sanity-check the display with an empty loop** before blaming the app: a loop
of `FillRect`+`Flip` must give 0 drops (it does here, sd 0.00). If it does,
any remaining drops are in your code, and the per-phase timers plus the
`frameStart`/`frameEnd` dead-time check find them.

## Engine-side knobs (usually not the bottleneck)

`org.dyn4j.dynamics.Settings` is explicitly the accuracy/performance trade-off
(dyn4j.org/pages/advanced.html). `animationManager` already enables at-rest
detection with `setMaximumAtRestLinearVelocity(0.75)`,
`...AngularVelocity(0.5)` and `setMinimumAtRestTime(0.2)` (default 0.5).
Available if the step ever shows up in the profile:
`setVelocityConstraintSolverIterations`, `setPositionConstraintSolverIterations`,
`setWarmStartingEnabled`, `setContinuousDetectionMode(NONE|BULLETS_ONLY|ALL)`
(CCD is per-body via `addBody(...,'bullet',...)`). The broadphase is a SAP with
AABB expansion; do not micro-tune it before measuring.

Measure with `step(world,1,false)` and `updateBodyPositions(world)` separately -
`step(world,1,true)` is exactly those two calls, and only the second is hot.
