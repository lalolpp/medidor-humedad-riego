#include "sensor.h"
#include "config.h"
#include <Arduino.h>
#include <OneWire.h>
#include <DallasTemperature.h>
#include <WiFi.h>
#include <math.h>

static OneWire oneWire(PIN_SOIL_TEMP);
static DallasTemperature tempSensors(&oneWire);

// Pads de configuración del perfil: pin ADC, profundidad (cm), calibración
// SECO (0 %) y HUMEDO (100 %). Orden coherente con config.h.
static const uint8_t kSoilPins[SOIL_PROFILE_COUNT] = {
    SOIL_PIN_0, SOIL_PIN_1, SOIL_PIN_2,
    SOIL_PIN_3, SOIL_PIN_4, SOIL_PIN_5};
static const uint16_t kSoilDepth[SOIL_PROFILE_COUNT] = {
    SOIL_DEPTH_0, SOIL_DEPTH_1, SOIL_DEPTH_2,
    SOIL_DEPTH_3, SOIL_DEPTH_4, SOIL_DEPTH_5};
static const float kCalSeco[SOIL_PROFILE_COUNT] = {
    SOIL_CAL_SECO_0, SOIL_CAL_SECO_1, SOIL_CAL_SECO_2,
    SOIL_CAL_SECO_3, SOIL_CAL_SECO_4, SOIL_CAL_SECO_5};
static const float kCalHumedo[SOIL_PROFILE_COUNT] = {
    SOIL_CAL_HUMEDO_0, SOIL_CAL_HUMEDO_1, SOIL_CAL_HUMEDO_2,
    SOIL_CAL_HUMEDO_3, SOIL_CAL_HUMEDO_4, SOIL_CAL_HUMEDO_5};

static float readBatteryVoltage() {
  uint32_t raw = 0;
  for (uint8_t i = 0; i < 8; i++) raw += analogRead(PIN_BATTERY_ADC);
  raw /= 8;
  return (float)raw * BATTERY_REF_VOLTAGE / 4095.0f * BATTERY_DIVIDER_GAIN;
}

static float batteryLevel(float voltage) {
  float full = BATTERY_FULL_VOLTAGE_MV / 1000.0f;
  float empty = BATTERY_EMPTY_VOLTAGE_MV / 1000.0f;
  if (voltage >= full) return 1.0f;
  if (voltage <= empty) return 0.0f;
  return (voltage - empty) / (full - empty);
}

static float readSoilTemp() {
  tempSensors.requestTemperatures();
  float t = tempSensors.getTempCByIndex(0);
  if (t == DEVICE_DISCONNECTED_C) return NAN;
  return t;
}

// Lee un canal con suavizado (promedio de N muestras).
static uint32_t readRaw(uint8_t pin) {
  uint32_t raw = 0;
  for (uint8_t i = 0; i < 8; i++) raw += analogRead(pin);
  return raw / 8;
}

// Detecta si el pin tiene un sensor conectado: un pin flotante (sin sensor)
// lee inestable. Dos lecturas separadas por 5 ms deberían casi coincidir si hay
// sensor alimentado; si difieren mucho, se trata como "no conectado".
static bool readingIsStable(uint8_t pin) {
  uint32_t a = readRaw(pin);
  delay(5);
  uint32_t b = readRaw(pin);
  uint32_t d = a > b ? a - b : b - a;
  return d <= SOIL_FLOAT_THRESHOLD;
}

float soilHumidityForIndex(uint8_t idx, uint32_t raw) {
  if (idx >= SOIL_PROFILE_COUNT) return NAN;
  float seco = kCalSeco[idx];
  float humedo = kCalHumedo[idx];
  if (seco <= humedo) return 100.0f;
  // A mayor humedad, menor lectura (capacitivo). Donde el cable da lectura
  // alta en seco, escalar invertido.
  float pct = 100.0f * (seco - (float)raw) / (seco - humedo);
  if (pct < 0.0f) pct = 0.0f;
  if (pct > 100.0f) pct = 100.0f;
  return pct;
}

void sensorInit() {
  for (uint8_t i = 0; i < SOIL_PROFILE_COUNT; i++) {
    analogSetPinAttenuation(kSoilPins[i], ADC_11db);
  }
  analogSetPinAttenuation(PIN_BATTERY_ADC, ADC_11db);
  // Alimentación conmutada de los sensores: apagada por defecto. Solo se
  // enciende el instante de leer (readSensor), de modo que un sensor conectado
  // no afecta al arranque/boot del ESP32.
  pinMode(SOIL_PWR_PIN, OUTPUT);
  digitalWrite(SOIL_PWR_PIN, LOW);
  tempSensors.begin();
  pinMode(PIN_LTE_PWR, OUTPUT);
  digitalWrite(PIN_LTE_PWR, LOW);
}

SensorReading readSensor() {
  SensorReading r = {};
  float sum = 0.0f;
  uint8_t active = 0;
  // Enciende los sensores (GPIO4 HIGH → transistor conduce → sensor recibe 3V3)
  digitalWrite(SOIL_PWR_PIN, HIGH);
  delay(50);  // Tiempo de estabilización del sensor
  for (uint8_t i = 0; i < SOIL_PROFILE_COUNT; i++) {
    if (!readingIsStable(kSoilPins[i])) {
      // Pin flotante (sin sensor conectado): no entra en el promedio.
      r.humidityByDepth[i] = NAN;
      r.depthCm[i] = kSoilDepth[i];
      Serial.printf("[SOIL] pin=%u prof=%ucm sin sensor (flotante)\n",
                    kSoilPins[i], kSoilDepth[i]);
      continue;
    }
    uint32_t raw = readRaw(kSoilPins[i]);
    if (raw < SOIL_ZERO_ADC) {
      // Pin estable pero sin señal (ADC ~0): tampoco es un sensor real.
      r.humidityByDepth[i] = NAN;
      r.depthCm[i] = kSoilDepth[i];
      Serial.printf("[SOIL] pin=%u prof=%ucm sin sensor (sin señal, ADC=%u)\n",
                    kSoilPins[i], kSoilDepth[i], raw);
      continue;
    }
    float pct = soilHumidityForIndex(i, raw);
    r.humidityByDepth[i] = pct;
    r.depthCm[i] = kSoilDepth[i];
    sum += pct;
    active++;
    Serial.printf("[SOIL] pin=%u prof=%ucm ADC=%u hum=%.0f%%\n",
                  kSoilPins[i], kSoilDepth[i], raw, pct);
  }
  // Promedio solo sobre los sensores realmente conectados.
  r.humidityPercent = active > 0 ? sum / (float)active : 0.0f;
  // Apaga los sensores para ahorrar batería
  digitalWrite(SOIL_PWR_PIN, LOW);
  r.soilTempC = readSoilTemp();
  r.batteryVoltage = readBatteryVoltage();
  r.batteryLevel01 = batteryLevel(r.batteryVoltage);
  r.rssi = (WiFi.status() == WL_CONNECTED) ? WiFi.RSSI() : -127;
  r.timestampSec = (uint32_t)time(nullptr);
  return r;
}
