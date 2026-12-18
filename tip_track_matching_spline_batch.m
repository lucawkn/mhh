% Function:
% BATCH-Version von tip_track_matching_spline.m:
% Tip-Tracking + Aktivierungstemperaturen As / Af für MEHRERE Bilderordner.
% 1. Einen Ordner wählen, der mehrere Bilderordner enthält (mit Default-Pfad).
%    Ausgewertet werden alle Unterordner mit .jpg-Bildern (alphabetisch,
%    *_sam2_masks-Ordner werden ignoriert).
% 2. Pro Bilderordner IDENTISCH zu tip_track_matching_spline.m:
%    nur Aufwärmvorgang (bis zur höchsten Temperatur), Workspace-Rechteck +
%    Tip-Klick, automatisches Tracking (ggf. manuelles Nachklicken),
%    Tip-Kontrolle ("Fertig"), Trajektorie als tip_trajectory.mat im
%    Bilderordner speichern, Fortschritt entlang der Trajektorie über die
%    Temperatur, 3-Segment-Regression -> As / Af.
%    Die interaktiven Fenster (ROI, Tracking, Tip-Kontrolle) tragen den Namen
%    des Bilderordners und werden danach wieder geschlossen.
% 3. Pro Bilderordner EIN Plot (Fortschritt + 3-Segment-Fit + As/Af);
%    Fenstername und Titel enthalten den Namen des Bilderordners.
%    (showDetailPlots = true: zusätzlich Trajektorie, Abstände, Fortschritt
%    wie figure 3-5 im Einzelskript.)
% 4. Ergebnis-CSV (Spalten: Bilderordner, As, Af) im Ordner csvDir:
%       <Name des gewählten Ordners>_tip_AsAf.csv
%    Sie wird nach JEDEM Bilderordner neu geschrieben (bricht der Lauf ab,
%    sind die bisherigen Ergebnisse schon gespeichert). Fehlgeschlagene
%    Ordner stehen mit As = Af = NaN darin.
%
% Segmentierung: wie im Einzelskript werden die SAM-2-Masken geladen (statt zu
% binarisieren). Vorher einmal segment_wire_sam2.py -> "Bilderordner (.jpg)" ->
% "Mehrere Bilderordner" mit demselben Überordner ausführen; die Masken liegen
% dann je Bilderordner in <ordnername>_sam2_masks im Überordner. Ordner ohne
% (passende) Masken werden mit Fehlermeldung übersprungen (As = Af = NaN),
% außer für sie wird eine gespeicherte Trajektorie verwendet.
%
% Gespeicherte Trajektorien: Existiert in mindestens einem Bilderordner schon
% eine tip_trajectory.mat, wird EINMAL zu Beginn gefragt: für alle die alte
% verwenden, für alle neu zuweisen oder pro Ordner einzeln fragen.

clear; clc; close all;

showDetailPlots = false;   % true = zusätzlich die Detail-Plots (figure 3-5 des Einzelskripts)

% --- Ergebnis-CSV ---
csvDir = 'M:\nascas2\Projects\MemoryCI 2.0\1 Dokumentation\AP01_Iterative Inlay-Entwicklung\AP 1.B BFR-Tests\Testergebnisse\csv';

%% 1. Ordner mit mehreren Bilderordnern wählen
defaultPath = 'M:\nascas2\Projects\MemoryCI 2.0\1 Dokumentation\AP01_Iterative Inlay-Entwicklung\AP 1.B BFR-Tests\Testergebnisse\2026-06-23-MV71-11-MV71-12';
batchDir = uigetdir(defaultPath, 'Ordner mit mehreren Bilderordnern waehlen');
if isequal(batchDir, 0)
    error('No folder selected');
end

folderNames = listImageFolders(batchDir);
if isempty(folderNames)
    error(['Keine Unterordner mit .jpg-Bildern in %s gefunden.\n' ...
           'Für einen einzelnen Bilderordner tip_track_matching_spline.m verwenden.'], batchDir);
end
nFolders = numel(folderNames);

csvFile = makeCsvPath(csvDir, batchDir, '_tip_AsAf.csv');

fprintf('\n============================================================\n');
fprintf('BATCH-AUSWERTUNG Tip-Tracking: %d Bilderordner in %s\n', nFolders, batchDir);
fprintf('Ergebnis-CSV: %s\n', csvFile);
fprintf('============================================================\n');
for i = 1:nFolders
    fprintf('  - %s\n', folderNames{i});
end

% SAM-2-Masken vorab prüfen (nur Hinweis; Abbruch erst im jeweiligen Ordner)
hasMasks = cellfun(@(nm) isfolder(fullfile(batchDir, [nm '_sam2_masks'])), folderNames);
if any(~hasMasks)
    fprintf(2, ['\nACHTUNG: Für %d Bilderordner fehlen die SAM-2-Masken ' ...
        '(<ordnername>_sam2_masks) - neu zuweisen ist dort nicht möglich:\n'], nnz(~hasMasks));
    for i = find(~hasMasks).'
        fprintf(2, '  - %s\n', folderNames{i});
    end
    fprintf(2, 'Vorher segment_wire_sam2.py ausführen (siehe README_SAM2.md).\n');
end

%% Gespeicherte Trajektorien: einmal für alle Ordner fragen
hasTraj = cellfun(@(nm) isfile(fullfile(batchDir, nm, 'tip_trajectory.mat')), folderNames);
trajMode = 'new';
if any(hasTraj)
    choice = questdlg(sprintf(['Für %d von %d Bilderordnern existiert bereits eine ', ...
        'gespeicherte Trajektorie. Alte verwenden oder neu zuweisen?'], nnz(hasTraj), nFolders), ...
        'Trajektorien laden', 'Alte verwenden', 'Neu zuweisen', 'Pro Ordner fragen', ...
        'Alte verwenden');
    switch choice
        case 'Alte verwenden',    trajMode = 'old';
        case 'Pro Ordner fragen', trajMode = 'ask';
        otherwise,                trajMode = 'new';
    end
