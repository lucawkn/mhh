function out = manage_HikrobotVideo(cmd, varargin)
% MANAGE_HIKROBOTVIDEO  Recording + pulse-frame extraction for the
% Hikrobot MV-CS004-10UC (USB3 Vision, Sony IMX287, global shutter).
% Same interface as manage_DinoVideo_v5:
%
%  init:    out = manage_HikrobotVideo('init', fileName [, exposure_us [, startNow [, fps]]])
%           configure the camera (full resolution; frame rate = fps, or the
%           maximum if fps is omitted/empty) and, unless startNow = false,
%           start recording.
%           returns out.vid and out.recordStartTime (NaT if not started)
%           fileName = '' -> camera only, frames go to RAM, NO file or folder
%           is created (e.g. for frame rate tests; do not use 'save' then).
%  start:   t0 = manage_HikrobotVideo('start', vid [, duration_s])
%           start a recording prepared with startNow = false, returns the
%           start time. With duration_s the camera itself stops after
%           duration_s * fps frames, independent of how busy MATLAB is
%           (at ~615 MB/s the RAM cannot hold a whole experiment).
%           'save' then waits until this fixed-length recording is complete.
%  save:    out = manage_HikrobotVideo('save', vid [, copyToResults])
%           stop recording, returns out.StopTime and out.FrameCount
%           (+ MeasuredFps, DroppedFrames, TimestampFile, LocalVideoFile).
%           copyToResults = false skips the copy to Testergebnisse.
%  extract: manage_HikrobotVideo('extract', videoName, Messdata)
%           one frame per pulse OFF, synced to the Arduino master timeline
%           via per-frame timestamps (fallback: average frame rate).
%
% Camera settings (data sheet): 720 x 540, 526.5 fps max (8-bit ADC).
% Recording format: 'Uncompressed AVI'. Mono8 is used when the camera offers
% it, otherwise BayerRG8. In BOTH cases the gentl adaptor hands the disk
% logger 3-band (RGB) frames, so a 'Grayscale AVI' is rejected
% ("IMG cannot contain three color bands"). ~615 MB/s at full speed ->
% fixed-length short recordings (see 'start'). Motion JPEG cannot be
% encoded in real time at 526 fps.
% The video is recorded to a local SSD (LOCAL_VIDEO_DIR, C:\HikrobotVideos)
% and copied to .\Testergebnisse after 'save' (network drives are too slow).
%
% Requirements (Windows):
%  - Hikrobot MVS installed (provides the USB3 Vision GenTL producer
%    MvProducerU3V.cti and sets GENICAM_GENTL64_PATH)
%  - Image Acquisition Toolbox + "Image Acquisition Toolbox Support Package
%    for GenICam Interface" (adaptor 'gentl')
%  - Close the MVS client before starting: only one program may open the camera.
%  - No live preview: at 527 fps it costs MATLAB main-thread time and RAM.
%    To align / focus the camera use the MVS client (closed before recording).

    out = [];
    switch lower(cmd)
        case 'init'
            finalFileName = varargin{1};
            exposure_us = 500;                     % fixed short exposure against motion blur
            if numel(varargin) >= 2 && ~isempty(varargin{2})
                exposure_us = varargin{2};
            end
            startNow = numel(varargin) < 3 || isempty(varargin{3}) || varargin{3};
            targetFps = [];                        % [] = maximum frame rate
            if numel(varargin) >= 4, targetFps = varargin{4}; end

            imaqreset; pause(1.5);

            % ---- find the camera by name (enumeration order is not stable) ----
            camName   = 'MV-CS004';                % substring match, case-insensitive
            pixFormat = 'Mono8';                   % grayscale from the camera (if offered)
            % Adaptor name: 'gentl' normally, 'mwgentlimaq' if the adaptor was
            % registered by hand with imaqregister(...\mwgentlimaq.dll).
            hw = imaqhwinfo; adaptors = hw.InstalledAdaptors;
            adaptor  = '';
            if any(strcmpi(adaptors, 'gentl'))
                adaptor = 'gentl';
            elseif any(contains(adaptors, 'gentl', 'IgnoreCase', true))
                adaptor = adaptors{find(contains(adaptors, 'gentl', 'IgnoreCase', true), 1)};
            end
            if isempty(adaptor)
                error(['GenTL adaptor not available. Install the "Image Acquisition Toolbox ' ...
                       'Support Package for GenICam Interface" or register it with ' ...
                       'imaqregister(''...\\gentl\\adaptor\\win64\\mwgentlimaq.dll'').']);
            end
            info = imaqhwinfo(adaptor);
            devID = []; devName = '';
            for k = 1:numel(info.DeviceIDs)
                if contains(info.DeviceInfo(k).DeviceName, camName, 'IgnoreCase', true)
                    devID   = info.DeviceIDs{k};
                    devName = info.DeviceInfo(k).DeviceName;
                    fmts    = info.DeviceInfo(k).SupportedFormats;
                    break;
                end
            end
            if isempty(devID)
                error(['Hikrobot %s not found among GenTL devices. Check USB3 cable, ' ...
                       'close MVS, check imaqsupport for the MVS producer.'], camName);
            end
            % The disk logger receives 3-band frames even for Mono8, so only
            % 'Uncompressed AVI' works (Grayscale AVI fails on the first frame).
            aviProfile = 'Uncompressed AVI';
            if ~any(strcmpi(fmts, pixFormat))
                fprintf('Note: Mono8 not offered (formats: %s), recording BayerRG8 in colour.\n', ...
                        strjoin(fmts, ', '));
                pixFormat = 'BayerRG8';
            end
            fprintf('(using %s DeviceID %d: %s, %s) ', adaptor, devID, devName, pixFormat);

            vid = videoinput(adaptor, devID, pixFormat);
            res = vid.VideoResolution;             % max resolution 720 x 540
            vid.ROIPosition = [0 0 res];
            triggerconfig(vid, 'immediate');
            % Disk logging runs inside the toolbox, outside the MATLAB main loop, so
            % the experiment script keeps running. 'memory' is used in parallel only
            % to read the per-frame timestamps (the frames are thrown away).
            vid.LoggingMode       = 'disk&memory';
            vid.FramesPerTrigger  = Inf;
            vid.FrameGrabInterval = 1;             % keep every frame

            % ---- camera features (GenICam SFNC names, Hikrobot MVS) ----------
            src = getselectedsource(vid);
            trySet(src, 'TriggerMode', 'Off');                  % free run
            trySet(src, 'BinningHorizontal', 1);  trySet(src, 'BinningVertical', 1);
            trySet(src, 'DecimationHorizontal', 1); trySet(src, 'DecimationVertical', 1);
            trySet(src, 'DeviceLinkThroughputLimitMode', 'Off'); % no USB bandwidth cap
            trySet(src, 'ADCBitDepth', 'Bits_8');                % 12-bit ADC caps the sensor at ~323 fps
            trySet(src, 'ExposureMode', 'Timed');
            trySet(src, 'ExposureAuto', 'Off');
            trySet(src, 'ExposureTime', exposure_us);           % microseconds
            trySet(src, 'GainAuto', 'Continuous');              % brightness through gain
            trySet(src, 'AcquisitionFrameRateEnable', 'True');
            fpsNominal = NaN;
            if isprop(src, 'AcquisitionFrameRate')
                pinfo = propinfo(src, 'AcquisitionFrameRate');
                fpsSet = targetFps;
                if isnumeric(pinfo.ConstraintValue) && numel(pinfo.ConstraintValue) == 2
                    if isempty(fpsSet)
                        fpsSet = pinfo.ConstraintValue(2);                % maximum
                    else
                        fpsSet = min(max(fpsSet, pinfo.ConstraintValue(1)), pinfo.ConstraintValue(2));
                    end
                end
                if ~isempty(fpsSet), trySet(src, 'AcquisitionFrameRate', fpsSet); end
                fpsNominal = src.AcquisitionFrameRate;
            end
            if isprop(src, 'ResultingFrameRate')                % what the camera really delivers
                fpsNominal = src.ResultingFrameRate;
            end
            % If the exposure (or the USB bandwidth) does not fit into one frame
            % period, the camera silently lowers its frame rate. ResultingFrameRate
            % then stays below the requested rate -> warn.
            fpsWanted = 526.5;                                  % data-sheet maximum
            if ~isempty(targetFps), fpsWanted = min(targetFps, fpsWanted); end
            if ~isnan(fpsNominal) && fpsNominal < 0.99 * fpsWanted
                warning(['Camera only reaches %.1f fps (requested %.1f): exposure %.0f us too long ' ...
                         'or USB bandwidth limited. Shorten the exposure.'], ...
                        fpsNominal, fpsWanted, exposure_us);
            end
            fprintf('\n  %dx%d, %.1f fps, exposure %.0f us\n', res(1), res(2), fpsNominal, exposure_us);

            % ---- video file -------------------------------------------------
            % Written to a LOCAL disk: the network drive (M:) only manages
            % ~48 MB/s. 'save' copies the files to Testergebnisse afterwards.
            if isempty(finalFileName)
                % no video at all: RAM only, no VideoWriter, no folder
                vid.LoggingMode = 'memory';
                tsFile = ''; aviFile = '';
            else
                localDir = LOCAL_VIDEO_DIR;
                if ~exist(localDir, 'dir'), mkdir(localDir); end
                [~, baseName] = fileparts(finalFileName);
                aviFile = fullfile(localDir, [baseName '.avi']);
                tsFile  = fullfile(localDir, [baseName '_timestamps.mat']);
                writer = VideoWriter(aviFile, aviProfile);
                if ~isnan(fpsNominal), writer.FrameRate = fpsNominal; end   % correct playback speed
                vid.DiskLogger = writer;           % the toolbox opens and closes it
            end

            ud = struct('t', zeros(0,1), ...
                        'tsFile', tsFile, ...
                        'aviFile', aviFile, ...
                        'fpsNominal', fpsNominal, 'exposure_us', exposure_us, ...
                        'pixFormat', pixFormat, ...
                        'deviceName', devName, 'resolution', res);
            vid.UserData = ud;
            vid.FramesAcquiredFcnCount = 100;      % ~5 short callbacks per second
            vid.FramesAcquiredFcn = @(obj, ~) collectTimestamps(obj);

            out.vid = vid;
            out.recordStartTime = NaT;
            if startNow
                out.recordStartTime = startRecording(vid);
            else
                fprintf('Hikrobot ready (recording starts with ''start'').\n');
            end

        case 'start'
            duration_s = [];
            if numel(varargin) >= 2, duration_s = varargin{2}; end
            out = startRecording(varargin{1}, duration_s);

        case 'save'
            vidObj = varargin{1};
            doCopy = numel(varargin) < 2 || isempty(varargin{2}) || varargin{2};
            fprintf('Hikrobot: stopping... ');
            frameCount = 0; stopTime = datetime('now');
            out.MeasuredFps = NaN; out.DroppedFrames = NaN; out.TimestampFile = '';
            if isvalid(vidObj)
                if isfinite(vidObj.FramesPerTrigger)
                    % fixed-length recording: let the camera finish on its own
                    tWait = tic;
                    while isrunning(vidObj) && toc(tWait) < 60, pause(0.05); end
                end
                if isrunning(vidObj), stop(vidObj); end
                stopTime = datetime('now');          % wall clock at stop
                vidObj.FramesAcquiredFcn = '';
                while vidObj.FramesAvailable > 0     % timestamps still in memory
                    collectTimestamps(vidObj);
                end
                ud0 = vidObj.UserData; udT = ud0.t;   % videoinput allows no chained indexing
                if ~isempty(udT)                     % true end = time of the last frame
                    stopTime = datetime(vidObj.InitialTriggerTime) + seconds(udT(end));
                end
                % wait until the disk logger has written every acquired frame
                nAcq = vidObj.FramesAcquired; tWait = tic;
                while vidObj.DiskLoggerFrameCount < nAcq && toc(tWait) < 120
                    pause(0.2);
                end
                frameCount = vidObj.DiskLoggerFrameCount;
                if frameCount < nAcq
                    warning('Only %d of %d frames reached the AVI.', frameCount, nAcq);
                end
                ud = vidObj.UserData;
                if numel(ud.t) ~= frameCount
                    warning('%d timestamps for %d frames: frame sync may be off.', numel(ud.t), frameCount);
                end

                % per-frame timestamps for exact sync in 'extract'
                Timestamps.TriggerTime   = datetime(vidObj.InitialTriggerTime);
                Timestamps.FrameTimes_s  = ud.t;    % seconds after TriggerTime
                Timestamps.FpsNominal    = ud.fpsNominal;
                Timestamps.Exposure_us   = ud.exposure_us;
                Timestamps.PixelFormat   = ud.pixFormat;
                Timestamps.DeviceName    = ud.deviceName;
                Timestamps.Resolution    = ud.resolution;
                [Timestamps.MeasuredFps, Timestamps.DroppedFrames] = ...
                    frameStats(ud.t, ud.fpsNominal);
                save(ud.tsFile, 'Timestamps');

                out.MeasuredFps   = Timestamps.MeasuredFps;
                out.DroppedFrames = Timestamps.DroppedFrames;
                out.TimestampFile = ud.tsFile;
                out.LocalVideoFile = ud.aviFile;
                delete(vidObj);

                % copy video + timestamps to Testergebnisse (network drive);
                % the local copy stays as a backup
                if doCopy
                    folderName = 'Testergebnisse';
                    if ~exist(folderName, 'dir'), mkdir(folderName); end
                    fprintf('\n  copying to %s ... ', folderName);
                    tCopy = tic;
                    okV = copyfile(ud.aviFile, folderName);
                    okT = copyfile(ud.tsFile,  folderName);
                    if okV && okT
                        fprintf('done (%.0f s).\n', toc(tCopy));
                    else
                        warning('Copy to %s failed. Files are kept in %s.', folderName, LOCAL_VIDEO_DIR);
                    end
                end
            end
            pause(1.0);
            out.StopTime   = stopTime;
            out.FrameCount = frameCount;
            fprintf('done (%d frames, %.1f fps measured, ~%d dropped).\n', ...
                    frameCount, out.MeasuredFps, out.DroppedFrames);

        case 'extract'
            videoName = varargin{1};
            Messdata  = varargin{2};

            % read from the local copy if it exists (much faster than M:),
            % frames are always written to Testergebnisse
            folderName = 'Testergebnisse';
            srcDir = LOCAL_VIDEO_DIR;
            if ~exist(fullfile(srcDir, videoName), 'file'), srcDir = folderName; end
            videoPath  = fullfile(srcDir, videoName);
            if ~exist(videoPath, 'file'), error('Video not found: %s', videoPath); end
            if ~isfield(Messdata, 'VideoStartTime') || ~isfield(Messdata, 'PulseLog')
                error('Messdata missing VideoStartTime / PulseLog. Cannot sync.');
            end

            vObj = VideoReader(videoPath);
            PulseLog = Messdata.PulseLog;
            [~, baseName] = fileparts(videoName);
            tsFile = fullfile(srcDir, [baseName '_timestamps.mat']);

            % Preferred: per-frame timestamps (robust against dropped frames
            % and frame rate jitter). Fallback: average frame rate like v5.
            useTs = exist(tsFile, 'file') == 2;
            if useTs
                S = load(tsFile, 'Timestamps'); TS = S.Timestamps;
                % Arduino zero expressed in seconds after the first trigger
                offsetToVideo_s = seconds(PulseLog.ZeroWallClock - TS.TriggerTime);
                frameTimes = TS.FrameTimes_s(:);
                fprintf('Sync via per-frame timestamps (%.1f fps measured).\n', TS.MeasuredFps);
            else
                if isfield(Messdata,'VideoStopTime') && isfield(Messdata,'VideoFrameCount') ...
                        && Messdata.VideoFrameCount > 1
                    recDuration = seconds(Messdata.VideoStopTime - Messdata.VideoStartTime);
                    fpsEff = Messdata.VideoFrameCount / recDuration;
                else
                    fpsEff = vObj.NumFrames / vObj.Duration;   % file is tagged with the real fps
                end
                offsetToVideo_s = seconds(PulseLog.ZeroWallClock - Messdata.VideoStartTime);
                fprintf('No timestamp file, using average frame rate: %.2f fps\n', fpsEff);
            end

            outputDir = fullfile(folderName, ['Frames_' baseName]);
            if ~exist(outputDir, 'dir'), mkdir(outputDir); end

            tOff = PulseLog.PulseOff_s;      % one frame per pulse OFF
            for k = 1:numel(tOff)
                if isnan(tOff(k)), continue; end
                videoTime_s = offsetToVideo_s + tOff(k);
                if useTs
                    [~, targetFrame] = min(abs(frameTimes - videoTime_s));
                else
                    targetFrame = round(videoTime_s * fpsEff);
                end
                targetFrame = min(max(targetFrame, 1), vObj.NumFrames);
                try
                    img = read(vObj, targetFrame);
                    imwrite(img, fullfile(outputDir, sprintf('Pulse_%02d_Off_t%.3fs.png', k, tOff(k))));
                    fprintf('  Pulse %d off @ %.3fs -> frame %d\n', k, tOff(k), targetFrame);
                catch
                    warning('Frame %d read failed.', targetFrame);
                end
            end
            fprintf('Extraction complete.\n');
    end
