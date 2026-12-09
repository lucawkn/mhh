% Function:
% Wie kruemung_jinhan_v2_luca.m (Draht aus .avi-Video, SAM-2-Segmentierung),
% aber statt der mittleren Krümmung wird die DRAHTSPITZE getrackt (Tip-Tracking
% wie in tip_track_matching_spline.m) und ihr Fortschritt entlang der
% Trajektorie über die Zeit geplottet.
% 1. Ein .avi-Video auswählen (mit Default-Pfad)
% 2. Tip-Tracking WIE tip_track_matching_spline.m, nur auf den SAM-2-Masken
%    (Draht = weiß) statt auf binarisierten JPGs:
%    - im ersten Frame Arbeitsbereich als Rechteck ziehen (Doppelklick ins
%      Rechteck bestätigt) und einmal auf die Spitze klicken
%    - je Frame: Draht im Suchkreis (Radius tipRadius) um die letzte Spitze,
%      Schnittpunkte mit dem Kreisrand, geodätisch entferntester Drahtpixel
%      = neue Spitze; Suchkreis wandert mit
%    - nichts im Kreis -> Vorhersage aus der Bewegung + größerer Kreis;
%      scheitert das, Krümmungssprung > curvatureThreshold oder zerfällt der
%      Hintergrund im Kreis -> Spitze per Klick setzen
%    - danach Kontrollfenster: alle Frames durchgehen, per Klick korrigieren,
%      "Fertig"; die Zuweisung wird gespeichert (<Video>_tip_trajectory.mat)
%    -> TipCoordinates(n,:) = [row, col] wie in tip_track_matching_spline.m
% 3. Ausreißerframes (Tip springt z.B. durch Fehlsegmentierung) erkennen und
%    die Tip-Position aus den Nachbarframes interpolieren.
% 4. Referenztrajektorie als VORWÄRTS-HÜLLE: Ein Frame wird nur dann an die
%    Trajektorie angehängt, wenn die Spitze weiter gekommen ist als je zuvor
%    (nächster Punkt der bisherigen Trajektorie = deren Ende, Abstand >= refStep_px).
%    Grund: Bei Pulsen läuft die Spitze vor UND zurück. Eine Trajektorie in
%    zeitlicher Reihenfolge (wie im Aufheiz-Skript tip_track_matching_spline.m)
%    würde sich dann auf sich selbst zurückfalten.
%    Danach wie tip_track_matching_spline.m: dichte Kurve durch die Punkte,
%    Punkte mit konstantem euklidischem Abstand, Fortschritt je Frame = nächster
%    Referenzpunkt (0 % = Startposition, 100 % = am weitesten erreichte Position).
% 5. Plots: Fortschritt über die Zeit (rechte Achse: Weg in mm), Detail-Plot
%    für zoomTime_s, Tip-Trajektorie über dem letzten Frame, Slider-Ansicht
%    mit Tip und Trajektorie über dem Originalbild.
%
% WICHTIG: vorher einmal segment_wire_sam2.py für das Video ausführen
% (siehe README_SAM2.md).
clear; clc; close all;

pxPerMm    = 19.7;     % Kalibrierung des Videos [px/mm] (nur für die mm-Achse)
                       % (z.B. mit imdistline eine bekannte Länge im Frame messen)

% --- Referenztrajektorie ---
refStep_px    = 5;     % Mindest-Vorwärtsschritt, ab dem ein Frame an die Trajektorie
                       % angehängt wird [px] (unterdrückt Zittern der Spitze)
refSpacing_px = 1;     % Abstand der gleichmäßigen Referenzpunkte [px]
                       % (tip_track_matching_spline.m: d = 5; kleiner = feinere Auflösung)

% --- Tip-Tracking (wie tip_track_matching_spline.m) ---
tipRadius          = 25;    % Radius des Suchkreises um die letzte Spitze [px]
radiusStep         = 15;    % Vergrößerung des Kreises bei der Vorhersage-Suche [px]
curvatureThreshold = 0.06;  % max. Krümmungsänderung zum Vorframe, sonst Klick [1/px]

% --- Zeitausschnitt für den Detail-Plot ---
zoomTime_s = [1.5 2.0];   % besonders wichtiger Zeitbereich [s] (Beginn, Ende)

% --- Ausreißerframes (Tip-Sprünge) durch Nachbarn ersetzen ---
outlierWin    = 3;     % Nachbarn je Seite [Frames] (erkennt bis zu 3 Fehlframes am Stück)
outlierNSigma = 4;     % Schwelle in robusten Standardabweichungen der Nachbarn
tipMinJump_px = 20;    % Mindestabweichung der Tip-Position vom Nachbar-Median [px]

%% 1. Video auswählen (mit Default-Pfad)
defaultPath = 'M:\nascas2\Projects\MemoryCI 2.0\1 Dokumentation\AP04_Aktivierungsparameter\3. Kurzimpulsaktivierung\Aktivierungsprogramm_v5\Testergebnisse';
[vidFile, vidDir] = uigetfile({'*.avi','AVI Video (*.avi)'; '*.*','Alle Dateien (*.*)'}, ...
    'Select AVI video', defaultPath);
if isequal(vidFile, 0)
    error('No video selected');
end
videoFullPath = fullfile(vidDir, vidFile);
[~, vidName, ~] = fileparts(vidFile);

%% 1b. SAM-2-Masken prüfen (müssen vorab mit segment_wire_sam2.py erzeugt sein)
maskDir = fullfile(vidDir, [vidName '_sam2_masks']);
if ~isfolder(maskDir)
    error(['Keine SAM-2-Masken gefunden: %s\n' ...
           'Bitte zuerst das Python-Skript ausführen:\n' ...
           '    python segment_wire_sam2.py\n' ...
           'und dieses Video auswählen (siehe README_SAM2.md).'], maskDir);