end

AsVec  = nan(nFolders, 1);
AfVec  = nan(nFolders, 1);
status = repmat({''}, nFolders, 1);

%% 2. Schleife über alle Bilderordner
for iF = 1:nFolders
    folderName = folderNames{iF};
    label = sprintf('[%d/%d] %s', iF, nFolders, folderName);
    fprintf('\n\n============================================================\n');
    fprintf('%s\n', label);
    fprintf('============================================================\n');
    try
        [AsVec(iF), AfVec(iF), status{iF}] = processTipFolder( ...
            fullfile(batchDir, folderName), folderName, label, trajMode, showDetailPlots);
    catch ME
        status{iF} = ['FEHLER: ' ME.message];
        fprintf(2, '%s: %s\n', folderName, status{iF});
    end
    % CSV nach jedem Ordner neu schreiben (Zwischenstand bleibt erhalten)
    writeResultCsv(csvFile, folderNames, AsVec, AfVec);
end

%% 3. Zusammenfassung
fprintf('\n============================================================\n');
fprintf('ZUSAMMENFASSUNG (%d Bilderordner)\n', nFolders);
for iF = 1:nFolders
    fprintf('  %-40s As = %8.2f °C   Af = %8.2f °C   %s\n', ...
        folderNames{iF}, AsVec(iF), AfVec(iF), status{iF});
end
fprintf('CSV gespeichert: %s\n', csvFile);
fprintf('============================================================\n');


