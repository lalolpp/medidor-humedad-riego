#pragma once

#include <Arduino.h>
#include "sensor.h"

// Publicación a Firebase a través del módulo celular A7670 (LTE) como
// transporte de respaldo cuando no hay WiFi (o al usar LTE de forma primaria).
//
// Reproduce la lógica de cloud.cpp pero enrutando HTTPClient sobre el cliente
// TLS del módem (TinyGSM + ESP_SSLClient), sin tocar el stack WiFi.

// Intenta publicar la lectura y la meta del device por LTE. Devuelve true si
// el POST de la lectura y la actualización de meta fueron aceptados.
bool lteCloudPublish(const SensorReading &r, uint16_t intervalMin, float daysNoSun);

// Lee config/current (login + intervalo) por LTE. Devuelve el intervalo en
// minutos o `fallback` si no hay red/configuración. Sufijo para seleccionar
// el campo: "intervalMin", "valveState" u otros.
bool lteCloudFetchConfig(const char *field, String &out);
