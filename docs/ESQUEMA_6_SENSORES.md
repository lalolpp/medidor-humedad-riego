# Esquema de conexión y armado — Nodo monitor de humedad del suelo
# 6 sensores en ~60 cm + 2 DS18B20 + energía solar + LTE

Configuración objetivo: monitorear el **perfil de humedad** de ~60 cm de suelo
con **6 sensores capacitivos independientes** (cada uno a su propio pin ADC, sin
promedios), **2 sondas de temperatura** (DS18B20) en profundidad, alimentado por
**baterías 18650 + panel solar**, con publicación por **LTE + BLE** y **sin
sistema de riego por ahora**.

---

## 1. Componentes

| # | Componente | Qty | Nota |
|---|-----------|-----|------|
| 1 | ESP32-WROOM-32 en placa de expansión (borneras) | 1 | Solo LTE+BLE (sin WiFi) → ADC estables |
| 2 | Sensor humedad capacitivo HW-390 V2.0.0 | 6 | TLC555, 3 pines (GND/VCC/AOUT), lectura INDIVIDUAL |
| 3 | DS18B20 impermeable 1m | 2 | Bus 1-Wire único (dirección ROM propia) |
| 4 | 18650 Li-ion 3.7V | 4 | En paralelo (~35Ah) |
| 5 | Panel solar 5V/6V 3W | 1 | Fuente de energía |
| 6 | CN3791 (cargador solar MPPT) | 1 | Carga con MPPT |
| 7 | HXYP-1S-3876 BMS | 1 | Protección (3 terminales: B+, B-, P-) |
| 8 | MT3608 Boost 5V | 1 | Alim. ESP32 (y A7670 vía breakout) |
| 9 | A7670 Cat1 LTE (breakout) | 1 | Publicación celular (SIM + BLE) |
| 10 | Resistor 4.7kΩ | 1 | Pull-up bus DS18B20 a 3V3 |

> **Transporte:** solo **LTE (tarjeta SIM) + BLE**. **Sin WiFi** → los ADC2
> también son estables en todo momento.
>
> **Sin multiplexor:** cada sensor de humedad va **directo a su propio pin ADC**
> (6 sensores en los 6 canales ADC1 libres). No se promedian.

---

## 2. Distribución de los sensores en el rango de ~60 cm

Los **6 sensores de humedad** se entierran **verticalmente**, uno cada **10 cm**
desde ~5 cm hasta ~55 cm. Así lees un **perfil** del frente de humedad del suelo
por capas, con buena resolución y sin promediar.

```
 Profundidad  Humedad (6)        Temperatura (2)
  0 cm   o  S1 (5 cm)
 ────────o──────────────────────────
  10 cm  o  S2 (15 cm)
  20 cm  o  S3 (25 cm)          T1 (20 cm)   ← DS18B20 #1
  30 cm  o  S4 (35 cm)
  40 cm  o  S5 (45 cm)
  50 cm  o  S6 (55 cm)
  60 cm                       T2 (60 cm)    ← DS18B20 #2
 ```

> Recomendación: coloca **T1 a ~20 cm** y **T2 a ~60 cm** (alineados con un
> sensor de humedad cada uno) para correlacionar humedad ↔ temperatura por capa.
> El firmware distingue los DS18B20 por su **dirección ROM única** (no necesita
> pin extra; ambos van al mismo bus).

---

## 3. Pin-out del ESP32 (definitivo)

> Ambos canales ADC1 para los sensores. Batería en ADC2 (GPIO13) y 1-Wire en
> GPIO27 quedan intactos porque ya no se disputan pines con los sensores.

| GPIO | Función | Señal | Componente |
|------|---------|-------|------------|
| 32 | ADC1_CH4 | AOUT1 | Sensor de humedad S1 |
| 33 | ADC1_CH5 | AOUT2 | Sensor de humedad S2 |
| 34 | ADC1_CH6 | AOUT3 | Sensor de humedad S3 |
| 35 | ADC1_CH7 | AOUT4 | Sensor de humedad S4 |
| 36 | ADC1_CH0 | AOUT5 | Sensor de humedad S5 |
| 39 | ADC1_CH3 | AOUT6 | Sensor de humedad S6 |
| 13 | ADC2 | VBAT_DIV | Divisor de batería (monitoreo) |
| 27 | — | DATA (1-Wire) | DS18B20 T1 + T2 (bus paralelo, pull-up 4.7k a 3V3) |
| 25 | — | PWR-K | A7670 breakout (PWRKEY) |
| 17 | — | TX2 | A7670 URX |
| 16 | — | RX2 | A7670 UTX |
| 3V3 | — | 3.3V | Alim. sensores y pull-up |
| GND | — | GND común (P- del BMS) | Todos |
| VIN | — | 5V | Salida MT3608 #1 |