%% Lokale Funktion: einen Bilderordner auswerten (identisch zu tip_track_matching_spline.m)
function [As, Af, msg] = processTipFolder(ImgPath, folderName, label, trajMode, showDetailPlots)
    %% Trajektorie: vorhandene laden oder neu zuweisen?
    % Pro Bildordner wird die zugewiesene Trajektorie als .mat gespeichert.
    trajFile = fullfile(ImgPath, 'tip_trajectory.mat');
    useExisting = false;
    if isfile(trajFile)
        switch trajMode
            case 'old'
                useExisting = true;
            case 'ask'
                choice = questdlg(['Für "', folderName, '" existiert bereits eine gespeicherte ', ...
                    'Trajektorie. Möchtest du die alte verwenden oder eine neue zuweisen?'], ...
                    ['Trajektorie laden: ' folderName], 'Alte verwenden', 'Neu zuweisen', 'Alte verwenden');
                useExisting = strcmp(choice, 'Alte verwenden');
        end
    end

    if useExisting
        % --- Alte Trajektorie laden: Einlesen, ROI-Auswahl, Tracking und Kontrolle entfallen ---
        fprintf('%s: gespeicherte Trajektorie wird verwendet.\n', folderName);
        S = load(trajFile, 'TipCoordinates', 'T', 't_rel');
        TipCoordinates = S.TipCoordinates;
        T              = S.T;
        t_rel          = S.t_rel;
    else
        %% 2.Create imageDatastore
        imds = imageDatastore(fullfile(ImgPath, '*.jpg'));

        % Get number of images
        ImageNummax = numel(imds.Files);

        % --- SAM-2-Masken prüfen (müssen vorab mit segment_wire_sam2.py erzeugt sein) ---
        [parentDir, imgFolderName] = fileparts(ImgPath);
        maskDir = fullfile(parentDir, [imgFolderName '_sam2_masks']);
        if ~isfolder(maskDir)
            error(['Keine SAM-2-Masken gefunden: %s - bitte zuerst segment_wire_sam2.py ' ...
                   'für diesen Bilderordner ausführen (siehe README_SAM2.md).'], maskDir);
        end
        maskListing = dir(fullfile(maskDir, 'frame_*.png'));
        if numel(maskListing) ~= ImageNummax
            error(['Maskenanzahl (%d) passt nicht zur Bildanzahl (%d) in %s - ' ...
                   'bitte segment_wire_sam2.py für diesen Ordner erneut ausführen.'], ...
                numel(maskListing), ImageNummax, maskDir);
        end

        % --- Temperaturen und Zeitstempel aus den Dateinamen lesen ---
        % Dateiname-Format: yyyyMMdd_HHmmss_..._<Temperatur mit '-' statt '.'>.jpg
        % So lässt sich der Aufwärmvorgang (Anfang bis höchste Temperatur) bestimmen.
        T_all  = zeros(ImageNummax, 1);
        ts_all = NaT(ImageNummax, 1);
        for n = 1:ImageNummax
            [~, name, ~] = fileparts(imds.Files{n});
            parts     = strsplit(name, '_');
            T_all(n)  = str2double(strrep(parts{end}, '-', '.'));
            ts_all(n) = datetime([parts{1} '_' parts{2}], 'InputFormat', 'yyyyMMdd_HHmmss');
        end

        % --- Nur den Aufwärmvorgang behalten: von Anfang bis zur höchsten Temperatur ---
        % Die Bilder NACH dem Temperaturmaximum (Abkühlvorgang) werden nicht benötigt
        % und daher gar nicht erst eingelesen/ausgewertet.
        [~, kMax] = max(T_all);
        fprintf(['Aufwärmvorgang: Bilder 1 bis %d (max. Temperatur %.2f °C); ', ...
                 '%d Abkühlbilder werden ignoriert.\n'], kMax, T_all(kMax), ImageNummax - kMax);

        T         = T_all(1:kMax);    % Temperatur je Aufwärm-Bild
        timestamp = ts_all(1:kMax);   % Zeitstempel je Aufwärm-Bild

        % Initialize structure array (nur Aufwärmvorgang)
        ImageData = struct('name', [], 'path', [], 'gray', [], 'bw', []);
        ImageData(kMax).name = []; % Preallocate

        % Read and process images one by one (no RGB storage), nur bis zum Maximum
        reset(imds);
        for n = 1:kMax
            img = read(imds);

            % Convert to grayscale if RGB
            if size(img,3) == 3
                grayImg = rgb2gray(img);
            else
                grayImg = img;
            end

            % Apply median filter (3x3 window)
            grayImgFiltered = medfilt2(grayImg, [3 3]);

            % --- SAM-2-Segmentierung laden (statt Binarisierung, wie Einzelskript) ---
            % PNG-Maske: weiß = Draht -> invertieren, damit die Tracking-Konvention
            % (Draht SCHWARZ = 0, Hintergrund weiß = 1) erhalten bleibt.
            maskFile = fullfile(maskDir, sprintf('frame_%05d.png', n));
            wireMask = imread(maskFile) > 0;
            if ndims(wireMask) == 3, wireMask = any(wireMask, 3); end
            bwImg = ~wireMask;                       % Draht = 0 (schwarz), Hintergrund = 1

            % Save into structure array
            [~, name, ext] = fileparts(imds.Files{n});
            ImageData(n).name = [name, ext];         % File name
            ImageData(n).gray = grayImgFiltered;     % Grayscale + median filtered image
            ImageData(n).bw = bwImg;                 % SAM-2-Maske (invertiert: Draht = 0)
            ImageData(n).path = imds.Files{n};       % Full path
        end

        %% 3. Manually create fixed binary masks: workspace and tip
        % Only applied to the first binarized image
        firstBW = ImageData(1).bw;

        hROI = figure('Name', ['ROI: ' folderName], 'NumberTitle', 'off');
        imshow(firstBW); hold on;
        title({texLabel(label), 'Manual ROI creation: first draw workspace (red), then click Tip (green)'});

        % --- Interactive rectangle drawing for workspace ---
        ROI_Workspace = drawrectangle('Color','r');
        wait(ROI_Workspace); % wait for user to finish

        % Generate workspace mask
        rectPos = round(ROI_Workspace.Position); % [x, y, width, height]
        Mask_workspace = zeros(size(firstBW));
        wx1 = max(rectPos(1),1);
        wy1 = max(rectPos(2),1);
        wx2 = min(wx1 + rectPos(3), size(firstBW,2));
        wy2 = min(wy1 + rectPos(4), size(firstBW,1));
        Mask_workspace(wy1:wy2, wx1:wx2) = 1;

        % --- Interactive single click for Tip ---
        title({texLabel(label), 'Single-click to define the ROI for Tip search (green)'});

        % Use ginput to get one point
        [xTip, yTip] = ginput(1); % xTip = col, yTip = row
        xTip = round(xTip);
        yTip = round(yTip);

        % Tip mask parameters
        tipRadius = 25;
        Mask_Tip = zeros(size(firstBW));

        % Create circular mask
        [cols, rows] = meshgrid(1:size(firstBW,2), 1:size(firstBW,1));
        Mask_Tip(((rows - yTip).^2 + (cols - xTip).^2) <= tipRadius^2) = 1;

        % Optional: visualize the Tip circle
        viscircles([xTip, yTip], tipRadius, 'Color', 'g');

        %% 4. Compute Tip coordinates for all images using fixed masks with curvature and connectivity check
        % Nur die Aufwärm-Bilder (1..kMax) werden hier verarbeitet, da ImageData
        % bereits auf den Aufwärmvorgang beschränkt ist.
        numImages = numel(ImageData);
        TipCoordinates = zeros(numImages, 2); % [row, col]
        TipCurvature = zeros(numImages, 1);  % store tip curvature
        curvatureThreshold = 0.06;           % example threshold, adjust as needed

        hTrack = figure('Name', ['Tracking: ' folderName], 'NumberTitle', 'off');
        for k = 1:numImages

            bwImg = ImageData(k).bw;
            sz = size(bwImg);

            % Apply workspace & tip masks
            I_Mask_Tip = ones(sz);
            I_Mask_Tip(Mask_workspace & Mask_Tip) = bwImg(Mask_workspace & Mask_Tip);

            % Get boundary of Tip mask
            B = bwboundaries(Mask_Tip);
            if isempty(B)
                warning(['Image ', num2str(k), ': Tip mask has no boundary, skipping']);
                continue;
            end
            B_coords = B{1};

            % Find largest connected component in complement
            CC = bwconncomp(imcomplement(I_Mask_Tip));

            % Adaptive ROI: vector prediction + progressive search
            found = true;
            if isempty(CC.PixelIdxList)
                if k > 2 && all(TipCoordinates(k-1,:)) && all(TipCoordinates(k-2,:))
                    warning(['Image ', num2str(k), ': No component found, using vector prediction']);

                    delta = TipCoordinates(k-1,:) - TipCoordinates(k-2,:);
                    predTip = TipCoordinates(k-1,:) + delta;

                    % Parameters for progressive search
                    maxSteps = 5;
                    radiusStep = 15;
                    found = false;

                    for step = 0:maxSteps
                        moveTip = predTip + (step * delta / norm(delta))';

                        Mask_Tip(:) = 0;
                        [cols, rows] = meshgrid(1:sz(2), 1:sz(1));
                        Mask_Tip(((rows - moveTip(1)).^2 + (cols - moveTip(2)).^2) <= (tipRadius + radiusStep)^2) = 1;

                        I_Mask_Tip = ones(sz);
                        I_Mask_Tip(Mask_workspace & Mask_Tip) = bwImg(Mask_workspace & Mask_Tip);
                        CC = bwconncomp(imcomplement(I_Mask_Tip));

                        if ~isempty(CC.PixelIdxList)
                            found = true;
                            break;
                        end
                    end
                else
                    found = false;
                end
            end

            % If progressive search fails, pop up manual marking window
            if ~found
                warning(['Image ', num2str(k), ': prediction + progressive search failed, please mark Tip manually']);

                figure(hTrack); clf;
                imshow(bwImg); hold on;
                title(['Image ', num2str(k), ': Single-click to define the ROI for Tip search']);

                [colTip, rowTip] = ginput(1);
                rowTip = round(rowTip);
                colTip = round(colTip);

                Mask_Tip(:) = 0;
                [cols, rows] = meshgrid(1:sz(2), 1:sz(1));
                Mask_Tip(((rows - rowTip).^2 + (cols - colTip).^2) <= tipRadius^2) = 1;

                viscircles([colTip, rowTip], tipRadius, 'Color', 'g');

                TipCoordinates(k,:) = [rowTip, colTip];
                TipCurvature(k) = NaN; % cannot compute curvature manually

                continue;
            end

            % Determine largest connected component
            numPixels = cellfun(@numel, CC.PixelIdxList);
            [~, idx] = max(numPixels);

            B_ind = sub2ind(sz, B_coords(:,1), B_coords(:,2));
            Intersection = intersect(B_ind, CC.PixelIdxList{idx});
            if isempty(Intersection)
                warning(['Image ', num2str(k), ': No intersection found, skipping']);
                continue;
            end

            [rowPts, colPts] = ind2sub(sz, Intersection);
            rowCentroid = round(mean(rowPts));
            colCentroid = round(mean(colPts));

            % Geodesic distance transform to get Tip
            I_Mask_Tip2 = im2bw(imcomplement(I_Mask_Tip));
            D = bwdistgeodesic(I_Mask_Tip2, colCentroid, rowCentroid);
            D(isinf(D)) = 0;

            [~, maxIdx] = max(D(:));
            [rowTip, colTip] = ind2sub(sz, maxIdx);

            % Compute curvature using three points: two farthest points in Intersection + Tip
            numPts = numel(rowPts);
            maxDist = 0;
            for i = 1:numPts-1
                for j = i+1:numPts
                    dist = norm([colPts(i)-colPts(j), rowPts(i)-rowPts(j)]);
                    if dist > maxDist
                        maxDist = dist;
                        P1 = [colPts(i), rowPts(i)];
                        P2 = [colPts(j), rowPts(j)];
                    end
                end
            end
            P3 = [colTip, rowTip];

            A = [P1(2)-P2(2), P1(1)-P2(1)];
            Bvec = [P3(2)-P2(2), P3(1)-P2(1)];
            area = 0.5 * abs(A(1)*Bvec(2) - A(2)*Bvec(1));
            a = norm(P1-P2); b = norm(P2-P3); c = norm(P3-P1);
            kappa = 4*area / (a*b*c);

            % Curvature check
            if k > 1 && ~isnan(TipCurvature(k-1))
                if abs(kappa - TipCurvature(k-1)) > curvatureThreshold
                    warning(['Image ', num2str(k), ': curvature difference too large, please mark Tip manually']);

                    figure(hTrack); clf;
                    imshow(bwImg); hold on;
                    title(['Image ', num2str(k), ': Single-click to redefine Tip']);

                    [colTip, rowTip] = ginput(1);
                    rowTip = round(rowTip);
                    colTip = round(colTip);

                    Mask_Tip(:) = 0;
                    [cols, rows] = meshgrid(1:sz(2), 1:sz(1));
                    Mask_Tip(((rows - rowTip).^2 + (cols - colTip).^2) <= tipRadius^2) = 1;

                    viscircles([colTip, rowTip], tipRadius, 'Color', 'g');
                    kappa = NaN;
                end
            end

            % Connectivity check: ensure ROI is a single white region
            MaskedRegion = I_Mask_Tip & (Mask_workspace & Mask_Tip);
            CC_masked = bwconncomp(MaskedRegion);
            if CC_masked.NumObjects > 1
                warning(['Image ', num2str(k), ': masked ROI contains multiple disconnected white regions, please adjust manually']);

                % %TEST%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
                % figure;
                % imshow(MaskedRegion);
                % title(['Check ROI - Image ', num2str(k)]);
                %
                % return;
                % %%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%%
                figure(hTrack); clf;
                imshow(bwImg); hold on;
                title(['Image ', num2str(k), ': Single-click to redefine Tip due to disconnected ROI']);

                [colTip, rowTip] = ginput(1);
                rowTip = round(rowTip);
                colTip = round(colTip);

                Mask_Tip(:) = 0;
                [cols, rows] = meshgrid(1:sz(2), 1:sz(1));
                Mask_Tip(((rows - rowTip).^2 + (cols - colTip).^2) <= tipRadius^2) = 1;

                viscircles([colTip, rowTip], tipRadius, 'Color', 'g');

                kappa = NaN; % curvature not reliable after manual adjustment
            end

            % Update Mask_Tip for subsequent iterations
            Mask_Tip(:) = 0;
            [cols, rows] = meshgrid(1:sz(2), 1:sz(1));
            Mask_Tip(((rows - rowTip).^2 + (cols - colTip).^2) <= tipRadius^2) = 1;

            TipCoordinates(k,:) = [rowTip, colTip];
            TipCurvature(k) = kappa;

            % Optional visualization
            figure(hTrack); clf;
            imshow(bwImg); hold on;
            plot(colTip, rowTip, 'r+', 'MarkerSize', 15, 'LineWidth', 2);
            title(['Image ', num2str(k), ' Tip position']);
            drawnow;

            % Update Mask_Tip for next iteration
            Mask_Tip(:) = 0;
            [cols, rows] = meshgrid(1:sz(2), 1:sz(1));
            Mask_Tip(((rows - rowTip).^2 + (cols - colTip).^2) <= tipRadius^2) = 1;
        end
        t_rel = seconds(timestamp - timestamp(1));     % Sekunden seit Start


        %% 4b. Manuelle Kontrolle/Korrektur der Tip-Zuweisung
        % Öffnet ein Fenster durch die Bildfolge mit dem zugewiesenen roten Kreuz.
        % Per Klick ins Bild kann der Tip für den aktuellen Frame neu gesetzt werden.
        % Erst nach Klick auf "Fertig" läuft das Programm weiter.
        TipCoordinates = reviewTips(ImageData, TipCoordinates, label);

        % Hilfsfenster schließen (pro Bilderordner bleibt nur der Ergebnis-Plot)
        if isvalid(hROI), close(hROI); end
        if isvalid(hTrack), close(hTrack); end

        % --- Neu zugewiesene Trajektorie speichern (für nächsten Programmstart) ---
        save(trajFile, 'TipCoordinates', 'T', 't_rel');
        fprintf('Trajektorie gespeichert: %s\n', trajFile);
    end

    %% Geglättete Trajektorie + Projektion der Messpunkte
    % 1. Durch alle gemessenen Tip-Positionen (Frame-Reihenfolge) wird eine
    %    GLÄTTENDE Least-Squares-Spline gelegt (Parameter = Weglänge, wie in
    %    kruemung.m), die nicht durch jeden Messpunkt geht -> Rauschen fällt heraus.
    % 2. Die Kurve wird über ihre Bogenlänge normiert: 0 = Start, 1 = Ende.
    % 3. Jeder Messpunkt wird EXAKT auf die Kurve projiziert (nächster Punkt);
    %    Fortschritt = Bogenlänge bis zum Fußpunkt / Gesamtlänge.
    %    (Ersetzt das frühere Abtasten mit konstantem Abstand d = 5 px und die
    %    Zuordnung zum nächsten Abtastpunkt: keine ±d/2-Stufen mehr.)
    trajKnotSpacing = 40;   % Knotenabstand der Glättung [px Weg]: größer = glatter
    trajParamIter   = 3;    % Fußpunkt-Iterationen des Fits (wie kruemung.m)

    % Extract valid Tip coordinates (non-zero and not NaN)
    validIdx = all(TipCoordinates ~= 0, 2) & ~any(isnan(TipCoordinates), 2);
    TipCoordsValid = TipCoordinates(validIdx, :);
    measX = TipCoordsValid(:, 2);   % x = Spalte
    measY = TipCoordsValid(:, 1);   % y = Zeile

    [xDense, yDense, sDense, L_traj, rmsTraj, nKnotsTraj] = smoothTrajectory(measX, measY, ...
        trajKnotSpacing, trajParamIter);
    [sProj, xProj, yProj, dProj] = projectOntoCurve(xDense, yDense, sDense, measX, measY);
    fprintf(['Geglättete Trajektorie: Länge %.1f px, %d Knoten, mittlerer Abstand ', ...
        'Messpunkte <-> Kurve %.2f px (max %.2f px)\n'], L_traj, nKnotsTraj, rmsTraj, max(dProj));

    %% Visualize Tip trajectory
    if showDetailPlots
        figure('Name', ['Tip Trajectory: ' folderName], 'NumberTitle', 'off');
        hold on;
        axis([1 1280 1 960]);
        axis ij; %Image Coordinate System (Row = Y Down)
        grid on;
        title({texLabel(folderName), 'Tip Trajectory (rot = gemessen, blau = geglättet)'});
        xlabel('Column (x)');
        ylabel('Row (y)');
        plot(measX, measY, 'ro', 'MarkerSize', 6, 'MarkerFaceColor', 'r');
        plot(measX, measY, 'r-', 'LineWidth', 1.5);
        plot(xDense, yDense, 'b-', 'LineWidth', 2);
    end

    %% Projektion der Messpunkte auf die geglättete Bahn
    if showDetailPlots
        figure('Name', ['Projektion: ' folderName], 'NumberTitle', 'off');
        hold on; axis ij; axis([1 1280 1 960]); grid on;
        plot([measX xProj].', [measY yProj].', '-', 'Color', [0.6 0.6 0.6]);   % Messpunkt -> Fußpunkt
        plot(xDense, yDense, 'b-', 'LineWidth', 1.5);
        plot(measX, measY, 'ro', 'MarkerSize', 5, 'MarkerFaceColor', 'r');
        plot(xProj, yProj, 'ko', 'MarkerSize', 4, 'MarkerFaceColor', 'g');
        plot(xDense(1), yDense(1), 'gs', 'MarkerSize', 10, 'LineWidth', 2);      % 0 %
        plot(xDense(end), yDense(end), 'rs', 'MarkerSize', 10, 'LineWidth', 2);  % 100 %
        xlabel('Column (x)'); ylabel('Row (y)');
        title({texLabel(folderName), sprintf('Projektion auf die geglättete Bahn (L = %.1f px, RMS %.2f px)', L_traj, rmsTraj)});
    end


    %% Fortschritt der Trajektorie über die Temperatur

    % --- Messpunkte + Temperatur (+ Zeit), alle in Frame-Reihenfolge, gleich indiziert ---
    measTemp = T(validIdx);   measTemp = measTemp(:);   % Temperatur aus Dateiname
    measT    = t_rel(validIdx);

    % --- Fortschritt je Messpunkt = normierte Bogenlänge des Fußpunkts (0..1) ---
    prog = sProj / L_traj;

    %Definitionsbereich erweitert:
    low_i = 0;
    high_i = 0;

    while measTemp(1) > -25
        measTemp = [measTemp(1) - 1; measTemp];
        low_i = low_i + 1;
    end

    while measTemp(end) < 90
        measTemp = [measTemp; measTemp(end) + 1];
        high_i = high_i + 1;
    end

    prog = [zeros(low_i,1); prog; ones(high_i,1)];





    if showDetailPlots
        figure('Name', ['Fortschritt: ' folderName], 'NumberTitle', 'off');
        plot(measTemp(1:end-1), prog(1:end-1)*100, 'LineWidth', 2, 'Color', [0.8 0.2 0.6]);
        xlabel('Temperatur [°C]');
        ylabel('Zurückgelegter Anteil der Trajektorie [%]');
        title({texLabel(folderName), 'Fortschritt des Tips entlang der Trajektorie über die Temperatur'});
        ylim([0 100]); grid on;
    end


    %% Stückweise-lineare 3-Segment-Regression (Start 0, Ende 100, alle Segmente mit Steigung)
    [params, predictFcn] = fitPlateauRampPlateau(measTemp(1:end-1), prog(1:end-1)*100);
    y_fit = predictFcn(measTemp(1:end-1));

    As = params.x1;
    Af = params.x2;

    % EIN Plot pro Bilderordner, Name/Titel = Bilderordner
    figure('Name', folderName, 'NumberTitle', 'off');
    plot(measTemp(1:end-1), prog(1:end-1)*100, 'LineWidth', 2, 'Color', [0.8 0.2 0.6], 'LineStyle','--', ...
        'DisplayName', 'Messung (aufgefüllt bis -25 / 90 °C)');
    xlabel('Temperatur [°C]');
    ylabel('Zurückgelegter Anteil der Trajektorie [%]');
    title({texLabel(folderName), ...
        sprintf('A_s = %.1f °C, A_f = %.1f °C (R^2 = %.3f)', As, Af, params.r2)});
    ylim([0 100]); grid on;
    hold on;
    plot(measTemp(1:end-1), y_fit, 'LineWidth', 2, 'Color', [0.2 0.8 0.6], 'DisplayName', '3-Segment-Fit');
    xline(As, ':k', sprintf('A_s = %.1f °C', As), 'HandleVisibility', 'off');
    xline(Af, ':k', sprintf('A_f = %.1f °C', Af), 'HandleVisibility', 'off');
    hold off;
    legend('Location', 'best');
    drawnow;

    fprintf('%s: As = %.4f\n', folderName, As);
    fprintf('%s: Af = %.4f\n', folderName, Af);
    msg = sprintf('OK (R^2 = %.3f)', params.r2);
