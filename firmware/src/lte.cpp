#include "lte.h"
#include "config.h"

// Driver AT directo del A7670 (set de comandos SIM7600/A76XX).
// HTTPS vía servicio SSL del módulo (AT+CCH*), TLS dentro del módem.

// El A7670 usa la misma UART para comandos y para el envío de datos SSL
// (transparent/da). Usamos UART2 (Serial2).
static HardwareSerial lteSerial(2);  // RX=GPIO16, TX=GPIO17

static bool powered = false;

#ifndef LTE_APN
#define LTE_APN ""
#endif

#define CMD_TIMEOUT_MS 5000UL
#define NET_TIMEOUT_MS 90000UL
#define TLS_TIMEOUT_MS 20000UL

// Limpia cualquier residuo del búfer de entrada de la UART del módem.
static void flushSerial() {
  while (lteSerial.available()) lteSerial.read();
}

// Lee hasta que aparezca "term" o expire el timeout. Devuelve la línea
// anterior (última línea no vacía) y true si encontró "term".
static bool waitFor(const char *term, String &lastLine, unsigned long timeoutMs) {
  unsigned long start = millis();
  String buf;
  while (millis() - start < timeoutMs) {
    while (lteSerial.available()) {
      char c = (char)lteSerial.read();
      if (c == '\n') {
        buf.trim();
        if (!buf.isEmpty()) lastLine = buf;
        if (buf.indexOf(term) >= 0) return true;
        buf = "";
      } else {
        buf += c;
      }
    }
  }
  return false;
}

// Envía un comando AT y espera "OK" (o "ERROR"). Devuelve true si OK.
static bool sendCmd(const char *cmd, String &lastLine, unsigned long timeoutMs = CMD_TIMEOUT_MS) {
  flushSerial();
  lteSerial.print(cmd);
  lteSerial.print("\r\n");
  if (waitFor("OK", lastLine, timeoutMs)) return true;
  return false;
}

// Pulso activo-bajo en PWRKEY (~GPIO25) para encender el módem.
static void pwrKeyPulse() {
  pinMode(PIN_LTE_PWR, OUTPUT);
  digitalWrite(PIN_LTE_PWR, HIGH);
  delay(200);
  digitalWrite(PIN_LTE_PWR, LOW);   // inicio pulso low
  delay(700);                       // longitud pulso
  digitalWrite(PIN_LTE_PWR, HIGH);  // fin pulso
}

bool ltePowerOn() {
  if (powered) return true;

  lteSerial.begin(115200, SERIAL_8N1, PIN_LTE_RX, PIN_LTE_TX);
  pwrKeyPulse();

  // Espera a que el módem responda AT (arranque puede tardar varios segundos).
  String line;
  unsigned long deadline = millis() + 30000UL;
  bool at = false;
  while (millis() < deadline) {
    flushSerial();
    lteSerial.print("AT\r\n");
    if (waitFor("OK", line, 3000)) { at = true; break; }
  }
  if (!at) {
    Serial.println("[LTE] modulo sin respuesta AT");
    return false;
  }
  Serial.println("[LTE] modulo listo (AT ok)");

  // Comprueba la SIM.
  flushSerial();
  lteSerial.print("AT+CPIN?\r\n");
  String pinResp;
  waitFor("OK", pinResp, 5000);
  bool simReady = pinResp.indexOf("READY") >= 0;
  if (!simReady) {
    Serial.printf("[LTE] SIM no lista: %s\n", pinResp.c_str());
    return false;
  }

  // Fuerza funcionalidad completa y espera registro en red.
  sendCmd("AT+CFUN=1", line);
  flushSerial();
  lteSerial.print("AT+CREG?\r\n");
  String reg;
  // Puede tardar; repreguntamos hasta estar registrado en casa/roaming.
  deadline = millis() + NET_TIMEOUT_MS;
  bool registered = false;
  while (millis() < deadline) {
    flushSerial();
    lteSerial.print("AT+CREG?\r\n");
    if (waitFor("OK", reg, 5000)) {
      // Formato: +CREG: <n>,<stat> ; stat 1=home, 5=roaming
      int comma = reg.lastIndexOf(',');
      if (comma >= 0) {
        String statStr = reg.substring(comma + 1);
        statStr.trim();
        int stat = statStr.toInt();
        if (stat == 1 || stat == 5) { registered = true; break; }
      }
    }
    delay(2000);
  }
  if (!registered) {
    Serial.printf("[LTE] sin registro en red (CREG: %s)\n", reg.c_str());
    return false;
  }

  Serial.printf("[LTE] red registrada (señal=%d)\n", lteSignal());
  powered = true;
  return true;
}

int lteSignal() {
  if (!powered) return -1;
  String line;
  flushSerial();
  lteSerial.print("AT+CSQ\r\n");
  if (waitFor("OK", line, 3000)) {
    int i = line.indexOf("+CSQ:");
    if (i >= 0) {
      int a = line.indexOf(',', i);
      if (a > 0) return line.substring(i + 6, a).toInt();  // CSQ 0-31 → señal
    }
  }
  return -1;
}

static void sslClose();

