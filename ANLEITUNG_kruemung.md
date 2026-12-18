# `kruemung.m` – Funktionsweise im Überblick

Grundlage für eine Bedienungsanleitung. Beschrieben ist, **was** das Programm
tut und **wie man es bedient**, nicht jede Rechenzeile.

---

## 1. Wofür ist das Programm?

`kruemung.m` wertet eine **Bildserie (JPG)** eines Formgedächtnisdrahts aus,
der langsam erwärmt wird. Für jedes Bild bestimmt es, **wie stark der Draht
nahe der Spitze gekrümmt ist** (mittlere Krümmung). Daraus entsteht eine Kurve
„Krümmung über Temperatur“, aus der die **Aktivierungstemperaturen As
(Beginn) und Af (Ende)** bestimmt werden.

---

## 2. Voraussetzungen

| Was | Details |
|---|---|
| Software | MATLAB mit Image Processing Toolbox; für Schritt 0 zusätzlich Python mit SAM 2 (Einrichtung siehe `README_SAM2.md`) |
| Bilderordner | Ein Ordner mit allen `.jpg`-Bildern **einer** Messung |
| Dateinamen | Die **Temperatur steht am Ende** des Dateinamens, mit `-` statt Komma, z. B. `20250917_122541_03-5.jpg` = 3,5 °C. Die alphabetische Reihenfolge der Dateien muss der zeitlichen entsprechen (Datum/Uhrzeit vorne). |
| Segmentierung | Vorher mit `segment_wire_sam2.py` erzeugt (siehe Schritt 0). Neben dem Bilderordner muss der Ordner `<Bilderordner>_sam2_masks` liegen, mit **genau so vielen Masken wie Bildern**. |
| Maßstab | `pxPerMm` oben im Skript muss zur Kamera passen (aktuell 46,6 px/mm, mit `imdistline` an einem Lineal gemessen). |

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

**Schritt 1 – Auswertung (MATLAB)**
1. `kruemung.m` öffnen und mit **Run (F5)** starten.
2. Im Dialog den **Bilderordner** auswählen (nicht den `_sam2_masks`-Ordner).
3. Das Programm läuft **ohne weitere Eingaben** durch. In Figure 1 laufen die
   Masken Bild für Bild mit, als Fortschrittsanzeige.
4. Am Ende erscheinen die Ergebnis-Plots und die Werte in der Konsole (siehe Abschnitt 5).

---

## 4. Was im Hintergrund passiert (vereinfacht)

1. **Temperatur je Bild** wird aus dem Dateinamen gelesen.
2. **Maske laden und bereinigen:**
   - Die SAM-2-Maske des Bildes wird geladen.
   - Kleine Störflecken werden entfernt und kleine Lücken geschlossen.
   - Die am stärksten langgestreckte Fläche gilt als Draht. Runde Blasen werden so ignoriert.
3. **Mittellinie:** Der Draht wird auf eine 1 Pixel breite Mittellinie
   reduziert (Skelett).
4. **Spitze finden:** Die Spitze ist das Ende der Mittellinie, das der
   **Bildecke unten rechts** am nächsten liegt. Die Mittellinie wird von
   der Einspannung bis zur Spitze abgelaufen.
5. **Glatte Kurve:** Durch die Mittellinie wird eine glatte Kurve (Spline)
   gelegt. Die Krümmung wird exakt aus dieser Kurve berechnet und nicht aus den
   „treppigen“ Pixeln.
6. **Auswertefenster:**
   - Ausgewertet werden nur die **ersten 13,51 mm ab der Spitze** (`windowLen_mm`).
   - Der Mittelwert der Krümmung in diesem Bereich ist die *mittlere Krümmung* des Bildes.
   - Ist weniger Draht sichtbar oder passt die Kurve schlecht, wird das Bild
     nicht gewertet (NaN, Lücke im Plot).
