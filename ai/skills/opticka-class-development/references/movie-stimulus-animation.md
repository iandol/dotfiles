# Animating movieStimulus objects with animationManager

`movieStimulus < baseStimulus` (it is **not** an imageStimulus), so it is
tracked by `animationManager` like any other stimulus, but it owns a GStreamer
movie and must be pumped once per frame.

## What works out of the box

* `isRect = true` and an `angleOut` dynamic property, so
  `updateBodyPositions()` maintains `mvRect` and `angleOut` for it exactly as
  for an `imageStimulus` - a tumbling video gets its rotation from the body's
  angular velocity with no extra code.
* `addBody(movie, 'Circle', 'normal', density, friction, restitution)` uses
  `size` for the circle radius, and `size` is also what `setup()` scales the
  video to, so the collision shape matches the drawn diameter. Verify with
  `RectWidth(movie.mvRect)/ppd`.
* The body is dynamic and falls/bounces normally; restore/position it with
  `world.editBody(bodyHandle, x, y, vx, vy, av)` and the next
  `updateBodyPositions()` drags the stimulus along.

## Where movieStimulus differs from a sprite

1. **`draw()` is what advances the video.** Every frame must call
   `draw(movie)`; it runs `Screen('GetMovieImage')` and blits the new texture
   (or the previous `buffertex` when `blocking = 0`). Physics can be paused and
   the video keeps playing.
2. **It cannot join `metaStimulus.drawBatch()`** - `canBatch()` is false for
   anything that is not an `imageStimulus`, which is correct: the batch path
   would bypass `GetMovieImage` entirely.
3. **`reset()` closes the movie file** (`Screen('CloseMovie')`), so use
   `update(movie)` to rewind/restart a running movie and keep `reset()` for
   teardown only.
4. **`addBody()`'s `av` argument is not applied to the body.** Pass 2 rad/s and
   `getAngularVelocity()` still returns 0, so a movie (or ball) added that way
   never spins. Set it on the handle after `setup(world,sM)`:

   ```matlab
   body = world.getBody('movie1');
   body.setAngularVelocity(2);   % rad/s, sign follows right-hand rule
   ```

   `updateBodyPositions()` then integrates it into `angleOut`.

## Cost

Two movies (350x350 @ 25 fps and 1920x1080 @ 30 fps) drawn every frame in a
6-body world: step 0.41 ms, sync 0.21 ms, draw 0.80 ms, HUD 1.14 ms - i.e.
movies are *cheap* next to the physics sync of 150 sprites. `GetMovieImage`
only decodes when a new frame is due, and the 1080p clip is downscaled by the
texture filter.

Watch the HUD: a per-frame changing number (`rot %+6.1f`) busts the cached
text texture and the HUD jumps from 1.1 ms to 4.6 ms. Sample every value on
the same 30-frame tick as the fps counter.

## How many movies can a frame carry?

Measured in demo2DMovie on the real screen (1920x1200 @ 60 Hz, 60 fps
budget 16.68 ms; step and sync are flat at ~0.4 + 0.3 ms whatever the movie
count, so everything below is video cost):

| movies | work | draw | fps | dropped |
|---|---|---|---|---|
| 2 (1x350px + 1x1920px) | 2.5 ms | 0.8 ms | 60 | 0 |
| 5 (3+2) | 3.4 ms | 2.2 ms | 54 | 5/599 (0.8%) |
| 10 (5x350px + 5x1920px) | 8.6 ms | 7.3 ms | 36 | 506/899 (56%) |
| **10 (10x350px)** | **2.6 ms** | **1.3 ms** | **60** | **0/599** |

The count is not the limit - the *resolution* is. Every frame uploads each
movie's decoded frame as a texture, so a 1920x1080 clip costs ~8 MB per
frame per instance; five of them saturate the upload path and every frame
misses a vsync even though the CPU still has 8 ms spare (frame gap median
33.36 ms = a guaranteed double frame). Ten 350x350 clips cost 1.3 ms and
lock at a clean 16.68 ms with sd 0.00.

Practical rule: encode a movie at the size it will be drawn. `size` scales
it on the GPU *after* the full frame has been decoded and uploaded, so it
does not reduce the cost.

