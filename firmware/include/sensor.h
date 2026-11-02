#pragma once

#include <stdint.h>

// Número máximo de sensores de humedad del perfil de suelo.
#ifndef SOIL_PROFILE_COUNT
#define SOIL_PROFILE_COUNT 6
#endif

struct SensorReading {
  // Humedad por profundidad (cm -> %) de los SOIL_PROFILE_COUNT sensores.
  float humidityByDepth[SOIL_PROFILE_COUNT];
  uint16_t depthCm[SOIL_PROFILE_COUNT];
  // Promedio de los sensores del perfil (retrocompatibilidad con `humidity`).
  float humidityPercent;
  float soilTempC;
  float batteryVoltage;
  float batteryLevel01;
  int32_t rssi;
  uint32_t timestampSec;
};

void sensorInit();
SensorReading readSensor();

// Calibración individual: convierte la lectura cruda (0..4095) de un sensor a
// porcentaje de humedad interpolando entre sus valores SECO (0 %) y HUMEDO
// (100 %). Devuelve 0..100, clampeado.
float soilHumidityForIndex(uint8_t idx, uint32_t raw);