> **Batería (GPIO13, ADC2):** el nodo funciona **solo LTE+BLE (sin WiFi)**, así
> que el ADC2 es estable y se puede leer en cualquier momento (sin restricción de
> "medir al despertar"). Ajuste menor de `config.h` si aplica.

---

## 4. Cadena de energía (sistema solar completo)

```
                        ┌───────────── 6x Sensores HW-390 (3V3/GND/AOUTx)
                        │                (VCC→3V3, GND→P-)
                        ▼
              (AOUTx → GPIO32,33,34,35,36,39)
                        │
[Panel Solar] ──► [CN3791 MPPT] ──► BMS ──► Batería 4x18650 (paralelo)
                    (BAT+→B+)      │\B+ = +común, P- = -protegido, B- = celdas
                                   │
                                   ▼
                              [MT3608 → 5V] ──► ESP32 VIN
                                   │            └──► A7670 breakout VIN (5-12V)
                                   │
                                   └────────────► A7670 GND, sensores 3V3 (vía ESP32)
```

### Conexiones de alimentación (BMS de 3 terminales)
```
Batería 4x18650:  + ──► B+        (positivo común)
Inicio:           - ──► B-        (negativo de celdas)
CN3791:          BAT+ ──► B+
                 BAT- ──► P-      (negativo protegido de carga)
MT3608 #1:       IN+  ──► B+
                 IN-  ──► P-
MT3608 #1 OUT+   ──► ESP32 VIN + A7670 VIN   (5V)
MT3608 #1 OUT-   ──► P- (GND común protegido)
Panel solar:      + ──► CN3791 VIN+
                  - ──► CN3791 VIN-
```

---

## 5. Conexiones de los sensores (pin a pin)

### Sensor de humedad capacitivo HW-390 V2.0.0 (cada uno)

**Hardware real:** capacitivo con **TLC555** y **electrodo de PCB** (sin metal
expuesto), **3 pines** (GND / VCC / AOUT), **sin DOUT**. Es **separable en 2
piezas**: espata larga (electrodo) + placa de lectura, unidas por **conector de
3 cables**.

```
Espata (electrodo PCB)  ←── conector 3 cables ──►  placa TLC555
 (va en el SUELO)                                    (va en el tubo seco)

Sensor 3 pines en la placa:
VCC   → ESP32 3V3   (común a los 6)
GND   → P- (GND común)
AOUT  → GPIO32..39  (un pin ADC distinto por sensor)
```

Cada sensor lleva su **AOUT a un pin ADC propio**:
```
S1 (5 cm)  AOUT → GPIO32
S2 (15 cm) AOUT → GPIO33
S3 (25 cm) AOUT → GPIO34
S4 (35 cm) AOUT → GPIO35
S5 (45 cm) AOUT → GPIO36
S6 (55 cm) AOUT → GPIO39
```

- **Barrido secuencial por software**: se energizan los 6 en 3V3 común y el
  firmware lee cada ADC por turno (S1→S6), con captura y timestamp por canal.
  **Sin promedios.**
- No es necesario apagar cada sensor físicamente (capacitivo no se corroe).
- No requiere multiplexor ni componentes extra.

### Montaje físico en el tubo de PVC (2 piezas)
```
        ┌─────────── SUPERFICIE ──► hacia ESP32
        │
   ┌────┴────┐
   │ placa   │  TLC555: DENTRO del tubo, seco y sellado
   │ TLC555  │  (aquí sí va el gel/protector)
   └────┬────┘
        │   (tramo de los 3 cables)
        ▼
   ┌─────────────────────┐
   │  espata / electrodo │  EXPUESTA al SUELO (contacto directo),
   │  (zona larga PCB)   │  NO debe quedar aislada por gel ni PVC
   └─────────────────────┘
```
- **Espata enterrada en contacto con el suelo** (si el tubo está cerrado, dejar
  micro-perforaciones/ranura en la zona de la espata para que el suelo toque el
  electrodo).
