#include "lte_cloud.h"
#include "config.h"
#include "lte.h"
#include "storage.h"
#include "profile_payload.h"
#include <ArduinoJson.h>

static const char *kTokenHost = "identitytoolkit.googleapis.com";
static const char *kDbHost = "firestore.googleapis.com";

// Petición HTTPS por el módem con body JSON opcional. Devuelve true si se
// completó; el código HTTP queda en `code`.
static bool lteRequest(const char *method, const char *host, const String &path,
                       const String &bearer, const String &body, int &code,
                       String &respBody) {
  if (!ltePowerOn()) return false;
  return lteHttpsRequest(method, host, path, bearer, body, code, respBody);
}

// Token de ID de Firebase resuelto por LTE.
static bool lteFetchToken(String &token) {
  String path = String("/v1/accounts:signInWithPassword?key=") + FIREBASE_API_KEY;
  String payload = String("{\"email\":\"") + FIREBASE_AUTH_EMAIL +
                   "\",\"password\":\"" + FIREBASE_AUTH_PASSWORD +
                   "\",\"returnSecureToken\":true}";
  int code;
  String resp;
  if (!lteRequest("POST", kTokenHost, path, "", payload, code, resp)) return false;
  if (code != 200) {
    Serial.printf("[LTE] token error HTTP %d\n", code);
    return false;
  }
  JsonDocument doc;
  if (deserializeJson(doc, resp)) return false;
  token = doc["idToken"] | "";
  return !token.isEmpty();
}

static String firestoreBase() {
  return String("/v1/projects/medidor-de-humedad/databases/(default)/documents");
}

static String isoUtcNow() {
  time_t t = time(nullptr);
  if (t < 100000) return String("");  // reloj aún sin ajustar
  struct tm tm;
  gmtime_r(&t, &tm);
  char buf[32];
  snprintf(buf, sizeof(buf), "%04d-%02d-%02dT%02d:%02d:%02dZ",
           tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday, tm.tm_hour, tm.tm_min, tm.tm_sec);
  return String(buf);
}

bool lteCloudPublish(const SensorReading &r, uint16_t intervalMin, float daysNoSun) {
  String token;
  if (!lteFetchToken(token)) return false;

  // POST devices/{id}/readings
  {
    String path = firestoreBase() + "/devices/" + settings().deviceId + "/readings";
    JsonDocument doc;
    JsonObject f = doc["fields"].to<JsonObject>();
    f["humidity"]["doubleValue"] = r.humidityPercent;
    f["soilTemp"]["doubleValue"] = isnan(r.soilTempC) ? -127.0 : r.soilTempC;
    f["batteryV"]["doubleValue"] = r.batteryVoltage;
    f["batteryLevel"]["doubleValue"] = r.batteryLevel01;
    f["rssi"]["integerValue"] = String(r.rssi);
    f["intervalMin"]["integerValue"] = String(intervalMin);
    f["autonomyDays"]["doubleValue"] = daysNoSun;
    f["ts"]["integerValue"] = String((long)r.timestampSec);
    addSoilProfile(f, r);
    String payload;
    serializeJson(doc, payload);
    int code;
    String resp;
    if (!lteRequest("POST", kDbHost, path, token, payload, code, resp)) return false;
    if (!(code >= 200 && code < 300)) return false;
  }

  // PATCH devices/{id} (meta)
  {
    String path = firestoreBase() + "/devices/" + settings().deviceId;
    path += "?updateMask.fieldPaths=humidity&updateMask.fieldPaths=soilTemp";
    path += "&updateMask.fieldPaths=batteryLevel&updateMask.fieldPaths=rssi";
    path += "&updateMask.fieldPaths=intervalMin&updateMask.fieldPaths=autonomyDays";
    path += "&updateMask.fieldPaths=soilProfile&updateMask.fieldPaths=hasSoilProfile";
    path += "&updateMask.fieldPaths=lastReportAt";
    JsonDocument doc;
    JsonObject f = doc["fields"].to<JsonObject>();
    f["humidity"]["doubleValue"] = r.humidityPercent;
    f["soilTemp"]["doubleValue"] = isnan(r.soilTempC) ? -127.0 : r.soilTempC;
    f["batteryLevel"]["doubleValue"] = r.batteryLevel01;
    f["rssi"]["integerValue"] = String(r.rssi);
    f["intervalMin"]["integerValue"] = String(intervalMin);
    f["autonomyDays"]["doubleValue"] = daysNoSun;
    f["hasSoilProfile"]["booleanValue"] = true;
    addSoilProfile(f, r);
    String now = isoUtcNow();
    if (!now.isEmpty()) f["lastReportAt"]["stringValue"] = now;
    String payload;
    serializeJson(doc, payload);
    int code;
    String resp;
    if (!lteRequest("PATCH", kDbHost, path, token, payload, code, resp)) return false;
    if (!(code >= 200 && code < 300)) return false;
  }

  return true;
}

bool lteCloudFetchConfig(const char *field, String &out) {
  String token;
  if (!lteFetchToken(token)) return false;

  String path = firestoreBase() + "/devices/" + settings().deviceId + "/config/current";
  int code;
  String resp;
  if (!lteRequest("GET", kDbHost, path, token, "", code, resp)) return false;
  if (code != 200) return false;

  JsonDocument doc;
  if (deserializeJson(doc, resp)) return false;
  out = doc["fields"][field]["integerValue"] | "";
  if (out.isEmpty()) out = doc["fields"][field]["stringValue"] | "";
  return !out.isEmpty();
}
