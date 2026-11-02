#pragma once

// Perfil de humedad por profundidad: N sensores capacitivos HW-390, cada uno
// en su propio canal ADC1 (independientes, sin multiplexor). La profundidad de
// cada sensor (cm) queda en SOIL_DEPTHS[i]. Algunos físicamente pueden quedar
// a medio camino; los centros usados son 10..60 cm (cada 10).
#define SOIL_PROFILE_COUNT 6
#define SOIL_PIN_0 32
#define SOIL_PIN_1 33
#define SOIL_PIN_2 34
#define SOIL_PIN_3 35
#define SOIL_PIN_4 36
#define SOIL_PIN_5 39

// Alimentación conmutada de los sensores HW-390: el VCC va a este GPIO (NO al
// 3V3 fijo). El firmware lo enciende solo el instante de leer y lo apaga
// después. Así un sensor conectado no tumba la alimentación en el arranque
// (evita el bootloop/brownout) y ahorra batería entre ciclos.
#define SOIL_PWR_PIN 4

// Profundidades (cm) de cada sensor, en el mismo orden que los pines.
#define SOIL_DEPTH_0 10
#define SOIL_DEPTH_1 20
#define SOIL_DEPTH_2 30
#define SOIL_DEPTH_3 40
#define SOIL_DEPTH_4 50
#define SOIL_DEPTH_5 60

// Calibración EN SECO (ADC alto, suelo sin agua) por sensor. La lectura cruda
// se interpola linealmente SECO..HUMEDO a 0..100 % de humedad. Valores por
// defecto razonables; calibrar en terreno y ajustar aquí o vía app.
#define SOIL_CAL_SECO_0 3200.0f
#define SOIL_CAL_SECO_1 2400.0f
#define SOIL_CAL_SECO_2 2400.0f
#define SOIL_CAL_SECO_3 2400.0f
#define SOIL_CAL_SECO_4 2400.0f
#define SOIL_CAL_SECO_5 2400.0f
#define SOIL_CAL_HUMEDO_0 900.0f
#define SOIL_CAL_HUMEDO_1 1200.0f
#define SOIL_CAL_HUMEDO_2 1200.0f
#define SOIL_CAL_HUMEDO_3 1200.0f
#define SOIL_CAL_HUMEDO_4 1200.0f
#define SOIL_CAL_HUMEDO_5 1200.0f

// Detección de sensor no conectado: un pin flotante lee inestable. Si dos
// muestras separadas por 5 ms difieren más que esto, se excluye del promedio.
#define SOIL_FLOAT_THRESHOLD 80

// ADC mínimo para considerar que un sensor entrega señal. Un pin sin sensor
// alimentado queda "en 0" aunque sea estable; un HW-390 en agua lee ~850.
#define SOIL_ZERO_ADC 200

// Batería en ADC2 (GPIO13): estable porque el nodo opera solo LTE+BLE (sin
// WiFi en el mismo momento que se lee el ADC; el ciclo nube no coincide).
#define PIN_BATTERY_ADC 13
#define PIN_SOIL_TEMP 27
#define PIN_LTE_PWR 25   // PWRKEY del A7670 (pulso activo-bajo)
#define PIN_LTE_TX 17    // ESP32 TX2 -> A7670 RXD
#define PIN_LTE_RX 16    // ESP32 RX2 <- A7670 TXD
#define PIN_VALVE_RELAY 26

#define BATTERY_REF_VOLTAGE 3.3f
#define BATTERY_FULL_VOLTAGE_MV 4200
#define BATTERY_EMPTY_VOLTAGE_MV 3100
#define BATTERY_DIVIDER_GAIN 2.0f

#define DEFAULT_INTERVAL_MIN 30
#define DEFAULT_BATTERY_CAPACITY_MAH 2500
#define DEFAULT_DEVICE_ID "dev0001"

// Máximo de redes WiFi recordadas en NVS (multi-WiFi: casa, oficina, …).
#define MAX_WIFI_NETWORKS 5

// Versión del firmware, comparada con otaVersion remota para decidir OTA.
#define FIRMWARE_VERSION "1.4.0"

#define SLEEP_CURRENT_MAH_PER_DAY 0.7f
#define ACTIVE_MAH_PER_CYCLE 2.1f

