% TESTHIKROBOTFPSSWEEP  How stable is the frame rate of the Hikrobot camera?
% Acquires 2 s per target frame rate (127 ... 527 fps, 10 fps steps) with
% the camera settings of manage_HikrobotVideo, but NO video is saved: the
% frames go to RAM only, the timestamps are read out and the frames are
% discarded right away. Only the small result file goes to Testergebnisse.
% (Without disk writing the PC is less loaded than in the real experiment.)
%
% Result plots over the target frame rate (both linear):
%  1) relative scatter of the frame interval  std(dt) / mean(dt)  in %
%     -> flat while the timing is stable, rises where it becomes unstable
%  2) standard deviation of the frame interval std(dt) in ms
%     -> absolute timing uncertainty (pulse <-> frame assignment)
% (The variance of 1/dt is still stored in the result file, but it grows
%  with fps^4 even for constant jitter, so it is not plotted.)
%
% Note: the timestamps are the times the frames ARRIVE in MATLAB (PC clock),
% not the camera's exposure times. USB transfer jitter is therefore included,
% which is exactly what matters for the pulse <-> frame assignment.
%
% Runtime: about 6-8 s per frame rate, ~41 rates -> roughly 4-6 min.

clear; clc; close all;

targetFps   = 127:10:527;     % frame rates to test
recordTime  = 2;              % seconds per video
exposure_us = 500;            % must stay below ~1700 us for 527 fps

nRuns = numel(targetFps);
R = struct('targetFps', targetFps(:), ...
           'cameraFps', nan(nRuns,1), ...   % what the camera reports (ResultingFrameRate)
           'meanFps',   nan(nRuns,1), ...   % frames / time span
           'varFps',    nan(nRuns,1), ...   % variance of 1/dt   [fps^2]
           'stdFps',    nan(nRuns,1), ...   % standard deviation of 1/dt [fps]
           'stdDt_ms',  nan(nRuns,1), ...   % standard deviation of the frame interval
           'relJitter_pct', nan(nRuns,1), ... % std(dt) / mean(dt) in %
           'maxDt_ms',  nan(nRuns,1), ...   % longest frame interval
           'zeroDt',    nan(nRuns,1), ...   % intervals <= 0 (frames arriving in one batch)
           'dropped',   nan(nRuns,1), ...   % estimated missing frames
           'nFrames',   nan(nRuns,1));

for k = 1:nRuns
    fprintf('\n===== %d/%d: target %d fps =====\n', k, nRuns, targetFps(k));
    try
        % same camera configuration as in the experiment, recording not started
        % fileName '' -> RAM only: no video file, no VideoWriter, no folder
        cam = manage_HikrobotVideo('init', '', exposure_us, false);
        vid = cam.vid;
        vid.FramesAcquiredFcn = '';
        src = getselectedsource(vid);
        src.AcquisitionFrameRate = targetFps(k);
        fpsCam = targetFps(k);
        if isprop(src, 'ResultingFrameRate'), fpsCam = src.ResultingFrameRate; end
        R.cameraFps(k) = fpsCam;

        vid.FramesPerTrigger = ceil(recordTime * fpsCam);
        start(vid);
        wait(vid, recordTime + 10);         % until all frames are acquired

        % read only the timestamps, in chunks; the frames are thrown away
        t = zeros(0, 1);
        while vid.FramesAvailable > 0
            [~, tt] = getdata(vid, min(vid.FramesAvailable, 200));
            t = [t; tt(:)]; %#ok<AGROW>
        end
        delete(vid); clear vid cam src;

        dt = diff(t);
        fpsInst = 1 ./ dt(dt > 0);

        R.nFrames(k)  = numel(t);
        R.meanFps(k)  = (numel(t) - 1) / (t(end) - t(1));
        R.varFps(k)   = var(fpsInst);
        R.stdFps(k)   = std(fpsInst);
        R.stdDt_ms(k) = std(dt) * 1000;
        R.relJitter_pct(k) = std(dt) / mean(dt) * 100;
        R.maxDt_ms(k) = max(dt) * 1000;
        R.zeroDt(k)   = sum(dt <= 0);
        gaps = round(dt * fpsCam) - 1;      % missing frames between two timestamps
        R.dropped(k)  = sum(gaps(gaps > 0));
        fprintf('-> camera %.1f fps | mean %.1f fps | rel. scatter %.1f %% | std dt %.3f ms | dropped %d\n', ...
                fpsCam, R.meanFps(k), R.relJitter_pct(k), R.stdDt_ms(k), R.dropped(k));
    catch ME
        warning('Run at %d fps failed: %s', targetFps(k), ME.message);
        imaqreset;
    end
end
imaqreset;

% ---- result table + file ------------------------------------------------
T = struct2table(R);
disp(T);
if ~exist('Testergebnisse', 'dir'), mkdir('Testergebnisse'); end
resFile = fullfile('Testergebnisse', ['fps_sweep_' char(datetime('now', 'Format', 'yyyyMMdd_HHmmss')) '.mat']);
save(resFile, 'R', 'T', 'recordTime', 'exposure_us');
fprintf('Results saved to %s\n', resFile);

% ---- plots --------------------------------------------------------------
fig = figure('Name', 'FPS stability', 'Position', [100 100 900 700]);

subplot(2,1,1);
plot(R.targetFps, R.relJitter_pct, 'o-', 'LineWidth', 1.2); grid on;
xlabel('target frame rate [fps]');
ylabel('relative scatter of the frame interval [%]');
title(sprintf('Frame timing per %g s recording (exposure %d \\mus)', recordTime, exposure_us));

subplot(2,1,2);
plot(R.targetFps, R.stdDt_ms, 'o-', 'LineWidth', 1.2); grid on;
xlabel('target frame rate [fps]');
ylabel('std. deviation of the frame interval [ms]');

savefig(fig, strrep(resFile, '.mat', '.fig'));
