# Migrating Opticka's `*Out` runtime properties off `addprop`

Every stimulus `setup()` creates a **dynamic** property (`addprop`) for every public property
plus an `Out` twin, then copies the value into it. A dynamic read costs **~11 us** against
**0.055 us** for a declared property (~200x), and `draw()` performs 4-6 of those reads per
stimulus per frame. This is the single largest per-frame cost in the stimulus layer.

## What MATLAB permits (verified with a two-class probe)

| approach | read cost | call sites | note |
|---|---:|---|---|
| `addprop` dynamic property | **10.8-11.6 us** | - | the status quo |
| declared property on `baseStimulus` | **0.055 us** | **unchanged** | the only option that keeps `me.angleOut` syntax |
| struct-of-values (`me.out.angle`) | **0.63 us** (measured, not guessed) | hot paths only | ~17x faster than dynamic but **~10x slower than a declared property**; keeps the public API via Dependent aliases |
| `containers.Map` | slower than a struct field | every call site | worst of both |
| `subsref` override serving `*Out` | ~1-2 us/access | unchanged | intercepts *all* property access, only 5-10x |

A subclass **cannot** define a property access method for an inherited property:

```
Cannot specify a set function for property 'xOut' in class 'PChild',
because that property is not defined by that class.
```

So a declared property can only be introduced on `baseStimulus` if it has **no per-class
hook**. Names that carry a `SetMethod` need their setter body moved into `baseStimulus` as a
`set.XOut` that delegates to an overridable template method (`applyXOut`), with each class's
existing `set_XOut` body moved out of `setup()` and into a methods block as `applyXOut` (see
"The setters are nested functions" below — a rename alone is not enough). That is stage 2,
below.

## Stage 1 recipe (no hooks move, behaviour identical)

1. Declare the hook-free names once on `baseStimulus`:

```matlab
properties (Transient = true)
	angleOut
	phaseOut
	modulateColourOut
end
```

   `Transient` is not optional: dynamic properties were never serialised, so declared ones
   must be Transient for saved `.mat` files to stay identical. `angleOut` is read by 18
   classes and declared nowhere else; `phaseOut` and `modulateColourOut` are equally
   hook-free. A name already declared by a subclass (`annulusStimulus` declares `sizeOut`,
   `colourOut`, `lineWidthOut`) cannot also be declared on the base — remove the subclass
   declaration when that name migrates.

2. In every class's `setup()` `addprop` loop add two guards:

```matlab
for j = 1:numel(fn)
	if endsWith(fn{j},'Out'); continue; end          % or you create angleOutOut
	if ~matches(fn{j}, me.ignoreProperties)
		p = [];
		if isempty(findprop(me,[fn{j} 'Out'])); p = addprop(me,[fn{j} 'Out']); end
		if strcmp(fn{j},'size'); p.SetMethod = @set_sizeOut; end   % keep p defined
		...
		me.([fn{j} 'Out']) = me.(fn{j});   % still initialises the declared property
	end
end
```

   The `addprop` call appears in **two spellings** in this codebase — `me.addprop([fn{j}
   'Out'])` and `addprop(me,[fn{j} 'Out'])`. A transform that handles one leaves the other
   throwing `'angleOut' is already defined as a property` at setup.

3. No other change is needed: `removeTmpProperties()` already guards with
   `isa(m,'meta.DynamicProperty')`, and `isprop(me,'angleOut')` stays true.

## Measured effect of stage 1 (A/B, same session)

| measurement | before | after | change |
|---|---:|---:|---:|
| `angleOut` read | 10.815 us | **0.055 us** | **x197** |
| `draw()` 11 stimuli (MOC set) | 1128.0 us | **941.1 us** | **-16.6 %** |
| `draw()` 2 stimuli (behavioural set) | 400.2 us | 392.9 us | -1.8 % |
| `animate()` 11 stimuli | 678.4 us | 671.7 us | -1.0 % |
| `update()` 11 stimuli | 61.48 ms | 60.72 ms | -1.2 % |

The behavioural set barely moves because `fixationCrossStimulus` spends its reads on
`colourOut`/`lineWidthOut`, which are still dynamic. `update()` does not improve at all: its
62 ms is geometry and `Screen('Rect', ...)`, not property reads.

## Stage 2: the full shape for hook-carrying names

