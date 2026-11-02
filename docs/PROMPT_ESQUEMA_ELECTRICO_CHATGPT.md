# Prompt ChatGPT — Esquema Eléctrico Corregido (2026-09-04)

Genera un diagrama eléctrico claro y técnico del sistema completo de alimentación y sensores de un nodo de monitoreo de humedad de suelo. Respeta EXACTAMENTE los componentes, terminales y topología que se detallan abajo. No inventes componentes que no existen. No uses etiquetas incorrectas.

---

## COMPONENTES FÍSICOS (los que realmente existen)

1. **Panel solar 5/6V, 3W** — paneles fotovoltaicos, cables +/− (rojo/negro)
2. **CN3065 Solar Charger** (NO es CN3791, NO es MPPT) — placa identificada "Solar Charger V1.0", "TB:1011CU". Terminales: SOLAR+/SOLAR-, BATT IN+/BATT IN-, SYS OUT+/SYS OUT-, Micro-USB, LEDs CH/OK
3. **BMS HXYP-1S-3876** — protección Li-ion 1S. SOLO 3 terminales: **B+**, **B-**, **P-**. NO existe P+.
4. **4× batería 18650 Li-ion 3.7V en paralelo** — configuración 1S (3.7V nominal, 4.2V máx carga). Portabaterías con bornes +/−.
5. **MT3608 DC-DC Boost** — módulo elevador con potenciómetro multivuelta. AJUSTADO A 5V DE SALIDA. Terminales: IN+/IN-, OUT+/OUT-.
6. **ESP32-WROOM-32** (38 pines) en placa breakout verde con borneras
7. **A7670 CAT-1 LTE** — placa de desarrollo con regulador integrado, entrada 5–12V. Terminales: VIN, GND, PWR-K, UTX, URX
8. **6× HW-390 Capacitive Soil Moisture Sensor V2.0.0** — cada uno con 3 cables: rojo (VCC), negro (GND), amarillo (AOUT)
9. **2× DS18B20 waterproof** — cada uno con 3 cables: rojo (VCC), negro (GND), amarillo (DATA)
10. **6× 2N7000 MOSFET** (N-channel, 60V 200mA) — conmutación de sensores

---

## REGLA CRÍTICA DEL BMS (3 terminales, positivo común)

- **B+** = positivo común — lo comparten la batería, el cargador y la carga.
- **P-** = negativo protegido del sistema — es la tierra común de TODO el circuito.
- **B-** = negativo que solo mira a las celdas (no alimenta cargas).
- **NO dibujar un terminal P+** (no existe en esta placa).

---

## REGLA CRÍTICA DEL CN3065

- **SYS OUT y BATT IN están conectados internamente** en el CN3065.
- **SYS OUT NO se usa** para alimentar carga (by-pasea la protección del BMS).
- El CN3065 carga **directo** a la batería por BATT IN (antes del BMS).
- NO es MPPT. NO es CN3791.

---

## CADENA DE ENERGÍA (topología exacta)

```
Panel Solar 5/6V 3W
   SOLAR+  →  CN3065  SOLAR+
   SOLAR-  →  CN3065  SOLAR-

CN3065  BATT IN+  →  BMS  B+
CN3065  BATT IN-  →  BMS  B-
CN3065  SYS OUT   →  NO CONECTAR

Batería 4×18650 (paralelo, 1S):
   +  →  BMS  B+
   -  →  BMS  B-

BMS  B+  (= Battery+)  →  MT3608  IN+
BMS  P-  (GND protegido) →  MT3608  IN-

MT3608  OUT+ (5V)  →  ESP32  VIN
MT3608  OUT+ (5V)  →  A7670  VIN
MT3608  OUT- (P-)  →  GND común del sistema
```

---

## CONEXIONES ESP32 (pin a pin)

### Sensores de humedad (6× HW-390) con MOSFET 2N7000

Cada HW-390 tiene: rojo (VCC), negro (GND), amarillo (AOUT).
Circuito por sensor (LOW-SIDE SWITCH):