end

%% 2. Video öffnen
v = VideoReader(videoFullPath);
ImageNummax = v.NumFrames;
frameRate   = v.FrameRate;                       % Bilder pro Sekunde
tVec        = (0:ImageNummax-1).' / frameRate;   % Zeit je Frame [s]
% Bildrate laut Video-Header. Achtung: High-Speed-Kameras speichern hier oft die
% ABSPIELrate statt der Aufnahmerate -> dann ist die Zeitachse falsch skaliert.
fprintf('Video: %d Frames, %.3f fps laut Datei -> Dauer %.4f s\n', ...
    ImageNummax, frameRate, ImageNummax / frameRate);

% Maskenanzahl muss exakt zur Frameanzahl passen (sonst falsche Zuordnung)
maskListing = dir(fullfile(maskDir, 'frame_*.png'));
if numel(maskListing) ~= ImageNummax
    error(['Maskenanzahl (%d) passt nicht zur Frameanzahl (%d) in %s.\n' ...
           'Bitte segment_wire_sam2.py für dieses Video erneut ausführen.'], ...
        numel(maskListing), ImageNummax, maskDir);
end

%% 2b. Gespeicherte Tip-Trajektorie laden oder neu tracken?
% Pro Video wird die (kontrollierte) Tip-Zuweisung als .mat gespeichert.
% Nur wenn eine solche Datei existiert, wird gefragt; sonst direkt neu.
trajFile = fullfile(vidDir, [vidName '_tip_trajectory.mat']);
useExisting = false;
if isfile(trajFile)
    choice = questdlg(['Für dieses Video existiert bereits eine gespeicherte ', ...
        'Tip-Zuweisung. Alte verwenden oder neu tracken und kontrollieren?'], ...
        'Tip-Zuweisung laden', 'Alte verwenden', 'Neu tracken', 'Alte verwenden');
    useExisting = strcmp(choice, 'Alte verwenden');
end

if useExisting
    S = load(trajFile, 'TipCoordinates', 'isOutlier', 'isManual');
    if size(S.TipCoordinates, 1) ~= ImageNummax
        error('Gespeicherte Tip-Zuweisung (%d Frames) passt nicht zum Video (%d Frames): %s', ...
            size(S.TipCoordinates, 1), ImageNummax, trajFile);
    end
    TipCoordinates = S.TipCoordinates;
    isOutlier      = S.isOutlier;
    isManual       = S.isManual;
    fprintf('Gespeicherte Tip-Zuweisung geladen: %s (%d Frames manuell gesetzt)\n', ...
        trajFile, nnz(isManual));
else

%% 3. Tip-Tracking wie tip_track_matching_spline.m (Rechteck + Klick auf die Spitze)
[TipCoordinates, isManual] = trackTipsVideo(v, maskDir, ImageNummax, ...
    tipRadius, radiusStep, curvatureThreshold);

%% 4. Ausreißerframes: Tip-Sprünge erkennen und durch Nachbarn ersetzen
% Zeile und Spalte werden getrennt geprüft (wie die mittlere Krümmung in
% kruemung_jinhan_v2_luca.m); springt eine der beiden, wird die Tip-Position
% dieses Frames aus den gültigen Nachbarframes interpoliert.
[~, outRow] = replaceOutlierFrames(TipCoordinates(:, 1), tVec, ...
    outlierWin, outlierNSigma, tipMinJump_px, Inf);
[~, outCol] = replaceOutlierFrames(TipCoordinates(:, 2), tVec, ...
    outlierWin, outlierNSigma, tipMinJump_px, Inf);
isOutlier = (outRow | outCol) & ~isManual;   % geklickte Tips bleiben
TipRaw = TipCoordinates;
TipCoordinates = interpFrames(TipRaw, tVec, isOutlier);
if any(isOutlier)
    fprintf('Ersetzte Ausreisserframes: %d\n', nnz(isOutlier));
    for i = find(isOutlier).'
        fprintf('  Frame %4d: Tip (%4.0f, %4.0f) -> (%6.1f, %6.1f) [col, row]\n', i, ...
            TipRaw(i, 2), TipRaw(i, 1), TipCoordinates(i, 2), TipCoordinates(i, 1));
    end
else
    fprintf('Keine Ausreisserframes erkannt.\n');
end

%% 4b. Manuelle Kontrolle/Korrektur der Tip-Zuweisung (wie tip_track_matching_spline.m)
% Fenster mit dem Video und dem roten Kreuz je Frame. Per Klick ins Bild wird
% der Tip des aktuellen Frames neu gesetzt (grünes Kreuz = manuell).
% Erst nach Klick auf "Fertig" (oder Schließen des Fensters) läuft das Programm weiter.
[TipCoordinates, isManual] = reviewTipsVideo(v, maskDir, TipCoordinates, isOutlier, tVec, isManual);
isOutlier(isManual) = false;   % manuell gesetzte Frames sind keine Ausreißer mehr
if any(isManual)
    fprintf('Manuell gesetzte Tips: %d Frames\n', nnz(isManual));
end

% --- Kontrollierte Tip-Zuweisung speichern (für den nächsten Programmstart) ---
save(trajFile, 'TipCoordinates', 'TipRaw', 'isOutlier', 'isManual', 'tVec');
fprintf('Tip-Zuweisung gespeichert: %s\n', trajFile);
end

