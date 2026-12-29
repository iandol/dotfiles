# LabStreamingLayer in Opticka (liblsl-Matlab, LSLManager, TittaLSL)

Depth for communication managers that speak LSL. The class-level rules
(constructor dependency check, namespacing, one shared liblsl, no display-loop
timers) are in SKILL.md; this file carries the library quirks and the API
surface of the Opticka wrapper.

## Dependency: liblsl-Matlab

- Clone as a sibling of opticka (`~/Code/liblsl-Matlab`); `addOptickaToPath`
  adds the folder root **and** its `bin/` subfolder. `LSLManager` reaches the
  toolbox via `exist('lsl_loadlib','file')` / `which` and throws
  `LSLManager:missingDependency` in the constructor when absent.
- Build with `matlab -batch "cd('<clone>'); build_mex"` → 67 `.mex*` in `bin/`.
  `lsl_loadlib` expects `bin/liblsl.so` (or platform equivalent) plus headers
  under `bin/include/lsl/`; if its auto-download fails, copy the matching
  liblsl shared library and the `lsl/*.h` headers there from a release or from
  Titta (the 1.16.2 library works; mex files link the SONAME).
- **GCC 15 / C23 build break**: upstream `mex/lsl_*.c` fail with
  `assignment to 'lsl_*_t' from incompatible pointer type` because the macros
  splat a `void**` into a function pointer of the right type. Fix the casts
  (`(lsl_x_t)*pTmp` instead of `(lsl_x_t*)*pTmp`, likewise for `(*pTmp)` forms)
  or add `-Wno-error=incompatible-pointer-types` where `build_mex.m` builds the
  mex command; the build then completes all 67 mex files.
- **Version encoding**: `lsl_library_version(lib)` returns `116` for liblsl
  1.16 (major*100 + minor, not 11602). Format as `floor(v/100)` and
  `mod(v,100)`; do not print the integer raw.

## liblsl-Matlab API quirks

- `lsl_outlet.wait_for_consumers` mex is broken: the `.m` wrapper passes
  `(self.LibHandle, self.OutletHandle, timeout)` while the mex checks
  `nrhs == 2` and then reads `prhs[2]`, throwing *"2 input argument(s)
  required"*. Poll `have_consumers()` in a loop with a pause instead.
- `pushthrough` / `recover` mex require **double** flags, not logical
  (`mxGetClassID` rejects logical); convert with `double(...)`.
- `lsl_inlet.pull_sample` returns empty until `open_stream(timeout)` has been
  called. Set `postprocessing` / `set_postprocessing` and clock source before
  opening; `time_correction` gives the remote-clock offset after open.
- Creating a stream: `si = lsl_streaminfo(lib, name, type, nch, srate, fmt,
  sourceId)`; attach metadata by walking `lsl_xml_ptr(lib, si)` (append child
  `desc` → `channels` → `channel` → `label`/`unit`/`type`, plus top-level
  `manufacturer`, `model`); `si.as_xml()` serialises it. Discovery with
  `lsl_resolve_byprop(lib, 'name'|'type'|'source_id', value, 1, timeout)`;
  `lsl_resolve_all(lib, timeout)` for everything.
- `lsl_local_clock(lib)` is LSL time; store the offset `lslTime - GetSecs` when
  opening so PTB timestamps can be converted both ways.
- **Outlets must stay referenced.** Destroying the `lsl_outlet` object withdraws
  the stream from the network; keep data-outlet, inlet and metadata handles on
  class properties and destroy them explicitly in `close()` (also reset the
  handle flags so repeated `open()`/`close()` are safe).

## TittaLSL evaluation and coexistence

TittaLSL is the LSL support in Titta (dcnieho/Titta `LSL_streamer`):

- Package-scoped `TittaLSL.*` with mex files `TittaLSLMex_v1/v2` — no name or
  file collision with liblsl-Matlab's `lsl_*` mex files.
- Streams it produces: names `Tobii_gaze`, `Tobii_externalSignal`,
  `Tobii_timeSync`, `Tobii_positioning`; source IDs
  `TittaLSL:Tobii_<stream>@<serial>`; its `Receiver` **rejects any source ID
  that does not start with `TittaLSL:Tobii_`**. Do not reuse those names/IDs for
  Opticka streams; use `Opticka...` names and `Opticka:<stream>@<uuid>` IDs.
- It bundles its own library `TittaLSLMex/+TittaLSL/+detail/liblsl.so.1.16.2`
  (SONAME `liblsl.so.2`). That is the real collision risk: if TittaLSL loads
  first, a later `lsl_loadlib()` maps liblsl-Matlab's separate `bin/liblsl.so`
  as a **second** liblsl in the MATLAB process (two discoverers/responders,
  broken multicast/clock behaviour). If liblsl-Matlab loads first, Titta's mex
  reuses that library because the SONAME matches.
- Fix: with `shareWithTittaLSL` (default true), make a temp shim folder holding
  `liblsl.so` (symlink on Unix, copy on Windows) to Titta's
  `liblsl.so.1.16.2` plus an empty `include/`, and point `lsl_loadlib` at it.
  Both load orders then leave a single liblsl mapping — verify with
  `maps` / `/proc/<pid>/maps` or `lsl_get_dll`.