Also note `preloadsecs = 1` per movie: ten movies spend about a second
pre-buffering on their first draw, which lands in the first frames (the
declared `fps` = frames/elapsed is dragged down by it while the vbl gaps
stay at 16.68 ms - trust the gaps and the drop count, not the mean fps).

## Transparency: only the .avi has alpha

`movieStimulus`'s default file (used when `filePath` is empty) is
`stimuli/monkey-dance.avi`, and that is the clip with a **transparent
background**. Check the bundled files before blaming the draw path:

| file | codec / pix_fmt | alpha |
|---|---|---|
| `monkey-dance.avi` | PNG in AVI, `rgba`, 320x320 @ 25 fps | **yes**, corner pixel `0 0 0 0` |
| `monkey-dance.mp4` | H.264, `yuv420p`, 350x350 @ 25 fps | no, corner pixel `0 0 0` (opaque black) |
| `monkey.mp4` | H.264, `yuv420p`, 1920x1080 @ 30 fps | no |

Verify a file from the shell rather than by eye:
`ffprobe -show_entries stream=codec_name,pix_fmt` and then read the corner
pixel of a decoded frame (`ffmpeg -frames:v 1 out.png`, 4 bytes per pixel
RGBA -> `0 0 0 0` means transparent).

Nothing needs changing in the class: `pixelFormat` defaults to `[]`, which
PTB resolves to RGBA8, and `draw()` blits the movie texture through
`Screen('DrawTexture')` with the screenManager's
`GL_SRC_ALPHA / GL_ONE_MINUS_SRC_ALPHA` blending, so an RGBA movie shows
the background through it. Putting an H.264 `.mp4` in a scene gives an
opaque black rectangle - which is very visible against a dark arena and
easy to mistake for a blending bug.

See `~/Code/Training/demo2DMovie.m` for the worked example (`nMovies`
option, grid start positions, cycling video files and sizes).

## Playback pacing: pause + rewind is NOT a restart

`Screen('PlayMovie', mv, 0)` stops the playback clock but **not** the frame
queue: while the movie is paused, `Screen('GetMovieImage')` keeps handing out
the preloaded textures, one per call. Polling once per flip therefore plays
the clip at the display refresh rate (0.92 s @ 25 fps = 23 frames flushed in
23 flips at 60 Hz), then returns `-1` forever and leaves `buffertex` frozen on
the last frame. Task-level symptom: *"plays a few frames too quickly on the
first trial, then stays static"*.

Before changing the class, probe the engine directly: a 20-line raw-PTB script
(`OpenMovie` -> `PlayMovie`/`SetMovieTimeIndex` -> a `GetMovieImage` loop that
prints its `ti` output per call) shows whether the fault is the class or
GStreamer, and the loop-mirroring harness above then proves the fix at the
task level. Guessing at a stimulus class from the symptom wastes a lot of
time; the engine is cheap to interrogate.

Rules:

* `update()` must pause, `Screen('SetMovieTimeIndex',mv,0)` **and set
  `needPlayMovie = true`**, so `draw()` re-issues
  `Screen('PlayMovie',mv,1,loopStrategy)` on the first frame of the next
  presentation. Arming the flag only in `loadMovie()` means playback happens
  exactly once and every later trial is frozen.
* `draw()` blocks on that first fetch (`GetMovieImage(...,1,...)`) so the
  trial starts on frame 0 instead of waiting for the decoder mid-trial; from
  then on honour the `blocking` property (0 = non-blocking, so other stimuli
  keep animating).
* A `-1` return means the movie is stopped at its end and no frame will ever
  arrive; rewind + `PlayMovie(1)` + refetch (only when `loopStrategy > 0`)
  instead of sitting on the last frame.
* Never "just fetch one frame" from a paused movie to advance it — that is
  the bug, not a shortcut.

## Measuring what was actually shown

`Screen('GetMovieTimeIndex', mv)` is the playback **clock**, not the frame
identity — sampled per draw it can sit at a near-constant value. Use the
second output of `GetMovieImage`, `[tex, ti]`, which is the exact presentation
timestamp of the frame returned (`-1` when no new frame is ready). It carries
real values only when `specialFlags2Frame = 0`; `movieStimulus.frameTimeIndex`
stores it and `framesShown` counts delivered frames, so a harness or test can
assert "every presentation starts at 0.000 and delivers fileFps frames".

