% Function:
% Kombination aus kruemung_jinhan_v2_luca_max_end.m und kruemung_jinhan_v2_luca_fps.m:
% Wie stark verfälscht eine niedrigere Bildrate die Kennwerte kappa_max / kappa_end?
% 1. Mittlere Krümmung je Frame IDENTISCH zu kruemung_jinhan_v2_luca.m berechnen
%    (SAM-2-Maske -> Skelett -> Least-Squares-Spline -> Krümmung im Fenster
%    windowLen_mm ab der Spitze).
% 2. Für j = 1 ... nSteps eine niedrigere Bildrate simulieren: nur jeder j-te
%    Frame wird verwendet (fps_j = fpsRecord / j). Auf dieser ausgedünnten Folge
%    jeweils wie in kruemung_jinhan_v2_luca_max_end.m:
%      Ausreißerersetzung -> Gauß-Filter (gleiche Breite gaussSigma_s in SEKUNDEN)
%      -> Gradient -> Nulldurchgänge -> Rauschfilter (minProminence)
%      -> Minima vor dem ersten / nach dem letzten Maximum verwerfen,
%         letztes Minimum = letzter gültiger Frame
%    -> kappa_max_i_j und kappa_end_i_j (Messwerte am gefundenen Frame).
% 3. Referenz = alle Frames (j = 1, höchste Bildrate). Jedem Referenz-Extremum
%    wird bei Bildrate j das zeitlich nächste Extremum desselben Typs zugeordnet
%    (robust, falls bei niedriger Bildrate ein Extremum fehlt oder dazukommt).
%      RMSE_max_j = sqrt( mean_i (kappa_max_i_j - kappa_max_i_1)^2 )
%      RMSE_end_j = sqrt( mean_i (kappa_end_i_j - kappa_end_i_1)^2 )
%      RMSE_j     = RMSE_max_j + RMSE_end_j
% 4. Plot: RMSE_j über der Bildrate (dazu RMSE_max_j und RMSE_end_j gestrichelt).
% 5. Zweiter Plot: RMSE des GESAMTEN Verlaufs der mittleren Krümmung je Bildrate:
%    die ausgedünnte Kurve wird linear zwischen ihren Frames verbunden (so wie
%    sie geplottet würde) und an ALLEN Frames mit der Referenzkurve verglichen:
%      RMSE_Verlauf_j = sqrt( mean_n (kappa_j(t_n) - kappa_ref(t_n))^2 )
%    Konsole: Tabellen kappa_max_i_j, kappa_end_i_j und RMSE je Bildrate.
%    Workspace: Matrizen kappa_max_ij / kappa_end_ij (Zeile i, Spalte j),
%    Vektoren fps_j, rmse_max, rmse_end, rmse_sum, rmse_curve.
% Optional (showCurvePlots = true): pro Bildrate ein Fenster mit der Kurve und
% den gefundenen Extrema, um die Erkennung zu kontrollieren.
%
% WICHTIG: vorher einmal segment_wire_sam2.py für das Video ausführen
% (siehe README_SAM2.md).
clear; clc; close all;

pxPerMm    = 19.7;     % Kalibrierung des Videos [px/mm]
                       % (z.B. mit imdistline eine bekannte Länge im Frame messen)

% --- Auswertefenster ab der Spitze ---
windowLen_mm = 13.51;  % ausgewertete Länge ab der Spitze [mm] = Bogenlänge der 6 Soll-Bögen
                       % (siehe Längenausgabe in inlayGeometry_v2.m; wie windowLen_mm in v16)
kappaInlay = inlayWindowKappa(windowLen_mm);   % mittlere Krümmung der Sollform über dasselbe
                                               % Fenster [1/mm] -> Referenzlinie im Plot

% --- Parameter Spline-Fit ---
knotSpacing = 40;    % Knotenabstand der Spline [px]: größer = glatter, kleiner = detailreicher
nParamIter  = 3;     % Fußpunkt-Iterationen (0 = Punkte nur über Bogenlänge zuordnen,
                     % >0 = echter orthogonaler Abstand Punkt <-> Spline wird minimiert)
Neval       = 200;   % Auswertepunkte entlang der Spline (mittlere Krümmung)

% --- Ausreißerframes durch Nachbarn ersetzen (IDENTISCH zu kruemung_jinhan_v2_luca.m) ---
outlierWin     = 3;     % Nachbarn je Seite [Frames] (erkennt bis zu 3 Fehlframes am Stück)
outlierNSigma  = 4;     % Schwelle in robusten Standardabweichungen der Nachbarn
outlierMinJump = 0.15;  % Mindestabweichung vom Nachbar-Median [1/mm] (wie v16 absArtifactJump)
kappaPhysMax   = 2;     % mittlere Krümmung darüber = immer Ausreißer [1/mm] (Radius < 0.5 mm)

