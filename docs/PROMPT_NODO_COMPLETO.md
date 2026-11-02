# Prompt ChatGPT — NODO COMPLETO DE MONITOREO DE HUMEDAD DEL SUELO (render integrado)

Genera **dos imágenes** de un nodo de monitoreo de humedad del suelo: (1) **diagrama eléctrico completo** y (2) **maqueta/física de armado en el terreno**, todo en una sola vista coherente. Respeta exactamente los componentes, sus pines reales y la topología. Usa colores de cable claros y etiqueta cada conexión. **NO inventes componentes ni terminales.**

### COMPONENTES (del nodo completo)
1. **ESP32-WROOM-32** en placa de expansión verde con **borneras de tornillo** (~38 terminales). Pines: GPIO32,33,34,35,36,39, 27, 25, 16, 17, 13, 3V3, VIN, GND.
2. **6× sensor capacitivo de humedad HW-390 V2.0.0** — chip TLC555, solo 3 pines (GND/VCC/AOUT), electrodo de PCB. Separable en 2 piezas (espata + placa) por conector de 3 cables.
3. **2× DS18B20 impermeable** — sonda de acero, 3 hilos (rojo/negro/amarillo), bus 1-Wire.
4. **4× batería 18650 Li-ion 3.7V** — en paralelo (~3.7V/35Ah).
5. **1× panel solar 5V/6V 3W**.
6. **1× CN3791 MPPT** — cargador solar.
7. **1× BMS HXYP-1S-3876** — protección 1S, **3 terminales: B+, B-, P-. NO tiene P+**.
8. **1× MT3608 boost** (ajustado a **5V**).
9. **1× módulo LTE A7670 Cat1 (breakout)** — regulador integrado (entrada 5–12V), micro-USB, 2 ranuras SIM, pines VIN/GND/PWR-K/UTX/URX.
10. **1× resistor 4.7kΩ** — pull-up del bus 1-Wire.
11. **Caja del nodo** IP65 para la electrónica + **tubo de PVC vertical** para los sensores.

### REGLA CRÍTICA DEL BMS (3 terminales, positivo común)
- **B+ = positivo común** (batería + cargador + carga).
- **P- = negativo protegido** → **tierra común de TODO el circuito.**
- **B- = negativo solo de las celdas.**
- **NO dibujar un P+** (no existe).

### 1) DIAGRAMA ELÉCTRICO COMPLETO

**Alimentación (cadena solar):**
```
Panel solar + → CN3791 VIN+      Panel solar - → CN3791 VIN-
CN3791 BAT+ → BMS B+             CN3791 BAT- → BMS P-
Batería 4×18650:  + → B+         - → B-
MT3608:           IN+ → B+       IN- → P-
MT3608 OUT+ (5V) → ESP32 VIN  +  A7670 VIN
MT3608 OUT- → P-  (tierra común)
GPIO13 → divisor de batería (ADC)
```

**Sensores de humedad (6, directo a ADC, sin promediar):**
```
S1 (5 cm)   AOUT → GPIO32      S2 (15 cm)  AOUT → GPIO33
S3 (25 cm)  AOUT → GPIO34      S4 (35 cm)  AOUT → GPIO35
S5 (45 cm)  AOUT → GPIO36      S6 (55 cm)  AOUT → GPIO39
Todos:  VCC(rojo) → 3V3      GND(negro) → P-
Cada AOUT(amarillo) → un pin ADC distinto.  NO unir entre sí.
```

**Temperatura (2 × DS18B20, bus 1-Wire único):**
```
Ambos:  rojo → 3V3   negro → P-   amarillo → GPIO27
Resistor 4.7kΩ de GPIO27 → 3V3 (pull-up)
```

**LTE A7670 (breakout):**
```
A7670 VIN    → 5V del MT3608
A7670 GND    → P-
A7670 PWR-K  → ESP32 GPIO25
A7670 UTX    → ESP32 GPIO16 (RX2)
A7670 URX    → ESP32 GPIO17 (TX2)
```

**PINOUT ESP32 (resumen):**
```
GPIO32/33/34/35/36/39 → 6 sensores de humedad (AOUT)
GPIO27 → DS18B20 T1+T2 (1-Wire + pull-up 4.7k)
GPIO13 → divisor de batería (ADC)
GPIO25 → A7670 PWR-K
GPIO16 → A7670 UTX (RX2)   GPIO17 → A7670 URX (TX2)
3V3 → VCC sensores + pull-up      VIN → 5V del MT3608
GND → P- (tierra común)
```

### 2) MAQUETA/FÍSICA DE ARMADO EN EL TERRENO
- Un **tubo de PVC vertical** enterrado (~60 cm) en el suelo.
- Los **6 electrodos (sondas)** de los sensores de humedad sobresalen del tubo y quedan **en contacto con el suelo** (ranuras pequeñas); sus **placas TLC555** van **dentro del tubo, secas y selladas** (gel/silicona solo sobre la electrónica, no sobre el electrodo).
- Los **2 DS18B20** van a **20 cm** y **60 cm**, dentro del tubo, con la sonda metálica en contacto.
- En la **caja del nodo** (arriba): ESP32, breakout A7670 (con antena y SIM), CN3791, BMS, MT3608 y el portabaterías con las **4× 18650**.
- **Panel solar** montado arriba (en un poste o la tapa de la caja, orientado al sol).
- Cables por color: **rojo=alimentación, negro/tierra=P-, amarillo=datos/señal**.

### ESTILO
- Diagrama eléctrico limpio y técnico + vista de maqueta/3D del armado en el terreno.
- Código de colores consistente en cables y etiquetas en cada pin.
- Respeta el **BMS de 3 terminales (sin P+)** y el **A7670 sobre breakout con 5V**.