nNoTip = nnz(any(isnan(TipCoordinates), 2));
if nNoTip > 0
    fprintf('Frames ohne Tip (NaN, Lücke im Plot): %d\n', nNoTip);
end

validIdx = find(all(isfinite(TipCoordinates), 2));
if numel(validIdx) < 2
    error('Weniger als 2 Frames mit gültiger Tip-Position - keine Auswertung möglich.');
end

%% 5. Referenztrajektorie (Vorwärts-Hülle) mit konstantem euklidischem Abstand
% Ein Frame wird angehängt, wenn sein nächster Punkt auf der bisherigen
% Trajektorie deren ENDE ist und er mindestens refStep_px davon entfernt ist,
% d.h. die Spitze ist weiter gekommen als je zuvor. Rückwärtsbewegungen
% (Entspannen zwischen Pulsen) verlängern die Trajektorie also nicht.
envX = TipCoordinates(validIdx(1), 2);   % x = Spalte
envY = TipCoordinates(validIdx(1), 1);   % y = Zeile
for n = validIdx(2:end).'
    px = TipCoordinates(n, 2);  py = TipCoordinates(n, 1);
    [dMin, j] = min(hypot(envX - px, envY - py));
    if j == numel(envX) && dMin >= refStep_px
        envX(end+1, 1) = px; %#ok<SAGROW>
        envY(end+1, 1) = py; %#ok<SAGROW>
    end
end

if numel(envX) < 2
    warning('Die Spitze hat sich nicht weiter als %g px bewegt - Fortschritt = 0.', refStep_px);
    refX = envX;  refY = envY;
    xDense = envX;  yDense = envY;
else
    % dichte, glatte Kurve durch die Hüllpunkte (pchip: kein Überschwingen),
    % danach Punkte mit konstantem euklidischem Abstand d (wie tip_track_matching_spline.m)
    N      = numel(envX);
    tIdx   = 1:N;
    tDense = linspace(1, N, max(2000, 20 * N));
    xDense = pchip(tIdx, envX, tDense);
    yDense = pchip(tIdx, envY, tDense);

    X = xDense(:);  Y = yDense(:);
    d = refSpacing_px;
    px = X(1);  py = Y(1);    % erster Punkt = Kurvenanfang
    refX = px;  refY = py;
    i = 1;                    % aktuelles Segment auf der dichten Kurve
    while i < numel(X)
        % vorwärts laufen, bis ein dichter Stützpunkt weiter als d vom Anker liegt
        while i < numel(X) && hypot(X(i+1)-px, Y(i+1)-py) < d
            i = i + 1;
        end
        if i >= numel(X), break; end   % Kurvenende: kein Punkt mehr im Abstand d

        % auf Segment [i, i+1] den Punkt mit exakt Abstand d (Kreis-Segment-Schnitt)
        ex_ = X(i)-px;   ey_ = Y(i)-py;
        fx = X(i+1)-X(i); fy = Y(i+1)-Y(i);
        a = fx^2 + fy^2;
        b = 2*(ex_*fx + ey_*fy);
        c = ex_^2 + ey_^2 - d^2;
        tt = (-b + sqrt(b^2 - 4*a*c)) / (2*a);   % größere Wurzel = Kreisaustritt (vorwärts)

        px = X(i) + tt*fx;
        py = Y(i) + tt*fy;
        refX(end+1, 1) = px; %#ok<SAGROW>
        refY(end+1, 1) = py; %#ok<SAGROW>
    end
    % letzter Hüllpunkt (weiteste Position) als Endpunkt, damit 100 % = dort
    if hypot(X(end) - refX(end), Y(end) - refY(end)) > 1e-6
        refX(end+1, 1) = X(end);
        refY(end+1, 1) = Y(end);
    end
end

% --- Fortschritt je Frame (nächster Referenzpunkt, wie tip_track_matching_spline.m) ---
sRef = [0; cumsum(hypot(diff(refX), diff(refY)))];
L_px = sRef(end);
if L_px > 0
    pRef = sRef / L_px;
else
    pRef = zeros(size(sRef));
end
prog = nan(ImageNummax, 1);   % Fortschritt 0..1, NaN = kein Tip
for n = validIdx.'
    [~, j] = min((refX - TipCoordinates(n, 2)).^2 + (refY - TipCoordinates(n, 1)).^2);
    prog(n) = pRef(j);
end
progPct = prog * 100;            % [%]
dist_mm = prog * L_px / pxPerMm; % Weg entlang der Trajektorie [mm]

[pMax, iMax] = max(progPct);
iLast = validIdx(end);
fprintf('Trajektorie: Länge %.1f px = %.2f mm (%d Hüllpunkte, %d Referenzpunkte im Abstand %g px)\n', ...
    L_px, L_px / pxPerMm, numel(envX), numel(refX), refSpacing_px);
fprintf('max Fortschritt = %.1f %% (%.2f mm) bei t = %.4f s (Frame %d)\n', ...
    pMax, dist_mm(iMax), tVec(iMax), iMax);
fprintf('end Fortschritt = %.1f %% (%.2f mm) bei t = %.4f s (Frame %d)\n', ...
    progPct(iLast), dist_mm(iLast), tVec(iLast), iLast);

%% 6. Fortschritt des Tips über die Zeit
figure(2)
hAxP = gca;
plot(hAxP, tVec, progPct, 'LineWidth', 2, 'Color', [0.8, 0.2, 0.6]);
grid(hAxP, 'on');
xlabel(hAxP, 'Zeit [s]');
ylabel(hAxP, 'Zurückgelegter Anteil der Trajektorie [%]');
title(hAxP, 'Fortschritt des Tips entlang der Trajektorie über die Zeit');
if ImageNummax > 1, xlim(hAxP, [tVec(1) tVec(end)]); end   % Achse endet am letzten Frame
addMmAxis(hAxP, [0 100], L_px / pxPerMm);

