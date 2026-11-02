# Prompt ChatGPT — Conexión de sensores de temperatura DS18B20 (bus 1-Wire)

Genera imágenes técnicas realistas de referencia mostrando **cómo conectar 2 sensores de temperatura DS18B20 al ESP32** en un **bus 1-Wire único**. Respeta exactamente los pines, el resistor pull-up y el cableado de colores. No inventes componentes.

### Componentes involucrados
1. **ESP32-WROOM-32** en placa de expansión verde con borneras de tornillo (~38 terminales). Pines relevantes: **GPIO27**, **3V3**, **GND**.
2. **2× DS18B20 impermeable** — sonda de temperatura cilíndrica de **acero inoxidable** con cable de **3 hilos**:
   - **Rojo** → VCC (alimentación)
   - **Negro** → GND (tierra)
   - **Amarillo** → DATA (bus 1-Wire)
3. **1× resistor 4.7kΩ** — pull-up del bus de datos a 3V3.

### Topología (2 sensores en el MISMO bus)
Ambos DS18B20 se conectan **en paralelo a los mismos 3 hilos**: comparten VCC, GND y DATA. No hace falta un pin por sensor: el firmware los distingue por su **dirección ROM única**.

```
[DS18B20 T1]                              [DS18B20 T2]
 rojo  ──────────┬────────────── 3V3  ──────────── rojo
 negro ──────────┼────────────── GND  ──────────── negro
 amarillo───────┬┼────────────── GPIO27 ──────────┬──── amarillo
                ││                                │
                │└──────── 4.7kΩ pull-up ────────┘│
                │          (GPIO27 → 3V3)         │
                └──────────────── DATA (1-Wire) ──┘
```

### Conexión pin a pin
```
Ambos sensores:
  Rojo   (VCC)   → 3V3
  Negro  (GND)   → GND (P-)
  Amarillo(DATA) → GPIO27

Resistor 4.7kΩ:  un extremo a GPIO27 (DATA)
                 otro extremo a 3V3 (pull-up)
```

### Distribución (para el render de maqueta)
- **T1** enterrado a **~20 cm** de profundidad.
- **T2** enterrado a **~60 cm** de profundidad.
- Ambos van **dentro del tubo de PVC** junto a los sensores de humedad, con la sonda metálica en contacto con el suelo o el interior protegido.

### Instrucciones para el render
- **Vista de diagrama eléctrico**: los 2 DS18B20 con sus 3 hilos (rojo→3V3, negro→GND, amarillo→GPIO27) en paralelo, y el resistor 4.7kΩ de GPIO27 a 3V3 claramente visible.
- **Vista de maqueta**: tubo de PVC vertical en el suelo con T1 a 20 cm y T2 a 60 cm.
- Muestra el **bus compartido** (los amarillos unidos en un solo punto a GPIO27), para dejar claro que es un solo bus 1-Wire.
- Etiqueta puerto GPIO27, 3V3, GND y el resistor.

### ESTILO
- Colores de cable consistentes (rojo=alimentación, negro=tierra, amarillo=datos).
- Diagrama limpio y técnico, apto para guía de armado.
