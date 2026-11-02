#include "ble_service.h"
#include "config.h"
#include "storage.h"
#include "power.h"
#include "readings_store.h"
#include "valve.h"
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>
#include <WiFi.h>
#include <ArduinoJson.h>

#define UUID_SERVICE "4fafc201-1fb5-459e-8fcc-c5c9c331914b"
#define UUID_CHR_INTERVAL "beb5483e-36e1-4688-b7f5-ea07361b26a8"
#define UUID_CHR_AUTONOMY "6e6b9d01-1e0a-4f1e-b8e0-3f1a3f0c4a01"
#define UUID_CHR_LIVE "3c8a2d6f-5b2a-4e3a-8f6d-9c1d0e2f3a4b"
#define UUID_CHR_BATTERY "5a5b6c7d-8e9f-4a5b-8c7d-9e0f1a2b3c4d"
#define UUID_CHR_HIST_COUNT "7d7e8f90-1234-4a5b-9c8d-1e2f3a4b5c6d"
#define UUID_CHR_HIST_NEXT "8e8f9a0b-1234-4a5b-8c7d-9e0f1a2b3c4d"
#define UUID_CHR_WIFI "c1a5f0d2-77e8-4b39-9a44-52f10de91b63"
#define UUID_CHR_STATUS "6f3a1f5d-8c1e-4e0b-9a2d-3b4c5d6e7f01"
#define UUID_CHR_VALVE "a1b2c3d4-5e6f-4a0b-9c8d-7e6f5a4b3c2d"

static BLECharacteristic *intervalChr = nullptr;
static BLECharacteristic *autonomyChr = nullptr;
static BLECharacteristic *liveChr = nullptr;
static BLECharacteristic *batteryChr = nullptr;
static BLECharacteristic *histCountChr = nullptr;
static BLECharacteristic *histNextChr = nullptr;
static BLECharacteristic *wifiChr = nullptr;
static BLECharacteristic *statusChr = nullptr;
static BLECharacteristic *valveChr = nullptr;

static bool clientConnected = false;
static bool bleStarted = false;
static size_t histCursor = 0;
static SensorReading latest = {};
static char autonomyBuf[32];
static unsigned long lastAdvRestart = 0;

static void updateAutonomyText() {
  Settings &s = settings();
  float level = latest.batteryLevel01 > 0.0f ? latest.batteryLevel01 : 1.0f;
  float days = autonomyDays(s.samplingIntervalMin, s.batteryCapacityMah, level);
  snprintf(autonomyBuf, sizeof(autonomyBuf), "%.0f dias", days);
  if (autonomyChr) autonomyChr->setValue(autonomyBuf);
  if (intervalChr) intervalChr->setValue(String(s.samplingIntervalMin).c_str());
}

class ServerCallbacks : public BLEServerCallbacks {
  void onConnect(BLEServer *server) override {
    clientConnected = true;
    histCursor = 0;
    readingsHistoryReset();
    Serial.println("[BLE] Cliente conectado");
  }
  void onDisconnect(BLEServer *server) override {
    clientConnected = false;
    server->getAdvertising()->start();
    Serial.println("[BLE] Cliente desconectado, reanunciando...");
  }
};

class IntervalCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *chr) override {
    String value = String(chr->getValue().c_str());
    uint16_t interval = (uint16_t)value.toInt();
    Serial.printf("[BLE] Intervalo configurado: %u min\n", interval);
    settingsSetInterval(interval);
    updateAutonomyText();
  }
  void onRead(BLECharacteristic *chr) override {
    chr->setValue(String(settings().samplingIntervalMin).c_str());
  }
};

// Buzón WiFi multi-red. Comandos JSON por escritura:
//   {"op":"add","ssid":"…","pass":"…"}   agrega/actualiza una red
//   {"op":"del","ssid":"…"}              elimina una red guardada
//   {"id":"demo-001", …}                 (opcional, en cualquier comando) fija el ID de nube
// Sin "op" se interpreta como "add" (compatibilidad con app antigua).
// Respuesta: "OK" o "ERR:<motivo>".
// Lectura del caracter: devuelve los SSIDs guardados (sin contraseñas).
class WifiCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *chr) override {
    String value = String(chr->getValue().c_str());
    Serial.printf("[BLE] comando WiFi recibido (%u bytes)\n", value.length());
    JsonDocument doc;
    if (deserializeJson(doc, value)) {
      chr->setValue("ERR:json");
      return;
    }
    const char *op = doc["op"] | "add";
    const char *id = doc["id"] | "";
    if (id[0] != '\0' && !settingsSetDeviceId(id)) {
      chr->setValue("ERR:id");
      return;
    }

