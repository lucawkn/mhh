% Function:
% Wie kruemung_jinhan_v2_luca.m, aber NUR die mittlere Krümmung über die Zeit,
% zusätzlich mit automatischer Erkennung der Minima und Maxima.
% 1. Ein .avi-Video auswählen (mit Default-Pfad)
% 2. Pro Frame die vorberechnete SAM-2-Maske laden, skelettieren und die
%    mittlere Krümmung im Fenster windowLen_mm ab der Spitze berechnen
%    (IDENTISCH zu kruemung_jinhan_v2_luca.m: Least-Squares-Spline, Krümmung
%    analytisch). Ausreißerframes werden durch ihre Nachbarn ersetzt.
% 3. Extrema-Erkennung:
%    a) Gauß-Filter über die Zeit (Standardabweichung gaussSigma_s) -> glatte Kurve
%    b) Gradient dκ/dt der glatten Kurve
%    c) Vorzeichenwechsel des Gradienten (Nulldurchgang):
%         + -> -  = Maximum,   - -> +  = Minimum
%    d) Rauschfilter: Extrema, die sich um weniger als minProminence [1/mm]
%       vom benachbarten Extremum unterscheiden, werden verworfen (kleine
%       Wellen, die die Glättung übrig lässt).
%    e) Minima vor dem ersten und nach dem letzten Maximum werden verworfen.
%       Das letzte Minimum ist immer der letzte (gültige) Frame.
%       -> auf jedes Maximum kappa_max_i folgt genau ein Minimum kappa_end_i.
% 4. Konsole: kappa_max_i und kappa_end_i (i = 1, 2, 3, ...) mit Zeitpunkt;
%    im Workspace als Vektoren kappa_max / kappa_end (Messwerte in 1/mm).
% 5. Zwei Plots, in beiden sind die Extrema markiert und beschriftet
%    (max i = rotes Dreieck nach oben, end i = blaues Dreieck nach unten):
%    - Plot 1: mittlere Krümmung über die Zeit (Messwerte wie im Original)
%    - Plot 2: Gauß-gefilterte Kurve, rechts zusätzlich der Gradient mit Nulllinie
%
% Wenn zu viele Extrema gefunden werden: minProminence oder gaussSigma_s erhöhen.
% Wenn echte Extrema fehlen: minProminence oder gaussSigma_s verringern.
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
showGradient  = true;   % Gradient dκ/dt im 2. Plot (rechte Achse) mit anzeigen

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

%% 4. Mittlere Krümmung über die Zeit (absolut in 1/mm)
if pxPerMm == 1
    warning('pxPerMm = 1: Krümmung wird in 1/px statt 1/mm angezeigt - Kalibrierwert eintragen!');
end
mean_kappa_raw_mm = meanKappaPx * pxPerMm;   % 1/px -> 1/mm

% Ausreißerframes (Fehlsegmentierung) durch ihre Nachbarn ersetzen
[mean_kappa_mm, isOutlier] = replaceOutlierFrames(mean_kappa_raw_mm, tVec, ...
    outlierWin, outlierNSigma, outlierMinJump, kappaPhysMax);
if any(isOutlier)
    fprintf('Ersetzte Ausreisserframes: %d\n', nnz(isOutlier));
    for i = find(isOutlier).'
        fprintf('  Frame %4d: %10.4f -> %.4f 1/mm\n', i, mean_kappa_raw_mm(i), mean_kappa_mm(i));
    end
else
    fprintf('Keine Ausreisserframes erkannt.\n');
end

iLast = find(isfinite(mean_kappa_mm), 1, 'last');   % letzter gültiger Frame
if isempty(iLast), iLast = ImageNummax; end         % kein Frame auswertbar -> NaN-Ausgabe
fprintf('max_kappa = %.4f 1/mm (Radius %.2f mm)\n', max(mean_kappa_mm), 1/max(mean_kappa_mm));
fprintf('end_kappa = %.4f 1/mm (Radius %.2f mm)\n', mean_kappa_mm(iLast), 1/mean_kappa_mm(iLast));
fprintf('Inlay     = %.4f 1/mm (Radius %.2f mm), Sollform über %.2f mm ab Spitze\n', ...
    kappaInlay, 1/kappaInlay, windowLen_mm);

%% 5. Extrema: Gauß-Filter -> Gradient -> Nulldurchgänge -> Rauschfilter
sigmaFrames  = gaussSigma_s * frameRate;              % Filterbreite in Frames
kappaSmooth  = gaussSmoothNaN(mean_kappa_mm, sigmaFrames);
dKappa_dt    = gradient(kappaSmooth, tVec);           % Gradient [1/(mm*s)]
[iExt, isMax] = findExtremaGradient(kappaSmooth, dKappa_dt, minProminence);
iMaxE = iExt(isMax);
iMinE = iExt(~isMax);

% Minima vor dem ersten / nach dem letzten Maximum verwerfen; das letzte
% Minimum ist immer der letzte gültige Frame (iLast)
if isempty(iMaxE)
    warning('Kein Maximum gefunden - nur kappa_end (letzter Frame) wird ausgegeben.');
    iMinE = zeros(0, 1);
else
    iMinE = iMinE(iMinE > iMaxE(1) & iMinE < iMaxE(end));
end
iMinE = [iMinE; iLast];

kappa_max = mean_kappa_mm(iMaxE);   % Messwerte [1/mm]
kappa_end = mean_kappa_mm(iMinE);

fprintf('\nGauß-Filter: sigma = %.4f s (%.1f Frames), Rauschfilter: minProminence = %.3f 1/mm\n', ...
    gaussSigma_s, sigmaFrames, minProminence);
