# Topología Eléctrica — Nodo Medidor de Humedad (Actualizado 2026-09-04)

> **Documento de referencia oficial del hardware real.**
> Cualquier esquema, prompt o documentación debe basarse en ESTE archivo.

---

## Componentes físicos (lo que realmente existe)

| # | Componente | Modelo / Identificación | Qty |
|---|-----------|------------------------|-----|
| 1 | MCU | ESP32-WROOM-32 (38 pines) en placa breakout verde con borneras | 1 |
| 2 | Módulo LTE | A7670 CAT-1 (placa de desarrollo con regulador integrado, entrada 5–12V) | 1 |
| 3 | Sensor humedad | HW-390 Capacitive Soil Moisture Sensor V2.0.0 / TLC555 | 6 |
| 4 | Sensor temperatura | DS18B20 waterproof 1m | 2 |
| 5 | Batería | 18650 Li-ion 3.7V (4 en paralelo = 1S) | 4 |
| 6 | BMS | HXYP-1S-3876 (3 terminales: B+, B-, P-; NO tiene P+) | 1 |
| 7 | Panel solar | 5/6V, 3W | 1 |
| 8 | Cargador solar | Solar Charger V1.0 basado en **CN3065** (NO CN3791, NO MPPT) | 1 |
| 9 | Boost DC-DC | MT3608 (ajustado a 5V salida) | 1 |
| 10 | MOSFET conmutación | 2N7000 (N-channel, 60V 200mA) — pendiente de instalar | 6 |

---

## Cargador solar — CN3065 (NO es MPPT)

- **Identificación en placa:** "Solar Charger V1.0", "TB:1011CU", "V722", IC central marcado "THY"
- **Tipo:** Cargador lineal Li-ion basado en CN3065
- **Entrada solar:** 4.4–6.0V
- **Corriente de carga:** ~500mA (estimada según resistencia de programación; no asumir más sin medir)
- **Carga:** Li-ion 1S, CC/CV hasta 4.2V
- **NO es convertidor DC-DC MPPT**
- **Terminales en placa:**
  - SOLAR + / - (entrada del panel)
  - BATT IN + / - (conexión a batería)
  - SYS OUT + / - (salida compartida eléctricamente con BATT IN)
  - Puerto Micro-USB
  - LEDs: CH (carga) y OK

### Regla crítica CN3065 + BMS

El CN3065 tiene **SYS OUT y BATT IN conectados eléctricamente internamente**. Esto significa:

- Si BATT IN- va a B- y SYS OUT- va a P-, la conexión interna del CN3065 **by-pasea la protección del BMS**.
- **Solución:** el CN3065 carga **directo** a la batería (BATT IN → B+/B-), y el BMS protege la descarga del sistema entre B- y P-.
- **SYS OUT no se usa** para alimentar carga.

---

## BMS — HXYP-1S-3876

- **3 terminales únicos:** B+, B-, P-
- **NO existe P+**
- **B+** = positivo común (batería, cargador y carga comparten este nodo)
- **B-** = negativo directo de las celdas (solo mira a las 18650)
- **P-** = negativo protegido del sistema (la tierra común de todo el circuito)
- **Protección:** sobre-descarga, sobre-carga, cortocircuito

---

## Topología eléctrica completa

