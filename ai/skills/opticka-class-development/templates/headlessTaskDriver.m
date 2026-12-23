function out = headlessTaskDriver()
%HEADLESSTASKDRIVER  Template: drive a PTB task headlessly with synthetic keys.
%
%   Copy this file next to a standalone Opticka task (PEPTest-like: it takes an
%   `opts.keyFcn` hook returning [down, secs, keyCode]), adapt the marked block
%   and run it under a private Xvfb:
%
%       Xvfb :99 -screen 0 1280x1024x24 -nolisten tcp   % own process, stays up
%       DISPLAY=:99 /usr/local/MATLAB/R2026b/bin/matlab -batch "..."
%       ^ -batch rejects multi-line commands, so keep this driver as a file and
%         call it: addOptickaToPath; addpath('<dir>','-begin');
%         addpath('<here>'); out = headlessTaskDriver;
%
%   `which('PEPTest')` first: a copy in the repo root shadows tools/ and you
%   would be driving the old file.
%
%   Verifies: exit path, discrete steps, hold-to-move, and a screenshot per
%   requested frame. Presses are WINDOWS (press, then release) so the
%   instruction screen cannot deadlock waiting for the release.

	% ---- ADAPT: the task, its arguments, and what to inject -----------------
	taskFcn  = @PEPTest;						% task function handle
	taskArgs = {'mode','grating','stereoMode',4,'windowed',[0 0 800 600], ...
		'screen',0,'showInstructions',false,'maxDuration',60,'verbose',false};
	shotDir  = '/tmp/ptbShots';
	shotAt   = [40 80 120];						% frame numbers to screenshot
	%> {keyName, pressFrames} in order; 2 frames = one discrete step, a press
	%> longer than holdDelay/ifi also exercises hold-to-move
	keyPlan  = {{'RightArrow',2}, {'UpArrow',2}, {'RightArrow',45}};
	gapFrames = 5;							% release frames between slots
	exitFrame = 200;						% ESC is sent from here on
	% -------------------------------------------------------------------------

	if ~isfolder(shotDir); mkdir(shotDir); end
	slotPeriod = cellfun(@(c) c{2} + gapFrames, keyPlan);
	slotStart  = [0 cumsum(slotPeriod)];	% frames used before each slot
	n = 0;
	keyFcn = @keys;
	[x, y, out] = taskFcn(taskArgs{:}, 'keyFcn', keyFcn);

	fprintf('exit=%s frames=%d xy=[%g %g]\n', out.exitReason, out.nFrames, x, y);
	if isfield(out, 'gratingPositions')
		fprintf('positions=%s\n', mat2str(out.gratingPositions, 4));
	end

	function [down, secs, kc] = keys()
		n = n + 1;
		kc = zeros(1, 256);
		if any(n == shotAt)
			system(sprintf('import -window root %s/shot_%d.png', shotDir, n));
		end
		for k = 1:numel(keyPlan)			% one key slot at a time
			if n > slotStart(k) && n <= slotStart(k) + keyPlan{k}{2}
				kc(KbName(keyPlan{k}{1})) = 1;
			end
		end
		down = n >= exitFrame;
		if down; kc(KbName('ESCAPE')) = 1; end	% ESC exits, no release needed
		secs = GetSecs();
	end
end