% --- Extrema-Erkennung ---
gaussSigma_s  = 0.01;   % Standardabweichung des Gauß-Filters [s] (bei 527 fps ~5 Frames);
                        % größer = glatter, aber Extrema werden flacher/verschoben
minProminence = 0.02;   % Mindesthöhe eines Extremums gegenüber dem Nachbar-Extremum [1/mm]

% --- Bildrate / Studie ---
fpsRecord      = [];     % ECHTE Aufnahmerate [fps]; [] = Wert aus der Videodatei
                         % (High-Speed-Kameras speichern in der Datei oft nur die Abspielrate)
nSteps         = 10;     % Bildraten: jeder 1., 2., ..., nSteps. Frame
showCurvePlots = false;  % true = pro Bildrate ein Kontrollfenster mit Kurve + Extrema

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

%% 2. Video öffnen (nur Frameanzahl + Bildrate; die Bilder selbst werden nicht geladen)
v = VideoReader(videoFullPath);
ImageNummax = v.NumFrames;
fprintf('Video: %d Frames, %.3f fps laut Datei\n', ImageNummax, v.FrameRate);
% Achtung: High-Speed-Kameras speichern in der Datei oft die ABSPIELrate statt der
% Aufnahmerate -> dann fpsRecord oben fest eintragen.
if isempty(fpsRecord)
    frameRate = v.FrameRate;                     % Bilder pro Sekunde
else
    frameRate = fpsRecord;
end
tVec = (0:ImageNummax-1).' / frameRate;          % Zeit je Frame [s]
fprintf('Verwendete Aufnahmerate: %.3f fps -> Dauer %.4f s\n', frameRate, ImageNummax / frameRate);

% Maskenanzahl muss exakt zur Frameanzahl passen (sonst falsche Zuordnung)
maskListing = dir(fullfile(maskDir, 'frame_*.png'));
if numel(maskListing) ~= ImageNummax
    error(['Maskenanzahl (%d) passt nicht zur Frameanzahl (%d) in %s.\n' ...
           'Bitte segment_wire_sam2.py für dieses Video erneut ausführen.'], ...
        numel(maskListing), ImageNummax, maskDir);
end

meanKappaPx = nan(ImageNummax, 1);   % mittlere Krümmung je Frame [1/px]
fitRMSvec   = nan(ImageNummax, 1);   % RMS-Abstand Skelettpixel <-> Spline [px]