%% 6a. Detail-Plot: Fortschritt nur im Zeitbereich zoomTime_s
inZoom = tVec >= zoomTime_s(1) & tVec <= zoomTime_s(2);
if ~any(inZoom)
    warning('Keine Frames zwischen %.2f s und %.2f s - Detail-Plot wird übersprungen.', ...
        zoomTime_s(1), zoomTime_s(2));
else
    figure(4)
    hAxZ = gca;
    plot(hAxZ, tVec(inZoom), progPct(inZoom), 'o-', 'LineWidth', 2, ...
        'Color', [0.8, 0.2, 0.6], 'MarkerFaceColor', [0.8, 0.2, 0.6], 'DisplayName', 'Fortschritt');
    hold(hAxZ, 'on');
    zoomOut = inZoom & isOutlier;            % ersetzte Ausreißerframes kennzeichnen
    if any(zoomOut)
        plot(hAxZ, tVec(zoomOut), progPct(zoomOut), 'kx', 'MarkerSize', 10, 'LineWidth', 2, ...
            'DisplayName', 'Ausreißer (ersetzt)');
    end
    hold(hAxZ, 'off');
    xlim(hAxZ, zoomTime_s);
    grid(hAxZ, 'on');
    xlabel(hAxZ, 'Zeit [s]');
    ylabel(hAxZ, 'Zurückgelegter Anteil der Trajektorie [%]');
    title(hAxZ, sprintf('Fortschritt des Tips %.2f - %.2f s', zoomTime_s(1), zoomTime_s(2)));
    legend(hAxZ, 'Location', 'best');
    pz = progPct(inZoom);
    if any(isfinite(pz))
        addMmAxis(hAxZ, ylim(hAxZ), L_px / pxPerMm);
    end

    [pZoomMax, iZoomMax] = max(pz);
    tZoom = tVec(inZoom);
    fprintf('Zeitbereich %.2f-%.2f s: %d Frames, max %.1f %% bei t = %.3f s\n', ...
        zoomTime_s(1), zoomTime_s(2), nnz(inZoom), pZoomMax, tZoom(iZoomMax));
end

%% 6b. Tip-Trajektorie über dem letzten Frame
lastFrame = read(v, ImageNummax);
figure(3)
imshow(lastFrame);
hold on;
scatter(TipCoordinates(validIdx, 2), TipCoordinates(validIdx, 1), 12, tVec(validIdx), ...
    'filled', 'DisplayName', 'Tip je Frame (Farbe = Zeit)');
plot(refX, refY, 'w-', 'LineWidth', 2, 'DisplayName', 'Referenztrajektorie');
plot(refX(1), refY(1), 'go', 'MarkerSize', 10, 'LineWidth', 2, 'DisplayName', 'Start (0 %)');
plot(refX(end), refY(end), 'ro', 'MarkerSize', 10, 'LineWidth', 2, 'DisplayName', 'weiteste Position (100 %)');
hold off;
colormap(gca, parula);
cb = colorbar;
cb.Label.String = 'Zeit [s]';
title(sprintf('Tip-Trajektorie (%.2f mm)', L_px / pxPerMm));
legend('Location', 'best');

%% 7. Tip + Trajektorie über dem Originalbild (mit Slider)
hFig = figure('Name', 'Tip-Tracking', 'NumberTitle', 'off');
hAx  = axes('Parent', hFig, 'Position', [0.05 0.15 0.9 0.80]);

% Slider zum Vor- und Zurückspulen durch die Frames
if ImageNummax > 1
    smallStep = 1/(ImageNummax-1);
    sliderStep = [smallStep, max(smallStep, 10/(ImageNummax-1))];
else
    sliderStep = [1 1];
end
hSlider = uicontrol('Parent', hFig, 'Style', 'slider', ...
    'Units', 'normalized', 'Position', [0.15 0.03 0.7 0.05], ...
    'Min', 1, 'Max', max(ImageNummax,2), 'Value', 1, ...
    'SliderStep', sliderStep);

% Live-Aktualisierung beim Ziehen des Sliders (Frames werden bei Bedarf gelesen)
addlistener(hSlider, 'Value', 'PostSet', ...
    @(src, evt) drawFrameTip(hAx, v, round(hSlider.Value), TipCoordinates, refX, refY, ...
    progPct, tVec, isOutlier));

% Erstes Bild anzeigen
drawFrameTip(hAx, v, 1, TipCoordinates, refX, refY, progPct, tVec, isOutlier);