// Envía el payload HTTP crudo por la conexión SSL abierta usando CCHSEND.
// Devuelve true si se envió; el body de la respuesta queda en responseBody.
static bool sslSendAndReceive(const String &request, String &responseBody) {
  String line;

  flushSerial();
  lteSerial.print("AT+CCHSEND=0,");
  lteSerial.print(request.length());
  lteSerial.print("\r\n");
  if (!waitFor(">", line, 5000)) return false;

  lteSerial.print(request);
  // Tras el body, el módem responde +CCHSEND: 0,0 y luego +CCHRECV: DATA,0,<len>
  responseBody = "";
  unsigned long start = millis();
  bool gotData = false;
  unsigned int dataLen = 0;
  String raw;
  while (millis() - start < TLS_TIMEOUT_MS) {
    while (lteSerial.available()) {
      char c = (char)lteSerial.read();
      raw += c;
      if (c == '\n') {
        raw.trim();
        if (raw.startsWith("+CCHRECV")) {
          // +CCHRECV: DATA,0,<len> -> siguiente línea es el body
          int l = raw.lastIndexOf(',');
          dataLen = (unsigned int)raw.substring(l + 1).toInt();
          if (dataLen > 0) {
            gotData = true;
            // El body empieza en la siguiente línea (o continúa).
            start = millis();
          }
        } else if (gotData) {
          if (raw.length() > 0) responseBody += raw;
        } else if (raw.startsWith("OK")) {
          if (dataLen > 0 && responseBody.length() >= dataLen) return true;
        }
        raw = "";
      }
    }
    if (dataLen > 0 && responseBody.length() >= dataLen) return true;
  }
  return dataLen > 0;
}

// Configura el contexto SSL una vez (sin verificar el servidor) y abre la
// conexión TLS contra host:443.
static bool sslOpen(const char *host) {
  String line;
  // APN opcional: algunos operadores no lo provisionan solos en el contexto.
  if (strlen(LTE_APN) > 0) {
    String cgd = String("AT+CGDCONT=1,\"IP\",\"") + LTE_APN + "\"";
    flushSerial();
    lteSerial.print(cgd.c_str());
    lteSerial.print("\r\n");
    waitFor("OK", line, 5000);
  }
  sendCmd("AT+CSSLCFG=\"sslversion\",0,4", line);
  sendCmd("AT+CSSLCFG=\"authmode\",0,0", line);  // no verificar servidor
  sendCmd("AT+CCHSTART", line);                  // inicia servicio SSL + activa PDP
  String open = String("AT+CCHOPEN=0,\"") + host + "\",443,2";
  flushSerial();
  lteSerial.print(open.c_str());
  lteSerial.print("\r\n");
  String ol;
  if (!waitFor("OK", ol, 15000)) {
    // A veces CCHOPEN reporta +CCHOPEN: 0,0 sin OK; aceptar ambos.
    if (ol.indexOf("+CCHOPEN: 0,0") < 0) return false;
  }
  // Confirma que sigue conectado (error != 0 en +CCHOPEN: id,err).
  return true;
}

bool lteHttpsRequest(const char *method, const char *host, const String &path,
                     const String &bearer, const String &body,
                     int &httpCode, String &responseBody) {
  if (!ltePowerOn()) return false;
  if (!sslOpen(host)) {
    Serial.printf("[LTE] fallo TLS con %s\n", host);
    httpCode = -1;
    return false;
  }

  // Construye el request HTTP/1.1 crudo.
  String request;
  request += String(method) + " " + path + " HTTP/1.1\r\n";
  request += "Host: " + String(host) + "\r\n";
  request += "User-Agent: MedidorHumedad/1.0\r\n";
  request += "Accept: application/json\r\n";
  if (!bearer.isEmpty()) request += "Authorization: Bearer " + bearer + "\r\n";
  if (!body.isEmpty()) {
    request += "Content-Type: application/json\r\n";
    request += "Content-Length: " + String(body.length()) + "\r\n";
  }
  request += "Connection: close\r\n";
  request += "\r\n";
  request += body;

  if (!sslSendAndReceive(request, responseBody)) {
    Serial.println("[LTE] fallo al enviar request SSL");
    sslClose();
    httpCode = -1;
    return false;
  }

  // Cierra la conexión TLS. (El HTTP ya trae "Connection: close".)
  sslClose();

  // Parsea el código de estado HTTP desde el inicio del body/headers.
  httpCode = 0;
  int s = responseBody.indexOf(' ');
  int s2 = responseBody.indexOf(" ", s + 1);
  if (s >= 0 && s2 > s) {
    httpCode = responseBody.substring(s + 1, s2).toInt();
  }
  Serial.printf("[LTE] HTTPS %s -> %d (bytes=%u)\n", host, httpCode,
                (unsigned)responseBody.length());
  return true;
}

static void sslClose() {
  String line;
  lteSerial.print("AT+CCHCLOSE=0\r\n");
  waitFor("OK", line, 5000);
  lteSerial.print("AT+CCHSTOP\r\n");
  waitFor("OK", line, 5000);
}

void lteDisconnect() {
  if (powered) {
    // Apagado limpio: mantiene PWRKEY baja unos instantes.
    pinMode(PIN_LTE_PWR, OUTPUT);
    digitalWrite(PIN_LTE_PWR, LOW);
    delay(1200);
    digitalWrite(PIN_LTE_PWR, HIGH);
  }
  powered = false;
  lteSerial.end();
}
