# Constant-speed path animation (arc-length resampling)

For a stimulus that must travel a parametric curve at a fixed tangential speed
(°/s), stepping the curve parameter at the frame rate is wrong: speed then
varies with local curvature. Resample by arc length instead.

## Recipe

1. Sample the parametric curve densely over one period (≥2048 samples per
   period, scaled by the highest frequency component).
2. Build the cumulative chord-length table:
   `s = [0 cumsum(hypot(diff(x),diff(y)))]`; total length `L = s(end)`.
3. Decide the frame count:
   - `totalTime` empty (one closed curve):
     `nFrames = round(L / (abs(speed)/fps))`, then `dS = L/nFrames`.
     Using `L/nFrames` (not `speed/fps`) makes the loop close exactly; the
     actual speed is `dS*fps` — expose it as `speedActual`.
   - `totalTime` set: `nFrames = round(totalTime*fps)`, `dS = abs(speed)/fps`;
     the path wraps at `L`, so speed stays exact and duration is honoured.
4. Place frames at `mod(directionSign * (0:nFrames-1) * dS, L)` and interpolate
   `x`, `y` from the arc-length table.
5. Recover the curve parameter by interpolating the dense parameter array
   against `s`. Normalised arc length (`s/L * 2π`) equals the parameter only for
   a circle — do not report it as τ.

## Accuracy gotchas

- Chord length underestimates arc; with dense samples the error is ~1e-6
  relative and a circle's radius stays constant to ~5e-6°.
- At a cusp the chord between two consecutive frames can be far shorter than
  `dS` (a 5:6 figure can approach zero). Test constant speed on the **median**
  chord, or verify every frame satisfies the analytic curve — never assert
  `max|chord-dS| < tol`.
- Frame samples can miss a geometric extremum by up to ~`dS/2` per axis, so
  extent assertions need a tolerance tied to `dS`, not 1e-6.
- Flip Y when the target convention is +Y down: `y = cy - A*sin(b*τ)` for a
  standard maths orientation.

## Reference numbers (sanity checks)

1:1 circle, size 10°, speed 10°/s at 60 Hz: `L = π*10 ≈ 31.416°`, 188 frames,
duration 3.13 s, `speedActual ≈ 10.026`, radius 5.000 ± 5e-6.
