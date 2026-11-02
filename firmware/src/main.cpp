#include <Arduino.h>
#include <esp_sleep.h>

#include "config.h"
#include "storage.h"
#include "power.h"
#include "sensor.h"
#include "readings_store.h"
#include "cloud.h"
#include "lte_cloud.h"
#include "lte.h"
#include "ble_service.h"
#include "valve.h"

#ifdef ENABLE_OTA
#include "ota.h"
#endif

static unsigned long bleWindowEnd = 0;
static unsigned long valveOpenedAt = 0;
static float lastBatteryVoltage = 0.0f;

#if DEBUG_ALWAYS_ON
// Cadencia del ciclo en banco (USB): 10 min para no saturar la partición
// LittleFS (192 KB) con la escritura de pruebas. No afecta a terreno
// (`esp32dev_ota`), que sigue con deep sleep.
#ifndef BENCH_CYCLE_MS
#define BENCH_CYCLE_MS 600000UL
#endif
static unsigned long nextPublishAt = 0;
#endif

// Ciclo completo de nube: login, comando de válvula, configuración remota,
// publicación con backfill y chequeo OTA. Llamar con BLE detenido: WiFi+TLS
// necesitan toda la RAM disponible.
static void runCloudCycle(SensorReading &r) {
#if DEBUG_ALWAYS_ON
  // Modo banco (USB): pruebas por BLE, sin tocar Firebase. La nube solo se
  // usa de nuevo al volver al firmware normal (esp32dev_ota) en terreno.
  Serial.println("[CLOUD] omitido en modo banco (control por BLE, sin nube)");
  return;
#endif

  // Transporte: prioriza WiFi; si no hay cobertura, cae a LTE (A7670).
  const bool wifiUp = cloudLogin();
  const bool lteUp = wifiUp ? false : ltePowerOn();
  const bool online = wifiUp || lteUp;
  Serial.printf("[CLOUD] transporte: %s (WiFi=%d LTE=%d)\n",
                online ? "ONLINE" : "OFFLINE", wifiUp, lteUp);
  if (!online) return;

  // Lee el comando de riego, por el transporte que esté activo.
  String valveState;
  bool gotValve = wifiUp ? cloudFetchValve(valveState)
                         : lteCloudFetchConfig("valveState", valveState);
  if (gotValve) {
    const bool benchPower = r.batteryVoltage >= 4.15f || r.batteryVoltage < 0.5f;
    // Importante evaluarlo AQUÍ: valveState ya fue llenado por cloudFetchValve,
    // si no, la comparación con "" nunca bloquearía el ON con batería baja.
    const bool batteryLowBlock =
        !benchPower && valveState == "ON" && r.batteryLevel01 < VALVE_MIN_BATTERY;
    if (batteryLowBlock) {
      Serial.printf("[VALVE] Batería baja (%.0f%%), ignorando comando ON\n",
                    r.batteryLevel01 * 100);
    } else {
      valveSet(valveState == "ON");
      if (valveActive()) {
        valveOpenedAt = millis();
      }
    }
  }

  // Ajusta el intervalo de reporte según la configuración remota
  // (configurado desde la app) antes de publicar.
  if (wifiUp) {
    settingsSetInterval(cloudFetchInterval(settings().samplingIntervalMin));
  } else {
    String iv;
    if (lteCloudFetchConfig("intervalMin", iv)) {
      uint16_t v = (uint16_t)strtoul(iv.c_str(), nullptr, 10);
      if (v > 0) settingsSetInterval(v);
    }
  }

  float days = autonomyDays(settings().samplingIntervalMin,
                            settings().batteryCapacityMah, r.batteryLevel01);
  bool published = wifiUp
      ? cloudPublish(r, settings().samplingIntervalMin, days)
      : lteCloudPublish(r, settings().samplingIntervalMin, days);
  if (published) {
    // Reenvía las lecturas que quedaron pendientes mientras no hubo red.
    // El backfill (comentado aquí) es WiFi; con LTE se publica bajo demanda.
    if (wifiUp) cloudBackfill(r.timestampSec);
  }

#ifdef ENABLE_OTA
  if (wifiUp) {
    String otaUrl, otaVersion;
    if (cloudFetchOta(otaUrl, otaVersion) && otaVersion != FIRMWARE_VERSION) {
      Serial.printf("[OTA] versión remota %s != local %s, actualizando...\n",
                    otaVersion.c_str(), FIRMWARE_VERSION);
      performOta(otaUrl);
    }
  }
#endif

  if (wifiUp) cloudDisconnect();
  else lteDisconnect();
}

