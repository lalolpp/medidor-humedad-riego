# Guía de prueba en banco — A7670 Cat1 LTE (driver AT + TLS en módulo)

Objetivo: validar el respaldo LTE del nodo **en banco** antes de llevarlo a
terreno. Esta guía cubre (A) probar el módulo a mano con un terminal AT para
confirmar la ruta que implementa `src/lte.cpp`, y (B) ejecutar el firmware en
modo banco (`esp32dev_ota_debug`) y observar por monitor serial.

Referencia de firmware:
- `include/lte.h` / `src/lte.cpp` — driver AT puro (HTTPS vía servicio SSL `AT+CCH*`)
- `include/lte_cloud.cpp` — Firebase por LTE
- Pines: `PIN_LTE_PWR=25`, `PIN_LTE_TX=17`, `PIN_LTE_RX=16` (ver `config.h`)

---

## 0. Lo primero: conexiones y alimentación

> **Importante:** el A7670 necesita **alimentación directa de batería**
> (3.4–4.2 V, pico hasta 2 A) y una **antena LTE conectada ANTES de encender**.
> Un regulador de 3.3 V estándar del ESP32 NO alcanza.

En banco, la forma más segura de alimentar el módulo es con una **batería LiPo
protegida (BMS)** o una fuente ajustada a ~3.8–4.1 V con capacidad ≥2 A. Conectar:

```
A7670 VBAT  → +3.8–4.1 V (batería/BMS)
A7670 GND   → GND común
A7670 TXD   → (ESP32 GPIO16 RX2)  o → USB-TTL RXD
A7670 RXD   → (ESP32 GPIO17 TX2)  o → USB-TTL TXD
A7670 PWRKEY→ (ESP32 GPIO25)      o → botón/GND momentáneo
```

**Dos formas de operar en banco:**

| Modo | Ventaja |
|------|---------|
| **A. USB-TTL externo** (cable a PC) | Controles AT a mano, aislado del firmware; ideal para validar la secuencia SSL |
| **B. Firmware `esp32dev_ota_debug`** | Prueba integrada de punta a punta (WiFi off → LTE) |

---

## A. Probar el módulo a mano (terminal AT)

Conecta el A7670 a un USB-TTL (3.3 V) y abre un terminal serie a **115200 baud**
con `por defecto` (sin CR en ENTER). Inserta la SIM y conecta la antena antes de
darle energía.

### A.1 Boot y SIM

```
AT                  → OK
AT+CPIN?            → +CPIN: READY
AT+CSQ              → +CSQ: <rssi>,<ber>   (rssi ≥ 12 ≈ señal usable, 31 máximo)
AT+CREG?            → +CREG: 0,1   (1=casa, 5=roaming)  ← clave
AT+CEREG?           → +CEREG: 0,1  (mismo criterio, para LTE)
```

Si `+CSQ` da `99` o `+CREG` da `3/4` (denegado/desconocido): revisa antena, SIM y
APN. Un `AT+COPS?` confirma el operador.

### A.2 Activar PDP (contexto de datos) y APN

El driver puro usa `AT+CCHSTART` para arrancar el servicio SSL **y** activar el
PDP. Si tu operador no otorga APN solo, define el contexto explícitamente (esto
es lo que hace `lte.cpp` cuando compilas con `-DLTE_APN="tu.apn"`):

```
AT+CGDCONT=1,"IP","<APN>"   → OK
```

Para comprobar manualmente que el PDP queda activo:

```
AT+CGACT?    → +CGACT: 1,1   (contexto 1 activo)
```

### A.3 HTTPS real (servicio SSL — el punto a validar en hardware)

La secuencia exacta que implementa el firmware es esta. Pruébala a mano para
confirmar que tu firmware A7670 responde igual:

```
AT+CSSLCFG="sslversion",0,4        → OK   (TLS 1.2)
AT+CSSLCFG="authmode",0,0          → OK   (no verificar servidor)
AT+CCHSTART                        → +CCHSTART: 0   luego OK
AT+CCHOPEN=0,"firestore.googleapis.com",443,2
                                   → +CCHOPEN: 0,0   (id=0, error=0)  luego OK
```

Ahora envías el request HTTP crudo (ej. GET a Google para test simple):