The declared block grows to every hook name, and it must be `SetObservable`:
`polarGratingStimulus`/`polarBoardStimulus` attach `addlistener(me,'sizeOut','PostSet',...)`,
and a non-observable declared property makes their `setup()` fail. The classdef attribute is
spelled `SetObservable` — writing `Observable` is rejected with `Illegal attribute
'Observable'`.

```matlab
properties (Transient = true, SetObservable = true)
	xPositionOut  yPositionOut  sizeOut  tfOut  sfOut  alphaOut
	colourOut  colour2Out  alpha2Out  reverseDirectionOut  ...
	%> >0 while a declared *Out setter is executing; makes the assignment the
	%> template performs store directly instead of re-entering the setter
	outWriteDepth_ double = 0
end

methods
	function set.sizeOut(me,value)
		if me.outWriteDepth_ > 0; me.sizeOut = value; return; end
		me.outWriteDepth_ = me.outWriteDepth_ + 1;
		try
			applySizeOut(me,value);          % the class' old set_sizeOut body, verbatim
		catch ME
			me.outWriteDepth_ = 0; rethrow(ME);
		end
		me.outWriteDepth_ = 0;
	end
end

methods (Access = protected)
	function applySizeOut(me,value); me.sizeOut = value; end   % default: plain store
end
```

**The recursion law.** MATLAB suppresses set-method re-entry only for an assignment written
directly in the set-method body. An assignment inside a method the setter *calls* re-enters
the setter: `set.sizeOut` → `applySizeOut` → `me.sizeOut = v` → `set.sizeOut` → ... and the
run dies with `Out of memory. The likely cause is an infinite recursion`. The depth guard
makes the template's assignment the direct case, so per-class bodies (including their
degree→pixel conversions) stay verbatim.

**The setters are nested functions, not methods.** `set_sizeOut` and friends are defined
*inside* `setup()` and captured as handles (`p.SetMethod = @set_sizeOut`); the source even
comments that placing them as protected/private *set methods* "trigger recursions". Renaming
one to `applySizeOut` therefore does **not** create a method the base class can dispatch to —
it stays a closure scoped to `setup`, the base's default `applyXOut` (plain store) wins, and
the per-class transformation is silently dropped.

So per class the work is: **move** the body out of `setup()` into a
`methods (Access = protected)` block (the author's recursion warning applies to `set.X`
access methods, not to a plain method, and the depth guard covers the re-entrant store),
delete the
`p.SetMethod = @set_XOut` wiring and any `p.SetObservable = true` line from the addprop loop
(with `p = []` they throw), and leave `cOut`/`c2Out` alone — they are wired in `if
strcmp(fn{j},'c')` branches whose property does not exist, so migrating them only adds dead
properties.

Stage-2 measurement (18 names, 2-stimulus set only): `angleOut` read 0.055 us; `draw()`
**400 → 209 us (-48 %)**; `update()` 1226 → 1034 us (-16 %). **Those numbers are from a build
that was semantically broken** (see the silent failure below) — they show the size of the
prize, not a result you can merge.

**The failure mode is silent, not loud.** With the closure left in place, ten of eleven test
stimuli still constructed and drew — at the wrong size — because `sizeOut` was stored in
degrees instead of pixels (`me.sizeOut = value*me.ppd` never ran). Only `logGaborStimulus`
threw, and only because its empty `sizeOut`-derived `fieldSize` reached
`CreateProceduralSmoothedDisc` (`You must provide "windowPtr", "width" and "height"!`).
Instrumenting the base setter makes it visible immediately:

```
SET sizeOut value=2 depth=0    <- set.sizeOut fired
SET sizeOut value=2 depth=1    <- nested store, value still 2, not 2*36 ppd
--- after assign: sizeOut=2 szPx=[]
```

Speed reveals none of it: the broken build measured *faster* (`draw()` 400 → 209 us).

**Validation gate before any stage-2 claim.** After `setup()`, assert per class that
`sizeOut == size*ppd`, `szPx == sizeOut`, `fieldSize` is non-empty for masked stimuli, and
that `animate()` still offsets `mvRect` by `dX_`. A property-value snapshot per class, before
and after the change, is the only trustworthy check; draw timings are not.

Three classes migrated (disc, gabor, grating) — the transform-heavy ones — measured
on the same builds (`bench/bench_out3.m`):

