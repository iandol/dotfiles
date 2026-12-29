# Integration tests with a live LabRecorder (LSL → XDF)

Use when a test must prove an LSL producer works with a real consumer, not only
a liblsl loopback. LabRecorder 1.19+ ships a small official CLI that shares its
recording engine with the GUI and exposes a TCP remote-control server (RCS);
this recipe drives it from a MATLAB unittest and verifies the XDF it writes.

## Install LabRecorder (Linux, no sudo)

- CLI: `LabRecorderCLI-<ver>-Linux_x86_64.tar.gz` from the App-LabRecorder
  releases → extract under `~/.local/opt/LabRecorderCLI`, symlink
  `~/.local/bin/LabRecorderCLI`. It bundles its own liblsl (1.18), which
  interoperates with a liblsl-Matlab 1.16 producer.
- GUI: `dpkg-deb -x LabRecorder-<ver>-<suite>_x86_64.deb ~/.local/opt/LabRecorder`,
  symlink `~/.local/bin/LabRecorder` to `usr/bin/LabRecorder`, write a
  `~/.local/share/applications/LabRecorder.desktop` with absolute Exec/Icon
  paths (needs system Qt6, e.g. libxcb-cursor0). Do not need sudo.
- Test lookup: `LABRECORDER_CLI` env var, `command -v LabRecorderCLI`, then
  `~/.local/bin`, `~/.local/opt/LabRecorderCLI/bin`, `/usr/local/bin`,
  `/usr/bin`. In `TestClassSetup`: `assumeTrue` on the path found AND on
  `--help` containing `--rcs`, so older/missing installs skip, not fail.
- **Configure the GUI or RCS stays off.** The GUI searches the cwd, then
  `~/.config/LabRecorder/LabRecorder.cfg` (XDG AppConfigLocation), app-data
  dirs, then next to the binary. An extracted deb keeps its sample config
  under `.../usr/share/LabRecorder/`, which is NOT searched: launched without
  `-c` it shows a modal *"Config file not found — Continuing with default
  config"* dialog and leaves the **Enable RCS** checkbox unchecked, so no RCS
  port opens. Copy the sample to `~/.config/LabRecorder/LabRecorder.cfg`
  (`RCSEnabled=1`, `RCSPort=22345`) or launch with `-c <cfg>`; confirm with
  the ticked checkbox or `ss -ltn | grep :22345`.

## RCS protocol (LabRecorder 1.19)

Launch: `LabRecorderCLI --rcs --no-stdin --rcs-port <port> -o <file.xdf>
</dev/null >log 2>&1 & echo $!`. With `--rcs` the process stays alive after a
recording stops (so you can start another); `--no-stdin` keeps it from waiting
on a terminal.

- Transport: TCP, newline-terminated commands. Replies are bare `OK`,
  `WARNING ...` or `ERROR ...` **with no trailing newline** — read by polling
  `InputStream.available()`, not `readLine()`.
- Commands: `select all`, `select none`, `select <lsl predicate>` (e.g.
  `select name='X'`), `start`, `stop`, `update` (refresh stream discovery),
  `filename {root:dir} {template:name_%n.xdf} {run:N} {participant:...}
  {task:...}`.
- Semantics: `start` with nothing selected → `ERROR no streams selected`;
  `select` on an absent name → `WARNING no streams matched` (it resolves with a
  1 s timeout — retry after `update`); unknown command → `ERROR unknown
  command`. `stop` replies `OK` immediately and finalizes the file
  asynchronously; wait for `Finished <path>` in the redirected stdout log before
  reading the XDF. Streams that go idle at stop time log harmless
  `inactivity_timeout` warnings — do not assert the log is warning-free.
- **Samples timestamped after the stop instant are dropped.** Compute a base
  time in the past (`t0 = l.getLSLTime() - 1.0`), stamp every sample at
  `t0 + offsets`, and pause ≥0.3 s before `stop`; otherwise chunk/pushed data
  whose timestamps lie ahead of the stop time never appears in the file.
- The GUI runs the same RCS server (`RCSEnabled=1`, `RCSPort=` in its config).
  Under Xvfb: `xvfb-run -a -s '-screen 0 1024x768x24' LabRecorder -c cfg`.

## Attach mode: drive an existing GUI/CLI

