import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Nodo BLE "vinculado" en el escaneo: recuerda el medidor al que el usuario
/// se conectó y el escaneo solo muestra ese dispositivo, para no confundir
/// entre varios ESP32 con el mismo firmware (banco/pruebas).
class DevicePrefs {
  DevicePrefs._();

  static final DevicePrefs instance = DevicePrefs._();

  String? _preferredBtMac;
  String? _preferredBtName;
  final Map<String, int> _clockOffsetsSec = {};

  /// MAC del nodo vinculado (null si aún no hay alguno).
  String? get preferredBtMac => _preferredBtMac;

  /// Nombre del nodo vinculado (solo informativo).
  String? get preferredBtName => _preferredBtName;

  bool get hasPreferred =>
      _preferredBtMac != null && _preferredBtMac!.isNotEmpty;

  /// Desfase (en segundos) a sumar a los timestamps del nodo para convertirlos
  /// a época real. 0 si el nodo tiene reloj sincronizado (NTP).
  int getClockOffsetSec(String deviceId) => _clockOffsetsSec[deviceId] ?? 0;

  Future<void> setClockOffsetSec(String deviceId, int seconds) async {
    _clockOffsetsSec[deviceId] = seconds;
    await _write();
  }

  Future<void> load() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      _preferredBtMac = decoded['btMac'] as String?;
      _preferredBtName = decoded['btName'] as String?;
      final offsets = decoded['clockOffsets'];
      if (offsets is Map) {
        for (final e in offsets.entries) {
          final v = e.value is num ? (e.value as num).toInt() : null;
          if (v != null) _clockOffsetsSec[e.key.toString()] = v;
        }
      }
    } catch (e) {
      debugPrint('[DevicePrefs] No se pudo leer: $e');
    }
  }

  Future<void> remember(String mac, String name) async {
    _preferredBtMac = mac;
    _preferredBtName = name;
    await _write();
  }

  Future<void> clear() async {
    _preferredBtMac = null;
    _preferredBtName = null;
    await _write();
  }

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/device_prefs.json');
  }

  Future<void> _write() async {
    try {
      final file = await _file();
      await file.writeAsString(jsonEncode({
        if (_preferredBtMac != null) 'btMac': _preferredBtMac,
        if (_preferredBtName != null) 'btName': _preferredBtName,
        if (_clockOffsetsSec.isNotEmpty)
          'clockOffsets': {
            for (final e in _clockOffsetsSec.entries) e.key: e.value,
          },
      }));
    } catch (e) {
      debugPrint('[DevicePrefs] No se pudo escribir: $e');
    }
  }
}