    if (strcmp(op, "del") == 0 || strcmp(op, "remove") == 0) {
      const char *ssid = doc["ssid"] | "";
      chr->setValue(wifiRemove(ssid) ? "OK" : "ERR:notfound");
      return;
    }

    // add (por defecto)
    const char *ssid = doc["ssid"] | "";
    const char *pass = doc["pass"] | "";
    if (ssid[0] == '\0') {
      chr->setValue("ERR:ssid");
      return;
    }
    switch (wifiAdd(ssid, pass)) {
      case WifiAddResult::Ok:
        chr->setValue("OK");
        break;
      case WifiAddResult::Full:
        chr->setValue("ERR:full");
        break;
      default:
        chr->setValue("ERR:len");
        break;
    }
  }

  void onRead(BLECharacteristic *chr) override {
    JsonDocument doc;
    JsonArray arr = doc.to<JsonArray>();
    const int n = wifiCount();
    for (int i = 0; i < n; i++) {
      char ssid[33] = {0};
      if (wifiGet(i, ssid, sizeof(ssid), nullptr, 0)) {
        arr.add(String(ssid));
      }
    }
    char buf[512];
    serializeJson(doc, buf, sizeof(buf));
    Serial.printf("[BLE] lista WiFi enviada: %s\n", buf);
    chr->setValue((uint8_t *)buf, strlen(buf));
  }
};

// Estado de conexión del nodo: {"bt":bool,"wifi":{"connected":bool,"ssid":str,"ip":str,"rssi":int}}
// El teléfono lo muestra en el menú "Conexión" (parecido al de un celular).
class StatusCallbacks : public BLECharacteristicCallbacks {
  void onRead(BLECharacteristic *chr) override {
    JsonDocument doc;
    doc["bt"] = clientConnected;
    JsonObject wifi = doc["wifi"].to<JsonObject>();
    bool connected = (WiFi.status() == WL_CONNECTED);
    wifi["connected"] = connected;
    if (connected) {
      String ssid = WiFi.SSID();
      wifi["ssid"] = ssid;
      wifi["ip"] = WiFi.localIP().toString();
      wifi["rssi"] = WiFi.RSSI();
    } else {
      wifi["ssid"] = "";
      wifi["ip"] = "";
      wifi["rssi"] = 0;
    }
    char buf[256];
    serializeJson(doc, buf, sizeof(buf));
    Serial.printf("[BLE] estado enviado: %s\n", buf);
    chr->setValue((uint8_t *)buf, strlen(buf));
  }
};

// Control directo del relé de riego por BLE (modo isla, sin nube).
// Escribir "1"/"on" apaga/enciende al instante; leer devuelve "1"/"0".
class ValveCallbacks : public BLECharacteristicCallbacks {
  void onWrite(BLECharacteristic *chr) override {
    String value = String(chr->getValue().c_str());
    value.trim();
    value.toLowerCase();
    bool on = (value == "1" || value == "on");
    valveSet(on);
    chr->setValue(on ? "1" : "0");
    Serial.printf("[BLE] Válvula por BLE -> %s\n", on ? "ON" : "OFF");
  }
  void onRead(BLECharacteristic *chr) override {
    chr->setValue(valveActive() ? "1" : "0");
  }
};

class HistNextCallbacks : public BLECharacteristicCallbacks {
  void onRead(BLECharacteristic *chr) override {
    // Una respuesta GATT Read entrega como máximo un paquete de MTU. El MTU
    // por defecto del stack BLE es 23, pero Android negocia hasta ~517; el
    // valor del characteristic no puede exceder ~512 bytes o setValue falla
    // y el nodo responde vacío (o el host recibe truncado).
    static char buf[512];
    size_t emitted = 0;
    size_t n = readingsSerializeChunk(histCursor, buf, sizeof(buf), &emitted);
    if (emitted > 0 && n > 2) {
      chr->setValue((uint8_t *)buf, n);
      // Avanza por el numero REAL de registros emitidos, no por el banner:
      // si el buffer solo alcanza para ~2 lineas (cada una ~180 B), no se
      // saltan lecturas entre chunk y chunk.
      histCursor += emitted;
    } else {
      histCursor = 0;
      chr->setValue((uint8_t *)"", 0);
    }
  }
};

