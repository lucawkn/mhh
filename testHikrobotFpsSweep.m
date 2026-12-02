% TESTHIKROBOTFPSSWEEP  How stable is the frame rate of the Hikrobot camera?
% Acquires 2 s per target frame rate (127 ... 527 fps, 10 fps steps) with
% the camera settings of manage_HikrobotVideo, but NO video is saved: the
% frames go to RAM only, the timestamps are read out and the frames are
% discarded right away. Only the small result file goes to Testergebnisse.
% (Without disk writing the PC is less loaded than in the real experiment.)
%
% Result plot: variance of the instantaneous frame rate (1 / frame interval)
% over the target frame rate. Where the variance jumps up, the frame rate
% becomes unstable.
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
           'maxDt_ms',  nan(nRuns,1), ...   % longest frame interval
           'zeroDt',    nan(nRuns,1), ...   % intervals <= 0 (frames arriving in one batch)
           'dropped',   nan(nRuns,1), ...   % estimated missing frames
           'nFrames',   nan(nRuns,1));

for k = 1:nRuns
    fprintf('\n===== %d/%d: target %d fps =====\n', k, nRuns, targetFps(k));
    try
        % same camera configuration as in the experiment, recording not started
        cam = manage_HikrobotVideo('init', 'fpssweep.avi', exposure_us, false);
        vid = cam.vid;
        vid.LoggingMode       = 'memory';   % RAM only -> no AVI file is created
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
        R.maxDt_ms(k) = max(dt) * 1000;
        R.zeroDt(k)   = sum(dt <= 0);
        gaps = round(dt * fpsCam) - 1;      % missing frames between two timestamps
        R.dropped(k)  = sum(gaps(gaps > 0));
        fprintf('-> camera %.1f fps | mean %.1f fps | var %.1f fps^2 | std dt %.3f ms | dropped %d\n', ...
                fpsCam, R.meanFps(k), R.varFps(k), R.stdDt_ms(k), R.dropped(k));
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
semilogy(R.targetFps, R.varFps, 'o-', 'LineWidth', 1.2); grid on;
xlabel('target frame rate [fps]');
ylabel('variance of the frame rate [fps^2]');
title(sprintf('Frame rate scatter per %g s video (exposure %d \\mus)', recordTime, exposure_us));

subplot(2,1,2);
yyaxis left
plot(R.targetFps, R.meanFps, 'o-', R.targetFps, R.targetFps, 'k--'); grid on;
ylabel('measured mean frame rate [fps]');
yyaxis right
bar(R.targetFps, R.dropped, 0.4, 'FaceAlpha', 0.4);
ylabel('dropped frames');
xlabel('target frame rate [fps]');
legend({'measured', 'target', 'dropped frames'}, 'Location', 'northwest');

savefig(fig, strrep(resFile, '.mat', '.fig'));
