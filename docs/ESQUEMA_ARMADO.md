# ============================================
# ESQUEMA DE CONEXIÓN - Medidor de Humedad
# Deploy terreno v2.0 (con Cat1 LTE)
# ============================================

## COMPONENTES (11 piezas)

| # | Componente | Qty | Función |
|---|-----------|-----|---------|
| 1 | ESP32 DevKit v1 | 1 | Microcontrolador principal |
| 2 | Capacitive Soil Moisture Sensor v2.0.0 | 1 | Sensor humedad suelo |
| 3 | DS18B20 impermeable 1m | 1 | Sensor temperatura suelo |
| 4 | Módulo relé 1 canal (trigger HIGH) | 1 | Control válvula |
| 5 | Válvula solenoide 24V NO | 1 | Riego |
| 6 | 18650 Li-ion 3.7V | 4 | Baterías (paralelo) |
| 7 | Panel solar 5V 3W | 1 | Fuente energía |
| 8 | CN3791 MPPT solar charger | 1 | Carga solar con MPPT |
| 9 | HXYP-1S-3876 BMS | 1 | Protección batería |
| 10 | MT3608 DC-DC Boost | 2 | 5V (ESP32) + 24V (válvula) |
| 11 | A7670 Cat1 LTE (dual SIM) | 1 | Comunicación celular |

---

## DIAGRAMA DE BLOQUES

```
┌─────────────┐
│ Panel Solar │
│   5V 3W     │
└──────┬──────┘
       │
       ▼
┌──────────────┐
│   CN3791     │
│ MPPT Charger │
└──────┬───────┘
       │
       ▼
┌──────────────┐
│ HXYP-1S-3876 │
│     BMS      │
└──────┬───────┘
       │
       ▼
┌──────────────────────┐
│  4x 18650 Paralelo   │
│  3.7V / ~35Ah        │
└──┬───────┬───────┬───┘
   │       │       │
   ▼       ▼       ▼
┌─────┐ ┌─────┐ ┌──────┐
│MT3608│ │MT3608│ │A7670 │
│→5V  │ │→24V │ │Cat1  │
└──┬──┘ └──┬──┘ │LTE   │
   │       │    └──┬───┘
   ▼       ▼       │
┌────────┐ ┌──────┐│
│ ESP32  │ │Válvul││
│ + Relé │ │a 24V ││
└────────┘ └──────┘│
   │                │
   ▼                │
┌──────────┐        │
│Sensores  │        │
│Humedad+T │        │
└──────────┘        │
                    │
              (UART AT commands)
```

---

## SISTEMA DE ALIMENTACIÓN (detallado)

### Cadena de energía completa

> **BMS HXYP-1S-3876 = 3 terminales con positivo común (B+).**
> No tiene P+ separado. La batería, el cargador y la carga comparten B+ como
> positivo común; P− es el negativo protegido. B− solo mira a las celdas.

```
[Panel Solar 5V]
       |
       ▼
[CN3791 MPPT] ←── Panel solar (entrada 5V, MPPT ajustado a panel)
       │
       ▼
┌─────────────────────────────┐
│  Batería 4x18650 (paralelo) │
│   +  ──────────────► B+     │
│   -  ──────────────► B-     │
└─────────────────────────────┘
            │
            ▼
┌─────────────────────────────┐
│  HXYP-1S-3876 BMS (1S)      │
│  B+ = positivo común        │
│  P- = negativo protegido    │
│  B- = negativo de celdas    │
└───────┬─────────────┬───────┘
        │             │
   (+ por B+)    (+ por B+)
        ▼             ▼
[MT3608 #1]      [MT3608 #2]      [A7670 breakout → 5V desde MT3608 #1]
Ajustar 5.0V     Ajustar 24.0V
        │             │
        ▼             ▼
[5V protegido]    [24V]  ──► Relé COM ──► Válvula +
   │     │          │        (NO)
   │     │          └────────► Válvula -
   ▼     ▼
[ESP32 VIN]  [Relé VCC ]
```

### Conexión del BMS (terminales correctos)