%% Lokale Funktion: Tip-Tracking wie tip_track_matching_spline.m (Abschnitt 3 + 4)
% Ablauf wie dort, aber auf den SAM-2-Masken (true = Draht):
%   1. erster Frame: Arbeitsbereich als Rechteck ziehen (Doppelklick bestätigt),
%      dann einmal auf die Spitze klicken -> Suchkreis (tipRadius) um die Spitze
%   2. je Frame: Draht innerhalb Arbeitsbereich & Suchkreis; größte Komponente;
%      Schnittpunkte mit dem Kreisrand; vom Schnittpunkt aus geodätisch
%      entferntester Drahtpixel = Spitze; Suchkreis wandert zur neuen Spitze
%   3. kein Draht im Kreis -> Vorhersage aus den letzten zwei Spitzen mit
%      größerem Kreis; scheitert das -> Klick
%   4. Krümmung (Kreisrand-Sehne + Spitze) springt um > curvThresh oder der
%      Hintergrund im Kreis zerfällt in mehrere Teile -> Klick
% Rückgabe: TipCoordinates [row, col] je Frame (NaN = keiner), isManual = geklickt.
function [TipCoordinates, isManual] = trackTipsVideo(v, maskDir, N, tipRadius, radiusStep, curvThresh)
    TipCoordinates = nan(N, 2);
    TipCurvature   = nan(N, 1);
    isManual       = false(N, 1);

    clicked = [];   % letzte Klickposition [row, col] (wird von onImgClick gesetzt)
    img     = [];   % aktuell angezeigter Videoframe
    frame1  = getFrameRGB(1);
    [H, W, ~] = size(frame1);
    [cols, rows] = meshgrid(1:W, 1:H);
    makeCircle = @(c, r) ((rows - c(1)).^2 + (cols - c(2)).^2) <= r^2;   % c = [row, col]
    M = readMask(1);

    % --- 1. Arbeitsbereich (Rechteck) und Spitze im ersten Frame ---
    % Eigenes (nicht angedocktes) Fenster: Klicks werden über den ButtonDownFcn
    % des Bildes + uiwait abgefragt (ginput funktioniert in angedockten
    % Fenstern bzw. im neuen MATLAB-Desktop nicht zuverlässig).
    hFig = figure('Name', 'Tip-Tracking', 'NumberTitle', 'off', 'WindowStyle', 'normal');
    hAx  = axes('Parent', hFig);
    hImg = imshow(overlayMask(frame1, M), 'Parent', hAx);
    hold(hAx, 'on');
    title(hAx, {'Arbeitsbereich als Rechteck ziehen (rot),', ...
                'danach DOPPELKLICK ins Rechteck zum Bestätigen'});
    roi = drawrectangle(hAx, 'Color', 'r');
    wait(roi);                                   % wartet auf den Doppelklick
    rectPos = round(roi.Position);               % [x, y, width, height]
    delete(roi);
    rectangle(hAx, 'Position', rectPos, 'EdgeColor', 'r', 'LineWidth', 1.5, ...
        'PickableParts', 'none');               % Klicks gehen durchs Rechteck aufs Bild
    wx1 = max(rectPos(1), 1);   wy1 = max(rectPos(2), 1);
    wx2 = min(wx1 + rectPos(3), W);   wy2 = min(wy1 + rectPos(4), H);
    Mask_workspace = false(H, W);
    Mask_workspace(wy1:wy2, wx1:wx2) = true;

    theta   = linspace(0, 2*pi, 60);
    hCircle = plot(hAx, NaN, NaN, 'g-', 'LineWidth', 1.5, 'PickableParts', 'none');
    hCross  = plot(hAx, NaN, NaN, 'r+', 'MarkerSize', 15, 'LineWidth', 2, 'PickableParts', 'none');
    set(hImg, 'ButtonDownFcn', @onImgClick);

    title(hAx, {'Mit LINKSKLICK auf die SPITZE klicken', ...
                '(rot eingefärbt = SAM-2-Maske, grün = Suchkreis)'});
    tip0 = waitForClick();
    Mask_Tip = makeCircle(tip0, tipRadius);
    set(hCross, 'XData', tip0(2), 'YData', tip0(1));
    showCircle(tip0, tipRadius);
    drawnow;

    % --- 2. alle Frames ---
    fprintf('Tracke die Spitze in %d Frames ...\n', N);
    for k = 1:N
        M = readMask(k);
        img = [];   % Videoframe nur bei Bedarf (Anzeige/Klick) lesen

        region = M & Mask_workspace & Mask_Tip;     % Draht im Suchkreis
        CC = bwconncomp(region);

        % kein Draht im Kreis -> Vorhersage + progressive Suche
        found = CC.NumObjects > 0;
        if ~found && k > 2 && all(isfinite(TipCoordinates(k-1, :))) && all(isfinite(TipCoordinates(k-2, :)))
            warning('Frame %d: kein Draht im Suchkreis, nutze Vorhersage', k);
            delta   = TipCoordinates(k-1, :) - TipCoordinates(k-2, :);
            predTip = TipCoordinates(k-1, :) + delta;
            if norm(delta) > 0, dirV = delta / norm(delta); else, dirV = [0 0]; end
            for step = 0:5
                Mask_Try = makeCircle(predTip + step * radiusStep * dirV, tipRadius + radiusStep);
                region = M & Mask_workspace & Mask_Try;
                CC = bwconncomp(region);
                if CC.NumObjects > 0
                    found = true;
                    Mask_Tip = Mask_Try;
                    break
                end
            end
        end
        if ~found
            clickTip(k, 'Spitze nicht gefunden - bitte auf die Spitze klicken');
            continue
        end

        % größte Komponente, Schnitt mit dem Kreisrand
        [~, idx] = max(cellfun(@numel, CC.PixelIdxList));
        comp = false(H, W);
        comp(CC.PixelIdxList{idx}) = true;
        Intersection = find(bwperim(Mask_Tip) & comp);
        if isempty(Intersection)
            warning('Frame %d: Draht schneidet den Suchkreis nicht - Tip = NaN', k);
            continue
        end
        [rowPts, colPts] = ind2sub([H W], Intersection);

        % geodätische Distanz vom Kreisrand aus -> entferntester Drahtpixel = Spitze
        [~, iSeed] = min((rowPts - mean(rowPts)).^2 + (colPts - mean(colPts)).^2);
        D = bwdistgeodesic(comp, colPts(iSeed), rowPts(iSeed));
        D(~isfinite(D)) = 0;
        [~, maxIdx] = max(D(:));
        [rowTip, colTip] = ind2sub([H W], maxIdx);

        % Krümmung aus den zwei entferntesten Randpunkten + Spitze
        kappa = NaN;
        if numel(rowPts) >= 2
            dd = (colPts - colPts.').^2 + (rowPts - rowPts.').^2;
            [~, iMax] = max(dd(:));
            [i1, i2] = ind2sub(size(dd), iMax);
            P1 = [colPts(i1), rowPts(i1)];  P2 = [colPts(i2), rowPts(i2)];  P3 = [colTip, rowTip];
            a = norm(P1 - P2);  b = norm(P2 - P3);  c = norm(P3 - P1);
            u = P1 - P2;  w = P3 - P2;
            area = 0.5 * abs(u(1)*w(2) - u(2)*w(1));
            if a*b*c > 0, kappa = 4*area / (a*b*c); end
        end

        % Krümmungs-Check
        if k > 1 && isfinite(TipCurvature(k-1)) && isfinite(kappa) ...
                && abs(kappa - TipCurvature(k-1)) > curvThresh
            clickTip(k, 'Krümmungssprung - bitte Spitze anklicken');
            continue
        end
        % Zusammenhangs-Check: Hintergrund im Kreis muss EIN Gebiet sein
        bgCC = bwconncomp(~M & Mask_workspace & Mask_Tip);
        if bgCC.NumObjects > 1
            clickTip(k, 'Suchkreis zerteilt - bitte Spitze anklicken');
            continue
        end

        TipCoordinates(k, :) = [rowTip, colTip];
        TipCurvature(k) = kappa;
        Mask_Tip = makeCircle([rowTip, colTip], tipRadius);   % Kreis wandert mit

        % Anzeige (nicht jeden Frame, damit es schnell bleibt)
        if mod(k, 5) == 0 || k == N
            showFrame(k);
            set(hCross, 'XData', colTip, 'YData', rowTip);
            showCircle([rowTip, colTip], tipRadius);
            title(hAx, sprintf('Frame %d / %d   Tip-Position', k, N));
            drawnow limitrate;
        end
        if mod(k, 200) == 0
            fprintf('  %d / %d Frames\n', k, N);
        end
    end
    if isvalid(hFig), close(hFig); end
    fprintf('Tracking fertig: %d Frames per Klick gesetzt, %d ohne Tip.\n', ...
        nnz(isManual), nnz(any(isnan(TipCoordinates), 2)));

    % ---------- verschachtelte Funktionen ----------
    function fr = getFrameRGB(n)
        fr = read(v, n);
        if size(fr, 3) == 1, fr = repmat(fr, [1 1 3]); end
        fr = im2uint8(fr);
    end

    function Mk = readMask(n)
        maskFile = fullfile(maskDir, sprintf('frame_%05d.png', n));
        Mk = imread(maskFile) > 0;
        if ndims(Mk) == 3, Mk = any(Mk, 3); end
        if ~isequal(size(Mk), [H W])
            error('Maske %s (%dx%d) passt nicht zur Videogröße (%dx%d).', ...
                maskFile, size(Mk, 1), size(Mk, 2), H, W);
        end
    end

    function out = overlayMask(fr, Mk)
        % SAM-2-Maske rot eingefärbt über dem Videoframe (danach wird gesucht)
        out = fr;
        for chan = 1:3
            cv = double(fr(:, :, chan));
            if chan == 1, cv(Mk) = 0.5 * cv(Mk) + 127; else, cv(Mk) = 0.5 * cv(Mk); end
            out(:, :, chan) = uint8(cv);
        end
    end

    function showFrame(n)
        if isempty(img), img = getFrameRGB(n); end
        set(hImg, 'CData', overlayMask(img, M));
    end

    function onImgClick(~, ~)
        cp = get(hAx, 'CurrentPoint');
        clicked = round([cp(1, 2), cp(1, 1)]);   % [row, col]
        uiresume(hFig);
    end

    function rc = waitForClick()
        clicked = [];
        figure(hFig);
        drawnow;
        uiwait(hFig);                            % bis onImgClick uiresume aufruft
        if isempty(clicked) || ~isvalid(hFig)
            error('Keine Spitze angeklickt (Fenster geschlossen) - Abbruch.');
        end
        rc = clicked;
    end

    function showCircle(c, r)
        set(hCircle, 'XData', c(2) + r*cos(theta), 'YData', c(1) + r*sin(theta));
    end

    function clickTip(n, msg)
        warning('Frame %d: %s', n, msg);
        showFrame(n);
        set(hCross, 'XData', NaN, 'YData', NaN);
        title(hAx, sprintf('Frame %d / %d: %s', n, N, msg));
        rc = waitForClick();
        rT = rc(1);  cT = rc(2);
        TipCoordinates(n, :) = [rT, cT];
        TipCurvature(n) = NaN;            % nach Klick keine verlässliche Krümmung
        isManual(n) = true;
        Mask_Tip = makeCircle([rT, cT], tipRadius);
        set(hCross, 'XData', cT, 'YData', rT);
        showCircle([rT, cT], tipRadius);
        drawnow;
    end