%% 3. Hauptschleife über alle Frames (IDENTISCH zu kruemung_jinhan_v2_luca.m)
fprintf('Berechne Krümmung für %d Frames ...\n', ImageNummax);
for n = 1:ImageNummax
    % --- SAM-2-Segmentierung laden (vorberechnet mit segment_wire_sam2.py) ---
    % PNG-Maske des Frames: weiß (255) = Draht, schwarz (0) = Hintergrund.
    maskFile = fullfile(maskDir, sprintf('frame_%05d.png', n));
    tubeFG   = imread(maskFile) > 0;   % true = Draht

    % --- Nur die größte zusammenhängende Fläche behalten (weiß), Rest schwarz ---
    bwLargest = false(size(tubeFG));
    ccDisp = bwconncomp(tubeFG);
    if ccDisp.NumObjects >= 1
        areas = cellfun(@numel, ccDisp.PixelIdxList);
        [~, iBig] = max(areas);
        bwLargest(ccDisp.PixelIdxList{iBig}) = true;
    end
    tubeFG = bwLargest;

    % --- Skelettierung mit Lückenschließung ---

    tubeFG = bwareaopen(tubeFG, 300);     % kleine Specks entfernen

    % Lücken schließen (Radius an größte Lücke anpassen, größer = mehr Brücken)
    gapCloseRadius = 1;
    tubeFG_closed = imclose(tubeFG, strel('disk', gapCloseRadius));

    % Default-Werte, falls der Frame unbrauchbar ist (z.B. zerrissenes Skelett)
    xs     = nan(1, Neval);
    ys     = nan(1, Neval);
    kappa  = nan(1, Neval);
    s      = nan(1, Neval);
    fitRMS = NaN;
    skel   = false(size(tubeFG_closed));

    % Die am stärksten langgestreckte Komponente als Schlauch wählen
    % -> größte Hauptachsenlänge (MajorAxisLength) statt größter Fläche.
    %    Robust gegen kompakte/runde Blasen, auch wenn diese dunkler sind
    %    oder mehr Fläche haben als ein kurzes Schlauchstück.
    cc = bwconncomp(tubeFG_closed);
    if cc.NumObjects >= 1
        stats = regionprops(cc, 'MajorAxisLength');
        [~, imax] = max([stats.MajorAxisLength]);
        tubeMain = false(size(tubeFG_closed));
        tubeMain(cc.PixelIdxList{imax}) = true;

        % Skelettieren
        skel = bwskel(tubeMain, 'MinBranchLength', 25);

        endpts   = bwmorph(skel, 'endpoints');
        [ey, ex] = find(endpts);
        [yy, xx] = find(skel);

        if ~isempty(ex) && numel(yy) >= 2
            % Startpunkt (Länge = 0) = SPITZE (freies, gekrümmtes Ende):
            % der Skelett-Endpunkt mit dem kleinsten Abstand zur Bildecke
            % unten rechts. Ab hier wird das Fenster windowLen_mm ausgewertet.
            [H, W] = size(skel);
            [~, iStart] = min(hypot(W - ex, H - ey));
            x0 = ex(iStart); y0 = ey(iStart);

            D = bwdistgeodesic(skel, x0, y0, 'quasi-euclidean');
            d = D(sub2ind(size(skel), yy, xx));

            valid = isfinite(d);          % unerreichbare Pixel rausfiltern
            d  = d(valid);
            xx = xx(valid);
            yy = yy(valid);

            % unique sortiert aufsteigend UND entfernt doppelte Distanzen
            [d, iu] = unique(d);
            xx = xx(iu);
            yy = yy(iu);

            if numel(d) >= 4
                % Least-Squares-Spline durch alle Skelettpixel (Parameter = Bogenlänge)
                [ppx, ppy, fitRMS] = fitSplineLSQ(d, xx, yy, knotSpacing, nParamIter);

                % Nur das Fenster fester Länge ab der Spitze auswerten
                % (gleichmäßig in Bogenlänge), Krümmung analytisch
                [xs, ys, kappa, s, L_px] = tipWindowCurvature(ppx, ppy, ...
                    windowLen_mm * pxPerMm, Neval);
                if isnan(kappa(1))
                    s = nan(1, Neval);
                    warning('Frame %d: sichtbare Länge %.2f mm < Fenster %.2f mm - wird mit NaN gefüllt.', ...
                        n, L_px / pxPerMm, windowLen_mm);
                end
            else
                warning('Frame %d: zu wenige Skelettpunkte (<4) - wird mit NaN gefüllt.', n);
            end
        else
            warning('Frame %d: kein verwertbares Skelett - wird mit NaN gefüllt.', n);
        end
    else
        warning('Frame %d: kein Vordergrund gefunden - wird mit NaN gefüllt.', n);
    end


    % --- Speichern (nur was für den Plot gebraucht wird) ---
    meanKappaPx(n) = mean(kappa, 'omitnan');
    fitRMSvec(n)   = fitRMS;

    if mod(n, 200) == 0
        fprintf('  %d / %d Frames\n', n, ImageNummax);
    end
end
fprintf('Spline-Fit: mittlerer RMS-Abstand = %.2f px (max %.2f px)\n', ...
    mean(fitRMSvec, 'omitnan'), max(fitRMSvec));


%% 4. Bildraten-Studie: kappa_max_i_j / kappa_end_i_j je Bildrate j
if pxPerMm == 1
    warning('pxPerMm = 1: Krümmung wird in 1/px statt 1/mm angezeigt - Kalibrierwert eintragen!');
end
mean_kappa_raw_mm = meanKappaPx * pxPerMm;   % 1/px -> 1/mm

nSteps = min(nSteps, ImageNummax);
fps_j  = frameRate ./ (1:nSteps).';          % simulierte Bildraten [fps]
res = repmat(struct('tMax', [], 'kMax', [], 'tEnd', [], 'kEnd', [], 'nOut', 0, ...
    't', [], 'k', []), nSteps, 1);
colMax = [0.85 0.1 0.1];   % Maximum: rot
colMin = [0.1 0.3 0.9];    % Minimum: blau