| measure | dynamic | struct |
|---|---:|---:|
| `sfOut` / `contrastOut` read | 10.72 / 10.78 us | **0.62 / 0.58 us** |
| `draw()` 1 gabor | 91.0 us | **39.5 us** (-57 %) |
| `draw()` 1 grating | 94.8 us | **58.5 us** (-38 %) |
| `draw()` 1 disc | 49.5 us | **33.9 us** (-32 %) |
| `draw()` 6 gabors, per stimulus | 98.0 us | **38.9 us** (-60 %) |
| mixed 11-stimulus `draw()` | 948.4 us | **835.5 us** (-12 %) |

The per-class gain tracks how many dynamic reads its `draw()` performs: gabor reads
five (`sfOut`, `spatialConstantOut`, `contrastOut`, `aspectRatioOut`, `colourOut`),
disc one. A class that reads none gains only from `update()`.

**Loop-level overhead** (`bench/bench_loop.m`: 11 stimuli = 6 gabor + 3 grating + 2 disc,
400 flips at 60 Hz, loop body = animate+draw):

| | dynamic | struct |
|---|---:|---:|
| loop body CPU, median | 1.911 ms | **1.430 ms** (-25.2 %) |
| loop body CPU, p95 | 2.389 ms | **1.916 ms** (-19.8 %) |
| CPU as % of 16.68 ms ifi | 11.46 % | **8.57 %** |
| slack per frame | 14.770 ms | **15.251 ms** |
| late flips | 0/395 | 0/395 |

This is the number to quote for a task: **headroom per frame**, not run length. With a
quarter of the budget in use, both builds miss nothing, so no dropped-frame claim is
available — say that plainly instead of implying a timing fix.

**Differential test that caught a real bug in this migration:** dump every `*Out` plus
`scale`, `szPx`, `szD`, `phaseIncrement`, `driftPhase`, `gratingSize`, `res`, `sfCache`,
`sfRecurse` on both builds and diff. 89 values, 0 differences — but the first run showed
`sigmaOut` existing only in the struct build, because it was declared as an alias for a
class (`gaborStimulus`) that has no `sigma` property at all. Declaring an alias creates a
property that did not exist before; `isprop` answers change, and any code branching on
`isprop(me,'xOut')` changes behaviour. Only alias names whose source property exists.

### The pre-`setup()` contract is where aliases diverge

The value dump compares objects *after* `setup()`. The aliases differ from the dynamic
properties they replaced in a state the dump never samples — construction. A dynamic `*Out`
property did not exist until `setup()` ran, so `isprop(me,'sizeOut')` was **false** on a
fresh stimulus. A declared or Dependent alias is **true** from the moment the object exists,
and reading it either returns an uninitialised `[]` or throws:

```
Unrecognized field name "sizeOut".
Error in discStimulus/get.sizeOut
Error in baseStimulus/getP            <- isprop(me,[name 'Out']) && ~isempty(...)
```

Two call sites carry every pre-`setup()` decision and both assume absence-means-fallback:

* `baseStimulus.getP` does `if isprop(me,[name 'Out']) && ~isempty(me.([name 'Out']))` — it
already tolerates an empty value, **provided the getter returns `[]` instead of throwing**.
* `dotsStimulus.get.nDots` branches on `~me.inSetup && isprop(me,'sizeOut')` and computes
  from `sizeOut`/`dotSizeOut`; it needs an explicit `&& ~isempty(me.sizeOut)` or it returns
  `0` instead of `round(density*size^2)`.

So every alias getter is written defensively, which is the shape to generate from the start:

```matlab
function v = get.sizeOut(me)
	if isfield(me.out,'sizeOut'); v = me.out.sizeOut; else; v = []; end
end
```

This is exactly the class of regression that speed and the value dump both miss: after
`setup()` every number is identical (536 values, 0 differences) while three pre-existing
tests fail on the fresh object. Run the per-class suite per batch, not once at the end:

```matlab
t = runtests({'tests/DiscStimulusTest.m','tests/BaseStimulusTest.m'});
fprintf('%d passed, %d failed\n', sum([t.Passed]), sum([t.Failed]));
for i = find([t.Failed])
	fprintf('### %s\n', t(i).Name);
	r = t(i).Details.DiagnosticRecord; fprintf('%s\n', r(1).Report);
end
```

