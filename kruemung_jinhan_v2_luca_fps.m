% Function:
% FPS-Studie zu kruemung_jinhan_v2_luca.m: Welche Bildrate braucht man?
% Krümmungsberechnung pro Frame IDENTISCH zu kruemung_jinhan_v2_luca.m
% (SAM-2-Maske -> Skelett -> Spitze = Endpunkt nächst der Ecke unten rechts
%  -> Least-Squares-Spline -> Krümmung im Fenster windowLen_mm ab der Spitze).
% Danach wird eine niedrigere Bildrate simuliert, indem nur jeder k-te Frame
% verwendet wird (k = 1 ... nSteps):
%     k = 1 -> alle Frames (fpsRecord), k = 2 -> jeder 2. Frame (fpsRecord/2), ...
% Die Ausreißerersetzung läuft jeweils auf der AUSGEDÜNNTEN Folge (so wie
% sie eine Kamera mit dieser Bildrate liefern würde).
%
% Ausgabe:
%   - EIN Fenster mit nSteps Plots "Mittlere Krümmung über die Zeit", einer
%     pro Bildrate. Alle Achsen sind verknüpft: Zoomen in einem Plot zoomt alle.
%   - Konsolentabelle pro Bildrate: Anzahl Frames, maximale Krümmung, Zeitpunkt
%     des Maximums und RMS-Abweichung zur Kurve mit allen Frames.
%
% WICHTIG: vorher einmal segment_wire_sam2.py für das Video ausführen
% (siehe README_SAM2.md).
clear; clc; close all;

pxPerMm    = 19.7;     % Kalibrierung des Videos [px/mm]
                       % (z.B. mit imdistline eine bekannte Länge im Frame messen)

% --- Bildrate ---
fpsRecord = 527;       % ECHTE Aufnahmerate der Kamera [fps]; [] = Wert aus der Videodatei
                       % (High-Speed-Kameras speichern in der Datei oft nur die Abspielrate)
nSteps    = 10;        % Plots für jeden 1., 2., ..., nSteps. Frame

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
if isempty(fpsRecord)
    fpsRecord = v.FrameRate;
end
tVec = (0:ImageNummax-1).' / fpsRecord;   % Zeit je Frame [s]
fprintf('Verwendete Aufnahmerate: %.3f fps -> Dauer %.4f s\n', fpsRecord, ImageNummax / fpsRecord);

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

%% 4. Mittlere Krümmung über die Zeit für jeden k-ten Frame
if pxPerMm == 1
    warning('pxPerMm = 1: Krümmung wird in 1/px statt 1/mm angezeigt - Kalibrierwert eintragen!');
end
mean_kappa_raw_mm = meanKappaPx * pxPerMm;   % 1/px -> 1/mm

nSteps = min(nSteps, ImageNummax);
hFig = figure('Name', sprintf('FPS-Vergleich: %s', vidName), 'NumberTitle', 'off');
tl = tiledlayout(hFig, ceil(nSteps / 2), 2, 'TileSpacing', 'compact', 'Padding', 'compact');
title(tl, sprintf('Mittlere Krümmung über die Zeit (%.2f mm ab Spitze) - %s', ...
    windowLen_mm, vidName), 'Interpreter', 'none');
hAxAll = gobjects(nSteps, 1);

kappaFull = [];   % Referenz: Kurve mit allen Frames (k = 1)
fprintf('\n  k |    fps   | Frames | max [1/mm] | t(max) [s] | RMS-Abw. zu k=1 [1/mm] | Ausreißer\n');
fprintf('----+----------+--------+------------+------------+------------------------+----------\n');
for k = 1:nSteps
    idx  = (1:k:ImageNummax).';       % jeder k-te Frame (ab Frame 1)
    tSub = tVec(idx);
    fpsSub = fpsRecord / k;

    % Ausreißerersetzung auf der ausgedünnten Folge (wie bei echter Bildrate fpsSub)
    [kSub, isOutSub] = replaceOutlierFrames(mean_kappa_raw_mm(idx), tSub, ...
        outlierWin, outlierNSigma, outlierMinJump, kappaPhysMax);

    if k == 1
        kappaFull = kSub;
        rmsDiff = 0;
    else
        % Abweichung zur Vollkurve: ausgedünnte Kurve linear auf alle Frames interpolieren
        good = isfinite(kSub);
        if nnz(good) >= 2
            kInterp = interp1(tSub(good), kSub(good), tVec, 'linear');
            rmsDiff = sqrt(mean((kInterp - kappaFull).^2, 'omitnan'));
        else
            rmsDiff = NaN;
        end
    end
    [kMaxSub, iMaxSub] = max(kSub, [], 'omitnan');
    fprintf('%3d | %8.1f | %6d | %10.4f | %10.4f | %22.4f | %d\n', ...
        k, fpsSub, numel(idx), kMaxSub, tSub(iMaxSub), rmsDiff, nnz(isOutSub));

    % --- Plot ---
    hAx = nexttile(tl);
    hAxAll(k) = hAx;
    plot(hAx, tSub, kSub, '.-', 'LineWidth', 1.5, 'MarkerSize', 8, 'Color', [0.8, 0.2, 0.6]);
    yline(hAx, kappaInlay, '--k', 'Inlay (Ziel)');
    grid(hAx, 'on');
    xlabel(hAx, 'Zeit [s]');
    ylabel(hAx, 'Mittlere Krümmung [1/mm]');
    if k == 1
        title(hAx, sprintf('alle Frames: %.1f fps (%d Frames)', fpsSub, numel(idx)));
    else
        title(hAx, sprintf('jeder %d. Frame: %.1f fps (%d Frames)', k, fpsSub, numel(idx)));
    end
end
linkaxes(hAxAll, 'xy');                      % Zoomen in einem Plot zoomt alle
if ImageNummax > 1, xlim(hAxAll(1), [tVec(1) tVec(end)]); end   % Achse endet am letzten Frame
fprintf('Inlay = %.4f 1/mm (Radius %.2f mm), Sollform über %.2f mm ab Spitze\n', ...
    kappaInlay, 1/kappaInlay, windowLen_mm);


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