end


%% Lokale Funktion: manuelle Kontrolle/Korrektur der Tip-Zuweisung
function TipCoordinates = reviewTips(ImageData, TipCoordinates, label)
% Chronologische Tip-Kontrolle ohne Latenz: Fenster, Bild und Marker werden
% EINMAL angelegt und danach nur noch aktualisiert (kein imshow/ginput pro
% Frame -> kein Flackern). Bedienung:
%   - Pfeil rechts / links : nächstes / vorheriges Bild
%   - Linksklick ins Bild  : Tip des aktuellen Frames auf die Klickstelle setzen
%   - "Fertig" / Escape / Fenster schließen : Kontrolle beenden
% Rückgabe: (ggf.) korrigiertes TipCoordinates.

    nImg = numel(ImageData);
    cur  = 1;

    hFig = figure('Name', ['Tip-Kontrolle: ' label], 'NumberTitle', 'off');
    hAx  = axes('Parent', hFig);

    % Bild + Marker EINMAL anlegen, danach nur noch Daten aktualisieren
    hImg = imshow(ImageData(cur).gray, 'Parent', hAx);
    hold(hAx, 'on');
    hCross = plot(hAx, NaN, NaN, 'r+', 'MarkerSize', 15, 'LineWidth', 2, ...
        'PickableParts', 'none');     % Klicks gehen durch den Marker aufs Bild
    hold(hAx, 'off');
    hTitle = title(hAx, '');

    % Event-Callbacks
    set(hImg, 'ButtonDownFcn', @onClick);        % Klick aufs Bild
    set(hFig, 'WindowKeyPressFcn', @onKey);      % Pfeiltasten
    set(hFig, 'CloseRequestFcn', @(s,e) onClose());

    % "Fertig"-Button
    uicontrol('Parent', hFig, 'Style', 'pushbutton', 'String', 'Fertig', ...
        'Units', 'normalized', 'Position', [0.85 0.01 0.14 0.06], ...
        'FontWeight', 'bold', 'Callback', @(s,e) onClose());

    redraw();
    uiwait(hFig);   % blockiert, bis das Fenster geschlossen / "Fertig" gedrückt wird

    % ---------- verschachtelte Funktionen ----------
    function redraw()
        set(hImg, 'CData', ImageData(cur).gray);
        tc = TipCoordinates(cur, :);
        if all(tc ~= 0) && ~any(isnan(tc))
            set(hCross, 'XData', tc(2), 'YData', tc(1));
            statusStr = sprintf('Tip = (%d, %d)', tc(2), tc(1));
        else
            set(hCross, 'XData', NaN, 'YData', NaN);
            statusStr = 'kein Tip zugewiesen';
        end
        set(hTitle, 'String', sprintf(['%s\nFrame %d / %d   |   %s\n', ...
            'Pfeil rechts/links = vor/zurück    Linksklick = Tip setzen    Fertig = beenden'], ...
            texLabel(label), cur, nImg, statusStr));
    end

    function gotoFrame(idx)
        cur = min(max(idx, 1), nImg);
        redraw();
    end

    function onKey(~, evt)
        switch evt.Key
            case 'rightarrow'
                gotoFrame(cur + 1);
            case 'leftarrow'
                gotoFrame(cur - 1);
            case 'escape'
                onClose();
        end
    end

    function onClick(~, ~)
        cp = get(hAx, 'CurrentPoint');
        TipCoordinates(cur, :) = [round(cp(1,2)), round(cp(1,1))];   % [row, col]
        redraw();          % Marker sofort an die neue Stelle
    end

    function onClose()
        if isvalid(hFig)
            uiresume(hFig);
            delete(hFig);
        end
    end