Filter failures with `find([t.Failed])` after running the file; a `{'Name', ...}` selector
passed to `runtests` is rejected here (`Expected a string scalar or character vector for the
parameter name`). Then confirm the same tests pass on the untouched branch before blaming the
migration — `git checkout <baseline> -- stimuli/` and re-run, restoring afterwards.

### Batch results and per-class selection

Twelve of 21 classes migrated (`disc`, `gabor`, `grating`, `fixationCross`, `spot`, `dots`,
`bar`, `checkerboard`, `revcor`, `example`, `movie`, `logGabor`). `draw()` cost, same
session, 800 reps:

| class | dynamic | struct | | class | dynamic | struct |
|---|---:|---:|---|---|---:|---:|
| gabor | 98.3 | 47.1 (-52 %) | | revcor | 59.4 | 43.8 (-26 %) |
| grating | 101.3 | 64.5 (-36 %) | | example | 109.3 | 80.2 (-27 %) |
| fixationCross | 322.9 | 230.0 (-29 %) | | logGabor | 88.6 | 70.2 (-21 %) |
| dots | 113.6 | 82.3 (-28 %) | | disc | 56.6 | 43.9 (-22 %) |
| spot | 124.1 | 101.7 (-18 %) | | checkerboard | 136.2 | 123.5 (-9 %) |
| bar | 21.9 | 21.5 (-2 %) | | movie | 71.6 | 70.8 (-1 %) |

Total 1303.8 -> 979.5 us (-24.9 %). **Pick classes by `*Out` reads inside `draw()`** — count
them with a regex over the `draw` body before starting. `bar` and `movie` read none, so they
migrate cleanly and gain ~0; migrating them is churn. `fixationCross` is the most expensive
draw in the library (322 us) and the biggest absolute win (-93 us).

Loop overhead with an 11-stimulus mixed set (2 gabor, 2 grating, 2 dots, 2 checkerboard,
fix, spot, bar), 400 flips at 60 Hz: **2.383 -> 1.879 ms per frame (-21.2 %)**, 14.29 % ->
11.26 % of the 16.68 ms budget, 0 late flips both ways.

### Do not share one transform template across classes unexamined

A helper that emitted the standard RGBA/alpha colour case (`getP` alpha, 3/4/1-element
handling, `*OutTemp` guard) broke `barStimulus`, whose colour setter has no `colourOutTemp`
property at all: `Unrecognized field` at construction. Copy each class's setter body
verbatim, then run one construction test per class — the differential value dump catches
wrong values, but only instantiation catches a template that invented a property.

### Batch 3: the colour/polar family

`colourGrating`, `polarGrating`, `polarBoard`, `ndots`, `image`, `aprilTag`, `dotline` — 19 of
21 classes now migrated (`apparentMotion` and `targetInducer` excluded: no draw-time `*Out`
reads, and `targetInducer` uses `obj` as its handle name throughout).

| class | dynamic | struct | | class | dynamic | struct |
|---|---:|---:|---|---|---:|---:|
| polarBoard | 160.8 | 80.7 (-50 %) | | image | 63.4 | 51.6 (-19 %) |
| colourGrating | 116.3 | 62.7 (-46 %) | | ndots | 35.2 | 32.2 (-8 %) |
| polarGrating | 118.3 | 65.0 (-45 %) | | dotline | 48.6 | 48.3 (-1 %) |
| aprilTag | 49.6 | 34.6 (-30 %) | | **batch total** | **592.2** | **375.1** |

These three carry the richest transform set: `colour`→`colourOut` RGBA resolution with an
alpha override and clamping, plus `PostSet` listeners `fixBaseColour`, `calculateScale`,
`calculatePhaseIncrement` — all now explicit calls in `setOut`. `polarBoard` keeps its own
`sf` formula (`value * (ppd*3*(1/ppd)) * scale`) and `sf2` rounding. The hooks are named
`set_cOut`/`set_c2Out` but are wired to `colour`/`colour2`; `c`/`c2` are **not properties**,
so a hook-name census over-reports what exists — filter by the actual property list.

Mixed 11-class loop at 60 Hz (one of each family): **2.698 → 2.026 ms per frame (-24.9 %)**,16.17 % → 12.15 % of budget, and the run's only late flip disappeared (1/395 → 0/395).
Cumulative mixed 11-stimulus `draw()`: 1128 us (dynamic) → 948 (stage 1) → 835 (batch 1+2)
→ 631 us (batch 3), i.e. **-44 % against master**.