```
                        ┌──────────────────────┐
                        │   PANEL SOLAR        │
                        │   5/6V, 3W           │
                        └──────┬───────┬───────┘
                           SOLAR+   SOLAR-
                               │       │
                               ▼       ▼
                     ┌─────────────────────────┐
                     │   CN3065 Solar Charger   │
                     │   (NO es MPPT)           │
                     │                          │
                     │   SOLAR ← Panel          │
                     │   BATT IN+ → BMS B+      │
                     │   BATT IN- → BMS B-      │
                     │   SYS OUT  → NO USAR     │
                     └──────────┬───────┬───────┘
                                │       │
                          BATT IN+  BATT IN-
                                │       │
                                ▼       ▼
                     ┌─────────────────────────┐
                     │   BMS HXYP-1S-3876      │
                     │                          │
                     │   B+ ← 18650+ / CN3065+  │
                     │   B- ← 18650- / CN3065-  │
                     │   P- → GND del sistema   │
                     └──────────┬───────┬───────┘
                                │       │
                          B+ (=Bat+)  P-
                                │       │
                                ▼       ▼
                     ┌─────────────────────────┐
                     │   4× 18650 PARALELO     │
                     │   1S, 3.7V nominal       │
                     │   (4.2V máx carga)       │
                     └─────────────────────────┘

                     B+ (3.7V) ──────────────► MT3608 IN+
                     P- (GND protegido) ─────► MT3608 IN-
                                │
                                ▼
                     ┌─────────────────────────┐
                     │   MT3608 BOOST           │
                     │   3.7V → 5V (ajustado)   │
                     │                          │
                     │   IN+  ← B+             │
                     │   IN-  ← P-             │
                     │   OUT+ → 5V             │
                     │   OUT- → P- (GND)       │
                     └──────┬──────────┬────────┘
                            │          │
                        OUT+ (5V)   OUT- (P-)
                            │          │
                ┌───────────┴──┐   ┌───┴──────────┐
                │   ESP32      │   │  A7670 CAT-1  │
                │   VIN ← 5V   │   │  VIN ← 5V     │
                │   GND ← P-   │   │  GND ← P-     │
                └──────────────┘   └───────────────┘
```

---

## Conexiones CN3065 ↔ BMS (corregido)

```
CN3065 BATT IN+  →  BMS B+     (positivo común)
CN3065 BATT IN-  →  BMS B-     (negativo de celdas)
CN3065 SYS OUT   →  NO USAR    (bypass de protección si se usa)
```

**¿Por qué CN3065 carga a B+/B- (antes del BMS)?**
- El CN3065 ya tiene gestión de carga CC/CV integrada (hasta 4.2V).
- El BMS protege la descarga (corta P- cuando la batería baja demasiado).
- Al cargar directo a B+/B-, el cargador no pasa por la protección de descarga del BMS (correcto: la carga y la descarga son caminos separados).

**¿Por qué SYS OUT no se usa?**
- SYS OUT y BATT IN están conectados internamente en el CN3065.
- Si SYS OUT- va a P- y BATT IN- va a B-, la conexión interna crea un camino que bypasea la protección del BMS (P- ↔ B- se conecta internamente).
- Resultado: el BMS nunca podría cortar la descarga del sistema.

---

## Conexiones del sistema de carga/descarga

```
BMS B+ (= Battery+)  →  MT3608 IN+
BMS P- (GND protegido) →  MT3608 IN-

MT3608 OUT+ (5V)  →  ESP32 VIN
MT3608 OUT+ (5V)  →  A7670 VIN
MT3608 OUT- (P-)  →  GND común del sistema
```

---

## Conexiones ESP32 (pin a pin)

### Sensores de humedad (6× HW-390)

Cada sensor tiene 3 cables: rojo (VCC), negro (GND), amarillo (AOUT).

**Con MOSFET 2N7000 (conmutación por GPIO4):**

```
GPIO4 ──────► Gate (2N7000)
3V3 ESP32 ──► VCC del sensor
Sensor AOUT ─► GPIO correspondiente
Sensor GND ──► Drain (2N7000)
Source (2N7000) ──► GND ESP32
```

| Sensor | Profundidad | GPIO ADC | MOSFET Gate |
|--------|-------------|----------|-------------|
| S1 | 5 cm | GPIO32 | GPIO4 (compartido) |
| S2 | 15 cm | GPIO33 | GPIO4 (compartido) |
| S3 | 25 cm | GPIO34 | GPIO4 (compartido) |
| S4 | 35 cm | GPIO35 | GPIO4 (compartido) |
| S5 | 45 cm | GPIO36 (VP) | GPIO4 (compartido) |
| S6 | 55 cm | GPIO39 (VN) | GPIO4 (compartido) |

> **Nota:** Todos los sensores comparten el mismo GPIO4 como gate del MOSFET.
> Cuando GPIO4 está ALTO, TODOS los sensores se encienden simultáneamente.
> El firmware mide en secuencia (no es necesario apagar individualmente).