Opt in with `LABRECORDER_RCS_PORT` (in MATLAB `setenv('LABRECORDER_RCS_PORT','22345')`).
The test class reads it in `TestClassSetup` and, when set:

- skips the CLI lookup / `--help` `assumeTrue` (only validates the port), so
  no LabRecorderCLI is needed;
- connects to `127.0.0.1:<port>`, never launches a process, and teardown only
  closes the socket — record `ctx.attached` and make cleanup skip the kill;
- points the recording into its temp dir with the RCS command
  `filename {root:<tmp>} {template:<name>.xdf}`. Omit `%n`/`%r` from the
  template or the GUI auto-increments the run and the output name is not
  predictable; sending a `template` also un-ticks BIDS in the GUI;
- has no log file to watch for `Finished`. After `stop` send `select none`
  and poll `start`: while the recorder is still finalizing it answers
  `WARNING already recording`; once the XDF is closed and nothing is selected
  it answers `ERROR no streams selected`. This is a safe, side-effect-free
  probe (if it ever answers `OK`, immediately send `stop`). Works for both the
  GUI and CLI RCS servers;
- changes the live instance's stream selection, root and template (the GUI
  keeps them after the test) and assumes the instance is idle — do not attach
  while it is recording. Both tests in the suite can run in attach mode.

Verified against the real GUI (same recorder engine, Qt event loop): all tests
pass with `LABRECORDER_RCS_PORT` pointing at a configured GUI.

## Showing the GUI interaction (screenshots)

When the user wants to see the GUI driven, run a private GUI on an isolated
Xvfb display and screenshot the test's effect; leave any GUI already open on
their desktop untouched.

- **Check the RCS port is free before launching a demo GUI**:
  `ss -ltnp | grep ':22345 '`. If the user's own LabRecorder already owns it,
  a second GUI cannot bind (logs `Remote control is off: Cannot listen…`) and
  an attach test on 22345 silently drives the user's GUI instead of the demo.
  Start the demo with a copy of the config set to another `RCSPort` (e.g.
  22351) and point `LABRECORDER_RCS_PORT` at it when you need screenshots.
- Start `Xvfb :101 -screen 0 1600x1000x24` and the GUI with `DISPLAY=:101`
  (use background processes; the terminal tool rejects `&` in foreground
  commands). With the config above, RCS listens on 22345.
- While the attach-mode test runs, loop
  `DISPLAY=:101 import -window root frame_%03d.png` at ~0.15-0.2 s; the current
  recording test spans ~5 s, so also capture the checked-streams state before
  `start` and the `Stopped; …` state after the test returns.
- Crop the fixed window region (`convert frame.png -crop 780x440+0+0 +repage
  out.png`) and build an animated GIF with
  `convert -delay 12 -loop 0 frames... -crop 780x440+0+0 +repage -resize 70%
  -layers Optimize demo.gif`. Expect frames showing the checked streams, Start
  disabled / Stop enabled, and status text `Recording to …` then `Stopped; …`.
- Kill only the demo pids (`pgrep -f '^Xvfb :101'`, the opt-path GUI binary);
  a user's own `~/.local/bin/LabRecorder` must survive. The demo GUI keeps the
  temp root path after teardown, which is fine once the process is killed.

## MATLAB harness (no Instrument Control Toolbox needed)

- Launch and capture PID:
  ```matlab
  cmd = sprintf('%s --rcs --no-stdin --rcs-port %d -o "%s" </dev/null >"%s" 2>&1 & echo $!', ...
  	cli, port, xdf, logfile);
  [st, out] = system(cmd); pid = str2double(strtrim(out));
  ```
- Connect: loop ~10 s creating a **new** `java.net.Socket()` each attempt — a
  failed `connect` leaves that Socket unusable for retries.
  ```matlab
  s = java.net.Socket();
  addr = java.net.InetSocketAddress('127.0.0.1', int32(port));
  s.connect(addr, int32(250));   %> 250 ms connect timeout per attempt
  ```
- Send: `bytes = unicode2native([char(cmd) newline], 'UTF-8');
  out.write(typecast(bytes, 'int8')); out.flush();`. Double-quoted `sprintf`
  returns a **string**, not char — `char(cmd)` it before concatenating or
  `unicode2native` throws *"First argument must be a text scalar"*.