end


%% Lokale Funktion: manuelle Kontrolle/Korrektur der Tip-Zuweisung (Video)
% Wie reviewTips in tip_track_matching_spline.m, aber für Videoframes.
% Bedienung:
%   - Pfeil rechts / links : nächster / vorheriger Frame
%   - Pfeil hoch / runter  : 10 Frames vor / zurück
%   - Slider               : schnell durch das Video
%   - Linksklick ins Bild  : Tip des aktuellen Frames auf die Klickstelle setzen
%   - Taste m / Button "Maske" : zwischen Originalbild und SAM-2-Maske wechseln
%   - Button "Nächster Ausreißer": springt zum nächsten Ausreißer-/NaN-Frame
%   - "Fertig" / Escape / Fenster schließen : Kontrolle beenden
% Kreuzfarbe: rot = automatisch, gelb = Ausreißer (interpoliert), grün = manuell.
function [TipCoordinates, isManual] = reviewTipsVideo(v, maskDir, TipCoordinates, isOutlier, tVec, isManual)
    nImg     = size(TipCoordinates, 1);
    cur      = 1;
    showMask = false;
    isBusy   = false;

    hFig = figure('Name', 'Tip-Kontrolle', 'NumberTitle', 'off', 'WindowStyle', 'normal');
    hAx  = axes('Parent', hFig, 'Position', [0.05 0.14 0.9 0.76]);

    % Bild + Marker EINMAL anlegen, danach nur noch Daten aktualisieren
    hImg = imshow(getImage(1), 'Parent', hAx);
    hold(hAx, 'on');
    hCross = plot(hAx, NaN, NaN, '+', 'MarkerSize', 18, 'LineWidth', 2, ...
        'PickableParts', 'none');     % Klicks gehen durch den Marker aufs Bild
    hold(hAx, 'off');
    hTitle = title(hAx, '');

    set(hImg, 'ButtonDownFcn', @onClick);        % Klick aufs Bild
    set(hFig, 'WindowKeyPressFcn', @onKey);      % Pfeiltasten
    set(hFig, 'CloseRequestFcn', @(s,e) onClose());

    % Slider zum schnellen Springen
    if nImg > 1
        smallStep = 1/(nImg-1);
        sliderStep = [smallStep, max(smallStep, 10/(nImg-1))];
    else
        sliderStep = [1 1];
    end
    hSlider = uicontrol('Parent', hFig, 'Style', 'slider', ...
        'Units', 'normalized', 'Position', [0.05 0.07 0.9 0.04], ...
        'Min', 1, 'Max', max(nImg, 2), 'Value', 1, 'SliderStep', sliderStep, ...
        'Callback', @(s,e) gotoFrame(round(s.Value)));

    % Buttons
    uicontrol('Parent', hFig, 'Style', 'pushbutton', 'String', 'Maske ein/aus', ...
        'Units', 'normalized', 'Position', [0.05 0.01 0.18 0.05], ...
        'Callback', @(s,e) toggleMask());
    uicontrol('Parent', hFig, 'Style', 'pushbutton', 'String', 'Nächster Ausreißer', ...
        'Units', 'normalized', 'Position', [0.25 0.01 0.22 0.05], ...
        'Callback', @(s,e) nextSuspicious());
    uicontrol('Parent', hFig, 'Style', 'pushbutton', 'String', 'Fertig', ...
        'Units', 'normalized', 'Position', [0.81 0.01 0.14 0.05], ...
        'FontWeight', 'bold', 'Callback', @(s,e) onClose());

    redraw();
    uiwait(hFig);   % blockiert, bis das Fenster geschlossen / "Fertig" gedrückt wird

    % ---------- verschachtelte Funktionen ----------
    function img = getImage(n)
        if showMask
            m = imread(fullfile(maskDir, sprintf('frame_%05d.png', n))) > 0;
            img = repmat(uint8(m) * 255, [1 1 3]);
        else
            img = read(v, n);
            if size(img, 3) == 1
                img = repmat(img, [1 1 3]);
            end
            img = im2uint8(img);
        end
    end

    function redraw()
        if isBusy, return; end
        isBusy = true;
        set(hImg, 'CData', getImage(cur));
        tc = TipCoordinates(cur, :);
        if all(isfinite(tc))
            if isManual(cur)
                col = 'g';  st = 'manuell gesetzt';
            elseif isOutlier(cur)
                col = 'y';  st = 'Ausreißer (interpoliert)';
            else
                col = 'r';  st = 'automatisch';
            end
            set(hCross, 'XData', tc(2), 'YData', tc(1), 'Color', col);
            statusStr = sprintf('Tip = (%.0f, %.0f) %s', tc(2), tc(1), st);
        else
            set(hCross, 'XData', NaN, 'YData', NaN);
            statusStr = 'kein Tip gefunden';
        end
        if showMask, viewStr = 'Maske'; else, viewStr = 'Original'; end
        set(hTitle, 'String', sprintf(['Frame %d / %d   t = %.4f s   |   %s   [%s]\n', ...
            '\\leftarrow/\\rightarrow = 1 Frame   \\uparrow/\\downarrow = 10 Frames   ', ...
            'Klick = Tip setzen   m = Maske   Fertig = weiter'], ...
            cur, nImg, tVec(cur), statusStr, viewStr));
        set(hSlider, 'Value', cur);
        drawnow limitrate;
        isBusy = false;
    end

    function gotoFrame(idx)
        cur = min(max(round(idx), 1), nImg);
        redraw();
    end

    function toggleMask()
        showMask = ~showMask;
        redraw();
    end

    function nextSuspicious()
        susp = find((isOutlier | any(~isfinite(TipCoordinates), 2)) & ~isManual);
        nxt  = susp(susp > cur);
        if isempty(nxt)
            nxt = susp;   % von vorne
        end
        if isempty(nxt)
            set(hTitle, 'String', 'Keine (weiteren) Ausreißer oder Frames ohne Tip.');
        else
            gotoFrame(nxt(1));
        end
    end

    function onKey(~, evt)
        switch evt.Key
            case 'rightarrow', gotoFrame(cur + 1);
            case 'leftarrow',  gotoFrame(cur - 1);
            case 'uparrow',    gotoFrame(cur + 10);
            case 'downarrow',  gotoFrame(cur - 10);
            case 'm',          toggleMask();
            case 'escape',     onClose();
        end
    end

    function onClick(~, ~)
        cp = get(hAx, 'CurrentPoint');
        TipCoordinates(cur, :) = [round(cp(1,2)), round(cp(1,1))];   % [row, col]
        isManual(cur) = true;
        redraw();          % Marker sofort an die neue Stelle
    end

    function onClose()
        if isvalid(hFig)
            uiresume(hFig);
            delete(hFig);
        end
    end
