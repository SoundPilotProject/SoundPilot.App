# SoundPilot × ClearVision: Aufstellung mit UWB-Base-Stations

## Wie es funktioniert

```
 [A2]                         3–4 Base-Stations (UWB-Anker) am Hallenrand
   \            o  o  o       Jeder Gurt = UWB-Tag, misst Abstand zu jedem Anker
    \        (Personen)
 [A0]-----------------[A1]    x-Achse = A0 → A1, A2 liegt links davon

 Gurt --UWB--> Distanzen --BLE--> eigenes Handy --> Position (Trilateration)
                                       |  Kompass + Gehrichtung --> Blickrichtung
                                       v
                 Firebase Realtime DB: Positionen aller, Formation, Platzzuweisung
                                       |
 Handy --BLE--> Gurt vibriert: drehen / gehen / angekommen / Kollisionswarnung
```

Im Unterschied zu ClearVision brauchen die Base-Stations **keine** BLE- oder ESP-NOW-Logik.
Sie werden nur als Anker konfiguriert. Eingemessen wird mit einem Gurt oder einem Maßband.

## Dateien

| Datei | Zweck |
|---|---|
| `firmware/uwb_anchor/uwb_anchor.ino` | Base-Station (MaUWB_ESP32S3) als Anker A0…A3 |
| `firmware/soundpilot_belt/soundpilot_belt.ino` | Gurt: UWB-Tag + BLE + 3 Motoren |
| `app_draft/uwb/positioning.dart` | Anker-Layout, Trilateration, Glättung (reines Dart) |
| `app_draft/uwb/heading.dart` | Blickrichtung (Kompass + Korrektur über Gehrichtung) |
| `app_draft/uwb/formation.dart` | Reihe, Kolonne, Kreis, Raster + optimale Platzzuweisung |
| `app_draft/uwb/belt.dart` | BLE-Verbindung zum Gurt (ersetzt `clearvision_belt.dart`) |
| `app_draft/uwb/lineup_guide.dart` | Vibrationsführung zum Platz |
| `app_draft/uwb/session_sync.dart` | Gemeinsame Session über Firebase Realtime DB |
| `app_draft/uwb/lineup_controller.dart` | Verbindet alles + Einmessen der Anker mit dem Gurt |

Geprüft: Beide Sketches kompilieren für `esp32:esp32:esp32s3` (Core 3.3.12).
Die Dart-Dateien laufen ohne Meldungen durch `flutter analyze` (Flutter 3.50).
Die Trilateration ist mit simulierten Werten getestet: Bei ±10 cm Messrauschen liegt der Fehler
mit 3 Ankern im Schnitt bei ~7 cm (max. ~21 cm), mit 4 Ankern bei ~6 cm (max. ~13 cm).
**Nicht getestet: auf der echten Hardware.**

## Einrichtung

### 1. Vorher sichern (am PC, Terminal)
Die Base-Stations und Gurte haben noch die ClearVision-Firmware. Sichert sie vor dem Überschreiben:
```
esptool.py --chip esp32s3 --port COMx read_flash 0 ALL backup_A0.bin
```
Besser noch: Fragt das ClearVision-Team bzw. Herrn Wiesinger nach dem Base-Station-Code.
Im ClearVision-Repo-Ordner ist er nicht enthalten.

### 2. Base-Stations flashen (Arduino IDE am PC)
- Board: **ESP32S3 Dev Module**. Bibliotheken: *Adafruit SSD1306*, *Adafruit GFX*.
- In `uwb_anchor.ino` die `ANCHOR_ID` setzen (0, 1, 2, optional 3) und pro Station hochladen.
- Am OLED muss danach z. B. **A0** und „Anker bereit“ stehen.

### 3. Gurte flashen (Arduino IDE am PC)
- Motor-Pins sind 8, 10 und 12 (laut ClearVision-Diplomarbeit). Nach dem Flashen prüfen, ob
  links, Mitte und rechts stimmen, und sonst `MOTOR_LEFT/MIDDLE/RIGHT` tauschen.
