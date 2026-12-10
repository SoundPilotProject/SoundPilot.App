/*
  SoundPilot – Haptikgurt mit UWB-Tag
  Hardware: Makerfabs MaUWB_ESP32S3 im Gurt + 3 Vibrationsmotoren (über Transistor/Treiber)

  Aufgaben:
   1. UWB-Modul als Tag konfigurieren und laufend Distanzen zu allen Ankern messen
   2. Distanzen per BLE an das Handy (SoundPilot-App) schicken
   3. Vibrationsbefehle vom Handy empfangen – gleiches Protokoll wie der alte
      ClearVision-Gurt:  <L|M|R|A><0|1><000-255>   z. B. "L1180", "M0", "A1255"

  BLE:
   Service           4fafc201-1fb5-459e-8fcc-c5c9c331914b  (wie ClearVision)
   Vibration  (W)    beb5483e-36e1-4688-b7f5-ea07361b26a8  (wie ClearVision)
   UWB-Ranges (N)    beb54840-36e3-468a-b7f7-ea07361b26aa  (NEU)
                     Inhalt ASCII: "<tagId>;<d0>,<d1>,<d2>,<d3>,<d4>,<d5>,<d6>,<d7>"
                     Distanzen in cm, 0 = Anker nicht erreichbar

  Vor dem Hochladen pro Gurt TAG_ID eindeutig setzen (0, 1, 2, ...).
  Motor-Pins 8/10/12 stammen aus der ClearVision-Diplomarbeit; Zuordnung L/M/R nach dem Flashen prüfen.
*/

// ------------------- Konfiguration -------------------
#define TAG_ID 0
#define UWB_RATE 1            // muss zu den Ankern passen (1 = 6,8 Mbps, 0 = 850 kbps)
#define UWB_TAG_CAPACITY 8    // muss zu den Ankern passen
#define UWB_SLOT_MS 10        // muss zu den Ankern passen (6,8M: >= 10, 850k: >= 15)
#define UWB_EXT_MODE 1       // 1 = erweiterte Pakete (wie Makerfabs-Beispiel, Firmware v1.1.1)

// Laut ClearVision-Diplomarbeit (Abschnitt 4.8.1): Motoren an Pin 8, 10, 12.
// Welcher davon links/Mitte/rechts ist, steht dort nicht -> nach dem Flashen testen
// und bei Bedarf die Zahlen hier tauschen.
#define MOTOR_LEFT 8
#define MOTOR_MIDDLE 10
#define MOTOR_RIGHT 12

#define FAILSAFE_MS 1500      // Motoren aus, wenn so lange kein Befehl / keine Verbindung
// ------------------------------------------------------

#include <Arduino.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <BLE2902.h>
#include <Wire.h>
#include <Adafruit_GFX.h>
#include <Adafruit_SSD1306.h>

#define RESET_PIN 16
#define IO_RXD2 18
#define IO_TXD2 17
#define I2C_SDA 39
#define I2C_SCL 38

#define SERVICE_UUID   "4fafc201-1fb5-459e-8fcc-c5c9c331914b"
#define VIBRATION_UUID "beb5483e-36e1-4688-b7f5-ea07361b26a8"
#define UWB_UUID       "beb54840-36e3-468a-b7f7-ea07361b26aa"

HardwareSerial uwbSerial(2);
BLEServer* server = nullptr;
BLECharacteristic* uwbChar = nullptr;
volatile bool connected = false;
volatile uint32_t lastCommandMs = 0;
String uwbLine;
Adafruit_SSD1306 display(128, 64, &Wire, -1);
int lastRanges[8] = {0};
uint32_t lastRangeMs = 0;
uint32_t lastDrawMs = 0;
bool uwbOk = false;