for i = 1:numel(iMaxE)
    fprintf('kappa_max_%d = %.4f 1/mm (Radius %6.2f mm)  bei t = %.4f s (Frame %4d), geglättet %.4f\n', ...
        i, kappa_max(i), 1/kappa_max(i), tVec(iMaxE(i)), iMaxE(i), kappaSmooth(iMaxE(i)));
end
for i = 1:numel(iMinE)
    fprintf('kappa_end_%d = %.4f 1/mm (Radius %6.2f mm)  bei t = %.4f s (Frame %4d), geglättet %.4f\n', ...
        i, kappa_end(i), 1/kappa_end(i), tVec(iMinE(i)), iMinE(i), kappaSmooth(iMinE(i)));
end
if numel(iMinE) ~= numel(iMaxE)
    warning('%d Maxima, aber %d Minima - minProminence / gaussSigma_s prüfen.', ...
        numel(iMaxE), numel(iMinE));
end

colMax = [0.85 0.1 0.1];   % Maximum: rot
colMin = [0.1 0.3 0.9];    % Minimum: blau

%% 6. Plot 1: mittlere Krümmung über die Zeit (Messwerte) + Extrema
figure('Name', 'Mittlere Krümmung über die Zeit', 'NumberTitle', 'off');
hAx1 = gca;
plot(tVec, mean_kappa_mm, 'LineWidth', 2, 'Color', [0.8, 0.2, 0.6], 'DisplayName', 'mittlere Krümmung');
hold on;
plot(tVec(iMaxE), mean_kappa_mm(iMaxE), '^', 'MarkerSize', 10, 'LineWidth', 1.5, ...
    'Color', colMax, 'MarkerFaceColor', colMax, 'DisplayName', 'kappa\_max (Maximum)');
plot(tVec(iMinE), mean_kappa_mm(iMinE), 'v', 'MarkerSize', 10, 'LineWidth', 1.5, ...
    'Color', colMin, 'MarkerFaceColor', colMin, 'DisplayName', 'kappa\_end (Minimum / letzter Frame)');
labelPoints(hAx1, tVec, mean_kappa_mm, iMaxE, 'max', colMax, 'bottom');
labelPoints(hAx1, tVec, mean_kappa_mm, iMinE, 'end', colMin, 'top');
yline(kappaInlay, '--k', 'Inlay (Ziel)', 'HandleVisibility', 'off');
hold off;
grid on;
xlabel('Zeit [s]');
ylabel('Mittlere Krümmung [1/mm]');
title(sprintf('Mittlere Krümmung über die Zeit (%.2f mm ab Spitze)', windowLen_mm));
legend('Location', 'best');
if ImageNummax > 1, xlim([tVec(1) tVec(end)]); end   % Achse endet am letzten Frame

%% 7. Plot 2: Gauß-gefilterte Kurve + Extrema (+ Gradient)
figure('Name', 'Gauß-gefilterte Krümmung + Extrema', 'NumberTitle', 'off');
hAx2 = gca;
if showGradient
    yyaxis(hAx2, 'left');
end
plot(hAx2, tVec, kappaSmooth, 'LineWidth', 2, 'Color', [0.8, 0.2, 0.6], ...
    'DisplayName', sprintf('Gauß-gefiltert (\\sigma = %.1f ms)', gaussSigma_s * 1000));
hold(hAx2, 'on');
plot(hAx2, tVec(iMaxE), kappaSmooth(iMaxE), '^', 'MarkerSize', 10, 'LineWidth', 1.5, ...
    'Color', colMax, 'MarkerFaceColor', colMax, 'DisplayName', 'kappa\_max (dκ/dt: + \rightarrow -)');
plot(hAx2, tVec(iMinE), kappaSmooth(iMinE), 'v', 'MarkerSize', 10, 'LineWidth', 1.5, ...
    'Color', colMin, 'MarkerFaceColor', colMin, 'DisplayName', 'kappa\_end (dκ/dt: - \rightarrow +, zuletzt letzter Frame)');
labelPoints(hAx2, tVec, kappaSmooth, iMaxE, 'max', colMax, 'bottom');
labelPoints(hAx2, tVec, kappaSmooth, iMinE, 'end', colMin, 'top');
ylabel(hAx2, 'Mittlere Krümmung, geglättet [1/mm]');
if showGradient
    hAx2.YAxis(1).Color = 'k';
    yyaxis(hAx2, 'right');
    plot(hAx2, tVec, dKappa_dt, '-', 'LineWidth', 1, 'Color', [0.55 0.55 0.55], ...
        'DisplayName', 'Gradient dκ/dt');
    yline(hAx2, 0, ':', 'Color', [0.4 0.4 0.4], 'HandleVisibility', 'off');
    ylabel(hAx2, 'Gradient dκ/dt [1/(mm·s)]');
    hAx2.YAxis(2).Color = [0.45 0.45 0.45];
    % Nulllinie des Gradienten auf halbe Höhe legen (symmetrische rechte Achse)
    gMax = max(abs(dKappa_dt), [], 'omitnan');
    if isfinite(gMax) && gMax > 0
        ylim(hAx2, [-gMax gMax] * 1.05);
    end
    yyaxis(hAx2, 'left');
end
hold(hAx2, 'off');
grid(hAx2, 'on');
xlabel(hAx2, 'Zeit [s]');
title(hAx2, {sprintf('Gauß-gefilterte mittlere Krümmung (%.2f mm ab Spitze)', windowLen_mm), ...
    sprintf('%d Maxima, %d Minima (minProminence = %.3f 1/mm)', numel(iMaxE), numel(iMinE), minProminence)});
legend(hAx2, 'Location', 'best');
if ImageNummax > 1, xlim(hAx2, [tVec(1) tVec(end)]); end
linkaxes([hAx1, hAx2], 'x');   % Zoom in der Zeit ist zwischen beiden Plots gekoppelt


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
