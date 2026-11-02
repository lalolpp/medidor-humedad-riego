#include "readings_store.h"
#include "config.h"
#include <LittleFS.h>
#include <ArduinoJson.h>
#include <algorithm>
#include <vector>

static bool ready = false;

static String todayFile() {
  time_t t = time(nullptr);
  struct tm tm;
  localtime_r(&t, &tm);
  char name[40];
  snprintf(name, sizeof(name), "%s/h-%04d%02d%02d.jsonl",
           HISTORY_DIR, tm.tm_year + 1900, tm.tm_mon + 1, tm.tm_mday);
  return String(name);
}

static void trimOldFiles() {
  File dir = LittleFS.open(HISTORY_DIR);
  if (!dir) return;
  std::vector<String> files;
  File f = dir.openNextFile();
  while (f) {
    if (!f.isDirectory()) files.push_back(String(f.name()));
    f.close();
    f = dir.openNextFile();
  }
  dir.close();
  std::sort(files.begin(), files.end());
  while ((int)files.size() > HISTORY_MAX_FILES) {
    LittleFS.remove(files[0]);
    files.erase(files.begin());
  }
}

void readingsInit() {
  if (!LittleFS.begin(true)) return;
  // Self-heal: si la partición quedó corrupta (por ejemplo tras llenarse),
  // una escritura de prueba falla y se reformatea antes de seguir usándola.
  bool healthy = false;
  {
    File probe = LittleFS.open("/.health", "w");
    if (probe) {
      healthy = probe.print("ok");
      probe.close();
    }
  }
  if (!healthy) {
    Serial.println("[HIST] FS corrupto, formateando partición…");
    LittleFS.format();
    if (!LittleFS.begin(true)) return;
    File probe = LittleFS.open("/.health", "w");
    if (probe) {
      healthy = probe.print("ok");
      probe.close();
    }
    if (!healthy) {
      Serial.println("[HIST] FS sigue sin poder escribir, historial offline");
      return;
    }
  }
  LittleFS.remove("/.health");
  if (!LittleFS.exists(HISTORY_DIR)) LittleFS.mkdir(HISTORY_DIR);
  ready = true;
}

void readingsAppend(const SensorReading &r, uint16_t intervalMin) {
  if (!ready) return;
  String name = todayFile();
  // Recicla el archivo diario si ya creció demasiado, para no llenar la
  // partición LittleFS (el archivo no puede salir con tamaño ilimitado).
  if (LittleFS.exists(name)) {
    File f = LittleFS.open(name, "r");
    if (f) {
      size_t sz = f.size();
      f.close();
      if (sz >= HISTORY_FILE_MAX_BYTES) {
        Serial.printf("[HIST] archivo %s en %u B, reciclando\n",
                      name.c_str(), (unsigned)sz);
        LittleFS.remove(name);
      }
    }
  }
  // Guard: nunca escribir si queda poco espacio libre; un LittleFS lleno
  // revienta en lfs_alloc (panic IntegerDivideByZero) y deja el nodo en
  // bootloop. En vez de saltar el registro, se recicla el archivo histórico
  // más antiguo para dejar margen y poder seguir guardando.
  const size_t freeBytes = LittleFS.totalBytes() - LittleFS.usedBytes();
  if (freeBytes < 16384) {
    Serial.printf("[HIST] espacio libre bajo (%u B), reciclando archivo viejo\n",
                  (unsigned)freeBytes);
    File dir = LittleFS.open(HISTORY_DIR);
    String oldest;
    if (dir) {
      File f = dir.openNextFile();
      while (f) {
        if (!f.isDirectory()) oldest = String(f.name());
        f.close();
        f = dir.openNextFile();
      }
      dir.close();
    }
    if (oldest.isEmpty()) return;
    LittleFS.remove(oldest);
    Serial.printf("[HIST] liberado %s\n", oldest.c_str());
    const size_t freed = LittleFS.totalBytes() - LittleFS.usedBytes();
    if (freed < 16384) return;  // partición realmente llena: no arriesgar
  }
  File file = LittleFS.open(name, "a");
  if (!file) return;
  JsonDocument doc;
  doc["t"] = (unsigned long)r.timestampSec;
  doc["h"] = r.humidityPercent;
  float st = isnan(r.soilTempC) ? -127.0f : r.soilTempC;
  doc["st"] = st;
  doc["bV"] = r.batteryVoltage;
  doc["bL"] = r.batteryLevel01;
  doc["rssi"] = r.rssi;
  doc["int"] = intervalMin;
  JsonObject prof = doc["soilProfile"].to<JsonObject>();
  for (uint8_t i = 0; i < SOIL_PROFILE_COUNT; i++) {
    if (isnan(r.humidityByDepth[i])) continue;
    char key[12];
    snprintf(key, sizeof(key), "%u", r.depthCm[i]);
    prof[key] = r.humidityByDepth[i];
  }
  String json;
  serializeJson(doc, json);
  file.print(json);
  file.print("\n");
  file.close();
  trimOldFiles();
}