end

% ---------------------------------------------------------------------------
function t0 = startRecording(vid, duration_s)
% Start the acquisition and return the wall-clock time of the first trigger.
% With duration_s the toolbox stops by itself after a fixed frame count, and
% the timestamp callback is switched off so MATLAB is not slowed down during
% the experiment (timestamps are collected in 'save').
    if nargin > 1 && ~isempty(duration_s)
        ud0 = vid.UserData; fps = ud0.fpsNominal;
        if isnan(fps), fps = 527.5; end
        vid.FramesPerTrigger  = ceil(duration_s * fps);
        vid.FramesAcquiredFcn = '';
        fprintf('Hikrobot: fixed length %.2f s (%d frames). ', duration_s, vid.FramesPerTrigger);
    end
    start(vid);
    fprintf('Starting Hikrobot recording... ');
    tStart = tic;
    while ~islogging(vid) && toc(tStart) < 5, pause(0.01); end
    if ~isempty(vid.InitialTriggerTime)
        t0 = datetime(vid.InitialTriggerTime);   % true acquisition start
    else
        t0 = datetime('now');
    end
    if islogging(vid), fprintf('active.\n'); else, warning('Hikrobot: start timeout.'); end
end

function d = LOCAL_VIDEO_DIR
% Local folder (internal SSD) the video is recorded to.
    d = 'C:\HikrobotVideos';
