# animationManager rigid-body demos

A dyntest-style playground — many moving bodies, static obstacles, keyboard
control of the physics — is a different job from a stimulus animator. The API
is `addBody` / `setup` / `step` / `editBody` plus direct dyn4j calls; the loop
is the plain `while` in `standalone-task-script.md` (shape, key handling,
cleanup, headless run).

## Order of operations

1. `open(sM)` first: `addBody` reads `size`/`barWidth`/`xPosition` off the
   stimulus and `setup(world,sM)` needs a real `sv.ifi`/`ppd`.
2. Create every stimulus and set `xPosition`/`yPosition` in degrees.
3. `stims.setup(sM)` for the visible stimuli — textures need the window.
4. `world.addBody(stim,shape,type,density,friction,elasticity)` per body:
   `'infinite'` for walls/obstacles, `'bullet'` for fast movers (`'bullet'` is
   stored as `'normal'` plus `setBullet(true)`, and stays tracked).
5. `setup(world,sM)` builds the `World` from the recorded bodies. Nothing is
   in the simulation before this call; `world.update()` is the rebuild.
6. Only now set velocities/spin and cache body handles.

## Shape and size mapping

- **`getP('size')` is not in consistent units across stimulus classes.** An
  `imageStimulus` reports *degrees*, but `gratingStimulus` (and the colour/polar
  gratings) report *pixels* once `setup()` has run (`size` 5 deg -> 180 at
  ppd 36) while `szIsPx` stays false, so the px guard in `addBody` never fires.
  A 5 deg grating therefore became a circle of radius **90 degrees**: every
  body overlapped every other, penetration resolution flung the whole world
  apart (bodies end up tens of degrees away, mvRects at ±3000 px) and it looks
  like "only one stimulus is drawing" because the rest are off-screen. Fixed in
  `addBody` by sizing from `szPx` (else `RectWidth(mvRect)`) / `ppd`; when
  adding a new stimulus class to the physics, check
  `[stim.getP('size') stim.szPx stim.szIsPx RectWidth(stim.mvRect)/stim.ppd]`
  first — they should all describe the same drawn diameter.