- Read reply: poll `in.available()`; when >0 pause ~20 ms, re-check, read n
  bytes with `in.read()` into an `int32` row, `strtrim(char(uint8(b)))`.
- Free port: `ss = java.net.ServerSocket(0); port =
  double(ss.getLocalPort()); ss.close();`.
- Teardown (make it idempotent): close socket; `kill -TERM <pid>`; poll
  `kill -0 <pid>` (exit code ~=0 means dead) up to 3 s; then `kill -9`; close
  LSLManager outlets; `rmdir(tmpDir,'s')`.
- Flow that works: create outlets BEFORE launching LabRecorder → connect →
  `select none` → `update` → `select name='…'` per stream (retry on WARNING) →
  `start` → `l.waitForConsumers(name,5)` per outlet → push samples → pause →
  `stop` → wait for log `Finished` → kill → parse XDF. `waitForConsumers` is
  what makes sample counts deterministic.

## XDF verification

- pyxdf for an independent cross-check: `python3 -m pip install --user pyxdf`.
  In MATLAB use `tests/private/readXdfMini.m` (bundled here as
  `scripts/readXdfMini.m`) for numeric and `string` streams.
- Wire format (little-endian): magic `XDF:`; each chunk = varlen length
  (1-byte prefix 1/4/8 followed by LE value; length includes the 2-byte tag)
  then `uint16` tag. Tag 1 FileHeader: content `len-2`. Tag 2 StreamHeader:
  `int32` stream id + XML of `len-6`. Tag 3 Samples: `int32` stream id, one
  varlen numSamples (not a byte count — the comment in FieldTrip's reader is
  stale), then per sample a 1-byte timestamp flag (non-zero → 8-byte double
  follows; zero → deduce `last + 1/nominal_srate`) plus values in the stream
  channel format (for `channel_format` `string`, each channel value is a
  varlen byte length followed by UTF-8 bytes; the reader returns a
  `#channels × #samples` cell array of char). Tag 4 ClockOffset: stream id +
  2 doubles. Tag 6 Footer.
  Stream-header XML carries `<name>`, `<type>`, `<channel_count>`,
  `<channel_format>`, `<nominal_srate>`, `<source_id>` and the nested
  `<desc>` channel labels.

## Longer recordings, strobed words and text coverage

- Build a ~5 s deterministic recording in 0.5 s segments: precompute 100 Hz
  EEG chunks (e.g. 3×500 samples), assign each chunk timestamps that end
  ~0.1 s before the segment is actually pushed, and pause the remainder of
  each segment with `pause(max(0.05, segDur - toc(tSeg)))`. Assert the loop
  lasted at least ~4.5 s and that the XDF spans ~5 s.
- Live strobed words (`sendStrobe`, `prepareStrobe`+`triggerStrobe`, `sendTTL`)
  are timestamped internally with `getLSLTime()`; wrap each call in
  `win = [getLSLTime(), getLSLTime()]` and check the recorded sample
  timestamp lies inside that window. Pick strobe values distinct from any
  explicit marker values and verify the marker stream holds both sets.
- A text stream is a normal `cf_string` outlet
  (`createOutlet(name,'Text',1,0,'cf_string',...)`); push char/cellstr via
  `pushSample(name,msg,ts)` with explicit past timestamps. LabRecorder writes
  it as an XDF `string` stream; verify strings and timestamps after parsing.
- **Preserve the artifact**: teardown deletes the temp folder, so copy the
  verified XDF to `fullfile(l.paths.savedData,'<TestName>')` (create the
  folder), name it `<stem>_<spawn|attach>_<YYYYMMDD_HHMMSS>.xdf` and `fprintf`
  the full path at the end of the test so the user can open it afterwards.

## Tagging and CI

- Give the class its own tag, e.g. `methods (Test, TestTags = {'labrecorder'})`,
  and exclude it in the workflow alongside hardware tests:
  `runOptickaTests('excludeTag', {'hardware','labrecorder'})` (`excludeTag`
  takes a cell array of tags). The class's `TestClassSetup` also
  `assumeTrue`s on the CLI being present, so a local run on a machine without
  LabRecorder reports skipped/incomplete rather than failed.
- Document the optional dependency in `help/INSTALL.md` and the tag in the
  `runOptickaTests` header; an optional CI job could download the small CLI
  tarball and drop the tag exclusion later.
