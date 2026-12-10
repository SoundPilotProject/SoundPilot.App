/*
  SoundPilot – UWB Base-Station (Anker)
  Hardware: Makerfabs MaUWB_ESP32S3 (DW3000 + STM32 mit AT-Firmware)

  Die Anker sind passiv: Sie werden nur einmal als Anker konfiguriert und
  beantworten danach automatisch die Ranging-Anfragen der Tags (Gurte).
  Keine BLE-/ESP-NOW-Logik nötig – die App rechnet alles selbst.

  Vor dem Hochladen pro Station ANCHOR_ID setzen (0, 1, 2, optional 3).
  Board: "ESP32S3 Dev Module", Bibliotheken: Adafruit SSD1306 + Adafruit GFX (nur für OLED).

  WICHTIG: Alle Geräte (Anker + Gurte) müssen dieselbe Datenrate (UWB_RATE)
  und dieselbe Tag-Kapazität/Slotzeit (UWB_TAG_CAPACITY / UWB_SLOT_MS) haben.
*/

// ------------------- Konfiguration -------------------
#define ANCHOR_ID 2      // 0..7  (A0 = Ursprung, A1 = x-Achse, A2 = links davon)
#define UWB_RATE 1           // 1 = 6,8 Mbps (Makerfabs-Standard), 0 = 850 kbps
#define UWB_TAG_CAPACITY 8   // max. Anzahl Gurte gleichzeitig (weniger = höhere Messrate)
#define UWB_SLOT_MS 10       // 6,8M: >= 10 ms, 850k: >= 15 ms
#define UWB_EXT_MODE 1       // 1 = erweiterte Pakete (wie Makerfabs-Beispiel, Firmware v1.1.1)
#define USE_OLED 1
// ------------------------------------------------------

#include <Arduino.h>
#if USE_OLED
#include <Wire.h>
#include <Adafruit_GFX.h>
#include <Adafruit_SSD1306.h>
#endif

#define RESET_PIN 16
#define IO_RXD2 18
#define IO_TXD2 17
#define I2C_SDA 39
#define I2C_SCL 38

HardwareSerial uwbSerial(2);
#if USE_OLED
Adafruit_SSD1306 display(128, 64, &Wire, -1);
#endif

String sendAT(const String& cmd, uint32_t timeoutMs) {
  Serial.print(">> "); Serial.println(cmd);
  uwbSerial.print(cmd + "\r\n");
  String resp;
  uint32_t start = millis();
  while (millis() - start < timeoutMs) {
    while (uwbSerial.available()) resp += (char)uwbSerial.read();
    if (resp.indexOf("OK") >= 0 || resp.indexOf("ERR") >= 0) break;
    delay(5);
  }
  Serial.print("<< "); Serial.println(resp);
  return resp;
}

String uwbConfig = "?";
uint32_t lastStatusMs = 0;
uint32_t uwbLineCount = 0;

// Liest alles, was das UWB-Modul von sich aus ausgibt (z. B. die Startmeldung
// nach AT+RESTORE / AT+RESTART), und zeigt es im Serial Monitor.
void drainUwb(uint32_t ms) {
  uint32_t start = millis();
  while (millis() - start < ms) {
    while (uwbSerial.available()) Serial.write(uwbSerial.read());
    delay(5);
  }
}

// Schickt einen Befehl so lange erneut, bis das Modul mit OK antwortet.
bool sendATok(const String& cmd, uint32_t timeoutMs, int tries = 4) {
  for (int i = 0; i < tries; i++) {
    if (sendAT(cmd, timeoutMs).indexOf("OK") >= 0) { delay(300); return true; }
    drainUwb(1000);
  }
  Serial.println("!! FEHLER: keine Antwort auf " + cmd);
  return false;
}

// Komplette Einrichtung. Wichtig: Nach AT+RESTORE startet das Modul neu und
// ignoriert in dieser Zeit Befehle -> vorher warten, sonst geht AT+SETCFG verloren
// (dann steht im Startlog "Role:None, Id:-1").
bool configureUwb(const String& cfgCmd) {
  drainUwb(500);
  sendATok("AT?", 1000, 6);
  sendATok("AT+RESTORE", 5000);
  drainUwb(3000);
  bool ok = sendATok(cfgCmd, 2000);
  ok = sendATok("AT+SETCAP=" + String(UWB_TAG_CAPACITY) + "," + String(UWB_SLOT_MS) + "," + String(UWB_EXT_MODE), 2000) && ok;
  ok = sendATok("AT+SETRPT=1", 2000) && ok;
  ok = sendATok("AT+SAVE", 2000) && ok;
  delay(1000);  // Modul schreibt in den Flash – erst danach weitere Befehle
  // Kontrolle VOR dem Neustart (nach dem Neustart nichts mehr schicken,
  // sonst startet das Modul die Messung nicht – "Tag/Anchor start run" fehlt dann)
  uwbConfig = sendAT("AT+GETCFG?", 2000);
  uwbConfig.trim();
  sendAT("AT+GETCAP?", 2000);
  sendAT("AT+GETRPT?", 2000);
  // Neustart. Erst danach beginnt das Modul zu messen ("start run").
  // Kommt die Meldung nicht, wird der Neustart einmal wiederholt.
  String boot;
  for (int attempt = 0; attempt < 2 && boot.indexOf("start run") < 0; attempt++) {
    delay(500);
    Serial.println(">> AT+RESTART");
    uwbSerial.print("AT+RESTART\r\n");
    uint32_t start = millis();
    while (millis() - start < 8000 && boot.indexOf("start run") < 0) {
      while (uwbSerial.available()) {
        char c = (char)uwbSerial.read();
        Serial.write(c);
        if (boot.length() < 3000) boot += c;
      }
      delay(5);
    }
  }
  delay(200);
  while (uwbSerial.available()) Serial.write(uwbSerial.read());
  bool running = boot.indexOf("start run") >= 0;
  Serial.println(running ? "\nUWB-Modul misst (start run)" : "\n!! Kein 'start run' vom UWB-Modul gesehen");
  (void)running;  // Anker: Meldung kann anders lauten, daher nur Hinweis
  Serial.println(ok ? "UWB-Konfiguration OK" : "!! UWB-Konfiguration FEHLGESCHLAGEN");
  return ok;
}