- TittaLSL's shipped mex segfaulted MATLAB at process exit on R2026b/Linux even
  when LSLManager was never loaded; this is not caused by the wrapper. Do not
  route general-purpose LSL through TittaLSL: it is Tobii-specific and its
  receivers only accept its own stream format. Use liblsl-Matlab for general
  LSL and only borrow Titta's library file for the shared-lib shim.

## LSLManager surface (`communication/LSLManager.m`)

- Subclass `optickaCore`; defaults `streamName` an Opticka name, `streamType`
  `Markers`, `channelCount` 1, `sampleRate` 0, `channelFormat` `cf_float32`,
  `sourceId` generated `Opticka:<type>@<uuid>`. `open()` creates the primary
  outlet from those properties; `close()` destroys every outlet/inlet and
  clears buffered state. Errors during `parseArgs` are swallowed, so validate
  option values in the setters or at use.
- Outlets: `createOutlet(name, type, nch, srate, fmt, sourceId, desc, start)`,
  `destroyOutlet`, `hasOutlet`, `startOutlet`, `stopOutlet`, `isStreaming`,
  `pushSample(name, sample, timestamp)`, `pushChunk(name, chunk, timestamps)`
  (`chunk` = channels × samples), `haveConsumers(name)`,
  `waitForConsumers(name, timeout)` (polls `have_consumers`), `getOutletInfo`.
- **Text messages use `cf_string` streams** (no separate `sendText`): create an
  outlet with format `cf_string` (or set the primary outlet's `channelFormat`)
  and call `pushSample(name, 'text', ts)`; a char row or cellstr is accepted
  and converted sample-by-sample. `pushChunk` is numeric only, and buffered
  `startRecording` rejects `cf_string` — use `pullSample` on an inlet for
  strings. A string stream's samples are length-prefixed in XDF, not numeric.
- **Strobed words are timestamped numeric samples on the primary outlet**:
  `sendStrobe(value)` (plus `sendTTL` / `timedTTL` / `strobeServer` aliases)
  stamps with the current LSL clock and pushes one sample; `prepareStrobe`
  stages and `triggerStrobe` sends. Default `cf_float32` represents integers
  exactly up to 2^24, so 8/10/12-bit event words are safe; set `cf_int32` or
  `cf_double64` if larger words are needed. Fixation/response helpers send
  DTL codes 3/4/6/5. Use `pushSample(name, value, explicitTimestamp)` when the
  event time must be exactly controlled rather than read from the LSL clock.
- Inlets: `findStreams` / `resolveStreams` / `resolvePredicate`,
  `createInlet`, `openStream`, `closeStream`, `pullSample`, `pullChunk`,
  `timeCorrection`, `setPostprocessing`, `getInletInfo`.
- Buffered reception (`startRecording` / `update` / `stopRecording`,
  `isRecording`, `bufferSize`): poll-drain by default — `peekN`, `consumeN`,
  `peekTimeRange`, `consumeTimeRange`, `clearBuffer`, `clearTimeRange`. Timer
  updates are optional (`useTimer`, `timerPeriod`) and off by default so
  display loops never gain a timer callback.
- **Opticka strobe/IO contract**: `prepareStrobe`, `sendStrobe`, `triggerStrobe`,
  `resetStrobe` (plus convenience `sendTTL`/`timedTTL`). `runExperiment` uses
  `strobe.device = 'lsl'` in `configureIO` to construct the manager (name set
  from the experiment `name` when real), call `open(io)` and log the outlet;
  `ioManager.get.type` maps `LSLManager` to `'LSL'`. The post-flip strobe list
  checks `matches(me.strobe.device, {'labjackt','nirsmart','lsl'})`.
- **Titta-compatible gaze outlet**: `createGazeOutlet(name, rate)` creates a
  37-channel `double64` stream of type `Gaze` (18 left + 18 right fields +
  `device_time_stamp`), with `<desc><channels><channel><label>` names matching
  Titta's fields (`gaze_point.left_eye`, `gaze_point.user`,
  `pupil_diameter`, `pupil_validity`, `gaze_origin`, `eye_openness`,
  `eye_openness_validity`, same `right_*`, `device_time_stamp`) so a Titta
  receiver/analysis can consume it; `pushGaze` accepts either a Titta-gaze
  struct or a 37-element vector and a timestamp. Default rate 90 Hz (120 for
  newer trackers); channel layout lives in one private mapping helper so the
  metadata labels and sample vector cannot drift apart.

## Tests

- `tests/LSLManagerTest.m` (tag `CI`, self-skips if liblsl-Matlab is absent):
  constructor dependency check, outlet→inlet round trip, chunk push/pull,
  XML metadata + discovery, buffer peek/consume/time-range/clear, strobe IO
  contract, 37-ch gaze, string streams, outlet lifecycle, timer recording.
- `tests/LSLManagerLabRecorderTest.m` (tag `labrecorder`): end-to-end against a
  live LabRecorderCLI, or against an already-running LabRecorder GUI/CLI when
  `LABRECORDER_RCS_PORT` is set (attach mode); see `matlab-tests-opticka`
  `references/labrecorder-integration-tests.md`. The recording test runs for
  ~5 s and covers four streams: Markers (explicit markers plus strobed words
  through `sendStrobe`/`prepareStrobe`+`triggerStrobe`/`sendTTL`), 3-ch 100 Hz
  EEG, 37-ch Gaze and a `cf_string` Text stream; the verified XDF is copied to
  `~/OptickaFiles/SavedData/LSLManagerLabRecorderTest/` and its path printed.