`tests/movieTrialHarness.m` is the ready-made harness: it mirrors `runMOC`
(warm-up -> `update(stims)` -> blank with staggered `update(stims,i)` ->
draw/animate/flip), logs per-frame timestamps and reports NewFrames,
ActiveFPS, FirstTI, StaticTail and a verdict per trial. Use
`movieTrialHarness('nFiller',11,'isTime',0.25,'plot',true)` to mirror
optickaTest's 12 stimuli, and a short `isTime` (e.g. 0.1) to exercise the
"update() was never dispatched" path.

## MOC trial dispatch can skip the movie

`runExperiment.updateMOCTask` dispatches one `update(stimuli,i)` per blank
frame, but only while `blankTick <= n+2`. With 12 stimuli and `isTime` 0.25 s
at 60 Hz the movie (last stimulus) lands on the 14th of ~15 blank frames; one
dropped blank frame and it is never updated, so it stays paused at its end for
every later trial. `updateMOCTask` flushes the remaining stimuli
(`blankTick-2 .. n`) on the blank->stimulus switch, which also repairs any
other stimulus whose parameter change was never applied.

## Compressed movies start two frames late after a seek

After `SetMovieTimeIndex(mv,0)` the first frame delivered from an H.264 mp4 is
`2/fps` in (0.080 s at 25 fps, 0.0667 s at 30 fps): GStreamer needs the
B-frame reorder delay, and an explicit `fortimeindex = 0` fetch while paused
returns the same frame. PNG-in-AVI (`monkey-dance.avi`) starts exactly at
0.000. Do not chase this as a class bug — encode all-intra/PNG if the first
frames matter. `blocking = 1` is also unusable for smooth playback here: it
stalls ~500 ms at the loop point and runs ~16 fps, so keep the default 0.

## Class knobs and robustness that come with the pacing fix

* `blockFirstFrame` (default `true`) fetches the first frame of each
  presentation with `waitForImage = 1`. Measured cost: ~4-6 ms for the 320x320
  AVI, ~20 ms for a 1920x1080 mp4 (texture upload), which can drop the first
  stimulus frame. Set it `false` when the onset budget matters more than
  starting on frame 0 — with H.264 the clip starts 2 frames in anyway.
* `count` is estimated as `round(duration*fps)`. Asking `OpenMovie` for the
  real count walks every frame, so long clips pay a slow setup for a number
  only used in log lines.
* `checkfilePath` falls back to the default movie when an explicit `filePath`
  does not exist. Without the fallback `filePaths` stays empty and `setup()`
  dies with a bare `Index exceeds array bounds` — the same trap hits any class
  whose default asset is resolved from `mfilename('fullpath')` and is missing.
* `frameTimeIndex` and `framesShown` are hidden from the UI panel and cleared
  by `reset()`, not by `update()`. `runMOC` resets the stimuli when it finishes,
  so read `framesShown` (or log timestamps) *during* the run, not after it.

## Verifying the fix in the real task, not just the harness

The harness proves the mechanism; a task-level run proves the integration.
Temporarily subclass the stimulus in a scratch folder and use it in a copy of
`optickaTest` (keep the class name `movieStimulus` for the parent):

```matlab
classdef logMovie < movieStimulus
	properties, log double = zeros(0,2); end
	methods
		function me = logMovie(varargin), me@movieStimulus(varargin{:}); end
		function draw(me)
			draw@movieStimulus(me);
			if me.isVisible; me.log(end+1,:) = [GetSecs me.frameTimeIndex]; end
		end
	end
end
```

Split the log into presentation periods at gaps > 0.15 s and report per period
`newFrames`, `firstTI`, `span` and `(newFrames-1)/span`. Healthy output: every
period starts at 0.000 and runs at the file rate (~24.4 fps for a 25 fps clip
on a 60 Hz screen); the bug shows period 1 with 23 frames in 0.38 s followed by
a 0.6 s static tail and later periods with no new frames at all.