void showStatus(const String& line2) {
#if USE_OLED
  display.clearDisplay();
  display.setTextColor(SSD1306_WHITE);
  display.setTextSize(3);
  display.setCursor(0, 0);
  display.print("A"); display.print(ANCHOR_ID);
  display.setTextSize(1);
  display.setCursor(0, 40);
  display.print(line2);
  display.display();
#endif
}

bool anchorOk = false;

void setup() {
  Serial.begin(115200);
  pinMode(RESET_PIN, OUTPUT);
  digitalWrite(RESET_PIN, LOW);   // UWB-Modul hart zurücksetzen
  delay(100);
  digitalWrite(RESET_PIN, HIGH);
  delay(1500);

#if USE_OLED
  Wire.begin(I2C_SDA, I2C_SCL);
  display.begin(SSD1306_SWITCHCAPVCC, 0x3C);
#endif
  showStatus("Konfiguriere...");

  uwbSerial.begin(115200, SERIAL_8N1, IO_RXD2, IO_TXD2);

  anchorOk = configureUwb("AT+SETCFG=" + String(ANCHOR_ID) + ",1," + String(UWB_RATE) + ",1");  // Rolle 1 = Anker
  if (!anchorOk) { showStatus("UWB-Fehler! Serial Monitor"); return; }
  showStatus(String("Anker bereit ") + (UWB_RATE ? "6.8M" : "850k"));
}

// Welche Gurte (Tags) hat der Anker zuletzt gehört? Zeitstempel je Tag-ID.
uint32_t tagSeenMs[UWB_TAG_CAPACITY] = {0};
String line;
uint32_t lastDrawMs = 0;

void handleLine(const String& l) {
  int t = l.indexOf("tid:");
  if (t < 0) return;
  int id = l.substring(t + 4).toInt();
  if (id >= 0 && id < UWB_TAG_CAPACITY) tagSeenMs[id] = millis();
}

// Anzeige am Anker: "A0", darunter die Gurte, die er gerade misst (z. B. "Gurte: T0 T2")
void drawTags() {
  if (!anchorOk) return;  // Fehlermeldung stehen lassen
#if USE_OLED
  display.clearDisplay();
  display.setTextColor(SSD1306_WHITE);
  display.setTextSize(3);
  display.setCursor(0, 0);
  display.print("A"); display.print(ANCHOR_ID);
  display.setTextSize(1);
  display.setCursor(0, 40);
  String seen;
  for (int i = 0; i < UWB_TAG_CAPACITY; i++) {
    if (tagSeenMs[i] != 0 && millis() - tagSeenMs[i] < 2000) seen += " T" + String(i);
  }
  display.print(seen.length() ? "Gurte:" + seen : String("Anker bereit ") + (UWB_RATE ? "6.8M" : "850k"));
  display.display();
#endif
}

void loop() {
  // Eingaben im Serial Monitor (z. B. AT+GETCAP?) direkt ans UWB-Modul weiterreichen
  while (Serial.available()) uwbSerial.write(Serial.read());

  while (uwbSerial.available()) {
    char c = (char)uwbSerial.read();
    Serial.write(c);  // zum Debuggen im Serial Monitor
    if (c == '\n') { uwbLineCount++; handleLine(line); line = ""; }
    else if (c != '\r' && line.length() < 200) line += c;
  }
  if (millis() - lastDrawMs > 500) {
    lastDrawMs = millis();
    drawTags();
  }
  // Alle 2 s Status in den Serial Monitor (damit man ihn jederzeit öffnen kann)
  if (millis() - lastStatusMs > 2000) {
    lastStatusMs = millis();
    Serial.print("[Anker A"); Serial.print(ANCHOR_ID); Serial.print("] Konfig: "); Serial.print(uwbConfig);
    Serial.print(" | OK: "); Serial.print(anchorOk ? "ja" : "NEIN");
    Serial.print(" | UWB-Zeilen: "); Serial.print(uwbLineCount);
    Serial.print(" | Gurte:");
    bool any = false;
    for (int i = 0; i < UWB_TAG_CAPACITY; i++) {
      if (tagSeenMs[i] != 0 && millis() - tagSeenMs[i] < 2000) { Serial.print(" T"); Serial.print(i); any = true; }
    }
    Serial.println(any ? "" : " keine");
  }
}