```
Batería 4x18650 (+/-)   → B+ / B-
CN3791 BAT+              → B+        (positivo común)
CN3791 BAT-              → P-        (negativo protegido de carga)
MT3608 #1/#2  (IN+)      → B+        (positivo común)
MT3608 #1/#2  (IN-)      → P-        (negativo protegido de sistema)
A7670 breakout (VIN)     → (salida 5V de MT3608 #1)
Tierra común del sistema → P- (¡úsalo como GND protegido)
```

> NO conectar a P+ (no existe en esta placa). NO usar B− para alimentar cargas
> (es el negativo directo de las celdas, sin protección).

---

## CONEXIONES PIN A PIN

### 1. Panel Solar → CN3791
```
Panel solar +  → CN3791 VIN+ (JST o bornes)
Panel solar -  → CN3791 VIN- (JST o bornes)
```

### 2. CN3791 → BMS → Baterías
```
CN3791 BAT+    → HXYP BMS B+  (positivo común)
CN3791 BAT-    → HXYP BMS P-  (negativo protegido de carga)
Batería +      → HXYP BMS B+
Batería -      → HXYP BMS B-
```

### 3. Baterías → MT3608 Boosts
```
BMS B+ (3.7V)  → MT3608 #1 VIN+ (entrada)
BMS B+ (3.7V)  → MT3608 #2 VIN+ (entrada)
BMS P-         → MT3608 #1 VIN- / GND
BMS P-         → MT3608 #2 VIN- / GND
```

### 4. MT3608 #1 (5V) → ESP32 + Relé + A7670
```
MT3608 #1 VOUT+ → ESP32 VIN (pin 5V)
MT3608 #1 VOUT+ → Relé VCC
MT3608 #1 VOUT+ → A7670 breakout VIN (5-12V, regulación integrada)
MT3608 #1 VOUT- → P- (GND protegido)
```
Nota: el breakout A7670 lleva su propio regulador (entrada 5-12V), NO se
alimenta por VBAT de batería directa.

### 4b. A7670 breakout (con regulación integrada)
```
A7670 VIN  → MT3608 #1 VOUT+ (5V)
A7670 GND  → P- (GND protegido)
A7670 PWR-K→ ESP32 GPIO25 (PWRKEY, PIN_LTE_PWR)
A7670 UTX  → ESP32 GPIO16 (RX2)
A7670 URX  → ESP32 GPIO17 (TX2)
```

### 5. MT3608 #2 (24V) → Válvula (vía relé)
```
MT3608 #2 VOUT+ → Relé terminal COM
Relé terminal NO → Válvula cable +
Válvula cable -  → MT3608 #2 VOUT-
Diodo flyback (1N4007) en paralelo a la bobina:
  cátodo (banda) → Válvula +
  ánodo          → Válvula -
```
Nota: la válvula solenoide es inductiva; al cortar el relé genera un pico de
tensión inverso. El diodo lo absorbe y protege el contacto del relé.

### 6. Sensor de humedad capacitivo v2.0.0
```
VCC  → ESP32 3V3
GND  → ESP32 GND
AOUT → ESP32 GPIO34
```

### 7. Sensor temperatura DS18B20 impermeable
```
VCC (rojo)  → ESP32 3V3
GND (negro) → ESP32 GND
DATA (amarillo) → ESP32 GPIO27
```
Nota: GPIO27 necesita resistor pull-up de 4.7kΩ a 3V3 (ya incluido en muchos módulos DS18B20).

### 8. Módulo relé
```
VCC  → MT3608 #1 salida 5V
GND  → GND común
IN   → ESP32 GPIO26
COM  → MT3608 #2 salida 24V (+)
NO   → Válvula cable +
```
Jumper: posición **HIGH** (trigger con HIGH del ESP32).

### 9. A7670 Cat1 LTE (breakout con regulación integrada)
```
A7670 VIN   → MT3608 #1 salida 5V (regulador integrado del breakout)
A7670 GND   → P- (GND protegido)
A7670 PWR-K → ESP32 GPIO25 (control encendido, PIN_LTE_PWR)
A7670 UTX   → ESP32 GPIO16 (RX2)
A7670 URX   → ESP32 GPIO17 (TX2)
A7670 SLEEP → (opcional)
A7670 NETLIGHT → LED indicador (opcional)
```
Nota: este breakout tiene regulador de alimentación en placa (entrada 5-12V),
por eso NO se alimenta por VBAT de batería directa. Hay que insertar la SIM
antes de encender y conectar la antena ANTES de energizarlo.
PWRKEY va en GPIO25 según el firmware actual (config.h), NO en GPIO4:
ver docs/PLANO_CONEXXION_LTE.md.

