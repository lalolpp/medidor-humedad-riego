# Plano de conexión y armado — A7670 Cat1 LTE (respaldo de publicación)

Cableado del módulo celular para publicar datos a Firebase cuando no hay WiFi.
Estos pinouts coinciden con el firmware actual (`include/config.h`).

---

## ⚠️ Actualización de pines vs. esquema anterior

| Señal | Documento anterior | **Firmware actual (config.h)** |
|-------|--------------------|-------------------------------|
| PWRKEY | GPIO4 | **GPIO25 (`PIN_LTE_PWR`)** |
| STATUS | GPIO15 (opcional) | sin usar |
| TX (ESP32→modem) | GPIO17 | GPIO17 (`PIN_LTE_TX`) ✅ |
| RX (ESP32←modem) | GPIO16 | GPIO16 (`PIN_LTE_RX`) ✅ |

> **El PWRKEY va en GPIO25**, no en GPIO4. El firmware lo declara
> `PIN_LTE_PWR 25` y en `sensorInit()` lo deja en LOW para mantener el módem
> apagado hasta que `ltePowerOn()` lo pulsea. Si tu montaje está cableado a
> GPIO4, **recablea a GPIO25** antes de encender.

---

## Pines del breakout A7670 (placa de desarrollo)

> Tu módulo es un **breakout con regulador de alimentación integrado** (entrada
> 5–12 V). NO se alimenta por batería directa; va por la salida 5 V del MT3608 #1.

```
          A7670 Cat1 LTE breakout
   ┌──────────────────────────────────────┐
   │  VIN  ···  alimentación 5–12V (regul.)│
   │  GND  ···  tierra común               │
   │  UTX  ···  salida serial              │
   │  URX  ···  entrada serial             │
   │  PWR-K/PWRKEY ·· encendido (pulso low)│
   │  SLEEP ·· control de sleep            │
   │  ANT–™ ·· conector antena LTE         │
   │  SIM   ···  doble ranura tarjeta SIM  │
   │  (micro-USB para debug en placa)      │
   └──────────────────────────────────────┘
```

---

## Diagrama de cableado (ESP32 ↔ A7670)

```
   ESP32 DevKit v1                     A7670 breakout
   ┌──────────────┐                    ┌──────────────┐
   │ GPIO16 (RX2) │◄——————UTX————————───│ UTX          │
   │ GPIO17 (TX2) │——————URX——————————►│ URX          │
   │ GPIO25       │——————PWRKEY————————►│ PWR-K        │
   │              │                    │              │
   │              │   MT3608 #1 →5V    │              │
   │              │────────VIN————————─►│ VIN (5-12V)  │
   │ GND          │════════GND═════════│ GND          │
   └──────────────┘                    │ ANT  ——— antena LTE
                                       │ SIM  ——— SIM activa
                                       │ [micro-USB debug]
                                       └──────────────┘
```

Leyenda:
- `◄────` / `────►` = línea serial cruzada (TX↔RX).
- `════` = GND común (en este sistema, el **P− protegido** del BMS).
- El A7670 se alimenta desde **MT3608 #1 (5 V)**, no desde la batería ni del 3V3.

---

## Conexiones pin a pin

| # | Origen | Señal | A7670 | Nota |
|---|--------|-------|-------|------|
| 1 | ESP32 GPIO17 | TX2 | **URX** | Salida del ESP32 hacia el módem |
| 2 | ESP32 GPIO16 | RX2 | **UTX** | Entrada al ESP32 desde el módem |
| 3 | ESP32 GPIO25 | PWRKEY | **PWR-K** | Pulso activo-bajo para encender |
| 4 | MT3608 #1 5V | VIN | **VIN** | Regulador integrado del breakout |
| 5 | P− (BMS) | GND | **GND** | Tierra común protegida |

Solo **5 cables**: 2 serie + PWRKEY + VIN(5V) + GND.

---

## Alimentación del módulo

- **VIN → salida 5 V del MT3608 #1** (el breakout lleva su propio regulador;
  rango típico 5–12 V).
- **No** usar el pin 3V3 del ESP32.
- **No** conectar VBAT de batería directa en este breakout (a diferencia de un
  módulo SIMCom desnudo, este ya regula en placa).
- Firma del firmware `esp32dev_ota` (terreno): el módem permanece apagado
  (`PWRKEY` en LOW) hasta el ciclo LTE; tras publicar, `lteDisconnect()` lo
  vuelve a apagar para ahorrar batería.

> ⚠️ Pese al regulador integrado, es **buena práctica** que la fuente aguante la
> ráfaga de transmisión (~2 A) sin caer de tensión: un cable de 5 V muy largo
> o con mucha caída puede reiniciar el módulo. Revisa el modelo exacto del
> breakout para confirmar si su regulador tolera esa corriente.

---

## Secuencia de armado del módulo

1. **Antes de energizar:** inserta la **SIM** y conecta la **antena LTE**.
2. Conecta **GND** del A7670 al **P−** del BMS (GND común, primero siempre GND).
3. Conecta **VIN** del A7670 a la salida **5 V del MT3608 #1**.
4. Cablea la serie cruzada: GPIO17→URX, GPIO16→UTX.
5. Cablea **PWR-K (GPIO25)**.
6. Energiza el ESP32; el firmware pulsa PWRKEY solo cuando necesita LTE.

---

## Verificación de señal

Con el módem encendido, `NETLIGHT` parpadea cuando hay actividad. En el monitor
serial, `lteSignal()` imprime el CSQ (`[LTE] red registrada (señal=NN)`).

| CSQ | Interpretación |
|-----|----------------|
| 0–9 | Mala / sin cobertura |
| 10–18 | Aceptable |
| 19–31 | Buena / excelente |

---

## Errores comunes de cableado

| Síntoma | Causa probable | Solución |
|---------|----------------|----------|
| `SIM no lista` | SIM sin contacto o no insertada | Reinsertar, verificar orientación |
| `sin registro en red` | Antena suelta, PWRKEY, o señal | Conectar antena antes; revisar GPIO25 |
| Sin respuesta AT | TX/RX cruzados mal o VIN insuficiente | Revisar cruce serie y la fuente 5 V del MT3608 #1 |
| `fallo TLS` | PDP no activo o firmware SSL distinto | Ver `docs/GUIA_PRUEBA_BANCO_LTE.md` A.3 |