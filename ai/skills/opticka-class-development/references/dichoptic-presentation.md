# Dichoptic (per-eye) presentation in Opticka / PTB

One onscreen window, two independent back buffers. Everything below is
`screenManager` + raw `Screen()` drawing; no Opticka class has a per-eye flag,
so the eye is chosen by *which buffer you draw into*, not by a property.

## Stereo modes

| mode | hardware | layout |
| --- | --- | --- |
| 0 | none | both eyes see the same buffer — mono debug view, `switchChannel` is a no-op |
| 1 | quad-buffered stereo | mirror haploscope / shutter glasses / passive monitor |
| 2, 3 | frame-doubling | left/right compressed into top/bottom half |
| 4, 5 | split screen | left view in left half, right in right half (5 exchanges eyes) — mirror haploscope, dual displays |
| 6–9 | anaglyph | red/green, green/red, red/blue, blue/red |
| 11 | frame-sequential | PTB-generated shutter sync |

Pass it straight through: `screenManager('stereoMode',4)`.

## Buffer ids and switching

- `Screen('SelectStereoDrawBuffer', win, 0)` = **left eye**, `1` = **right eye**.
- `sM.switchChannel(ch)` wraps it; the `persistent` inside means an explicit
  argument is safest (`sM.switchChannel(0)` / `sM.switchChannel(1)` every frame).
- The call also *returns* the previously selected buffer, so do not read the
  return value as confirmation of the new one.
- In mono mode the call is silently ignored (no error), which is what makes
  `stereoMode 0` a usable debug view of the whole scene.

## The per-eye coordinate system

In split-screen stereo the onscreen window is the full physical width but each
**eye's drawing coordinate system is only half as wide**. PTB's
`Screen('Rect', win)` / `Screen('WindowSize', win)` already return that per-eye
rect; the physical window size does not.

Measured with a requested `[0 0 800 600]` window, mode 4, ppd 36:

- `Screen('Rect')` → `[0 0 400 600]`; a target at degrees `(0,0)` lands at
  per-eye (200,300) and therefore at physical columns 164–235 (left eye) or
  564–635 (right eye).
- Drawing at per-eye x = 400 (as if the window were 800 wide) lands on the seam
  and is clipped away.

So: never trust a caller-supplied window rect for the origin in stereo mode —
`screenManager` must take `Screen('Rect',win)` when `stereoMode > 0`.

## Frame structure

```matlab
if sM.stereoMode > 0
    sM.switchChannel(0); sM.drawBackground();   % each eye has its own buffer
    sM.switchChannel(1); sM.drawBackground();
else
    sM.drawBackground();                        % mono: ONE buffer, a second
                                                % fill erases the first stimulus
end
sM.switchChannel(circleChannel); circle.draw();
sM.switchChannel(crossChannel);  cross.draw();
sM.finishDrawing();
flip(sM, vbl + sM.screenVals.ifi*0.5);
```

`PsychImaging('OpenWindow', …)` is handed `backgroundColour` at open, so a flip
with the default `dontclear=0` clears to that grey anyway; the explicit fill is
for determinism, and its cost is two `FillRect` calls.

## The two target types

- **Empty circle / ring** — `Screen('FrameOval', win, colour, rect, penWidth)`.
  `penWidth` is in pixels and eats inwards from the outer radius, so `size`
  stays the outer diameter. `annulusStimulus` (`stimuli/`) wraps this for the
  normal stimulus API. The ring interior is untouched, so the background shows
  through — correct even over a non-uniform background.
- **Cross** — `fixationCrossStimulus` with `showDisk=false`; `size` is the total
  arm span and `lineWidth` the stroke. Its centre junction `gluDisk` uses
  `colour`, not `colour2`, so set both to the stimulus colour or you punch a
  background-coloured dot at the exact point the subject is aligning.

Design note: a 2° cross inside a 2° ring has its arm tips touching the ring
when aligned. That cues "aligned" by tip contact, not by perceived centring;
use `crossSize` a degree or so smaller than `circleSize` when the judgement
must be about the centre.

## Per-eye border (which eye sees what)

A frame around each eye's viewport is the cheapest way to prove the channel
mapping to a subject or an experimenter:

```matlab
function drawEyeBorder(sM, colour, widthPx, insetPx)
	r = InsetRect(sM.winRect, insetPx, insetPx);
	Screen('FrameRect', sM.win, [colour 1], r, widthPx);
end
```

- Use `sM.winRect`, which is the per-eye rect in stereo (see above), so in
  split-screen mode each half gets its own frame.
- Red for buffer 0 (left eye), green for buffer 1 (right eye); draw the
  borders AFTER the stimuli so a large stimulus cannot cover them.
- **Mono mode needs a second, inset frame.** `switchChannel` is a no-op with
  `stereoMode 0`, so drawing the left colour then the right colour leaves only
  the last one. Draw the left colour at inset 0 and the right colour inset by
  exactly `widthPx` (the pen is centred on the rect edge, so the two strokes
  abut without overlap) and both eye colours stay visible.
- Verifiable assertion: at ppd 38 a 0.25 deg border is 10 px, and a 10 px
  frame on a 400x600 viewport is exactly 19600 px of colour
  (`2*400*10 + 2*600*10 - 4*10*10`), with zero pixels of the other eye's
  colour in that half.

## Text on the instruction screen

Split-screen per-eye viewports are narrow (400 px = ~10.5 deg at ppd 38).
Anchor text at `sM.screenVals.leftInDegrees + 0.5`, not a fixed `-8`, and keep
long option lists for a full-width view.

## Verification

See the verification bullet in `SKILL.md`, and
`references/standalone-task-script.md` for the capture-and-measure recipe.
Expected values make a good assertion: at ppd 36, a 2° ring is a 72×72 px bbox
with ~226 dark pixels of perimeter and a background-grey interior; a 2° cross is
a 72×72 px bbox with ~2×72×lineWidth dark pixels.

In split-screen mode, capture the whole window and check each half separately:
the left half must contain only the left-eye stimulus, the right half only the
right-eye one. Any bleed means the channel switch or the per-eye rect is wrong.