for j = 1:nSteps
    idx  = (1:j:ImageNummax).';              % jeder j-te Frame (ab Frame 1)
    tSub = tVec(idx);

    % wie kruemung_jinhan_v2_luca_max_end.m, aber auf der ausgedünnten Folge
    [kSub, isOutSub] = replaceOutlierFrames(mean_kappa_raw_mm(idx), tSub, ...
        outlierWin, outlierNSigma, outlierMinJump, kappaPhysMax);
    [iMaxE, iMinE, kSmooth] = findMaxEnd(kSub, tSub, fps_j(j), gaussSigma_s, minProminence);

    res(j).tMax = tSub(iMaxE);  res(j).kMax = kSub(iMaxE);
    res(j).tEnd = tSub(iMinE);  res(j).kEnd = kSub(iMinE);
    res(j).nOut = nnz(isOutSub);
    res(j).t = tSub;            % ganzer Verlauf (nach Ausreißerersetzung)
    res(j).k = kSub;

    % --- optional: Kontrollplot der Extrema für diese Bildrate ---
    if showCurvePlots
        figure('Name', sprintf('%.1f fps (jeder %d. Frame)', fps_j(j), j), 'NumberTitle', 'off');
        hAx = gca;
        plot(hAx, tSub, kSub, '.-', 'LineWidth', 1.5, 'MarkerSize', 8, 'Color', [0.8, 0.2, 0.6], ...
            'DisplayName', 'mittlere Krümmung');
        hold(hAx, 'on');
        plot(hAx, tSub, kSmooth, '-', 'LineWidth', 1, 'Color', [0.5 0.5 0.5], ...
            'DisplayName', 'Gauß-gefiltert');
        plot(hAx, tSub(iMaxE), kSub(iMaxE), '^', 'MarkerSize', 10, 'LineWidth', 1.5, ...
            'Color', colMax, 'MarkerFaceColor', colMax, 'DisplayName', 'kappa\_max');
        plot(hAx, tSub(iMinE), kSub(iMinE), 'v', 'MarkerSize', 10, 'LineWidth', 1.5, ...
            'Color', colMin, 'MarkerFaceColor', colMin, 'DisplayName', 'kappa\_end');
        labelPoints(hAx, tSub, kSub, iMaxE, 'max', colMax, 'bottom');
        labelPoints(hAx, tSub, kSub, iMinE, 'end', colMin, 'top');
        hold(hAx, 'off');
        grid(hAx, 'on');
        xlabel(hAx, 'Zeit [s]');
        ylabel(hAx, 'Mittlere Krümmung [1/mm]');
        if j == 1
            rateStr = sprintf('alle Frames: %.1f fps (%d Frames)', fps_j(j), numel(idx));
        else
            rateStr = sprintf('jeder %d. Frame: %.1f fps (%d Frames)', j, fps_j(j), numel(idx));
        end
        title(hAx, {sprintf('Mittlere Krümmung über die Zeit (%.2f mm ab Spitze)', windowLen_mm), rateStr});
        legend(hAx, 'Location', 'best');
        if numel(tSub) > 1, xlim(hAx, [tVec(1) tVec(end)]); end
    end
end

%% 5. RMSE gegenüber der Referenz (alle Frames, j = 1)
nMaxRef = numel(res(1).kMax);
nEndRef = numel(res(1).kEnd);
if nMaxRef == 0
    warning('In der Referenz (alle Frames) wurde kein Maximum gefunden - RMSE_max ist NaN.');
end
kappa_max_ij = nan(nMaxRef, nSteps);   % Zeile i = Extremum, Spalte j = Bildrate
kappa_end_ij = nan(nEndRef, nSteps);
for j = 1:nSteps
    % jedem Referenz-Extremum das zeitlich nächste gleichen Typs zuordnen
    kappa_max_ij(:, j) = matchByTime(res(1).tMax, res(j).tMax, res(j).kMax);
    kappa_end_ij(:, j) = matchByTime(res(1).tEnd, res(j).tEnd, res(j).kEnd);
end
rmse_max = sqrt(mean((kappa_max_ij - kappa_max_ij(:, 1)).^2, 1, 'omitnan')).';
rmse_end = sqrt(mean((kappa_end_ij - kappa_end_ij(:, 1)).^2, 1, 'omitnan')).';
rmse_sum = rmse_max + rmse_end;          % Gesamtfehler je Bildrate [1/mm]

% RMSE des gesamten Verlaufs: ausgedünnte Kurve linear auf alle Referenz-Frames
% interpolieren und mit der Referenzkurve (alle Frames) vergleichen
kRef = res(1).k;
rmse_curve = nan(nSteps, 1);
for j = 1:nSteps
    good = isfinite(res(j).k);
    if nnz(good) >= 2
        kInterp = interp1(res(j).t(good), res(j).k(good), tVec, 'linear');   % außerhalb -> NaN
        rmse_curve(j) = sqrt(mean((kInterp - kRef).^2, 'omitnan'));
    end
end

% --- Konsole ---
fprintf('\nGauß-Filter: sigma = %.4f s, Rauschfilter: minProminence = %.3f 1/mm\n', ...
    gaussSigma_s, minProminence);