end


%% Lokale Funktion: Unterordner mit .jpg-Bildern auflisten (alphabetisch)
function names = listImageFolders(batchDir)
    d = dir(batchDir);
    d = d([d.isdir]);
    names = {};
    for i = 1:numel(d)
        nm = d(i).name;
        if any(strcmp(nm, {'.', '..'})) || endsWith(nm, '_sam2_masks')
            continue
        end
        if ~isempty(dir(fullfile(batchDir, nm, '*.jpg')))
            names{end+1, 1} = nm; %#ok<AGROW>
        end
    end
    names = sort(names);
end


%% Lokale Funktion: Pfad der Ergebnis-CSV (Ordner bei Bedarf anlegen)
% Dateiname = Name des gewählten Ordners + suffix. Ist csvDir nicht
% erreichbar (z.B. Laufwerk M: nicht verbunden), wird die CSV stattdessen im
% gewählten Ordner gespeichert.
function csvFile = makeCsvPath(csvDir, batchDir, suffix)
    [~, batchName] = fileparts(regexprep(batchDir, '[\\/]+$', ''));
    if isempty(batchName)
        batchName = 'batch';
    end
    if ~isfolder(csvDir)
        [ok, ~] = mkdir(csvDir);
        if ~ok
            warning('CSV-Ordner nicht erreichbar: %s\nCSV wird stattdessen in %s gespeichert.', ...
                csvDir, batchDir);
            csvDir = batchDir;
        end
    end
    csvFile = fullfile(csvDir, [batchName suffix]);