7. **Kurve über der Temperatur:**
   - Alle Werte werden auf das Maximum normiert (0 … 1).
   - Bei mehreren Bildern mit derselben Temperatur wird gemittelt.
   - Die **letzten 10 Bilder** der Serie werden dabei nicht verwendet.
8. **As / Af:**
   - An die Kurve wird ein Modell aus **drei geraden Abschnitten** angepasst:
     Plateau, Anstieg, Plateau.
   - Die beiden Knickstellen sind **As** und **Af**.
   - Damit der Fit stabil ist, wird die Kurve vorher mit dem Anfangs- und
     Endniveau bis −25 °C bzw. 90 °C verlängert.

---

## 5. Ergebnisse

**Plots**

| Fenster | Inhalt |
|---|---|
| Figure 1 | Aktuelle Maske während der Auswertung (Fortschrittsanzeige) |
| Figure 2 | Mittlere Krümmung (normiert) über der Temperatur |
| Figure 3 | Messkurve (gestrichelt) mit 3-Segment-Fit, As und Af als senkrechte Linien, R² im Titel |
| „Krümmungsdarstellung“ | Originalbild mit eingefärbter Mittellinie (Farbe = Krümmung); mit dem **Schieberegler** blättert man durch alle Bilder |

**Konsole**
- `As = …` und `Af = …` in °C.
- Güte des 3-Segment-Fits (R²) und die verwendeten Randwerte.
- Mittlerer Abstand der glatten Kurve zur Mittellinie (Spline-Fit RMS, normal ca. 0,3–0,5 px).
- Warnungen zu einzelnen Bildern, z. B. „sichtbare Länge < Fenster“ oder „Spline-Fit schlecht“.

**Dateien:** `kruemung.m` speichert nichts. Die Werte stehen nur in Konsole
und Plots. Wer As/Af für viele Messungen als Tabelle braucht, nimmt
`kruemung_batch.m` (siehe Abschnitt 8).

---

## 6. Einstellbare Parameter (oben im Skript)

| Parameter | Standard | Bedeutung |
|---|---|---|
| `pxPerMm` | 46,6 | Maßstab der Bilder [px/mm] |
| `windowLen_mm` | 13,51 | Länge ab der Spitze, die ausgewertet wird [mm] |
| `knotSpacing` | 40 | Glättung der Kurve: größer = glatter [px] |
| `maxFitRMS` | 2 | Ab diesem mittleren Abstand Kurve ↔ Mittellinie wird ein Bild verworfen [px] |
| `defaultPath` | Pfad auf M:\ | Ordner, in dem der Auswahldialog startet |

---

## 7. Typische Meldungen und Probleme

| Meldung / Problem | Ursache und Lösung |
|---|---|
| „Keine SAM-2-Masken gefunden“ | Schritt 0 fehlt, oder es wurde der falsche Ordner gewählt. Masken mit `segment_wire_sam2.py` erzeugen. |
| „Maskenanzahl passt nicht zur Bildanzahl“ | Bilder wurden nach dem Segmentieren hinzugefügt oder entfernt. Segmentierung neu laufen lassen. |
| Warnung „sichtbare Länge < Fenster“ | In diesem Bild ist weniger als 13,51 mm Draht sichtbar. Das Bild wird ausgelassen. |
| Lücken oder Sprünge in der Kurve | Segmentierung in einzelnen Bildern prüfen: Figure 1 bzw. „Krümmungsdarstellung“ mit dem Schieberegler durchsehen. |
| Temperatur fehlt (NaN) | Dateiname endet nicht auf die Temperatur im Format `03-5`. |

---

## 8. Varianten im Repository

- **`kruemung_batch.m`**: wie `kruemung.m`, aber für einen Überordner mit
  mehreren Bilderordnern. Es gibt je Bilderordner einen Plot. As/Af aller
  Ordner werden als CSV gespeichert, mit den Spalten Bilderordner, As und Af.
- **`kruemung_jinhan_v2_luca*.m`**: dieselbe Krümmungsberechnung für
  **Videos (.avi)** mit Zeit statt Temperatur auf der x-Achse.