## The struct alternative (tested, works)

Because the transform bodies are closures the base class cannot dispatch to, a much simpler
design sidesteps the whole problem: put every runtime value in **one Transient struct** and
own the transforms in a single method.

```matlab
properties (Transient = true, SetAccess = private)
    out struct = struct()      % me.out.sizeOut, me.out.colourOut, ...
end
properties (Dependent = true)  % compatibility aliases, one per name
    sizeOut
    colourOut
end
function me = setOut(me, name, value)   % ONE switch owns every transform
    switch name
        case 'size'
            me.out.sizeOut = value * me.ppd;
            me.szD = value; me.szPx = me.out.sizeOut; ...
        case 'colour' ...
    end
end
function v = get.sizeOut(me)   % guard: [] before setup(), see below
    if isfield(me.out,'sizeOut'); v = me.out.sizeOut; else; v = []; end
end
function set.sizeOut(me,v); me = setOut(me,'size',v); end
```

No property hooks, so no recursion law and no closure/dispatch problem; transforms are
explicit, testable, and one function instead of 7 nested closures. Measured in `discStimulus`
(`bench/bench_out.m`, same script against both builds, ppd 36):

| measure | dynamic `addprop` | struct `me.out.x` | declared prop |
|---|---:|---:|---:|
| `colourOut` read | 10.83 us | **0.63 us** | 0.058 us |
| `sizeOut` via public API | 10.67 us | **0.59 us** | - |
| `draw()` 1 disc | 47.4 us | **35.5 us** | - |
| `draw()` per stimulus (6) | 48.4 us | **35.9 us** | - |
| write `sizeOut = 5` | 388.2 us | **308.3 us** | - |
| write `colourOut = [1 0 0 .8]` | 165.3 us | **135.0 us** | - |

The struct is ~17x faster than a dynamic read but ~10x slower than a declared property
(0.6 vs 0.058 us), because it is a property read plus a field access. That is the price of
keeping per-class transforms without hooks. Writes get ~20 % cheaper too: a dependent setter
is a plain method call, cheaper than dispatching a dynamic property's `SetMethod`.

Trade-offs to state when proposing it:

- Every call site that *reads* a hot value must use `me.out.x` to get the gain; the dependent
alias is ~0.6 us, still fine but 10x the declared cost.
- `me.out` returns a struct value: `o = me.out; o.x = 1;` silently does not write back.
- `SetAccess = private` on `out` (or protected if subclasses write it) stops external code
  from replacing the struct wholesale, while the aliases keep the public API intact.
- Class-level migration only: a mixed 11-stimulus set barely moves (948.4 -> 946.7 us) when
  one of eleven stimuli is migrated, so report per-class numbers and the projection.

## Migration status

The struct design has been carried through **19 of 21 classes**; the three routes (declare
hook-free names, extract setters as methods, struct + dispatcher) reach the same place, and
the struct route is the one that works without a 100-function extraction.

| stage | mixed 11-stimulus `draw()` |
|---|---:|
| all dynamic (`master`) | 1128 us |
| stage 1, three declared names | 948 us |
| struct, batch 1+2 (12 classes) | 835 us |
| struct, batch 3 (19 classes) | **631 us (-44 %)** |

Not migrated, deliberately: `apparentMotionStimulus` and `targetInducerStimulus` — neither
reads any `*Out` inside `draw()`, and `targetInducer` uses `obj` as its handle name
throughout, so every body would be rewritten for no frame-time gain. `annulusStimulus`
already declared `sizeOut`/`lineWidthOut`/`colourOut` as real properties and never had the
problem. A class whose `draw()` reads no `*Out` will migrate cleanly and gain ~0 — check the
`draw` body before spending the effort, and say so rather than reporting the churn as a win.

## Reporting it honestly

State the per-class split, not just the headline: a change that halves the draw path of one
stimulus set can be invisible in the other, and `update()` will not move at all. The kernel
numbers above are what to quote; a 60 Hz task still misses the same handful of frames before
and after, so do not claim a dropped-frame improvement you did not see. A stage-2 prototype
that fails to construct one stimulus class is a review artefact, not a merge candidate — say
which classes ran and which threw.