- `TAG_ID` pro Gurt eindeutig setzen (0, 1, 2 …). Der Gurt heißt dann per Bluetooth „SoundPilot Gurt T0“ usw.
- `UWB_RATE`, `UWB_TAG_CAPACITY` und `UWB_SLOT_MS` müssen auf **allen** Geräten gleich sein.
  Mit Kapazität 8 und 15 ms kommt etwa alle 120 ms eine Messung pro Gurt.
- Test im **Serial Monitor (115200 Baud)**: Es müssen Zeilen mit `range:(…)` kommen.
  Die Firmware wertet nur diesen Teil aus. Falls euer Modul ein anderes Format ausgibt,
  `handleUwbLine()` anpassen.

### 4. App einbinden (Flutter-Projekt)
```
flutter pub add flutter_blue_plus flutter_compass firebase_core firebase_database
```
Den Ordner `app_draft/uwb/` nach `lib/` im SoundPilot-Projekt kopieren (siehe `README.md`: noch nicht eingebunden). Zusätzlich gebraucht werden:
Bluetooth-Berechtigungen (Android: `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT`; iOS: `NSBluetoothAlwaysUsageDescription`)
und ein Firebase-Projekt mit aktivierter **Realtime Database**.

### 5. Ablauf in der Halle
1. **Anker aufstellen:** A0 und A1 an eine Längsseite, A2 links davon (von A0 Richtung A1 gesehen),
   möglichst weit auseinander und erhöht (ca. 1,5–2 m, auf Stativen), mit freier Sicht.
2. **Einmessen (Trainer-Handy):** `AnchorCalibrator` verwenden. Gurt an A1 halten, dann an A2.
   Danach `session.setAnchors(calibrator.build())`. Alternativ mit dem Maßband messen und
   `AnchorLayout.fromDistances(...)` aufrufen.
3. **Jede Person:** Gurt verbinden (`belt.connect(tagId: …)`) und einmal bei A0 mit Blick zu A1
   stehen, dann `heading.calibrateFacingA1()`. Danach korrigiert sich die Richtung beim Gehen selbst.
4. **Trainer startet eine Formation**, z. B.
   `session.startFormation(Formation.line(5, center: Vec2(6, 4.5), spacing: 1.5))`.
   Die App weist die Plätze automatisch so zu, dass niemand quer durch die Gruppe muss.
5. **Gurt führt jede Person zu ihrem Platz.**

## Gurt-Sprache

| Vibration | Bedeutung |
|---|---|
| links / rechts (stärker = mehr drehen) | in diese Richtung drehen |
| Mitte pulsiert (schneller = näher) | geradeaus gehen |
| links ↔ rechts abwechselnd | Ziel ist hinter dir, umdrehen |
| alle 2× kurz | Platz erreicht |
| danach links / rechts | auf dem Platz in Zielrichtung drehen (z. B. im Kreis zur Mitte) |
| alle 3× kurz | fertig ausgerichtet |
| harter Doppelstoß auf einer Seite | Person sehr nah (< 70 cm) |

Ohne Bluetooth-Befehle schaltet die Gurt-Firmware die Motoren nach 1,5 s automatisch ab.

## Bekannte Grenzen
- **Kompass in Sporthallen:** Stahlträger lenken ihn ab. Deshalb wird er über die Gehrichtung korrigiert.
  Bei Personen, die ganz still stehen, kann die Drehrichtung anfangs danebenliegen.
- **Sichtlinie:** Menschen dämpfen UWB-Signale. Bei dichten Gruppen hilft ein 4. Anker.
- **Netz:** Fällt das Internet aus, sieht man die anderen nicht mehr. Die eigene Führung zum Platz
  funktioniert weiter, solange die Formation schon geladen ist.