end


%% Lokale Funktion: ein Frame mit Tip und Trajektorie zeichnen
function drawFrameTip(hAx, v, n, TipCoordinates, refX, refY, progPct, tVec, isOutlier)
    n = min(max(round(n), 1), numel(tVec));
    img = read(v, n);
    if size(img, 3) == 1
        img = repmat(img, [1 1 3]);
    end
    imshow(img, 'Parent', hAx);
    hold(hAx, 'on');
    plot(hAx, refX, refY, 'w-', 'LineWidth', 1.5);
    plot(hAx, TipCoordinates(n, 2), TipCoordinates(n, 1), 'r+', 'MarkerSize', 18, 'LineWidth', 2);
    hold(hAx, 'off');
    if isOutlier(n)
        outStr = '  (Ausreißer, interpoliert)';
    else
        outStr = '';
    end
    title(hAx, sprintf('Frame %d / %d   t = %.4f s   Fortschritt %.1f %%%s', ...
        n, numel(tVec), tVec(n), progPct(n), outStr));
end


%% Lokale Funktion: rechte y-Achse in mm zur %-Achse (gleiche Skalierung)
% 100 % entsprechen L_mm (Länge der Referenztrajektorie).
function addMmAxis(hAx, pctLim, L_mm)
    yyaxis(hAx, 'right');
    ylim(hAx, pctLim / 100 * L_mm);
    ylabel(hAx, 'Weg entlang der Trajektorie [mm]');
    hAx.YAxis(2).Color = 'k';
    yyaxis(hAx, 'left');
    ylim(hAx, pctLim);
    hAx.YAxis(1).Color = 'k';