fprintf('Referenz (alle Frames, %.1f fps): %d Maxima, %d Minima\n', fps_j(1), nMaxRef, nEndRef);
for i = 1:nMaxRef
    fprintf('  kappa_max_%d = %.4f 1/mm bei t = %.4f s\n', i, res(1).kMax(i), res(1).tMax(i));
end
for i = 1:nEndRef
    fprintf('  kappa_end_%d = %.4f 1/mm bei t = %.4f s\n', i, res(1).kEnd(i), res(1).tEnd(i));
end

hdr = sprintf('%3s | %8s | %5s | %5s |', 'j', 'fps', 'n_max', 'n_end');
for i = 1:nMaxRef, hdr = [hdr sprintf(' %11s', sprintf('kappa_max_%d', i))]; end %#ok<AGROW>
hdr = [hdr ' |'];
for i = 1:nEndRef, hdr = [hdr sprintf(' %11s', sprintf('kappa_end_%d', i))]; end %#ok<AGROW>
hdr = [hdr sprintf(' | %8s | %8s | %8s | %12s', 'RMSE_max', 'RMSE_end', 'RMSE', 'RMSE_Verlauf')];
fprintf('\n%s\n%s\n', hdr, repmat('-', 1, numel(hdr)));
for j = 1:nSteps
    row = sprintf('%3d | %8.1f | %5d | %5d |', j, fps_j(j), numel(res(j).kMax), numel(res(j).kEnd));
    row = [row sprintf(' %11.4f', kappa_max_ij(:, j))]; %#ok<AGROW>
    row = [row ' |']; %#ok<AGROW>
    row = [row sprintf(' %11.4f', kappa_end_ij(:, j))]; %#ok<AGROW>
    row = [row sprintf(' | %8.4f | %8.4f | %8.4f | %12.4f', rmse_max(j), rmse_end(j), rmse_sum(j), rmse_curve(j))]; %#ok<AGROW>
    fprintf('%s\n', row);
end
fprintf('(n_max / n_end = bei dieser Bildrate gefundene Anzahl; weicht sie von der Referenz ab,\n');
fprintf(' wurde ein Extremum verpasst oder zusätzlich gefunden. Werte in 1/mm.)\n');

%% 6. Plot: RMSE über der Bildrate
figure('Name', 'RMSE über der Bildrate', 'NumberTitle', 'off');
plot(fps_j, rmse_sum, 'o-', 'LineWidth', 2, 'MarkerSize', 8, 'Color', [0.8, 0.2, 0.6], ...
    'MarkerFaceColor', [0.8, 0.2, 0.6], 'DisplayName', 'RMSE = RMSE_{max} + RMSE_{end}');
hold on;
plot(fps_j, rmse_max, '^--', 'LineWidth', 1, 'Color', colMax, 'DisplayName', 'RMSE_{max}');
plot(fps_j, rmse_end, 'v--', 'LineWidth', 1, 'Color', colMin, 'DisplayName', 'RMSE_{end}');
for j = 1:nSteps
    if j == 1
        lbl = 'alle';
    else
        lbl = sprintf('jeder %d.', j);
    end
    text(fps_j(j), rmse_sum(j), lbl, 'HorizontalAlignment', 'center', ...
        'VerticalAlignment', 'bottom', 'Margin', 6, 'FontSize', 8);
end
hold off;
grid on;
xlabel('Bildrate [fps]');
ylabel('RMSE gegenüber allen Frames [1/mm]');
title({sprintf('Fehler von kappa\\_max und kappa\\_end durch geringere Bildrate (Referenz %.1f fps)', fps_j(1)), ...
    strrep(vidName, '_', '\_')}, 'Interpreter', 'tex');
legend('Location', 'best');
if nSteps > 1
    xlim([min(fps_j) max(fps_j)] + [-0.03 0.03] * (max(fps_j) - min(fps_j)));
end

%% 7. Plot: RMSE des gesamten Krümmungsverlaufs über der Bildrate
figure('Name', 'RMSE Verlauf über der Bildrate', 'NumberTitle', 'off');
plot(fps_j, rmse_curve, 'o-', 'LineWidth', 2, 'MarkerSize', 8, 'Color', [0.2, 0.6, 0.3], ...
    'MarkerFaceColor', [0.2, 0.6, 0.3]);
for j = 1:nSteps
    if j == 1
        lbl = 'alle';
    else
        lbl = sprintf('jeder %d.', j);
    end
    text(fps_j(j), rmse_curve(j), lbl, 'HorizontalAlignment', 'center', ...
        'VerticalAlignment', 'bottom', 'Margin', 6, 'FontSize', 8);
