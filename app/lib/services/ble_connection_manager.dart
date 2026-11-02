import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:medidor_humedad/models/device.dart';
import 'package:medidor_humedad/services/ble_device_service.dart';
import 'package:medidor_humedad/services/ble_live_store.dart';
import 'package:medidor_humedad/services/device_history_cache.dart';
import 'package:medidor_humedad/services/device_service.dart';
import 'package:medidor_humedad/services/nodo_connection.dart';

/// Conexión Bluetooth persistente a nivel de app.
///
/// La conexión NO se cierra al salir de la pantalla del dispositivo: queda
/// activa hasta que el usuario la desconecta o el nodo se cae por distancia.
/// Las lecturas en vivo que llegan se vuelcan en [BleLiveStore] (última lectura
/// para el dashboard/detalle) y en [DeviceHistoryCache] (historial por
/// dispositivo, persistido en local para graficar los últimos días).
class BleConnectionManager {
  BleConnectionManager._();

  static final BleConnectionManager instance = BleConnectionManager._();

  /// Estado público de la conexión.
  final ValueNotifier<bool> connected = ValueNotifier<bool>(false);
  final ValueNotifier<bool> connecting = ValueNotifier<bool>(false);
  final ValueNotifier<String?> deviceName = ValueNotifier<String?>(null);

  NodoConnection? _conn;
  String? _deviceId;
  StreamSubscription? _liveSub;
  StreamSubscription? _stateSub;

  NodoConnection? get conn => _conn;
  bool get isConnected => _conn != null && connected.value;
  String? get connectedDeviceId => _deviceId;

  /// Conecta al nodo y queda suscrito a sus lecturas. Si ya hay una conexión
  /// activa al mismo nodo no hace nada; si hay otra activa la reemplaza.
  Future<void> connect(DeviceService service, DiscoveredDevice device) async {
    if (isConnected && _deviceId == device.id) return;

    await disconnect();

    connecting.value = true;
    try {
      final c = await service.connect(device);
      _conn = c;
      _deviceId = device.id;
      connected.value = true;
      deviceName.value = device.name;

      // El nodo en "banco" no tiene NTP: calibra el reloj con la lectura en
      // vivo para que el historial descargado caiga en época real.
      if (c is BleNodoConnection) {
        try {
          await c.calibrateClock(DateTime.now());
        } catch (e) {
          debugPrint('[BleConnectionManager] calibración de reloj: $e');
        }
      }

      _liveSub = c.liveReadingStream.listen((reading) {
        if (reading != null) {
          BleLiveStore.instance.update(reading, device.name);
          unawaited(DeviceHistoryCache.instance.append(device.id, reading));
        }
      });

      if (c is BleNodoConnection) {
        _stateSub = c.connectionStateStream
            .where((s) => s != BluetoothConnectionState.connected)
            .listen((_) => _onDropped());
      }

      // Primera lectura inmediata: el dashboard no espera al primer notify.
      try {
        final r = await c.readLive();
        if (r != null) {
          BleLiveStore.instance.update(r, device.name);
          unawaited(DeviceHistoryCache.instance.append(device.id, r));
        }
      } catch (_) {}
    } catch (e) {
      connected.value = false;
      deviceName.value = null;
      rethrow;
    } finally {
      connecting.value = false;
    }
  }

  /// Cierra la conexión (botón "Desconectar" del usuario).
  Future<void> disconnect() async {
    connected.value = false;
    deviceName.value = null;
    await _cleanup();
  }

  void _onDropped() {
    if (!connected.value) return;
    connected.value = false;
    deviceName.value = null;
    debugPrint('[BleConnectionManager] nodo fuera de alcance o desconectado');
    unawaited(_cleanup());
  }

  Future<void> _cleanup() async {
    await _liveSub?.cancel();
    _liveSub = null;
    await _stateSub?.cancel();
    _stateSub = null;
    final c = _conn;
    _conn = null;
    _deviceId = null;
    if (c != null) {
      try {
        await c.close();
      } catch (_) {}
    }
  }
}