void bleInit() {
  BLEDevice::init(BLE_DEVICE_NAME);
  bleStarted = true;
  BLEServer *server = BLEDevice::createServer();
  server->setCallbacks(new ServerCallbacks());

  BLEService *service = server->createService(UUID_SERVICE);

  intervalChr = service->createCharacteristic(UUID_CHR_INTERVAL,
                                              BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE);
  intervalChr->setCallbacks(new IntervalCallbacks());

  autonomyChr = service->createCharacteristic(UUID_CHR_AUTONOMY, BLECharacteristic::PROPERTY_READ);
  liveChr = service->createCharacteristic(UUID_CHR_LIVE,
                                          BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_NOTIFY);
  batteryChr = service->createCharacteristic(UUID_CHR_BATTERY, BLECharacteristic::PROPERTY_READ);
  histCountChr = service->createCharacteristic(UUID_CHR_HIST_COUNT, BLECharacteristic::PROPERTY_READ);
  histNextChr = service->createCharacteristic(UUID_CHR_HIST_NEXT, BLECharacteristic::PROPERTY_READ);
  histNextChr->setCallbacks(new HistNextCallbacks());

  wifiChr = service->createCharacteristic(UUID_CHR_WIFI, BLECharacteristic::PROPERTY_WRITE | BLECharacteristic::PROPERTY_READ);
  wifiChr->setCallbacks(new WifiCallbacks());

  statusChr = service->createCharacteristic(UUID_CHR_STATUS, BLECharacteristic::PROPERTY_READ);
  statusChr->setCallbacks(new StatusCallbacks());

  valveChr = service->createCharacteristic(UUID_CHR_VALVE, BLECharacteristic::PROPERTY_READ | BLECharacteristic::PROPERTY_WRITE);
  valveChr->setCallbacks(new ValveCallbacks());

  service->start();

  BLEAdvertising *advertising = BLEDevice::getAdvertising();
  advertising->addServiceUUID(UUID_SERVICE);
  advertising->setScanResponse(true);
  BLEDevice::startAdvertising();
  Serial.println("[BLE] Anunciando como " BLE_DEVICE_NAME);

  updateAutonomyText();
}

bool bleClientConnected() {
  return clientConnected;
}

// Detiene y libera el stack BLE para que el ciclo de nube (WiFi + TLS) tenga
// toda la RAM disponible. Si hay un cliente conectado, no hace nada.
void bleDeinit() {
  if (clientConnected || !bleStarted) return;
  BLEDevice::stopAdvertising();
  BLEDevice::deinit(true);
  intervalChr = nullptr;
  autonomyChr = nullptr;
  liveChr = nullptr;
  batteryChr = nullptr;
  histCountChr = nullptr;
  histNextChr = nullptr;
  wifiChr = nullptr;
  statusChr = nullptr;
  valveChr = nullptr;
  clientConnected = false;
  bleStarted = false;
  Serial.println("[BLE] detenido (RAM liberada para ciclo de nube)");
}

void bleProcess() {
  // Mantiene el advertising vivo: el stack BLE del ESP32 detiene el anuncio
  // tras un tiempo o cuando el celular termina de escanear. Se re-anuncia
  // periódicamente siempre que no haya un cliente conectado, para que el
  // dispositivo siempre sea visible.
  if (!bleStarted || clientConnected) return;
  if (millis() - lastAdvRestart >= BLE_ADV_WINDOW_MS / 2) {
    lastAdvRestart = millis();
    BLEDevice::getAdvertising()->stop();
    BLEDevice::getAdvertising()->start();
  }
}

void bleSetLatestReading(const SensorReading &reading) {
  latest = reading;
  JsonDocument doc;
  doc["h"] = reading.humidityPercent;
  float st = isnan(reading.soilTempC) ? -127.0f : reading.soilTempC;
  doc["st"] = st;
  doc["bV"] = reading.batteryVoltage;
  doc["ts"] = (unsigned long)reading.timestampSec;
  JsonObject prof = doc["humidityByDepth"].to<JsonObject>();
  for (uint8_t i = 0; i < SOIL_PROFILE_COUNT; i++) {
    if (isnan(reading.humidityByDepth[i])) continue;
    prof[String(reading.depthCm[i])] = reading.humidityByDepth[i];
  }
  char buf[256];
  serializeJson(doc, buf, sizeof(buf));
  if (liveChr) liveChr->setValue(buf);
  snprintf(buf, sizeof(buf), "%.2fV (%.0f%%)", reading.batteryVoltage, reading.batteryLevel01 * 100.0f);
  if (batteryChr) batteryChr->setValue(buf);
  snprintf(buf, sizeof(buf), "%u", (unsigned)readingsCount());
  if (histCountChr) histCountChr->setValue(buf);
  updateAutonomyText();
  if (clientConnected && liveChr) {
    liveChr->notify();
  }
}
