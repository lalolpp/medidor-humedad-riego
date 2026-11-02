# Prompt ChatGPT — Montaje de un sensor de humedad HW-390 dentro del tubo

Genera imágenes técnicas realistas del **montaje físico de UN sensor de humedad capacitivo HW-390 V2.0.0** instalado en el suelo para monitoreo de humedad por capas. Muestra la orientación real del electrodo, la protección de la electrónica y cómo se integra al tubo guía. No inventes componentes.

### El componente (hardware real)
**Sensor capacitivo de humedad HW-390 V2.0.0:**
- Chip **TLC555** en una placa de circuito (la "placa de lectura").
- **Sonda/electrodo de PCB** (zona larga de la placa que funciona como electrodo capacitivo).
- **Separable en 2 piezas** unidas por un **conector de 3 cables** con colores:
  - **Rojo** = VCC (alimentación)
  - **Negro** = GND (tierra)
  - **Amarillo** = AOUT (salida analógica de humedad)
- Solo 3 pines: **GND / VCC / AOUT** (sin DOUT).

### La geometría de montaje (lo que quiero que muestres)
Muestra un **corte/transparencia** de un **tubo de PVC vertical** enterrado en el suelo, con énfasis en **un solo sensor** a su profundidad:

1. **Tubo de PVC vertical** enterrado (~60 cm de profundidad). Es la columna guía.
2. En la parte superior del tubo hay un **tramo seco y sellado** donde va la **placa de circuito TLC555** (protegida de la humedad, con silicona/gel alrededor de la electrónica **solamente**).
3. La **sonda/electrodo de PCB** sale del tubo a su profundidad, **perpendicular (en horizontal)** hacia el **suelo exterior**, quedando **en contacto directo con la tierra** (a través de una ranura/orificio en el tubo).
4. El **electrodo NO debe quedar cubierto de gel ni aislado por la pared del PVC**: debe tocar el suelo real para medir.
5. Los **3 cables** (rojo/negro/amarillo) pasan desde la placa TLC555 (arriba) bajando por dentro del tubo hasta el conector de la sonda.

### El dibujo debe mostrar
- **Corte lateral** del tubo enterrado con el suelo visible alrededor.
- La placa TLC555 arriba (fuera del suelo, seca) y la sonda abajo tocando la tierra.
- El cableado de 3 colores (rojo/negro/amarillo) desde la placa hasta el conector.
- La ranura del tubo por donde sale la sonda.
- Etiquetas: "placa TLC555 (seca)", "electrodo al suelo", "tubo PVC", "tierra", "cables VCC/GND/AOUT".

### Opciones de render (haz las 2):
1. **Vista de corte/transparencia en 3D** del sensor dentro del tubo enterrado.
2. **Vista explotada/de armado** mostrando las piezas: placa TLC555, conector de 3 cables, sonda de PCB, y cómo se ensamblan dentro del tubo.

### INSTRUCCIONES
- Orientación: **tubo vertical, sonda perpendicular (horizontal) al tubo** para tocar el suelo.
- El gel/silicona protege **solo la electrónica** (placa), **nunca el electrodo**.
- El electrodo queda en **contacto directo con el suelo**.
- Estilo: render técnico realista tipo guía de montaje/fabricación.