end


%% Lokale Funktion: Ergebnis-CSV schreiben (Bilderordner, As, Af)
function writeResultCsv(csvFile, folderNames, AsVec, AfVec)
    resultTable = table(folderNames(:), AsVec(:), AfVec(:), ...
        'VariableNames', {'Bilderordner', 'As', 'Af'});
    try
        writetable(resultTable, csvFile);
    catch ME
        warning('CSV konnte nicht geschrieben werden (%s): %s', csvFile, ME.message);
    end
end


%% Lokale Funktion: Text für TeX-Titel escapen (z.B. '_' in Ordnernamen)
function s = texLabel(s)
    s = regexprep(s, '([\\_^{}])', '\\$1');
end


%% Lokale Funktion: stueckweise-lineare 3-Segment-Regression
function [params, predictFcn] = fitPlateauRampPlateau(x, y, c1, c2)
%FITPLATEAURAMPPLATEAU  Stueckweise-lineare 3-Segment-Regression mit festen Randwerten.
%   Fittet eine STETIGE, stueckweise lineare Funktion mit DREI linearen
%   Segmenten an die Daten (x,y). Alle drei Segmente duerfen eine Steigung
%   haben; festgehalten werden nur die Randwerte: f(xmin) = c1 und
%   f(xmax) = c2 (Default: c1 = 0, c2 = 100).
%
%   Das Modell verlaeuft linear durch die Stuetzpunkte
%       (xmin, c1) - (x1, y1) - (x2, y2) - (xmax, c2)
%   mit den Knickstellen x1 < x2 und den freien Knickwerten y1, y2.
%   Bei festen Knickstellen sind y1, y2 per linearer Ausgleichsrechnung
%   exakt loesbar; optimiert werden daher nur die Knickstellen x1 < x2.
%
%   [params, predictFcn] = fitPlateauRampPlateau(x, y)        % c1=0, c2=100
%   [params, predictFcn] = fitPlateauRampPlateau(x, y, c1, c2)
%     params     : struct mit c1, c2, x1, x2, y1, y2, m1, m2, m3, sse, r2
%     predictFcn : Function-Handle, predictFcn(xq) -> Modellwerte

    if nargin < 3 || isempty(c1), c1 = 0;   end
    if nargin < 4 || isempty(c2), c2 = 100; end

    x = x(:);  y = y(:);
    xmin = min(x);  xmax = max(x);

    % --- 1) Grobe globale Suche ueber die Knickstellen (Grid) -----------
    % Fuer feste (x1,x2) werden die optimalen Knickwerte (y1,y2) intern per
    % linearer Ausgleichsrechnung bestimmt -> SSE direkt minimal bewertet.
    ng   = 80;
    cand = linspace(xmin, xmax, ng);
    bestSSE = inf;  bx1 = cand(2);  bx2 = cand(end-1);
    for i = 2:ng-1
        for j = i+1:ng-1                      % erzwingt xmin < x1 < x2 < xmax
            sse = sseFixed(x, y, cand(i), cand(j), xmin, xmax, c1, c2);
            if sse < bestSSE
                bestSSE = sse;  bx1 = cand(i);  bx2 = cand(j);
            end
        end
    end

    % --- 2) Lokale Verfeinerung (Reparam. x1, w = x2-x1 > 0) ------------
    obj  = @(p) objective(p, x, y, xmin, xmax, c1, c2);
    p0   = [bx1, bx2 - bx1];
    opts = optimset('TolX',1e-9, 'TolFun',1e-11, ...
                    'MaxFunEvals',4000, 'MaxIter',4000);
    popt = fminsearch(obj, p0, opts);
    x1 = popt(1);  x2 = popt(1) + popt(2);

    % --- 3) Optimale Knickwerte und abgeleitete Groessen ---------------
    [sse, y1, y2] = sseFixed(x, y, x1, x2, xmin, xmax, c1, c2);
    m1  = (y1 - c1) / (x1 - xmin);   % Steigung Segment 1
    m2  = (y2 - y1) / (x2 - x1);     % Steigung Segment 2 (Rampe)
    m3  = (c2 - y2) / (xmax - x2);   % Steigung Segment 3
    sst = sum((y - mean(y)).^2);
    r2  = 1 - sse/sst;

    params = struct('c1',c1, 'c2',c2, 'x1',x1, 'x2',x2, ...
                    'y1',y1, 'y2',y2, 'm1',m1, 'm2',m2, 'm3',m3, ...
                    'sse',sse, 'r2',r2);

    predictFcn = @(xq) modelEval(xq, xmin, xmax, x1, x2, c1, c2, y1, y2);
