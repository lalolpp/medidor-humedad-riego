# Prompt ChatGPT — Sistema de energía del nodo (panel solar, baterías, BMS)

Genera imágenes técnicas realistas de referencia del **sistema completo de alimentación** de un nodo de monitoreo, desde el panel solar hasta las cargas (ESP32 + sensores + LTE). Respeta exactamente los componentes, sus terminales reales y la topología. Usa código de colores claro y etiqueta cada conexión. No inventes componentes.

### COMPONENTES DEL SISTEMA DE ENERGÍA
1. **Panel solar 5V/6V 3W** — panel fotovoltaico rectangular (celdas azules/doradas), con cables +/− (rojo/negro) o conector JST, para montaje en exterior.
2. **CN3791 (cargador solar MPPT)** — placa de carga solar con chip CN3791, inductores, disipador, bornes/tarjetas: entrada panel solar y salida hacia la batería. Diseñado para batería Li-ion 1S.
3. **BMS HXYP-1S-3876** — placa de protección para batería Li-ion 1S (3.7V). **Tiene 3 terminales: B+, B-, P-. NO tiene P+.** B+ es el positivo común; P- es el negativo protegido del sistema; B- es el negativo de las celdas.
4. **4× batería 18650 Li-ion 3.7V** — cilíndricas, conectadas **en paralelo** (~3.7V / 35Ah), en portabaterías.
5. **MT3608 (boost DC-DC)** — módulo elevador mini con potenciómetro azul multivuelta, pines IN+/IN-, OUT+/OUT-. **Ajustado a 5V de salida.**
6. **Cargas** (solo para referencia de a dónde fluye el 5V): ESP32 (VIN) y breakout LTE A7670 (VIN), ambos alimentados a 5V.

### REGLA CRÍTICA DEL BMS (3 terminales, positivo común)
- **B+ = positivo común** — lo comparten la batería, el cargador y la carga.
- **P- = negativo protegido del sistema** — es la tierra común de TODO el circuito.
- **B- = negativo que solo mira a las celdas** (no alimenta cargas).
- **NO dibujar un terminal P+** (no existe en esta placa).

### CADENA DE CONEXIÓN (topología exacta)
```
Panel solar +  → CN3791 VIN+        (entrada del cargador)
Panel solar -  → CN3791 VIN-        (entrada del cargador)

CN3791  BAT+   → BMS B+             (carga la batería por el positivo común)
CN3791  BAT-   → BMS P-             (retorno protegido del cargador)

Batería 4×18650 (paralelo):
  +  → BMS B+                       (positivo de las celdas → positivo común)
  -  → BMS B-                       (negativo de las celdas)

MT3608 (boost → 5V):
  IN+ → BMS B+                      (alimentación del elevador)
  IN- → BMS P-                      (negativo protegido)
  OUT+ → 5V  ⇒ ESP32 VIN  +  A7670 VIN
  OUT- → P-                         (tierra común)
```

### FLUJO DE ENERGÍA (deja claro el sentido)
1. El **panel solar** genera energía y la envía al **CN3791**.
2. El **CN3791** carga las **baterías 18650** (a través del **BMS**).
3. Las **baterías** alimentan el **MT3608** (a 3.7V).
4. El **MT3608** entrega **5V** regulado a las cargas (**ESP32** y **A7670**).
5. **Toda la tierra común** es el **P-** del BMS.

### Montaje/render
- **Vista de maqueta/armado**: el panel solar montado arriba (p. ej. en un poste o la tapa de la caja), cables que bajan a la caja del nodo donde están el CN3791, el BMS, las 4 baterías 18650 en el portabaterías y el MT3608.
- **Vista de diagrama eléctrico**: el esquema completo con los componentes conectados según la cadena de arriba, con colores de cable (rojo=+positivo, negro/tierra=P-, y el 5V del MT3608 destacado).
- Etiqueta cada terminal (B+, B-, P-, VIN+/VIN-, IN+/IN-, OUT+/OUT-, BAT+/BAT-, VIN).
- Opcional: vista 3D del interior de la caja con los componentes montados.

### ESTILO
- Diagrama claro y técnico, apto para guía de armado.
- Colores de cable consistentes (rojo=alimentación positiva, negro=tierra/P-).
- **Representa el BMS con solo 3 terminales (B+, B-, P-)** — NO dibujes un P+.
