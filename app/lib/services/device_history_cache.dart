import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:medidor_humedad/models/reading.dart';
import 'package:medidor_humedad/services/device_prefs.dart';
import 'package:path_provider/path_provider.dart';

/// Historial de lecturas por dispositivo guardado en LOCAL, fuera de la nube.
///
/// El nodo (ESP32) almacena sus lecturas en su flash y la app las baja por
/// Bluetooth (`readHistory`/`readLive`). Al llegar, se persisten aquí por
/// `deviceId` para que el dashboard pueda graficar los últimos días aunque el
/// nodo no tenga WiFi y aunque la app se reinicie. No genera lecturas/escrituras
/// de Firestore.
class DeviceHistoryCache {
  DeviceHistoryCache._();

  static final DeviceHistoryCache instance = DeviceHistoryCache._();

  static const int _maxPerDevice = 2000; // ~7 días con intervalo de 5-15 min
  static const int _maxPersistedPerDevice = 2000;

  Future<void> saveAll(String deviceId, List<Reading> readings) async {
    if (readings.isEmpty) return;
    final merged = mergeByTimestamp(
      readings,
      await loadAll(deviceId),
    );
    await _write(deviceId, merged);
  }

  Future<void> append(String deviceId, Reading reading) async {
    await saveAll(deviceId, [reading]);
  }

  Future<List<Reading>> loadAll(String deviceId) async {
    try {
      final file = await _file(deviceId);
      if (!await file.exists()) return [];
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return [];
      final offset = DevicePrefs.instance.getClockOffsetSec(deviceId);
      final list = <Reading>[
        for (final m in decoded)
          if (m is Map) _corrected(Reading.fromJsonMap(m.cast<String, dynamic>()), offset),
      ];
      list.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      return list;
    } catch (e) {
      debugPrint('[DeviceHistoryCache] No se pudo leer caché de $deviceId: $e');
      return [];
    }
  }

  /// Si el offset de reloj del nodo está activo y la lectura quedó con un
  /// timestamp falso (~1970, sin NTP), lo desplaza a época real.
  static Reading _corrected(Reading r, int offsetSec) {
    if (offsetSec == 0 || r.timestamp.year >= 2020) return r;
    return r.shifted(Duration(seconds: offsetSec));
  }

  /// Carga las lecturas del dispositivo filtradas por la ventana [from]→[to].
  Future<List<Reading>> loadWindow(
      String deviceId, DateTime from, DateTime to) async {
    final all = await loadAll(deviceId);
    if (all.isEmpty) return all;
    final fromMs = from.millisecondsSinceEpoch;
    final toMs = to.millisecondsSinceEpoch;
    return [
      for (final r in all)
        if (r.timestamp.millisecondsSinceEpoch >= fromMs &&
            r.timestamp.millisecondsSinceEpoch <= toMs)
          r,
    ];
  }

  Future<void> clear(String deviceId) async {
    try {
      final file = await _file(deviceId);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('[DeviceHistoryCache] No se pudo limpiar $deviceId: $e');
    }
  }

  /// Fusiona [incoming] con [existing] ordenado por timestamp, sin duplicados.
  static List<Reading> mergeByTimestamp(
    List<Reading> incoming,
    List<Reading> existing,
  ) {
    final map = <int, Reading>{
      for (final r in existing) r.timestamp.millisecondsSinceEpoch: r,
    };
    for (final r in incoming) {
      map[r.timestamp.millisecondsSinceEpoch] = r;
    }
    final merged = map.values.toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    if (merged.length > _maxPerDevice) {
      merged.removeRange(0, merged.length - _maxPerDevice);
    }
    return merged;
  }

  Future<void> _write(String deviceId, List<Reading> readings) async {
    try {
      final file = await _file(deviceId);
      final toPersist = readings.length > _maxPersistedPerDevice
          ? readings.sublist(readings.length - _maxPersistedPerDevice)
          : readings;
      await file.writeAsString(jsonEncode([
        for (final r in toPersist) r.toJson(),
      ]));
    } catch (e) {
      debugPrint('[DeviceHistoryCache] No se pudo escribir $deviceId: $e');
    }
  }

  Future<File> _file(String deviceId) async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/device_history_$deviceId.json');
  }
}