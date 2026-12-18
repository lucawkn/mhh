# `tip_track_matching_spline.m` – Funktionsweise im Überblick

Grundlage für eine Bedienungsanleitung. Beschrieben ist, **was** das Programm
tut und **wie man es bedient**, nicht jede Rechenzeile.

---

## 1. Wofür ist das Programm?

`tip_track_matching_spline.m` wertet eine **Bildserie (JPG)** eines
Formgedächtnisdrahts aus, der erwärmt wird. Statt der Krümmung verfolgt es
die **Drahtspitze** von Bild zu Bild:
- Die Spitze beschreibt beim Erwärmen eine Bahn (Trajektorie).
- Für jedes Bild wird berechnet, **wie viel Prozent dieser Bahn** die Spitze
  schon zurückgelegt hat.
- Aus der Kurve „Fortschritt über Temperatur“ werden die
  **Aktivierungstemperaturen As und Af** bestimmt.

---

## 2. Voraussetzungen

| Was | Details |
|---|---|
| Software | MATLAB mit Image Processing Toolbox; für Schritt 0 zusätzlich Python mit SAM 2 (Einrichtung siehe `README_SAM2.md`) |
| Bilderordner | Ein Ordner mit allen `.jpg`-Bildern **einer** Messung |
| Dateinamen | Format `JJJJMMTT_hhmmss_…_<Temperatur>.jpg`, z. B. `20250917_122541_03-5.jpg`. Datum/Uhrzeit stehen vorne, die Temperatur steht hinten mit `-` statt Komma. |
| Segmentierung | Vorher mit `segment_wire_sam2.py` erzeugt (siehe Schritt 0). Neben dem Bilderordner muss der Ordner `<Bilderordner>_sam2_masks` liegen, mit **genau so vielen Masken wie Bildern**. Das sind dieselben Masken wie für `kruemung.m`, ein Bilderordner muss also nur einmal segmentiert werden. |
| Bildgröße | Die Trajektorien-Plots sind auf 1280 × 960 px ausgelegt. |

---

## 3. Bedienung Schritt für Schritt

**Schritt 0 – Segmentierung (einmal pro Bilderordner, Python)**
1. Python-Umgebung aktivieren und `python segment_wire_sam2.py` starten.
2. „Bilderordner (.jpg)“ wählen, dann „Ein Bilderordner“ oder „Mehrere Bilderordner“.
3. Im angezeigten Bild (standardmäßig das 10. Bild):
   - **Linksklick** auf den Draht (grünes +).
   - **Rechtsklick** auf Bereiche, die *nicht* dazugehören (rotes x).
   - **Enter** zum Bestätigen.
4. SAM 2 segmentiert alle Bilder automatisch. Das Ergebnis landet als
   Schwarz-Weiß-Bilder (weiß = Draht) im Ordner `<Bilderordner>_sam2_masks`.

Wurde der Ordner schon für `kruemung.m` segmentiert, entfällt Schritt 0.

**Schritt 1 – Auswertung (MATLAB)**
1. `tip_track_matching_spline.m` öffnen und mit **Run (F5)** starten.
2. Im Dialog den **Bilderordner** auswählen.
3. **Gibt es für den Ordner schon eine gespeicherte Tip-Zuweisung**
   (`tip_trajectory.mat`), fragt das Programm nach:
   - **„Alte verwenden“**: Es geht direkt zu den Ergebnissen (Schritt 8), ohne erneutes Klicken.
   - **„Neu zuweisen“**: Es geht weiter mit Schritt 4.
4. **Arbeitsbereich festlegen:**
   - Die Maske des ersten Bildes erscheint (Draht schwarz, Hintergrund weiß).
   - Ein **Rechteck** um den Bereich ziehen, in dem sich die Spitze bewegt (rot).
   - Zum Bestätigen **in das Rechteck doppelklicken**.
5. **Spitze anklicken:** Einmal mit **Linksklick auf die Drahtspitze**
   klicken. Um diesen Punkt entsteht ein grüner Suchkreis.
6. **Automatisches Tracking:** Das Programm sucht die Spitze Bild für Bild. In
   Figure 1 sieht man jedes Bild mit einem roten Kreuz auf der gefundenen Spitze.
   - Ist sich das Programm unsicher, bleibt es stehen und zeigt das Bild mit
     einem Hinweis im Titel. Dann **auf die Spitze klicken**, danach läuft es weiter.
