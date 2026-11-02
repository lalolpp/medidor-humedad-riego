# Prompt ChatGPT — Conexión del módulo LTE A7670 al ESP32

Genera imágenes técnicas realistas de referencia mostrando **cómo conectar el módulo LTE A7670 (breakout) al ESP32** para publicación celular de datos. Respeta exactamente los pines, la alimentación vía regulador integrado y el cableado de colores. No inventes componentes.

### Componentes involucrados
1. **ESP32-WROOM-32** en placa de expansión verde con borneras de tornillo (~38 terminales). Pines relevantes: **GPIO25** (PWR-K), **GPIO16** (RX2/UART2), **GPIO17** (TX2/UART2), **VIN** (5V), **GND**.
2. **Módulo LTE A7670 Cat1 (breakout)** — **placa de desarrollo** con:
   - **Regulador de alimentación integrado** (entrada **5–12V** en el pin **VIN**) → NO se alimenta por batería directa.
   - **Conector micro-USB** (debug).
   - **2 ranuras para tarjeta SIM**.
   - Conector de **antena LTE** (U.FL).
   - Pines: **VIN, GND, PWR-K (PWRKEY), UTX, URX, SLEEP, NETLIGHT**.
3. **Fuente de 5V** (el MT3608 del sistema, que alimenta a ESP32 y A7670).

### Topología (conexión a la UART2 del ESP32)
La comunicación es **serial UART cruzada** (TX↔RX): la salida de un lado va a la entrada del otro.

```
ESP32  GPIO17 (TX2) ────────► A7670 URX   (envía comandos AT al módulo)
ESP32  GPIO16 (RX2) ◄──────── A7670 UTX   (recibe respuestas del módulo)
ESP32  GPIO25        ────────► A7670 PWR-K (pulso de encendido, PWRKEY)
ESP32  VIN (5V)      ────────► A7670 VIN  (alimentación del regulador integrado)
ESP32  GND           ════════► A7670 GND  (tierra común / P- del BMS)
```

### Conexión pin a pin
```
A7670 VIN    → 5V del MT3608        (regulador integrado del breakout; entrada 5-12V)
A7670 GND    → P- (tierra común del BMS)
A7670 PWR-K  → ESP32 GPIO25         (control de encendido, PWRKEY)
A7670 UTX    → ESP32 GPIO16 (RX2)   (TX del módulo → RX del ESP32)
A7670 URX    → ESP32 GPIO17 (TX2)   (RX del módulo → TX del ESP32)
```

### Notas importantes (destácalas)
- La conexión es **serial cruzada**: **UTX → GPIO16** y **URX → GPIO17**.
- **VIN va al 5V** del MT3608 (el breakout lleva su propio regulador). **NO** conectar a 3V3 ni a la batería directa.
- **PWR-K** es el pin de **encendido** (se pulsa con GPIO25 para encender/apagar el módem).
- Muestra el **slot SIM** y la **antena LTE** conectada.
- El **GND** es el **P-** común del sistema.

### Para el render
- **Vista de diagrama eléctrico**: el A7670 breakout conectado al ESP32 con los 5 cables (VIN→5V, GND→P-, PWR-K→GPIO25, UTX→GPIO16, URX→GPIO17), con flechas en las líneas seriales para indicar el cruce TX/RX.
- **Vista de maqueta**: el A7670 breakout (con su antena y su tarjeta SIM) montado en la caja del nodo, con el cableado al ESP32.
- Etiqueta claramente: VIN, GND, PWR-K, UTX→GPIO16, URX→GPIO17, antenna y slot SIM.
- Indica con íconos: antena LTE sobre el módulo y tarjeta SIM insertada.

### ESTILO
- Colores de cable consistentes (rojo=alimentación, negro=tierra, y cables de datos en otro color con flechas).
- Diagrama limpio y técnico, apto para guía de armado.