size_t readingsCount() {
  if (!ready) return 0;
  size_t n = 0;
  File dir = LittleFS.open(HISTORY_DIR);
  if (!dir) return 0;
  File f = dir.openNextFile();
  while (f) {
    if (!f.isDirectory()) {
      while (f.available()) {
        if (f.read() == '\n') n++;
      }
    }
    f.close();
    f = dir.openNextFile();
  }
  dir.close();
  return n;
}

// La serialización es stateless: cada chunk escanea LittleFS desde la lectura
// `start` y emite hasta llenar el buffer. Es O(n) por chunk (re-lectura), pero
// robusta: no mantiene cursor persistente que pueda desincronizarse o devolver
// chunks vacíos al connectar dos clientes seguidos.

size_t readingsSerializeChunk(size_t start, char *buffer, size_t bufferLen,
                              size_t *emittedOut) {
  if (emittedOut) *emittedOut = 0;
  if (!ready || bufferLen < 4) return 0;

  // Lista de archivos ordenada (LittleFS no garantiza orden de lectura).
  std::vector<String> files;
  File dir = LittleFS.open(HISTORY_DIR);
  if (!dir) return 0;
  File f = dir.openNextFile();
  while (f) {
    if (!f.isDirectory()) files.push_back(String(f.name()));
    f.close();
    f = dir.openNextFile();
  }
  dir.close();
  std::sort(files.begin(), files.end());

  size_t index = 0;   // lectura actual (para saltar hasta `start`)
  size_t written = 1; // abre con '['
  size_t emitted = 0;
  buffer[0] = '[';

  for (const String &name : files) {
    File file = LittleFS.open(name, "r");
    if (!file) continue;
    String line;
    while (file.available()) {
      char c = (char)file.read();
      if (c == '\n') {
        if (line.length() > 4) {
          if (index >= start) {
            const size_t need = line.length() + (emitted > 0 ? 1 : 0);
            if (written + need + 2 >= bufferLen) {
              // Buffer lleno: el siguiente chunk retoma desde aquí.
              file.close();
              buffer[written++] = ']';
              buffer[written] = '\0';
              if (emittedOut) *emittedOut = emitted;
              return written;
            }
            if (emitted > 0) buffer[written++] = ',';
            memcpy(buffer + written, line.c_str(), line.length());
            written += line.length();
            emitted++;
          }
          index++;
        }
        line = "";
      } else {
        line += c;
      }
    }
    file.close();
  }

  buffer[written++] = ']';
  buffer[written] = '\0';
  if (emittedOut) *emittedOut = emitted;
  return written;
}

void readingsHistoryReset() {
  // Stateless: no hace falta reiniciar nada. Se mantiene para que los
  // callbacks de BLE sigan compilando sin cambiar el contrato.
}

size_t readingsVisitRange(uint32_t lowerTs, uint32_t upperTs,
                          const std::function<bool(const StoredReading &)> &cb) {
  if (!ready || !cb) return 0;
  size_t visited = 0;

  std::vector<String> files;
  File dir = LittleFS.open(HISTORY_DIR);
  if (!dir) return 0;
  File f = dir.openNextFile();
  while (f) {
    if (!f.isDirectory()) files.push_back(String(f.name()));
    f.close();
    f = dir.openNextFile();
  }
  dir.close();
  std::sort(files.begin(), files.end());

  for (const String &name : files) {
    File file = LittleFS.open(name, "r");
    if (!file) continue;
    String line;
    while (file.available()) {
      char c = (char)file.read();
      if (c == '\n') {
        if (line.length() > 4) {
          JsonDocument doc;
          if (!deserializeJson(doc, line)) {
            StoredReading sr;
            sr.r.timestampSec = doc["t"].as<uint32_t>();
            sr.r.humidityPercent = doc["h"].as<float>();
            sr.r.soilTempC = doc["st"].as<float>();
            sr.r.batteryVoltage = doc["bV"].as<float>();
            sr.r.batteryLevel01 = doc["bL"].as<float>();
            sr.r.rssi = doc["rssi"].as<int32_t>();
            sr.intervalMin = (uint16_t)doc["int"].as<uint32_t>();
            if (doc["soilProfile"].is<JsonObject>()) {
              for (JsonPair kv : doc["soilProfile"].as<JsonObject>()) {
                int depth = atoi(kv.key().c_str());
                for (uint8_t i = 0; i < SOIL_PROFILE_COUNT; i++) {
                  if ((int)sr.r.depthCm[i] == depth) {
                    sr.r.humidityByDepth[i] = kv.value().as<float>();
                    break;
                  }
                }
              }
            }
            if (sr.r.timestampSec > lowerTs && sr.r.timestampSec < upperTs) {
              visited++;
              if (!cb(sr)) {
                file.close();
                return visited;
              }
            }
          }
        }
        line = "";
      } else {
        line += c;
      }
    }
    file.close();
  }
  return visited;
}