7. **Kontrollfenster „Tip-Kontrolle“:** Hier wird jede Zuweisung geprüft.
   - **Pfeil rechts / links** blättert ein Bild vor bzw. zurück.
   - **Linksklick ins Bild** setzt die Spitze für das aktuelle Bild neu.
   - **„Fertig“**, **Escape** oder Schließen des Fensters beendet die Kontrolle.
   - Die Zuweisung wird danach als `tip_trajectory.mat` im Bilderordner gespeichert.
8. Die Ergebnis-Plots erscheinen, As und Af stehen in der Konsole.

---

## 4. Was im Hintergrund passiert (vereinfacht)

1. **Nur der Aufwärmvorgang:**
   - Aus den Dateinamen werden Temperatur und Uhrzeit gelesen.
   - Verwendet werden nur die Bilder **bis zur höchsten Temperatur**.
   - Die Abkühlbilder danach werden ignoriert. Die Konsole meldet, wie viele das sind.
2. **Segmentierung:**
   - Für jedes Bild wird die passende SAM-2-Maske aus `<Bilderordner>_sam2_masks` geladen.
   - Die Zuordnung läuft über die Reihenfolge: Bild 1 gehört zu `frame_00001.png` und so weiter.
   - Einen Schwellwert, der zur Beleuchtung passen muss, gibt es nicht mehr.
   - Das Graustufenbild wird nur noch zur Anzeige im Kontrollfenster benutzt.
3. **Spitze suchen:**
   - Gesucht wird nur im Rechteck **und** im grünen Suchkreis
     (Radius 25 px) um die Spitze des vorherigen Bildes.
   - Das Programm schaut, wo der Draht den Kreisrand schneidet.
   - Der von dort **entlang des Drahts am weitesten entfernte Punkt** ist die neue Spitze.
   - Der Suchkreis wandert danach mit der Spitze mit.
4. **Plausibilitätsprüfungen:** In diesen Fällen fragt das Programm per Klick nach:
   - Liegt kein Draht im Kreis, wird die Position aus der bisherigen
     Bewegung vorhergesagt und mit größerem Kreis gesucht. Klappt das nicht, kommt die Nachfrage.
   - Ändert sich die Krümmung an der Spitze sprunghaft, kommt die Nachfrage.
   - Wird der Suchkreis durch den Draht in mehrere Teile zerlegt, kommt die Nachfrage.
5. **Trajektorie (geglättet):**
   - Durch alle Spitzenpositionen wird in zeitlicher Reihenfolge eine **glättende** Kurve gelegt (Spline).
   - Sie geht *nicht* exakt durch jeden Messpunkt, sondern mittelt das
     Messrauschen heraus. Das Zittern der Spitze macht die Bahn dadurch nicht künstlich länger.
   - Die Kurve wird über ihre **Weglänge** normiert: 0 = Start, 1 = Ende.
6. **Fortschritt:**
   - Jede gemessene Spitzenposition wird **exakt auf die geglättete Kurve projiziert**, also auf den nächsten Punkt der Kurve.
   - Die Weglänge vom Start bis zu diesem Punkt, geteilt durch die Gesamtlänge, ist der Fortschritt: 0 % = Start, 100 % = Ende der Bahn.
7. **As / Af:**
   - Die Kurve wird mit 0 % bis −25 °C und mit 100 % bis 90 °C verlängert.
   - Dann wird ein Modell aus **drei geraden Abschnitten** angepasst. Es
     beginnt bei 0 % und endet bei 100 %.
   - Die beiden Knickstellen sind **As** und **Af**.

---

## 5. Ergebnisse

**Plots**

| Fenster | Inhalt |
|---|---|
| Figure 1 | Tracking: aktuelles Bild mit gefundener Spitze (rotes Kreuz) |
| „Tip-Kontrolle“ | Kontrolle und Korrektur der Spitzen (siehe Schritt 7) |
| Figure 3 | Tip-Trajektorie: alle Spitzenpositionen (rot) und die geglättete Bahn (blau) |
| Figure 4 | Projektion: gemessene Spitzen (rot), ihre Fußpunkte auf der geglätteten Bahn (grün), graue Verbindungslinien, Start (grünes Quadrat) und Ende (rotes Quadrat) |
| Figure 5 | Fortschritt der Spitze [%] über der Temperatur |
| Figure 6 | Wie Figure 5, zusätzlich der 3-Segment-Fit (grün) |

