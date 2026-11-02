#pragma once

#include <ArduinoJson.h>
#include "sensor.h"

// Añade el perfil de humedad por profundidad a `fields` (objeto Firestore
// `fields`) como `soilProfile` = { "<depthCm>": { "doubleValue": pct } }.
// El frontend (Reading.fromJsonMap) ya entiende este campo.
inline void addSoilProfile(ArduinoJson::JsonObject &fields,
                           const SensorReading &r) {
  auto profile = fields["soilProfile"].to<ArduinoJson::JsonObject>();
  for (uint8_t i = 0; i < SOIL_PROFILE_COUNT; i++) {
    if (isnan(r.humidityByDepth[i])) continue;
    char key[12];
    snprintf(key, sizeof(key), "%u", r.depthCm[i]);
    profile[key]["doubleValue"] = r.humidityByDepth[i];
  }
}
