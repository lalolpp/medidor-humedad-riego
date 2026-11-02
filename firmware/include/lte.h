#pragma once

#include <Arduino.h>

// Control del módulo celular A7670 Cat1 (compatible con set AT SIM7600/A76XX)
// como transporte de publicación/respaldo cuando no hay WiFi.
//
// HTTPS se hace EN EL MÓDULO mediante el servicio SSL de la serie A76XX
// (AT+CSSLCFG / AT+CCHSTART / AT+CCHOPEN / AT+CCHSEND / AT+CCHRECV): el TLS
// corre dentro del módem, no en el ESP32 (ahorro de RAM y batería). Cada
// petición abre una conexión TLS, envía el request HTTP, lee la respuesta y
// la cierra.
//
// Uso típico en un ciclo de nube (ver src/lte_cloud.cpp):
//   if (ltePowerOn()) {          // enciende + registra red
//     if (lteHttpsRequest(method, host, path, bearer, jsonBody, respCode, respBody)) {
//       ... respCode==200 → ok ...
//     }
//     lteDisconnect();           // apaga el módem (ahorro de batería)
//   }

// Enciende el módem (pulso PWRKEY), espera respuesta AT y registro en red.
// Devuelve false si no hay módem o no hay cobertura.
bool ltePowerOn();

// Realiza una petición HTTPS hacia `host` (ej: firestore.googleapis.com) con
// path (ej: /v1/...), opcional bearer token y body JSON (o vacío).
// Rellena `httpCode` (200…) y `responseBody`. Devuelve true si se completó y
// hubo respuesta; consulta httpCode para el resultado HTTP real.
bool lteHttpsRequest(const char *method,   // "GET" | "POST" | "PATCH"
                     const char *host,
                     const String &path,   // "/v1/...?..."
                     const String &bearer, // "" si no aplica
                     const String &body,   // "" si no aplica (GET)
                     int &httpCode,
                     String &responseBody);

// Nivel de señal certificado por el módem (0–99) o -1 si no hay módem.
int lteSignal();

// Apaga el módem y libera la UART (ahorro de batería).
void lteDisconnect();