// Anzeige am Gurt:
//   Zeile 1: T<id> und Bluetooth-Status (BLE: verbunden / BLE: wartet)
//   darunter: Abstand zu A0..A3 in Metern, "--" = Anker nicht erreichbar
//   "kein UWB" = seit 2 s keine Messung (Anker aus / zu weit weg)
void drawStatus() {
  display.clearDisplay();
  display.setTextColor(SSD1306_WHITE);
  display.setTextSize(2);
  display.setCursor(0, 0);
  display.print("T"); display.print(TAG_ID);
  display.setTextSize(1);
  display.setCursor(40, 4);
  display.print(connected ? "BLE: verbunden" : "BLE: wartet");

  if (!uwbOk) {
    display.setCursor(0, 28);
    display.print("UWB-Fehler!");
    display.setCursor(0, 42);
    display.print("-> Serial Monitor");
  } else if (millis() - lastRangeMs > 2000) {
    display.setCursor(0, 28);
    display.print("kein UWB");
  } else {
    for (int i = 0; i < 4; i++) {
      display.setCursor((i % 2) * 64, 22 + (i / 2) * 14);
      display.print("A"); display.print(i); display.print(" ");
      if (lastRanges[i] > 0) { display.print(lastRanges[i] / 100.0, 2); display.print("m"); }
      else display.print("--");
    }
  }
  display.display();
}

void setMotor(int pin, int value) { analogWrite(pin, constrain(value, 0, 255)); }

void allOff() {
  setMotor(MOTOR_LEFT, 0);
  setMotor(MOTOR_MIDDLE, 0);
  setMotor(MOTOR_RIGHT, 0);
}

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer*) override { connected = true; }
  void onDisconnect(BLEServer*) override {
    connected = false;
    allOff();
    BLEDevice::startAdvertising();
  }
};

class VibrationCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic* c) override {
    String v = String(c->getValue().c_str());   // funktioniert mit ESP32-Core 2.x und 3.x
    if (v.length() < 2) return;
    lastCommandMs = millis();

    int strength = 0;
    if (v[1] == '1' && v.length() >= 5) strength = v.substring(2, 5).toInt();

    switch (v[0]) {
      case 'L': setMotor(MOTOR_LEFT, strength); break;
      case 'M': setMotor(MOTOR_MIDDLE, strength); break;
      case 'R': setMotor(MOTOR_RIGHT, strength); break;
      case 'A':
        setMotor(MOTOR_LEFT, strength);
        setMotor(MOTOR_MIDDLE, strength);
        setMotor(MOTOR_RIGHT, strength);
        break;
      default: break;  // z. B. Begrüßungstext ignorieren
    }
  }
};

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
  ok = ok && running;
  Serial.println(ok ? "UWB-Konfiguration OK" : "!! UWB-Konfiguration FEHLGESCHLAGEN");
  return ok;
}

void setupUwb() {
  pinMode(RESET_PIN, OUTPUT);
  digitalWrite(RESET_PIN, LOW);
  delay(100);
  digitalWrite(RESET_PIN, HIGH);
  delay(1500);
  uwbSerial.begin(115200, SERIAL_8N1, IO_RXD2, IO_TXD2);

  uwbOk = configureUwb("AT+SETCFG=" + String(TAG_ID) + ",0," + String(UWB_RATE) + ",1");  // Rolle 0 = Tag
}

void setupBle() {
  BLEDevice::init(("SoundPilot Gurt T" + String(TAG_ID)).c_str());
  server = BLEDevice::createServer();
  server->setCallbacks(new ServerCallbacks());
  BLEService* service = server->createService(SERVICE_UUID);

  BLECharacteristic* vib = service->createCharacteristic(
      VIBRATION_UUID, BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_WRITE_NR);
  vib->setCallbacks(new VibrationCallbacks());

  uwbChar = service->createCharacteristic(
      UWB_UUID, BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY);
  uwbChar->addDescriptor(new BLE2902());

  service->start();
  BLEAdvertising* adv = BLEDevice::getAdvertising();
  adv->addServiceUUID(SERVICE_UUID);
  adv->setScanResponse(true);
  BLEDevice::startAdvertising();
}