end


%% Lokale Funktion: markierte Frames aus den gültigen Nachbarn interpolieren
% vals: Matrix (Frame x Spalten), jede Spalte wird über die Zeit linear
% interpoliert; am Rand (vor dem ersten / nach dem letzten gültigen Frame)
% wird der nächste gültige Wert übernommen (wie replaceOutlierFrames).
function vals = interpFrames(vals, tVec, isOut)
    tVec = tVec(:);
    good = all(isfinite(vals), 2) & ~isOut;
    for c = 1:size(vals, 2)
        if nnz(good) >= 2
            vals(isOut, c) = interp1(tVec(good), vals(good, c), tVec(isOut), 'linear');
            atEdge = isOut & isnan(vals(:, c));
            vals(atEdge, c) = interp1(tVec(good), vals(good, c), tVec(atEdge), 'nearest', 'extrap');
        elseif nnz(good) == 1
            vals(isOut, c) = vals(good, c);
        else
            vals(isOut, c) = NaN;
        end
    end
end


%% Lokale Funktion: Ausreißerframes erkennen und durch Nachbarn ersetzen
% k = mittlere Krümmung je Frame [1/mm], tVec = Zeit je Frame [s].
% Ausreißer, wenn
%   (a) k > kappaPhysMax (physikalisch unmöglich) ODER
%   (b) |k - Median der Nachbarn| > max(minJump, nSigma * 1.4826 * MAD der Nachbarn)
%       (Nachbarn = gültige Frames in +-win, ohne den Frame selbst und ohne
%        bereits markierte Ausreißer; bis zu 3 Durchläufe).
% Echte schnelle Änderungen (Sprünge) bleiben erhalten, weil die Streuung der
% Nachbarn dann groß ist. Ersetzt wird durch lineare Interpolation zwischen dem
% nächsten gültigen Frame davor und danach (am Rand: nächster gültiger Wert).
function [kClean, isOut] = replaceOutlierFrames(k, tVec, win, nSigma, minJump, kappaPhysMax)
    k = k(:);  tVec = tVec(:);
    kClean = k;
    isOut  = isfinite(k) & k > kappaPhysMax;

    for pass = 1:3
        newOut = false(size(k));
        for i = find(isfinite(k) & ~isOut).'
            nb = [max(1, i-win):i-1, i+1:min(numel(k), i+win)];
            nb = nb(isfinite(k(nb)) & ~isOut(nb));
            if numel(nb) < 2
                continue
            end
            med = median(k(nb));
            sig = 1.4826 * median(abs(k(nb) - med));
            if abs(k(i) - med) > max(minJump, nSigma * sig)
                newOut(i) = true;
            end
        end
        if ~any(newOut)
            break
        end
        isOut = isOut | newOut;
    end

    good = isfinite(k) & ~isOut;
    if nnz(good) >= 2
        kClean(isOut) = interp1(tVec(good), k(good), tVec(isOut), 'linear');
        atEdge = isOut & isnan(kClean);            % vor erstem / nach letztem gültigen Frame
        kClean(atEdge) = interp1(tVec(good), k(good), tVec(atEdge), 'nearest', 'extrap');
    elseif nnz(good) == 1
        kClean(isOut) = k(good);
    else
        kClean(isOut) = NaN;
    end
end
