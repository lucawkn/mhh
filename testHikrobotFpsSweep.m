% TESTHIKROBOTFPSSWEEP  How stable is the frame rate of the Hikrobot camera?
% Records one 2 s video per target frame rate (127 ... 527 fps, 10 fps
% steps) exactly like in the experiment (manage_HikrobotVideo, AVI on the
% local SSD), computes the frame rate scatter from the per-frame
% timestamps and deletes video + timestamp file right away.
% Nothing is copied to Testergebnisse except the small result file.
%
% Result plot: variance of the instantaneous frame rate (1 / frame interval)
% over the target frame rate. Where the variance jumps up, the frame rate
% becomes unstable.
%
% Note: the timestamps are the times the frames ARRIVE in MATLAB (PC clock),
% not the camera's exposure times. USB transfer jitter is therefore included,
% which is exactly what matters for the pulse <-> frame assignment.
%
% Runtime: about 10-15 s per frame rate, ~41 rates -> roughly 7-10 min.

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
    sv = [];
    try
        cam = manage_HikrobotVideo('init', sprintf('fpssweep_%03d.avi', targetFps(k)), ...
                                   exposure_us, false);
        src = getselectedsource(cam.vid);
        src.AcquisitionFrameRate = targetFps(k);
        fpsCam = targetFps(k);
        if isprop(src, 'ResultingFrameRate'), fpsCam = src.ResultingFrameRate; end
        R.cameraFps(k) = fpsCam;

        % frame count for 'start' and the drop estimate in 'save' use this rate
        vid = cam.vid;                    % videoinput: no chained indexing
        ud = vid.UserData; ud.fpsNominal = fpsCam; vid.UserData = ud;

        manage_HikrobotVideo('start', cam.vid, recordTime);
        sv = manage_HikrobotVideo('save', cam.vid, false);   % no copy to M:

        S = load(sv.TimestampFile, 'Timestamps');
        t  = S.Timestamps.FrameTimes_s(:);
        dt = diff(t);
        fpsInst = 1 ./ dt(dt > 0);

        R.nFrames(k)  = numel(t);
        R.meanFps(k)  = (numel(t) - 1) / (t(end) - t(1));
        R.varFps(k)   = var(fpsInst);
        R.stdFps(k)   = std(fpsInst);
        R.stdDt_ms(k) = std(dt) * 1000;
        R.maxDt_ms(k) = max(dt) * 1000;
        R.zeroDt(k)   = sum(dt <= 0);
        R.dropped(k)  = sv.DroppedFrames;
        fprintf('-> camera %.1f fps | mean %.1f fps | var %.1f fps^2 | std dt %.3f ms | dropped %d\n', ...
                fpsCam, R.meanFps(k), R.varFps(k), R.stdDt_ms(k), R.dropped(k));
    catch ME
        warning('Run at %d fps failed: %s', targetFps(k), ME.message);
        imaqreset;
    end

    % delete video + timestamps immediately (frees disk; RAM is freed in 'save')
    if ~isempty(sv)
        if exist(sv.LocalVideoFile, 'file'), delete(sv.LocalVideoFile); end
        if exist(sv.TimestampFile,  'file'), delete(sv.TimestampFile);  end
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