### 10. ESP32 (resumen de pines)
```
GPIO34 → Sensor humedad AOUT
GPIO35 → Divisor R batería (opcional, monitoreo voltaje)
GPIO27 → DS18B20 DATA
GPIO26 → Relé IN
GPIO16 → A7670 UTX (UART2 RX)
GPIO17 → A7670 URX (UART2 TX)
GPIO25 → A7670 PWRKEY (PWR-K)
3V3    → Sensores VCC
GND    → GND común
VIN    → MT3608 #1 salida 5V
```

---

## ORDEN DE ARMADO (pieza por pieza)

### Fase 1: Preparar módulos (SIN conectar nada)
1. **MT3608 #1**: ajustar a 5.0V (multímetro en salida)
2. **MT3608 #2**: ajustar a 24.0V (multímetro en salida)

### Fase 2: Alimentación
3. Colocar 4x 18650 en portabaterías (verificar polaridad)
4. Conectar baterías → HXYP BMS (B+ a batería +, B- a batería -)
5. Panel solar → CN3791 (VIN+ a panel +, VIN- a panel -)
6. CN3791 BAT+ → BMS B+ ; CN3791 BAT- → BMS P- (carga solar)

### Fase 3: Sensores
7. Sensor humedad: VCC→3V3, GND→GND, AOUT→GPIO34
8. DS18B20: VCC→3V3, GND→GND, DATA→GPIO27 (con pull-up 4.7kΩ si no está incluido)

### Fase 4: Control de válvula
9. Relé: VCC→MT3608 #1 (5V), GND→GND, IN→GPIO26
10. Relé COM → MT3608 #2 (24V+), Relé NO → Válvula +
11. Válvula - → MT3608 #2 (24V-)
11b. Diodo flyback 1N4007 en paralelo a la bobina (cátodo→+, ánodo→-)

### Fase 5: Comunicación
12. A7670 VIN → MT3608 #1 salida 5V (regulador del breakout), GND→GND
13. A7670 UTX→GPIO16, URX→GPIO17, PWR-K→GPIO25
14. Insertar SIM card en A7670
15. Conectar antena LTE al A7670

### Fase 6: ESP32 (¡GND PRIMERO!)
16. ESP32 GND → GND común
17. ESP32 VIN → MT3608 #1 (5V)
18. Verificar que no haya cortocircuitos
19. Encender

---

## VERIFICACIÓN

| Prueba | Resultado esperado |
|--------|-------------------|
| Encender ESP32 | LED encendido |
| Monitor serial 115200 | Boot messages, WiFi o LTE |
| App → "MedidorHumedad" | Aparece por BLE |
| Sensor humedad | Lectura > 0% |
| Sensor temperatura | Lectura ~25°C (ambiente) |
| App → Riego manual ON | Relé hace clic |
| Relé ON + válvula | Agua fluye |
| A7670 | LED NETLIGHT parpadea (registro red) |
| Panel solar + sol | LED carga en CN3791 |

---

## NOTAS IMPORTANTES

- **GND es COMÚN a todo** (conectar primero en ESP32)
- **HXYP BMS**: B+ es positivo común; **P−** es el negativo protegido del sistema;
  **B−** solo mira a las celdas (no alimentar cargas por B−). No existe P+.
- **CN3791** solo carga, NO protege la carga → por eso va el BMS
- **A7670** (breakout) se alimenta con 5 V (MT3608 #1); necesita antena LTE ANTES de encender
- **DS18B20** impermeable: enterrar a 15-20 cm con sensor de humedad
- **Válvula 24V**: solo se activa cuando relé está ON (app → Riego manual); el
  relé conmuta MT3608 #2(24V) ═► válvula, con diodo flyback 1N4007 en la bobina
- **MT3608** calienta: usar disipador si va en caja cerrada
- **Caja IP65+** para todo el conjunto en exterior