```
3V3 ESP32  ──────►  VCC del sensor (rojo)
GPIO4      ──────►  Gate del 2N7000
Sensor AOUT (amarillo) ──►  GPIO ADC del ESP32
Sensor GND (negro) ──►  Drain del 2N7000
Source del 2N7000  ──►  GND del ESP32
```

| Sensor | Profundidad | Cable amarillo → | GPIO |
|--------|-------------|------------------|------|
| S1 | 5 cm | AOUT | GPIO32 |
| S2 | 15 cm | AOUT | GPIO33 |
| S3 | 25 cm | AOUT | GPIO34 |
| S4 | 35 cm | AOUT | GPIO35 |
| S5 | 45 cm | AOUT | GPIO36 (VP) |
| S6 | 55 cm | AOUT | GPIO39 (VN) |

**Todos los sensores comparten el mismo GPIO4 como gate.** Cuando GPIO4 está ALTO, todos se encienden. El firmware mide en secuencia.

**NO usar multiplexor (CD74HC4067).**

### Sensores de temperatura (2× DS18B20)

```
GPIO27  ──────►  DATA (bus 1-Wire compartido)
GPIO27  ── 4.7kΩ ──►  3V3 (pull-up)

DS18B20 #1 (T1, ~20cm):
   Rojo  → 3V3
   Negro → GND
   Amarillo → GPIO27

DS18B20 #2 (T2, ~60cm):
   Rojo  → 3V3
   Negro → GND
   Amarillo → GPIO27
```

**NO usar resistencia de 100kΩ. Usar 4.7kΩ como pull-up.**

### Medición de batería

```
B+  ── 100kΩ ──►  GPIO13  ── 100kΩ ──►  P- (GND)
```

Divisor de voltaje 1:1. Con 4.2V → 2.1V en GPIO13.

### Comunicación LTE (A7670)

```
A7670 VIN   ←  5V  (MT3608 OUT+)
A7670 GND   ←  P-  (GND común)
A7670 PWR-K ←  ESP32 GPIO25
A7670 UTX   →  ESP32 GPIO16 (RX2)
A7670 URX   ←  ESP32 GPIO17 (TX2)
```

---

## ESPACIO FÍSICO (sensores en el suelo)

Los 6 sensores HW-390 están instalados verticalmente, uno cada ~10 cm:
- S1: 5 cm
- S2: 15 cm
- S3: 25 cm
- S4: 35 cm
- S5: 45 cm
- S6: 55 cm

Los 2 DS18B20 están en el mismo pozo:
- T1: ~20 cm
- T2: ~60 cm

---

## FLUJO DE ENERGÍA

1. Panel solar genera energía → CN3065
2. CN3065 carga las baterías 18650 (directo, por BATT IN → BMS B+/B-)
3. Baterías alimentan el MT3608 (por BMS B+ y P-)
4. MT3608 eleva a 5V → ESP32 (VIN) + A7670 (VIN)
5. ESP32 alimenta sensores a 3V3 (con MOSFET 2N7000 conmutados por GPIO4)
6. Tierra común = P- del BMS

---

## ESTILO DEL DIAGRAMA

- Diagrama técnico claro, apto para guía de armado.
- Colores de cable: rojo = positivo, negro/negro = tierra/P-, amarillo = datos/señal, azul = 5V del MT3608.
- Etiqueta CADA terminal (B+, B-, P-, SOLAR+/SOLAR-, BATT IN+/BATT IN-, IN+/IN-, OUT+/OUT-, VIN, GND, PWR-K, UTX, URX, GPIOxx).
- **Representa el BMS con solo 3 terminales (B+, B-, P-)** — NO dibujes P+.
- **Representa el CN3065 con SYS OUT pero indica "NO USAR"**.
- Muestra los 6 MOSFET 2N7000 con sus terminales (Gate, Drain, Source).
- Muestra el divisor de voltaje en GPIO13 (2× 100kΩ).
- Muestra el pull-up del DS18B20 (4.7kΩ a 3V3).
