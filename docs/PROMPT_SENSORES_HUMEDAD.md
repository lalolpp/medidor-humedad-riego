# Prompt ChatGPT — Sensores de humedad HW-390 al ESP32 (6 sensores)

Genera imágenes técnicas realistas de referencia mostrando **cómo conectar los 6 sensores capacitivos de humedad HW-390 al ESP32**, con el cableado por colores claro y etiquetado. Respeta exactamente los pines y la topología. Usa colores de cable reales. No añadas componentes que no aparezcan.

### Componentes involucrados
1. **ESP32-WROOM-32** en placa de expansión verde con **borneras de tornillo** (~38 terminales). Pines disponibles: GPIO32, GPIO33, GPIO34, GPIO35, GPIO36, GPIO39, GPIO27, GPIO25, GPIO16, GPIO17, GPIO13, 3V3, GND, VIN.
2. **6× sensor capacitivo de humedad HW-390 V2.0.0** — chip TLC555, **solo 3 pines**, identificación serigrafiada en la placa: **GND, VCC, AOUT** (sin DOUT).

### Cableado por colores de cada sensor (estándar en el HW-390)
Cada sensor trae un **conector de 3 cables** con estos colores y funciones:
- **Rojo** → **VCC** (alimentación)
- **Negro** → **GND** (tierra)
- **Amarillo** → **AOUT** (salida analógica de humedad)

### Conexión de un solo sensor (general)
```
Rojo   (VCC)  → ESP32 3V3  (alimentación)
Negro  (GND)  → ESP32 GND  (tierra común P-)
Amarillo(AOUT)→ GPIO ADC del sensor
```

### Conexión de los 6 sensores al ESP32
Cada sensor lleva su **cable amarillo (AOUT) a un pin ADC distinto**. Los rojos (VCC) van todos a 3V3 y los negros (GND) todos a GND.

```
[Sensor S1] (5 cm)  rojo→3V3  negro→GND  amarillo→ GPIO32
[Sensor S2] (15 cm) rojo→3V3  negro→GND  amarillo→ GPIO33
[Sensor S3] (25 cm) rojo→3V3  negro→GND  amarillo→ GPIO34
[Sensor S4] (35 cm) rojo→3V3  negro→GND  amarillo→ GPIO35
[Sensor S5] (45 cm) rojo→3V3  negro→GND  amarillo→ GPIO36
[Sensor S6] (55 cm) rojo→3V3  negro→GND  amarillo→ GPIO39
```

### Reglas de cableado (destácalas en la imagen)
- **6× rojo (VCC) → 3V3**: se pueden agrupar en un mismo borne o rail de alimentación.
- **6× negro (GND) → GND (P-)**: idem, ya comunes.
- **6× amarillo (AOUT) → GPIO32/33/34/35/36/39**: **cada uno a un ADC distinto**, **NO unirlos entre sí** — así las lecturas quedan independientes.

### Instrucciones para el render
- **Vista de maqueta/armado**: un **tubo de PVC vertical** enterrado en el suelo, con los 6 sensores a distintas profundidades (5, 15, 25, 35, 45, 55 cm), cada electrodo (sonda PCB) en **contacto con el suelo** y la electrónica TLC555 **protegida dentro del tubo seco**.
- **Vista de diagrama eléctrico**: los 6 sensores con sus cables por color (rojo→3V3, negro→GND, amarillo→GPIO32..39) conectados a la placa de expansión del ESP32.
- Etiqueta claramente cada pin (GPIO32, GPIO33, ..., GPIO39, 3V3, GND).
- Opcional: vista 3D mostrando la maqueta completa en el terreno junto al diagrama de cableado.

### Estilo
- Colores de cable diferenciados y consistentes (rojo=alimentación, negro=tierra, amarillo=señal analógica).
- Diagrama limpio y técnico, apto para guía de armado.