- **Placa de circuito en el tramo superior del tubo, seco y sellado** (el gel o
  silicona protege la electrónica, no la espata).
- El **gel NO debe cubrir la zona capacitada**: aislaría el campo y el sensor
  mediría el gel (constante) en vez de la humedad del suelo.

### DS18B20 (2 sondas en el mismo bus)
```
(T1, T2 en paralelo a los mismos 3 hilos)
Rojo (VCC)     → ESP32 3V3
Negro (GND)    → P- (GND común)
Amarillo (DATA)→ GPIO27
              (con resistor 4.7kΩ de GPIO27 → 3V3 como pull-up)
```
Ambos en el mismo bus 1-Wire; se distinguen por su dirección ROM en firmware.

### A7670 LTE (breakout con regulador)
```
A7670 VIN   → MT3608 #1 salida 5V
A7670 GND   → P-
A7670 PWR-K → ESP32 GPIO25
A7670 UTX   → ESP32 GPIO16
A7670 URX   → ESP32 GPIO17
```

---

## 6. Diagrama de cableado completo (ASCII)

```
                                            PANEL SOLAR
                                                │
                 ESP32-WROOM-32                 ▼
         ┌────────────────────────┐        ┌──────────┐
         │ 32 AOUT1 ◄─── S1        │        │ CN3791   │
         │ 33 AOUT2 ◄─── S2        │        └────┬─────┘
         │ 34 AOUT3 ◄─── S3        │             │ BAT+/BAT-
         │ 35 AOUT4 ◄─── S4        │             ▼
         │ 36 AOUT5 ◄─── S5        │        ┌─────────┐
         │ 39 AOUT6 ◄─── S6        │        │ BMS 1S  │ B+=común,P-=protegido
         │ 27 DATA ◄═══ T1+T2      │        └────┬────┘
         │ 25 PWR → A7670 PWR-K    │             │  B+ / P-
         │ 17 TX2 → A7670 URX      │             ▼
         │ 16 RX2 ← A7670 UTX      │        ┌─────────────┐
         │ 13 ADC ◄■ divisor bat   │        │ 4x 18650    │
         │ 3V3 ▼── VCC sensores    │        │ (paralelo)  │
         │ VIN ◄──── MT3608 5V     │        └─────────────┘
         │ GND ◄════ P-            │
         └────────────────────────┘   [MT3608 → 5V] ──► A7670 VIN
                                             │
                                       (5V ⇒ ESP32 VIN)

  Sensores HW-390 S1..S6:
    VCC → 3V3  ·  GND → P-  ·  AOUT → GPIO32/33/34/35/36/39
```

---

## 7. Notas de armado y firmware

- Los **6 sensores** se leen como **canales independientes**: cada uno en su
  propio ADC, reportados por separado (`humidityS1..S6`), nunca promediados.
- **DS18B20** en bus único: en firmware se enumera la dirección de cada sonda
  para etiquetar T1 (20 cm) y T2 (60 cm).
- **LTE** se alimenta del **5V** del MT3608 (breakout con regulador) — no de la
  batería directa.
- **Barrido secuencial por software**: se energizan los 6 en 3V3 común y el
  firmware lee cada sensor por turno (S1→S6), con captura y timestamp por canal.
  No es necesario apagar cada sensor físicamente (capacitivo no se corroe).
- **Calibración por sensor** (HW-390): el firmware debe guardar `ADC_SECO` y
  `ADC_HUMEDO` de **cada** sensor y recalcular a porcentaje por interpolación,
  con escala 0–100% y dirección de pendiente definida por calibración.
- **Batería (GPIO13, ADC2):** sin WiFi en el nodo, el ADC2 es estable y se puede
  leer en cualquier momento (no requiere medir al despertar).
- Orden de armado: 1º GND (P-) → 2º VCC/3V3 → 3º señales → 4º verificar
  cortocircuitos → 5º energizar.