// Erwartet z. B.: AT+RANGE=tid:0,mask:07,seq:12,range:(152,310,287,0,0,0,0,0),rssi:(...)
void handleUwbLine(const String& line) {
  int r = line.indexOf("range:(");
  if (r < 0) return;
  int end = line.indexOf(')', r);
  if (end < 0) return;
  String ranges = line.substring(r + 7, end);   // "152,310,287,0,0,0,0,0"
  ranges.replace(" ", "");

  // für die Anzeige merken
  int idx = 0, start = 0;
  while (idx < 8) {
    int comma = ranges.indexOf(',', start);
    String part = comma < 0 ? ranges.substring(start) : ranges.substring(start, comma);
    lastRanges[idx++] = part.toInt();
    if (comma < 0) break;
    start = comma + 1;
  }
  while (idx < 8) lastRanges[idx++] = 0;
  lastRangeMs = millis();

  if (connected && uwbChar != nullptr) {
    String payload = String(TAG_ID) + ";" + ranges;
    uwbChar->setValue(payload.c_str());
    uwbChar->notify();
  }
}

void setup() {
  Serial.begin(115200);
  pinMode(MOTOR_LEFT, OUTPUT);
  pinMode(MOTOR_MIDDLE, OUTPUT);
  pinMode(MOTOR_RIGHT, OUTPUT);
  allOff();

  Wire.begin(I2C_SDA, I2C_SCL);
  display.begin(SSD1306_SWITCHCAPVCC, 0x3C);
  display.clearDisplay();
  display.setTextColor(SSD1306_WHITE);
  display.setCursor(0, 0);
  display.print("Gurt startet...");
  display.display();

  setupUwb();
  setupBle();
  Serial.println("SoundPilot-Gurt bereit");
}

void loop() {
  // Eingaben im Serial Monitor (z. B. AT+GETCAP?) direkt ans UWB-Modul weiterreichen
  while (Serial.available()) uwbSerial.write(Serial.read());

  while (uwbSerial.available()) {
    char ch = (char)uwbSerial.read();
    if (ch == '\n') {
      if (uwbLine.indexOf("range:(") >= 0) {
        uwbLineCount++;   // nur echte Messzeilen zählen
        if (uwbLineCount % 10 == 1) { Serial.print("UWB: "); Serial.println(uwbLine); }  // jede 10. Messung zeigen
      } else if (uwbLine.length() > 0) {
        Serial.print("UWB: "); Serial.println(uwbLine);  // alle anderen Antworten (z. B. auf AT+GETCAP?) immer zeigen
      }
      handleUwbLine(uwbLine);
      uwbLine = "";
    } else if (ch != '\r' && uwbLine.length() < 200) {
      uwbLine += ch;
    }
  }

  if (millis() - lastDrawMs > 300) {
    lastDrawMs = millis();
    drawStatus();
  }

  // Alle 2 s Status in den Serial Monitor (damit man ihn jederzeit öffnen kann)
  if (millis() - lastStatusMs > 2000) {
    lastStatusMs = millis();
    Serial.print("[Gurt T"); Serial.print(TAG_ID); Serial.print("] Konfig: "); Serial.print(uwbConfig);
    Serial.print(" | BLE: "); Serial.print(connected ? "verbunden" : "wartet");
    Serial.print(" | UWB-Zeilen: "); Serial.print(uwbLineCount);
    Serial.print(" | A0..A3 cm: ");
    for (int i = 0; i < 4; i++) { Serial.print(lastRanges[i]); Serial.print(i < 3 ? "," : ""); }
    Serial.println();
  }

  // Sicherheit: hängende Vibration abschalten, wenn die App nichts mehr schickt
  if (lastCommandMs != 0 && millis() - lastCommandMs > FAILSAFE_MS) {
    allOff();
    lastCommandMs = 0;
  }
}