end
grid on;
xlabel('Bildrate [fps]');
ylabel('RMSE des Verlaufs gegenüber allen Frames [1/mm]');
title({sprintf('Fehler des gesamten Krümmungsverlaufs durch geringere Bildrate (Referenz %.1f fps)', fps_j(1)), ...
    strrep(vidName, '_', '\_')}, 'Interpreter', 'tex');
if nSteps > 1
    xlim([min(fps_j) max(fps_j)] + [-0.03 0.03] * (max(fps_j) - min(fps_j)));
end


%% Lokale Funktion: Gauß-Filter über die Zeit, robust gegen NaN und Ränder
% Normierte Faltung: Jeder Wert ist der Gauß-gewichtete Mittelwert der GÜLTIGEN
% Nachbarn. Dadurch werden einzelne NaN-Frames überbrückt und die Kurve an den
% Rändern nicht Richtung 0 gezogen. Wo weniger als 30 % des Kerngewichts auf
% gültigen Frames liegt (lange NaN-Lücke), bleibt das Ergebnis NaN.
function ks = gaussSmoothNaN(k, sigmaFrames)
    k = k(:);
    if ~(sigmaFrames > 0)
        ks = k;
        return
    end
    h = ceil(3 * sigmaFrames);
    x = (-h:h).';
    g = exp(-0.5 * (x / sigmaFrames).^2);
    valid = isfinite(k);
    k0 = k;
    k0(~valid) = 0;
    num = conv(k0, g, 'same');
    den = conv(double(valid), g, 'same');
    ks = num ./ den;
    ks(den < 0.3 * sum(g)) = NaN;
end


%% Lokale Funktion: Extrema über Nulldurchgänge des Gradienten
% ks = geglättete Kurve, dk = ihr Gradient, minProm = Mindesthöhe [gleiche Einheit wie ks].
% 1) Vorzeichenwechsel von dk: + -> - = Maximum, - -> + = Minimum. Als Position
%    wird von den beiden Frames um den Nulldurchgang der extremere genommen.
%    Gradient exakt 0 (Plateau) übernimmt das Vorzeichen davor.
% 2) Rauschfilter: Solange zwei benachbarte Extrema weniger als minProm
%    auseinanderliegen, wird das kleinste solche Paar entfernt. Dabei behält das
%    verbleibende Extremum gleichen Typs den extremeren Wert (sonst ginge z.B.
%    ein höheres Maximum verloren). Maxima und Minima wechseln sich danach ab.
% Rückgabe: iExt = Frame-Indizes (aufsteigend), isMax = true für Maxima.
function [iExt, isMax] = findExtremaGradient(ks, dk, minProm)
    ks = ks(:);  dk = dk(:);
    sg = sign(dk);
    for i = 2:numel(sg)
        if sg(i) == 0 || isnan(sg(i))
            sg(i) = sg(i-1);
        end
    end

    iExt  = zeros(0, 1);
    isMax = false(0, 1);
    for i = 1:numel(sg)-1
        if sg(i) > 0 && sg(i+1) < 0
            [~, j] = max(ks(i:i+1));
            iExt(end+1, 1)  = i + j - 1; %#ok<AGROW>
            isMax(end+1, 1) = true;      %#ok<AGROW>
        elseif sg(i) < 0 && sg(i+1) > 0
            [~, j] = min(ks(i:i+1));
            iExt(end+1, 1)  = i + j - 1; %#ok<AGROW>
            isMax(end+1, 1) = false;     %#ok<AGROW>
        end
    end

    val = ks(iExt);
    while numel(iExt) >= 2
        [dMin, p] = min(abs(diff(val)));      % kleinstes benachbartes Paar (p, p+1)
        if dMin >= minProm
            break
        end
        n = numel(iExt);
        if p == 1
            rm = 1;                           % Paar am Anfang: äußeres Extremum entfernen
        elseif p == n - 1
            rm = n;                           % Paar am Ende: äußeres Extremum entfernen
        else
            % p-1 hat den Typ von p+1, p+2 den Typ von p -> extremeren Wert behalten
            if isMax(p+1)
                if val(p+1) > val(p-1), iExt(p-1) = iExt(p+1); val(p-1) = val(p+1); end
                if val(p)   < val(p+2), iExt(p+2) = iExt(p);   val(p+2) = val(p);   end
            else
                if val(p+1) < val(p-1), iExt(p-1) = iExt(p+1); val(p-1) = val(p+1); end
                if val(p)   > val(p+2), iExt(p+2) = iExt(p);   val(p+2) = val(p);   end
            end
            rm = [p, p + 1];
        end
        iExt(rm) = [];  val(rm) = [];  isMax(rm) = [];
    end
