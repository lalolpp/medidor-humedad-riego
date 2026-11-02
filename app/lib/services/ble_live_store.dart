import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:medidor_humedad/models/reading.dart';
import 'package:medidor_humedad/services/local_notifications.dart';
import 'package:path_provider/path_provider.dart';

/// Última lectura en vivo recibida por Bluetooth del nodo del banco de
/// pruebas, junto con el sector al que se asigna (por defecto el 1).
///
/// Permite mostrar la humedad real del nodo en el detalle del sector sin
/// depender de la nube: la app guarda la última lectura BLE y la tarjeta del
/// sector la muestra mientras el nodo esté reportando.
///
/// Además persiste en disco (caché local) la última lectura y parte del
/// historial, para que el dashboard y el detalle del sector sigan mostrando
/// el dato real del sensor aunque la app se reinicie o el nodo no esté
/// conectado en ese momento.
class BleLiveStore {
  BleLiveStore._();

  static final BleLiveStore instance = BleLiveStore._();

  /// Última lectura en vivo (null si aún no se ha conectado ningún nodo).
  final ValueNotifier<Reading?> live = ValueNotifier<Reading?>(null);

  /// Nombre del dispositivo BLE que envió la última lectura.
  final ValueNotifier<String?> deviceName = ValueNotifier<String?>(null);

  /// Historial acumulado de lecturas en vivo recibidas por Bluetooth (máx.
  /// [_maxHistory]). Permite graficar la evolución real del sensor del banco.
  final ValueNotifier<List<Reading>> history = ValueNotifier<List<Reading>>([]);

  /// Sector del campo que recibe estas lecturas en vivo.
  int assignedSectorNumber = 1;

  /// Umbral de riego del sector asignado (lo informa el dashboard/detalle).
  /// Si la lectura real cae bajo este valor se dispara una notificación local
  /// "Requiere riego" (una vez por cada caída, hasta que se recupere).
  double? get lowHumidityThreshold => _lowHumidityThreshold;
  double? _lowHumidityThreshold;
  set lowHumidityThreshold(double? value) {
    _lowHumidityThreshold = value;
    _maybeAlert();
  }

  bool _notifiedBelow = false;

  static const int _maxHistory = 1000;
  static const int _maxPersistedHistory = 500;

  bool get hasLiveReading => live.value != null;

  void update(Reading reading, String name) {
    live.value = reading;
    deviceName.value = name;
    final updated = [...history.value, reading];
    if (updated.length > _maxHistory) {
      updated.removeRange(0, updated.length - _maxHistory);
    }
    history.value = updated;
    _schedulePersist();
    _maybeAlert();
  }

  /// Recupera la última lectura guardada en disco, que sobrevive al reinicio
  /// de la app. Se llama al arrancar, antes de escanear.
  Future<void> loadPersisted() async {
    try {
      final file = await _file();
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) return;
      final name = decoded['deviceName'] as String?;
      if (decoded['assignedSectorNumber'] is int) {
        assignedSectorNumber = decoded['assignedSectorNumber'] as int;
      }
      final liveMap = decoded['live'];
      if (liveMap is Map) {
        live.value = Reading.fromJsonMap(liveMap.cast<String, dynamic>());
      }
      final histRaw = decoded['history'];
      if (histRaw is List) {
        history.value = [
          for (final m in histRaw)
            if (m is Map) Reading.fromJsonMap(m.cast<String, dynamic>()),
        ];
      }
      if (decoded['notifiedBelow'] is bool) {
        _notifiedBelow = decoded['notifiedBelow'] as bool;
      }
      if (name != null) deviceName.value = name;
      _maybeAlert();
    } catch (e) {
      debugPrint('[BleLiveStore] No se pudo leer la caché: $e');
    }
  }

  void clear() {
    live.value = null;
    deviceName.value = null;
    history.value = [];
    _notifiedBelow = false;
    _schedulePersist();
  }

  /// Avisa por notificación local cuando la lectura real cae bajo el umbral
  /// del sector asignado. Solo avisa una vez por caída; al recuperarse por
  /// encima del umbral se habilita de nuevo.
  void _maybeAlert() {
    final r = live.value;
    final th = lowHumidityThreshold;
    if (r == null || th == null) return;
    if (r.humidity < th) {
      if (!_notifiedBelow) {
        _notifiedBelow = true;
        unawaited(LocalNotificationsService.instance.showLowHumidity(
          sectorName: 'Sector $assignedSectorNumber',
          humidity: r.humidity,
          threshold: th,
        ));
      }
    } else {
      _notifiedBelow = false;
    }
  }

  // ---- Persistencia local (caché de la última lectura real) ----------------

  Timer? _persistTimer;

  Future<void> _schedulePersist() {
    _persistTimer?.cancel();
    _persistTimer = Timer(const Duration(milliseconds: 1500), () {
      unawaited(_writeCache());
    });
    return Future.value();
  }

  Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/ble_live_cache.json');
  }

  Future<void> _writeCache() async {
    try {
      final file = await _file();
      final hist = history.value;
      final toPersist = hist.length > _maxPersistedHistory
          ? hist.sublist(hist.length - _maxPersistedHistory)
          : hist;
      final liveVal = live.value;
      await file.writeAsString(jsonEncode({
        if (liveVal != null) 'live': liveVal.toJson(),
        if (deviceName.value != null) 'deviceName': deviceName.value,
        'assignedSectorNumber': assignedSectorNumber,
        'notifiedBelow': _notifiedBelow,
        'history': [for (final r in toPersist) r.toJson()],
      }));
    } catch (e) {
      debugPrint('[BleLiveStore] No se pudo escribir caché: $e');
    }
  }
}