end

function collectTimestamps(vid)
% Take the frames out of the memory buffer (the disk logger writes them to
% the AVI on its own) and keep only their timestamps. Keeps RAM usage flat.
    n = min(vid.FramesAvailable, 200);      % chunks keep the RAM peak small
    if n == 0, return; end
    [~, t] = getdata(vid, n);
    ud = vid.UserData;
    ud.t = [ud.t; t(:)];
    vid.UserData = ud;
end

function [fpsMeas, nDropped] = frameStats(t, fpsNominal)
% Measured frame rate and estimated number of missing frames (gaps in t).
    fpsMeas = NaN; nDropped = 0;
    if numel(t) < 2, return; end
    fpsMeas = (numel(t) - 1) / (t(end) - t(1));
    if isnan(fpsNominal), fpsNominal = fpsMeas; end
    gaps = round(diff(t) * fpsNominal) - 1;
    nDropped = sum(gaps(gaps > 0));
end

function trySet(src, name, value)
% Set a GenICam feature if the camera exposes it; warn instead of failing.
    if ~isprop(src, name), return; end
    try
        src.(name) = value;
    catch ME
        if ischar(value) && any(strcmpi(value, {'True','False'}))
            try, src.(name) = strcmpi(value, 'True'); return; catch, end  %#ok<NOCOM>
        end
        if isnumeric(value)                  % enum feature: pick the option with that number
            pinfo = propinfo(src, name); opts = pinfo.ConstraintValue;
            if iscell(opts)
                hit = opts(~cellfun(@isempty, regexp(opts, ['(^|\D)' num2str(value) '($|\D)'])));
                if ~isempty(hit)
                    try, src.(name) = hit{1}; return; catch, end  %#ok<NOCOM>
                end
                warning('Could not set %s = %g (options: %s)', name, value, strjoin(opts, ' | '));
                return;
            end
        end
        warning('Could not set %s: %s', name, ME.message);
    end
end