#define HISTORY_DIR "/history"
// Máximo de archivos diarios conservados. La partición de archivos es 192 KB
// (partitions_ota.csv), así que el presupuesto total no debe pasarse:
// 2 archivos × 45 KB = 90 KB < 192 KB (margen para metadatos y espacio libre).
#define HISTORY_MAX_FILES 2
#define HISTORY_CHUNK_RECORDS 20
// Tamaño máximo por archivo diario. Evita que el historial llene la partición
// LittleFS (modo banco escribe cada 10 min ≈ 26 KB/día; en detalle siempre se
// recicla antes del límite). Al superarlo se recicla.
// OJO: debe quedar muy por debajo del tamaño de la partición (0x30000: 192 KB),
// si no, la escritura revienta en lfs_alloc (IntegerDivideByZero) al llenarse.
#define HISTORY_FILE_MAX_BYTES 45000

// Backfill: reenvía a la nube las lecturas acumuladas en LittleFS que no se
// pudieron publicar. BACKFILL_BUDGET_MS limita cuánto tiempo puede alargarse
// el despertar por ciclo; BACKFILL_BATCH_SIZE limita el lote por commit
// Firestore (la API admite hasta 500 escrituras por commit).
#define BACKFILL_BUDGET_MS 10000
#define BACKFILL_BATCH_SIZE 100

#define FIREBASE_HOST "medidor-de-humedad-default-rtdb.firebaseio.com"
#define FIREBASE_API_KEY "AIzaSyCcqtbCigQbxkKJ7zqFxbCuaygvBYTGIYw"

// Credenciales de la cuenta del nodo (email/password para signInWithPassword).
// NO van hardcodeadas aquí: se cargan desde `firmware/include/secrets.h`
// (archivo gitignored). Sin ese archivo, el firmware compila pero NO publica
// en runtime (credenciales vacías), evitando que se fuge la cuenta otra vez.
// Copiar `secrets.h.template` a `secrets.h` y rellenar con las credenciales
// reales (ver "rotación" en el template).
#if __has_include("secrets.h")
#include "secrets.h"
#endif
#ifndef FIREBASE_AUTH_EMAIL
#define FIREBASE_AUTH_EMAIL ""
#endif
#ifndef FIREBASE_AUTH_PASSWORD
#define FIREBASE_AUTH_PASSWORD ""
#endif

#define BLE_DEVICE_NAME "MedidorHumedad"
#define BLE_ADV_WINDOW_MS 30000
#define BLE_KEEP_ALIVE_MS 60000

// Modo banco/pruebas: el nodo no entra en deep sleep, mantiene BLE anunciado
// y repite el ciclo de nube cada samplingIntervalMin (sin martillar Firebase).
// Se activa compilando el entorno esp32dev_ota_debug; NO usar en terreno.
#ifndef DEBUG_ALWAYS_ON
#define DEBUG_ALWAYS_ON 0
#endif

// Válvula/relé de riego accionada por el comando `valveState` de la app
// (devices/{id}/config/current). Con VALVE_KEEP_AWAKE=1, mientras el comando
// sea "ON" el nodo NO entra en deep sleep y mantiene el relé energizado
// (relé común); si se usa un relé biestable (latch), se puede poner 0 y el
// nodo duerme normalmente entre ciclos aplicando el comando en cada despertar.
#define VALVE_KEEP_AWAKE 1
// Mientras riega, re-chequea la nube cada este intervalo para detectar "OFF".
// En banco (`esp32dev_ota_debug`) se reduce a 5 s vía build flags para poder
// probar el relé rápido; en terreno queda 60 s (ahorro de batería).
#ifndef VALVE_RECHECK_MS
#define VALVE_RECHECK_MS 60000
#endif
// Tiempo máximo que la válvula puede estar abierta (minutos). Si se excede,
// el nodo cierra la válvula automáticamente como protección contra inundación.
// 0 = sin límite (no recomendado en producción).
#define VALVE_MAX_OPEN_MIN 240
// Nivel mínimo de batería (0.0–1.0) para accionar la válvula. Si la batería
// está por debajo de este umbral, el nodo ignora el comando ON y duerme para
// proteger la alimentación.
#define VALVE_MIN_BATTERY 0.10