end


%% Lokale Funktion: Punkte im Plot beschriften ('max 1', 'end 1', ...)
function labelPoints(hAx, t, k, idx, prefix, col, vAlign)
    for i = 1:numel(idx)
        text(hAx, t(idx(i)), k(idx(i)), sprintf('%s %d', prefix, i), 'Color', col, ...
            'FontWeight', 'bold', 'HorizontalAlignment', 'center', ...
            'VerticalAlignment', vAlign, 'Margin', 6);
    end
end


%% Lokale Funktion: kappa_max / kappa_end-Indizes wie in kruemung_jinhan_v2_luca_max_end.m
% k = mittlere Krümmung (nach Ausreißerersetzung), t = Zeit [s], fps = Bildrate dieser Folge.
% Gauß-Filter (gaussSigma_s in Sekunden -> gleiche Glättung bei jeder Bildrate),
% Gradient, Nulldurchgänge + Rauschfilter; Minima vor dem ersten / nach dem
% letzten Maximum verwerfen, letztes Minimum = letzter gültiger Frame.
function [iMaxE, iMinE, kSmooth] = findMaxEnd(k, t, fps, gaussSigma_s, minProm)
    k = k(:);  t = t(:);
    kSmooth = gaussSmoothNaN(k, gaussSigma_s * fps);
    iMaxE = zeros(0, 1);
    iMinE = zeros(0, 1);
    if numel(t) >= 2
        dk = gradient(kSmooth, t);
        [iExt, isMax] = findExtremaGradient(kSmooth, dk, minProm);
        iMaxE = iExt(isMax);
        iMinE = iExt(~isMax);
        if isempty(iMaxE)
            iMinE = zeros(0, 1);
        else
            iMinE = iMinE(iMinE > iMaxE(1) & iMinE < iMaxE(end));
        end
    end
    iLast = find(isfinite(k), 1, 'last');
    if isempty(iLast), iLast = numel(k); end
    iMinE = [iMinE; iLast];
end


%% Lokale Funktion: jedem Referenzzeitpunkt den Wert des zeitlich nächsten Extremums zuordnen
function v = matchByTime(tRef, t, val)
    v = nan(numel(tRef), 1);
    if isempty(t)
        return
    end
    for i = 1:numel(tRef)
        [~, m] = min(abs(t - tRef(i)));
        v(i) = val(m);
    end
end