- `Circle` radius is `size/2` (degrees); `Rectangle` takes `(barWidth,barHeight)
  when the stimulus has them, otherwise `size × size`.
- **An `imageStimulus` always gets a SQUARE body**, whatever the picture's
  aspect ratio, because `size` is the drawn WIDTH in degrees (`scale =
  sizeOut/widthD`) and the height follows the picture's aspect. For a non-square
  obstacle draw the picture with an `imageStimulus` and add an invisible
  `barStimulus` with the true extents at the same centre as the physical body.
- Per-body size variation is free: one stimulus per body with its own `size`,
  and `addBody` derives the circle radius — and so the mass — from it. Keep your
  own radius vector for spawn offsets and clearances.
- Match the collision box to the *opaque* part of the PNG, not the canvas:
  `convert file.png -alpha extract -threshold 50% -format "%@" info:` prints
  `WxH+x+y`, enough to place the bar over the drawn object so balls stop
  colliding with transparent margin.
- A stimulus `angle` is copied into the body record but never applied to the
  transform, so a rotated bar still collides as an axis-aligned rectangle. Do
  not rotate physical obstacles; if you must, rotate the dyn4j body and mirror
  the same `angle` on the stimulus.
- Units are degrees: 1° = 1 m, so speeds are deg/s and gravity deg/s². Opticka
  `+Y` is down, dyn4j `+Y` is up — every Y handed to dyn4j is negated
  (`translate(x,-y)`; `editBody` takes Opticka Y and negates internally).

## Procedural gratings as bodies

Gratings are the cheapest interesting stimulus to put in a physics scene
(`~/Code/Training/demo2DGrating.m`):

- draw() takes its rect AND angle from `mvRect`/`angleOut`, which
  `updateBodyPositions` already maintains, so a grating tumbles with the body
  and needs no extra code. A circular mask (`mask=true`) matches a `Circle`
  body exactly.
- the drift phase is NOT advanced for you in that loop: call
  `driftPhase = driftPhase + 360*tf*ifi` yourself (it is a public dynamic
  property) if you want the drift speed under keyboard control; `animate()`
  would advance it but at the `phaseIncrement` computed at setup.
- sf/contrast/sigma/colour are shader uniforms, so they can be changed live -
  but `draw()` reads the `<prop>Out` twins that `setup()` copies, so write both
  (`g.contrast = c; g.contrastOut = c;`). `sfOut` has a custom setter that
  converts degrees to shader units, so assign it the degree value.
- `mask`, and the polar/colour `type`, are baked in at setup (no `set.type`, no
  listener that recomputes sf1/sf2), so make them launch options rather than
  live keys.
- eight procedural gratings + four walls: 3.3 ms/frame, 0 dropped frames.

## Setting velocities on many bodies

- **Every body starts at rest.** `setupBody` → `updateMassType` writes
  `thisBody.velocity` on a struct copy, so neither `stimulus.speed` nor
  `addBody`'s `av` argument reaches the body. Set motion after `setup()`.
- **Wake it first.** With at-rest detection on (0.75°/s threshold) a sleeping
  body ignores `setLinearVelocity`/`applyImpulse`; call `setAtRest(false)`
  before either, every time.
- For N bodies cache the handles once after setup
  (`b{i} = world.getBody(name)`) and call dyn4j directly. `editBody` costs a
  name lookup plus `updateMass` per call and is only convenient for one body.
- `world.step(1,true)` advances exactly one `timeDelta` (= `sv.ifi`), not the
  measured wall-clock frame time. Scale impulses by `sv.ifi`
  (`m*accel*dt` gives every ball the same acceleration whatever its mass) or
  the push strength silently depends on render rate.
- Teleporting: `translateToOrigin()` then `translate(x,-y)`. `translate` alone
  is relative to where the centre of mass already is.

## What the manager does after each step

`step(world,1,true)` → `updateBodyPositions` copies the dyn4j centre back to
`stimulus.updateXY(x,-y,true)` and integrates
`angleOut += rad2deg(av)*timeDelta`, forcing the spin sign to follow `vx`. The
body's real transform rotation is never read, so `angleOut` is cosmetic: fine
for round balls, wrong for anything whose orientation matters.

## Keyboard-driven physics

- Cheap live changes: `fixture.setRestitution`/`setFriction` per body,
  `world.world.setGravity(0,-g)` (mirror it into `rigidParams.gravity`),
  `body.setLinearDamping`/`setAngularDamping`, `stimulus.alphaOut`.
- **Ball size cannot be changed in place** — the fixture shape is fixed at
  `addBody` time. A size key means remove + re-add + `world.update()` and a
  rebuilt metaStimulus; offer restitution/friction/gravity/damping/spin
  instead, because a visual-only size change desynchronises picture and
  collision.
- Edge-detect (`fresh = kc & ~prevKey`) for one-shot property steps, held
  state (`kc(code)`) for continuous push. Assign `prevKey = kc` *after* the
  fresh-press handlers, never before.
- Staggered launching (a stream of balls out of one edge):
  `setEnabled(false)` + `stimulus.isVisible=false` at setup, then enable,
  `translateToOrigin`/`translate` and set velocity for one ball every N frames.

## Containers and layered artwork — "balls fall into the box"

A hollow obstacle cannot be one body: give it three static bars — left wall,
right wall, floor — forming an open-topped U, and hide them with
`barStimulus('isVisible',false,...)`. What makes it read correctly:

- **Run the side walls from above the rim down to the world floor.** If they
  stop at the container's floor, a body rolls underneath the artwork and sits
  half-hidden behind it (a ball "trapped behind the box") — the giveaway that
  physics and picture disagree.
- Put the wall inner faces just outside the visible opening but well inside the
  artwork's silhouette (±0.35 of the image width for the cartons below). A body
  then either lands inside or bounces off the outside and can never enter the
  band where the artwork would clip it — and keep that band narrower than the
  smallest body, or bodies rattle into the gap and vanish.
- **Two images, split around the movers.** Draw the "inside/top" view before the
  bodies and the "front" view after them (metaStimulus cell order is draw
  order), both at the same size and position, so a body inside is clipped by the
  foreground art and looks genuinely inside. This is the dyntest trick; a
  single-image obstacle can only ever sit behind or in front of everything.
- Derive the physics numbers from the artwork as FRACTIONS of the image width,
  never eyeballed degrees: `imfinfo` gives the aspect (`imgH =
  boxW*Height/Width`) and
  `convert f.png -alpha extract -threshold 50% -format "%@" info:` gives the
  opaque bbox. For the shipped cartons (`boxbottom.png` + `boxtop.png`,
  1000x725): the carton spans x 5.6-99.5 %, y 23-100 % with its centre at
  52.5/61.5 %; the dark interior quad of the composite runs x -0.25..+0.28 with
  the back rim at y -0.26 and the front rim at -0.08 (fractions of the image
  width, relative to the image centre). Walls at ±0.35, inner floor at +0.08 and
  a 0.5° wall thickness reproduced the look.
- Stand the carton on the floor with `imgY = playBottom - imgH/2`: the artwork's
  content reaches the bottom edge of its canvas, so the image centre sits half a
  height above the floor. Using the *content* bbox instead leaves the box
  floating or sunk by ~0.1 imgH.

## Launch geometry

Aim the launcher, not the obstacle. With 1° = 1 m and g ≈ 9.6 deg/s² a body
falls `0.5*g*t²`, so where it comes down is set by launch height and speed:
firing from the vertical centre at a wide speed range sends everything into the
far wall and mid-screen obstacles merely get bounced off. Firing from the upper
band of the launching edge (`playTop + r + 0..5`) makes the bodies arc over the
world and rain down into mid-screen containers — the difference between a demo
that looks like the idea and one where the interesting behaviour never happens.

## Verify

- The physics alone runs headless: build with
  `setup(world,struct('fps',60,'ppd',36))` and assert with
  `AnimationManagerTest`-style checks (`getWorldCenter`, `isCollision`,
  `world.getBodyCount`).
- A full demo needs a window: Xvfb plus the sha-matched `Screen.mexa64` (see
  `standalone-task-script.md`), `windowed=[0 0 1024 768]`,
  `disableSyncTests=true`, and a `keyFcn` that also fires
  `system('import -window root shot.png')` mid-run so the frame is inspected.
- `animationManager` needs a working JVM: a `javaaddpath` error about a Java
  distribution path is the stale MATLAB `jenv` setting (see `SKILL.md`), not
  the bundled jar.