**Konsole**
- Anzahl der Aufwärmbilder, maximale Temperatur und Anzahl der ignorierten Abkühlbilder.
- Länge der geglätteten Bahn [px], Anzahl der Knoten und mittlerer Abstand der Messpunkte zur Kurve. Bei sauberem Tracking sind das wenige Pixel. Größere Werte deuten auf falsche Spitzen oder zu starke Glättung hin.
- `As = …` und `Af = …` in °C.

**Dateien**
- `tip_trajectory.mat` im Bilderordner, mit den Spitzenpositionen,
  Temperaturen und Zeiten.
- Beim nächsten Start kann man die Spitzen damit wiederverwenden, statt
  erneut zu klicken.

---

## 6. Einstellbare Parameter (im Skript)

| Parameter | Standard | Bedeutung |
|---|---|---|
| `tipRadius` | 25 | Radius des Suchkreises um die Spitze [px] |
| `curvatureThreshold` | 0,06 | Ab dieser Krümmungsänderung zum Vorbild wird nach einem Klick gefragt |
| `trajKnotSpacing` | 40 | Glättung der Bahn: größer = glatter, kleiner = folgt den Messpunkten enger [px Weglänge] |
| `defaultPath` | Pfad auf M:\ | Ordner, in dem der Auswahldialog startet |

---

## 7. Typische Meldungen und Probleme

| Meldung / Problem | Ursache und Lösung |
|---|---|
| „Keine SAM-2-Masken gefunden“ | Schritt 0 fehlt, oder es wurde der falsche Ordner gewählt. Masken mit `segment_wire_sam2.py` erzeugen. |
| „Maskenanzahl passt nicht zur Bildanzahl“ | Bilder wurden nach dem Segmentieren hinzugefügt oder entfernt. Segmentierung neu laufen lassen. |
| Rechteck lässt sich nicht bestätigen | **Doppelklick in das Rechteck** ist nötig, ein einfacher Klick reicht nicht. |
| Klicks oder Buttons reagieren nicht | Meist hängt ein unsichtbarer Dialog aus einem früheren Lauf. MATLAB neu starten. |
| Programm fragt sehr oft nach einem Klick | Die Spitze bewegt sich stark, oder die Segmentierung ist in einigen Bildern schlecht. Masken prüfen und den Ordner gegebenenfalls mit zusätzlichen Klicks in `segment_wire_sam2.py` neu segmentieren. Bei häufigen Krümmungs-Meldungen `curvatureThreshold` erhöhen. |
| Fortschrittskurve springt | Einzelne Spitzen sind falsch. Mit „Neu zuweisen“ starten und im Kontrollfenster korrigieren. |
| Geglättete Bahn (Figure 3/4) schneidet Kurven ab oder ist wellig | `trajKnotSpacing` verkleinern bzw. vergrößern. |
| Weniger Bilder ausgewertet als im Ordner | Gewollt: Nur der Aufwärmvorgang bis zur höchsten Temperatur wird verwendet. |

---

## 8. Varianten im Repository

- **`tip_track_matching_spline_batch.m`**: wie oben, aber für einen
  Überordner mit mehreren Bilderordnern.
  - Sie nutzt ebenfalls die SAM-2-Masken. Vorher in `segment_wire_sam2.py`
    „Mehrere Bilderordner“ mit demselben Überordner wählen.
  - Fehlen für einen Ordner die Masken, steht das gleich zu Beginn in der
    Konsole. Dieser Ordner wird dann übersprungen (As = Af = NaN in der CSV),
    außer es wird eine gespeicherte Trajektorie verwendet.
  - Es gibt je Bilderordner einen Plot.
  - As/Af aller Ordner werden als CSV gespeichert, mit den Spalten Bilderordner, As und Af.
  - Ob alte Trajektorien verwendet werden, wird einmal am Anfang gefragt.
- **`kruemung_jinhan_v3_luca.m`**: dasselbe Tip-Tracking für **Videos
  (.avi)**, auf den SAM-2-Masken und mit Zeit statt Temperatur.