%% Lokale Funktion: kubische Least-Squares-Spline durch die Skelettpunkte
% Parametrische Kurve S(t) = [Sx(t), Sy(t)], t = Bogenlänge [px].
% Knoten gleichmäßig im Abstand ~knotSpacing. Die Koeffizienten werden so
% bestimmt, dass sum_i |P_i - S(t_i)|^2 minimal ist (lineares Least Squares).
% Mit nParamIter > 0 wird t_i danach jeweils auf den Fußpunkt (nächster
% Punkt der Spline zu P_i) korrigiert und neu gefittet -> minimiert den
% orthogonalen Abstand der Punkte zur Kurve.
function [ppx, ppy, rms] = fitSplineLSQ(t, x, y, knotSpacing, nParamIter)
    t = t(:); x = x(:); y = y(:);

    nKnots = max(4, round((t(end) - t(1)) / knotSpacing) + 1);
    nKnots = min(nKnots, numel(t));          % nie mehr Knoten als Datenpunkte
    knots  = linspace(t(1), t(end), nKnots);

    % Basis: Spalte j = kubische Spline (not-a-knot), die in Knoten j den
    % Wert 1 und in allen anderen Knoten 0 hat. Da spline() linear in den
    % Knotenwerten ist, gilt S(t) = B(t) * c  ->  c = B \ x (Least Squares).
    ppBasis = spline(knots, eye(nKnots));

    for it = 0:nParamIter
        B   = reshape(ppval(ppBasis, t.'), nKnots, []).';   % numel(t) x nKnots
        ppx = spline(knots, (B \ x).');
        ppy = spline(knots, (B \ y).');

        ex = x - ppval(ppx, t);
        ey = y - ppval(ppy, t);
        if it == nParamIter
            break
        end

        % Fußpunkt-Korrektur (Gauss-Newton-Schritt auf |P_i - S(t_i)|^2)
        dx = ppval(ppDeriv(ppx), t);
        dy = ppval(ppDeriv(ppy), t);
        t  = t + (ex.*dx + ey.*dy) ./ (dx.^2 + dy.^2);
        t  = min(max(t, knots(1)), knots(end));
    end

    rms = sqrt(mean(ex.^2 + ey.^2));
end


%% Lokale Funktion: Spline auswerten + Krümmung aus exakten Ableitungen
function [xs, ys, kappa] = splineCurvature(ppx, ppy, s)
    ppdx = ppDeriv(ppx);  ppddx = ppDeriv(ppdx);
    ppdy = ppDeriv(ppy);  ppddy = ppDeriv(ppdy);

    xs  = ppval(ppx, s);    ys  = ppval(ppy, s);
    dx  = ppval(ppdx, s);   dy  = ppval(ppdy, s);
    ddx = ppval(ppddx, s);  ddy = ppval(ppddy, s);

    kappa = abs(dx.*ddy - dy.*ddx) ./ (dx.^2 + dy.^2).^(1.5);
end


%% Lokale Funktion: exakte Ableitung einer stückweisen Polynomfunktion (pp-Form)
function dpp = ppDeriv(pp)
    [breaks, coefs, ~, order, dim] = unmkpp(pp);
    dcoefs = coefs(:, 1:order-1) .* (order-1:-1:1);
    dpp = mkpp(breaks, dcoefs, dim);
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


%% Lokale Funktion: Krümmung in einem Fenster fester Länge ab der Spitze
% Die Spitze ist der Anfang der Spline (t = breaks(1)), weil die Bogenlänge ab
% dem Skelett-Endpunkt nächst der Ecke unten rechts gezählt wird. Die Länge wird
% ENTLANG DER GLATTEN SPLINE gemessen (nicht über die Pixelkette, die bei
% schrägem Draht durch die Treppe länger ist).
% Rückgabe an Neval Punkten, gleichmäßig in Bogenlänge: Position, Krümmung [1/px],
% Abstand von der Spitze sTip [px] und sichtbare Spline-Länge L [px].
% Ist der sichtbare Draht kürzer als winLen, sind xs/ys/kappa NaN.
function [xs, ys, kappa, sTip, L] = tipWindowCurvature(ppx, ppy, winLen, Neval)
    tDense = linspace(ppx.breaks(1), ppx.breaks(end), 2000);
    arc = [0, cumsum(hypot(diff(ppval(ppx, tDense)), diff(ppval(ppy, tDense))))];
    L = arc(end);
    sTip = linspace(0, winLen, Neval);   % Abstand von der Spitze [px]

    if L < winLen
        xs = nan(1, Neval);  ys = nan(1, Neval);  kappa = nan(1, Neval);
        return
    end

    [arc, iu] = unique(arc);             % streng monoton für interp1
    t = interp1(arc, tDense(iu), sTip);       % Kurvenparameter der Auswertepunkte
    [xs, ys, kappa] = splineCurvature(ppx, ppy, t);
end


%% Lokale Funktion: Referenz-Krümmung der Inlay-Sollform über das Fenster ab der Spitze
% Sollform TB01Lv01 (Geometrie wie inlayGeometry_v2.m): gerade Einlaufstrecke
% (kappa = 0) + 6 Kreisbögen (kappa = 1/r). Rückgabe: mittlere Krümmung [1/mm]
% über die letzten windowLen_mm ab der Spitze (Ende des 6. Bogens).
function kRef = inlayWindowKappa(windowLen_mm)
    p = [0,0; 2.5,0; 4.7,0.589; 5.505,3.595; 2.637,4.363; 2.014,3.741; 2.527,1.829; 3.827,1.829];
    r = [4.4, 2.2, 2.1, 1.7, 1.4, 1.3]';

    arcAngle = zeros(size(r));
    for n = 2:size(p,1)-1
        d = norm(p(n+1,:) - p(n,:));
        c = (p(n+1,:)' + p(n,:)')/2 + sqrt(r(n-1)^2 - d^2/4)/d*[0,-1;1,0]*(p(n+1,:)' - p(n,:)');
        a = atan2(p(n,2) - c(2), p(n,1) - c(1));
        b = atan2(p(n+1,2) - c(2), p(n+1,1) - c(1));
        arcAngle(n-1) = mod(b - a, 2*pi);
    end
    segLen   = [norm(p(2,:) - p(1,:)); r .* arcAngle];   % Gerade + 6 Bögen [mm]
    segKappa = [0; 1 ./ r];                               % [1/mm]

    % Von der Spitze aus rückwärts über windowLen_mm integrieren
    L = min(windowLen_mm, sum(segLen));
    remaining = L;
    integral  = 0;
    for i = numel(segLen):-1:1
        take = min(segLen(i), remaining);
        integral  = integral + segKappa(i) * take;
        remaining = remaining - take;
        if remaining <= 0
            break
        end
    end
    kRef = integral / L;
end