**Colores de cable HW-390:**
- Rojo → VCC (3V3 vía MOSFET)
- Negro → GND (vía MOSFET Drain)
- Amarillo → AOUT (GPIO ADC, independiente por sensor)

**Calibración actual (sensor S1, 10cm / GPIO32):**
- SOIL_CAL_SECO_0 = 4000.0 (aire seco)
- SOIL_CAL_HUMEDO_0 = 2500.0 (agua pura)

**NO usar multiplexor (CD74HC4067).**
Los 6 sensores se leen directamente por ADC1.

### Sensores de temperatura (2× DS18B20)

```
GPIO27 ──► DATA (bus 1-Wire compartido)
GPIO27 ──► 4.7kΩ ──► 3V3 (pull-up)

DS18B20 #1 (T1, ~20cm):
  Rojo  → 3V3
  Negro → GND
  Amarillo → GPIO27

DS18B20 #2 (T2, ~60cm):
  Rojo  → 3V3
  Negro → GND
  Amarillo → GPIO27
```

**NO usar resistencia de 100kΩ como pull-up.**
Usar 4.7kΩ.

### Medición de batería

```
B+ (3.7–4.2V) ──► 100kΩ ──► GPIO13 ──► 100kΩ ──► P- (GND)
```

- Con batería a 4.2V: GPIO13 recibe ~2.1V
- Con batería a 3.0V: GPIO13 recibe ~1.5V
- El firmware debe multiplicar por 2 (ratio del divider) y calibrar
- **Medir desde P-** (negativo protegido), no desde B- directo

### Comunicación LTE (A7670)

```
A7670 VIN   ← 5V (MT3608 OUT)
A7670 GND   ← P- (GND común)
A7670 PWR-K ← ESP32 GPIO25
A7670 UTX   → ESP32 GPIO16 (RX2)
A7670 URX   ← ESP32 GPIO17 (TX2)
```

**NO modificar estos GPIO.**

### BLE (comunicación actual)

- El ESP32 anuncia como **MedidorHumedad**
- El payload live incluye: `{h, st, bV, ts, humidityByDepth}`
- `humidityByDepth`: mapa de profundidades (cm) → humedad (%)
- Dispositivo se mantiene visible por re-anuncio periódico (cada 15s)
- La app Android necesita **ubicación (GPS) activa** para escanear BLE

---

## Resumen de modos de operación

| Modo | Energía | Comunicación | Estado |
|------|---------|--------------|--------|
| Banco (pruebas) | USB | BLE (MedidorHumedad) | ✅ Funcionando |
| Campo (futuro) | Solar + 18650 | LTE (A7670) | Pendiente |

---

## Pendientes de instalación

1. **MOSFET 2N7000 × 6**: circuito low-side para conmutar los 6 sensores HW-390. El sensor no funciona correctamente alimentado directo desde GPIO4 (corriente insuficiente). Con MOSFET + 3V3 real, restaura rango completo.

2. **Calibración de sensores S2–S6**: solo S1 (10cm) está calibrado. Los demás necesitan calibración individual (seco/húmedo) cuando se instalen.

3. **Batería + panel solar**: conectar CN3065 → BMS → 18650 → MT3608 → ESP32/A7670 según la topología de este documento.

4. **Sistema LTE**: cuando funcione por BLE, migrar a publicación por A7670 + CN3065 + batería.

---

## Documentos desactualizados (NO usar como referencia)

Los siguientes documentos contienen información incorrecta y deben ignorarse:
- `docs/PROMPT_SISTEMA_ENERGIA.md` — referencia CN3791 (debe ser CN3065)
- `docs/ESQUEMA_ARMADO.md` — referencia CN3791, 2× MT3608, relay/valvula (hardware no existe)
- `docs/hardware.md` — referencia TP4056, panel 6V/2W (debe ser CN3065, panel 5/6V 3W)

**Este archivo (`TOPOLOGIA_ELECTRICA.md`) es la fuente de verdad.**