end

% ----------------------------------------------------------------------
function yhat = modelEval(x, xmin, xmax, x1, x2, c1, c2, y1, y2)
% Modellauswertung: lineare Interpolation durch die vier Stuetzpunkte.
    x  = x(:);
    xk = [xmin, x1, x2, xmax];
    yk = [c1,   y1, y2, c2  ];
    yhat = interp1(xk, yk, x, 'linear', 'extrap');
end

function [sse, y1, y2] = sseFixed(x, y, x1, x2, xmin, xmax, c1, c2)
% Optimale Knickwerte y1,y2 (lineare Ausgleichsrechnung) bei festen
% Knickstellen und festen Randwerten c1,c2 sowie zugehoeriger SSE.
    xk   = [xmin, x1, x2, xmax];
    b    = interp1(xk, [0 1 0 0], x, 'linear', 'extrap');   % Basisfkt. fuer y1
    d    = interp1(xk, [0 0 1 0], x, 'linear', 'extrap');   % Basisfkt. fuer y2
    base = interp1(xk, [c1 0 0 c2], x, 'linear', 'extrap'); % fester Randanteil
    A    = [b, d];
    yk   = A \ (y - base);            % LS-Loesung [y1; y2]
    y1   = yk(1);  y2 = yk(2);
    resid = y - (base + A*yk);
    sse   = resid.' * resid;