```
AT+CCHSEND=0,100                   → ">"  (prompt > significa que espera el body)
<pega sin saltos de línea:>
GET / HTTP/1.1
Host: www.google.com
Connection: close

                                   → +CCHSEND: 0,0   luego +CCHRECV: DATA,0,<len>
                                   → <respuesta HTTP cruda>   luego OK
```

Cierre:

```
AT+CCHCLOSE=0                      → OK
AT+CCHSTOP                         → OK
```

**Resultados esperados / interpretación:**
- `+CCHOPEN: 0,0` → conexión TLS establecida (**error 0**).
- Si sale `+CCHOPEN: 0,<error>` (error ≠ 0): falló el handshake. Causas típicas:
  sin PDP activo, TLS 1.2 no soportado en esa versión de firmware, o `authmode`
  bloqueando el certificado (está en 0 = no verificar).
- `+CCHSEND: 0,0` → datos enviados correctamente.
- `+CCHRECV: DATA,0,<len>` → hay respuesta; `<len>` son los bytes.

> **Si tu firmware no responde `+CCHOPEN` con error 0**, avísame: `lte.cpp`
> tendrá que ajustar `sslOpen` (o probar con `AT+HTTPSSL=1` + `AT+HTTP*` como
> alternativa).

### A.4 Variables que conviene anotar

| Comando | Qué confirma |
|---------|-------------|
| `AT+CSQ` | Señal (0–31) |
| `AT+CREG?` / `AT+CEREG?` | Registro en red |
| `AT+CGACT?` | PDP activo |
| `AT+CCHOPEN...` error=0 | TLS ok |

---

## B. Probar con el firmware (modo banco)

### B.1 Compilar y subir

El entorno `esp32dev_ota_debug` es el pensado para banco: sin deep sleep, BLE
siempre visible y ciclo de nube repetido (valve recheck a 5 s). Compílalo y
súbelo por USB:

```
pio run -e esp32dev_ota_debug -t upload
pio device monitor -e esp32dev_ota_debug
```

> Si tu operador requiere APN explícito, añádelo al compilar:
> `pio run -e esp32dev_ota_debug -DLTE_APN="movistar.cl" -t upload`
> (o agrégalo fijo en `platformio.ini` del entorno debug).

### B.2 Qué observar en el monitor serial

Con el nodo **sin WiFi** (apaga el router o retira la red del NVS) y el módulo
A7670 ya conectado y alimentado:

1. `[LTE] modulo listo (AT ok)` → UART y módulo OK.
2. `[LTE] red registrada (señal=NN)` → registrado; NN = CSQ.
3. `[LTE] HTTPS firestore.googleapis.com -> 200 (bytes=NNNN)` → **publicó por LTE**.
4. Errores esperados si algo falla:
   - `[LTE] SIM no lista:` → revisa SIM/contactos.
   - `[LTE] sin registro en red (CREG: ...)` → señal/antena/APN.
   - `[LTE] fallo TLS con <host>` → la ruta A.3 no funcionó en tu firmware.
   - `[LTE] token error HTTP NNN` → credenciales/API key mal (revisa `secrets.h`).

**Antes de dar el OK:** el modo banco **omite la nube** (`runCloudCycle` sale en
`DEBUG_ALWAYS_ON`), salvo el recheck de válvula. Para probar la **publicación
LTE completa**, usa el entorno **`esp32dev_ota`** (no debug) pero con el router
apagado, o temporalmente comenta el `return` de `runCloudCycle` en debug. No
olvides reflashear el firmware de terreno al terminar.

### B.3 Checklist de banco

- [ ] `AT` responde OK
- [ ] `+CPIN: READY`
- [ ] `+CSQ` ≥ 12
- [ ] `+CREG: 0,1` (o 5)
- [ ] `+CCHOPEN` error=0 (TLS ok)
- [ ] `+CCHRECV` devuelve datos HTTP
- [ ] Firmware debug: `[LTE] HTTPS ... -> 200`
- [ ] Firmware terreno: publica por LTE con WiFi apagado

---

## Qué NO probar en banco (para ahorrar batería / evitar tocar Firebase)

- El envío repetido de lecturas contra Firestore con el firmware debug (el
  `return` de `runCloudCycle` en debug lo evita a propósito).
- Encender/permanecer el módem encendido sin necesidad (el firmware lo apaga con
  `lteDisconnect()` al terminar su ciclo).