void setup() {
  Serial.begin(115200);
  sensorInit();
  settingsLoad();
  Serial.printf("[NVS] wifiRedes=%d deviceId='%s'\n", wifiCount(),
                settings().deviceId);
  readingsInit();
  valveInit();

  SensorReading r = readSensor();
  lastBatteryVoltage = r.batteryVoltage;
  readingsAppend(r, settings().samplingIntervalMin);

  if (settings().cloudEnabled) {
    runCloudCycle(r);
  }

#if VALVE_KEEP_AWAKE
  if (valveActive()) {
    // Mientras riega NO se inicia BLE: el stack BLE junto a WiFi+TLS agotan
    // la RAM (fallas "ssl_client ECP - Memory allocation failed") y el nodo
    // se reinicia en bucle, republicando lecturas y quemando la cuota diaria.
    // La nube se sigue re-chequeando cada VALVE_RECHECK_MS desde loop().
    Serial.println("[BLE] omitido: válvula activa (riego en curso)");
    bleWindowEnd = millis() + VALVE_RECHECK_MS;
  } else
#endif
  {
    bleInit();
    bleSetLatestReading(r);
    bleWindowEnd = millis() + BLE_ADV_WINDOW_MS;
  }

#if DEBUG_ALWAYS_ON
  nextPublishAt = millis() + BENCH_CYCLE_MS;
#endif
}

void loop() {
  bleProcess();
  if (bleClientConnected()) {
    bleWindowEnd = millis() + BLE_KEEP_ALIVE_MS;
  }

#if DEBUG_ALWAYS_ON
  // Modo isla (banco, sin nube): BLE siempre anunciado sin interrupciones y
  // válvula controlada por BLE. Solo se refresca la lectura de sensor; no hay
  // ciclo de nube que repetir (ni WiFi que liberar), por eso no se toca BLE.
  if (millis() >= nextPublishAt) {
    SensorReading r = readSensor();
    lastBatteryVoltage = r.batteryVoltage;
    readingsAppend(r, settings().samplingIntervalMin);
    // Publica la lectura nueva en la característica BLE "en vivo" para que la
    // app la actualice en cada ciclo (sin esto queda congelado el valor del
    // arranque).
    bleSetLatestReading(r);
    nextPublishAt = millis() + BENCH_CYCLE_MS;
  }
#endif

#if VALVE_KEEP_AWAKE && !DEBUG_ALWAYS_ON
  // Mientras la válvula esté abierta el relé debe permanecer alimentado: no se
  // duerme y se re-chequea el comando remoto para detectar el "OFF".
  // (En banco/isla no aplica: no hay nube que re-chequear; la válvula se
  //  controla directo por BLE.)
  if (valveActive() && millis() >= bleWindowEnd) {
    // Safety: si la válvula lleva abierta más de VALVE_MAX_OPEN_MIN, cerrar.
#if VALVE_MAX_OPEN_MIN > 0
    if (valveOpenedAt > 0 &&
        (millis() - valveOpenedAt) > (unsigned long)VALVE_MAX_OPEN_MIN * 60000UL) {
      Serial.printf("[VALVE] Safety: máximo %d min alcanzado, cerrando\n",
                    VALVE_MAX_OPEN_MIN);
      valveSet(false);
    } else
#endif
    {
      bleWindowEnd = millis() + VALVE_RECHECK_MS;
      String valveState;
      bool gotValve = cloudFetchValve(valveState);
      if (!gotValve && ltePowerOn()) {
        gotValve = lteCloudFetchConfig("valveState", valveState);
        lteDisconnect();
      }
      if (gotValve && valveState != "ON") {
        valveSet(false);
      }
    }
  }
#endif

  #if !DEBUG_ALWAYS_ON
  // Modo banco/pruebas: USB puesto. Se detecta como batería llena (≥4,15 V,
  // cargando por USB) o sin batería conectada (≈0 V). Solo con una batería
  // real en rango entra el ciclo normal de deep sleep. En banco/isla no se
  // duerme nunca: el BLE debe quedar siempre disponible.
  bool benchPower = lastBatteryVoltage >= 4.15f || lastBatteryVoltage < 0.5f;
  if (benchPower && millis() >= bleWindowEnd) {
    bleWindowEnd = millis() + BLE_KEEP_ALIVE_MS;
  }
  if (millis() >= bleWindowEnd
#if VALVE_KEEP_AWAKE
      && !valveActive()
#endif
      && !benchPower
  ) {
    Serial.printf("[PWR] Batería %.2fV, entrando deep sleep\n", lastBatteryVoltage);
    esp_deep_sleep((uint64_t)settings().samplingIntervalMin * 60ULL * 1000000ULL);
  }
  delay(10);
#endif
}