end

function val = objective(p, x, y, xmin, xmax, c1, c2)
% Zielfunktion fuer fminsearch: SSE ueber (x1, w), mit Penalty ausserhalb.
    x1 = p(1);  w = p(2);
    x2 = x1 + w;
    eps0 = 1e-6 * (xmax - xmin);
    if w <= eps0 || x1 <= xmin + eps0 || x2 >= xmax - eps0
        val = 1e12;  return;          % ungueltiger Bereich
    end
    val = sseFixed(x, y, x1, x2, xmin, xmax, c1, c2);
end


%% Lokale Funktion: Trajektorie glätten (Least-Squares-Spline über die Bogenlänge)
% px, py: gemessene Tip-Positionen in Frame-Reihenfolge (x = Spalte, y = Zeile).
% Parameter = kumulierte Weglänge der (vorgeglätteten) Messpunkte, nicht die Bildnummer;
% kubische Least-Squares-Spline wie in kruemung.m (fitSplineLSQ): die Kurve geht
% NICHT durch jeden Messpunkt, sondern mittelt das Rauschen heraus.
% Rückgabe: dichte Kurve X/Y, Bogenlänge S entlang der Kurve (0..L), Länge L,
% mittlerer Abstand Messpunkte <-> Kurve (rms) und Anzahl Knoten.
function [X, Y, S, L, rms, nKnots] = smoothTrajectory(px, py, knotSpacing, nParamIter)
    px = px(:);  py = py(:);
    % Parameter aus leicht vorgeglätteten Positionen (gleitender Mittelwert über
    % 15 Frames): sonst bläht das Zittern der Spitze (vor/zurück um 1-2 px) die
    % Weglänge und damit die Knotenzahl auf -> Kurve wird zu wellig.
    w   = min(15, numel(px));
    pxs = movmean(px, w);  pys = movmean(py, w);
    t = [0; cumsum(hypot(diff(pxs), diff(pys)))];
    if t(end) <= 0
        error('Die Spitze hat sich nicht bewegt - keine Trajektorie.');
    end
    [ppx, ppy, rms] = fitSplineLSQ(t, px, py, knotSpacing, nParamIter);
    nKnots = numel(ppx.breaks);
    tD = linspace(ppx.breaks(1), ppx.breaks(end), 2000);
    X = ppval(ppx, tD).';
    Y = ppval(ppy, tD).';
    S = [0; cumsum(hypot(diff(X), diff(Y)))];   % Bogenlänge entlang der Kurve [px]
    L = S(end);
end


%% Lokale Funktion: Punkte exakt auf die dichte Kurve projizieren
% Für jeden Punkt (qx, qy) wird der nächste Punkt auf dem Polygonzug X/Y
% gesucht (nächster Stützpunkt, dann exakte Projektion auf die beiden
% angrenzenden Segmente). sProj = Bogenlänge bis zum Fußpunkt [px],
% xP/yP = Fußpunkt, dist = Abstand Punkt <-> Kurve [px].
function [sProj, xP, yP, dist] = projectOntoCurve(X, Y, S, qx, qy)
    n = numel(qx);
    sProj = nan(n, 1);  xP = nan(n, 1);  yP = nan(n, 1);  dist = nan(n, 1);
    nP = numel(X);
    for k = 1:n
        [~, j] = min((X - qx(k)).^2 + (Y - qy(k)).^2);
        best = Inf;
        for i = max(1, j-1):min(nP-1, j)          % Segmente [i, i+1] um den Stützpunkt
            dx = X(i+1) - X(i);  dy = Y(i+1) - Y(i);
            l2 = dx^2 + dy^2;
            if l2 > 0
                u = ((qx(k) - X(i))*dx + (qy(k) - Y(i))*dy) / l2;
                u = min(max(u, 0), 1);
            else
                u = 0;
            end
            fx = X(i) + u*dx;  fy = Y(i) + u*dy;
            dd = hypot(qx(k) - fx, qy(k) - fy);
            if dd < best
                best = dd;
                sProj(k) = S(i) + u * (S(i+1) - S(i));
                xP(k) = fx;  yP(k) = fy;  dist(k) = dd;
            end
        end
    end
end


%% Lokale Funktion: kubische Least-Squares-Spline (identisch zu kruemung.m)
% Parametrische Kurve S(t) = [Sx(t), Sy(t)], Knoten gleichmäßig im Abstand
% ~knotSpacing; Koeffizienten minimieren sum_i |P_i - S(t_i)|^2. Mit
% nParamIter > 0 wird t_i auf den Fußpunkt korrigiert und neu gefittet.
function [ppx, ppy, rms] = fitSplineLSQ(t, x, y, knotSpacing, nParamIter)
    t = t(:); x = x(:); y = y(:);

    nKnots = max(4, round((t(end) - t(1)) / knotSpacing) + 1);
    nKnots = min(nKnots, numel(t));          % nie mehr Knoten als Datenpunkte
    knots  = linspace(t(1), t(end), nKnots);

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

        dx = ppval(ppDeriv(ppx), t);
        dy = ppval(ppDeriv(ppy), t);
        t  = t + (ex.*dx + ey.*dy) ./ (dx.^2 + dy.^2);
        t  = min(max(t, knots(1)), knots(end));
    end

    rms = sqrt(mean(ex.^2 + ey.^2));
end


%% Lokale Funktion: exakte Ableitung einer stückweisen Polynomfunktion (pp-Form)
function dpp = ppDeriv(pp)
    [breaks, coefs, ~, order, dim] = unmkpp(pp);
    dcoefs = coefs(:, 1:order-1) .* (order-1:-1:1);
    dpp = mkpp(breaks, dcoefs, dim);
end
