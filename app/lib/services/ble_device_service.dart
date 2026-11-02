import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:medidor_humedad/models/device.dart';
import 'package:medidor_humedad/models/reading.dart';
import 'package:medidor_humedad/services/device_prefs.dart';
import 'package:medidor_humedad/services/device_service.dart';
import 'package:medidor_humedad/services/nodo_connection.dart';

const String kServiceUuid = '4fafc201-1fb5-459e-8fcc-c5c9c331914b';
const String kUuidInterval = 'beb5483e-36e1-4688-b7f5-ea07361b26a8';
const String kUuidAutonomy = '6e6b9d01-1e0a-4f1e-b8e0-3f1a3f0c4a01';
const String kUuidLive = '3c8a2d6f-5b2a-4e3a-8f6d-9c1d0e2f3a4b';
const String kUuidBattery = '5a5b6c7d-8e9f-4a5b-8c7d-9e0f1a2b3c4d';
const String kUuidHistCount = '7d7e8f90-1234-4a5b-9c8d-1e2f3a4b5c6d';
const String kUuidHistNext = '8e8f9a0b-1234-4a5b-8c7d-9e0f1a2b3c4d';
const String kUuidWifi = 'c1a5f0d2-77e8-4b39-9a44-52f10de91b63';
const String kUuidStatus = '6f3a1f5d-8c1e-4e0b-9a2d-3b4c5d6e7f01';
const String kUuidValve = 'a1b2c3d4-5e6f-4a0b-9c8d-7e6f5a4b3c2d';

class BleDeviceService implements DeviceService {
  final Map<String, BluetoothDevice> _found = {};

  @override
  bool get isDemo => false;

  @override
  Future<List<DiscoveredDevice>> discover() async {
    _found.clear();

    try {
      await FlutterBluePlus.turnOn();
    } catch (e) {
      throw Exception('Activa el Bluetooth: $e');
    }

    final adapterState = await FlutterBluePlus.adapterState.first;
    if (adapterState != BluetoothAdapterState.on) {
      throw Exception('Bluetooth no disponible (estado: $adapterState)');
    }

    final completer = Completer<List<ScanResult>>();
    final sub = FlutterBluePlus.scanResults.listen((results) {
      if (!completer.isCompleted) completer.complete(List.of(results));
    });

    await FlutterBluePlus.startScan(
      timeout: const Duration(seconds: 10),
    );
    await Future.delayed(const Duration(seconds: 10));
    await sub.cancel();
    await FlutterBluePlus.stopScan();

    final results = completer.isCompleted ? completer.future : null;
    final list = <DiscoveredDevice>[];
    if (results != null) {
      for (final r in await results) {
        _found[r.device.remoteId.str] = r.device;
        list.add(DiscoveredDevice(
          id: r.device.remoteId.str,
          name: r.device.platformName.isEmpty
              ? 'Medidor Humedad'
              : r.device.platformName,
          rssi: r.rssi,
        ));
      }
    }
    _filterToPreferred(list);
    return list;
  }

  /// Si hay un nodo vinculado, deja únicamente ese medidor en la lista para
  /// no mostrar varios ESP32 con el mismo firmware. Sin preferencia fija, se
  /// muestran todos.
  void _filterToPreferred(List<DiscoveredDevice> list) {
    final mac = DevicePrefs.instance.preferredBtMac;
    if (mac == null || mac.isEmpty) return;
    list.removeWhere((d) => d.id.toUpperCase() != mac.toUpperCase());
  }

  @override
  Future<NodoConnection> connect(DiscoveredDevice device) async {
    final dev = _found[device.id];
    if (dev == null) throw Exception('Dispositivo no encontrado');
    await FlutterBluePlus.adapterState.firstWhere(
      (state) => state == BluetoothAdapterState.on,
    );
    await dev.connect(license: License.nonprofit);
    await dev.discoverServices();
    await DevicePrefs.instance.remember(device.id, device.name);
    return BleNodoConnection(dev);
  }

  /// Envía el comando de válvula directo a un nodo por su MAC (sin escanear).
  /// Devuelve false si no se pudo (BT apagado, nodo fuera de alcance, etc.).
  Future<bool> sendValveByMac(String mac, bool on) async {
    if (kIsWeb) return false;
    try {
      await FlutterBluePlus.turnOn();
      final adapterState = await FlutterBluePlus.adapterState.first;
      if (adapterState != BluetoothAdapterState.on) return false;
      final dev = BluetoothDevice.fromId(mac);
      await dev.connect(
        timeout: const Duration(seconds: 8),
        license: License.nonprofit,
      );
      await dev.discoverServices();
      final conn = BleNodoConnection(dev);
      try {
        await conn.setValve(on);
        return true;
      } finally {
        await conn.close();
      }
    } catch (_) {
      return false;
    }
  }

  /// Conecta al nodo, localiza el característico WiFi y ejecuta [action];
  /// desconecta al terminar (con error también).
  Future<T> _withWifiChr<T>(
    DiscoveredDevice device,
    Future<T> Function(BluetoothCharacteristic wifiChr) action,
  ) async {
    final dev = _found[device.id] ??
        _putIfAbsent(BluetoothDevice.fromId(device.id));
    try {
      debugPrint('[WIFI-CFG] conectando a ${device.name} (${device.id})…');
      await dev.connect(
        license: License.nonprofit,
        timeout: const Duration(seconds: 15),
      );
      debugPrint('[WIFI-CFG] conectado, descubriendo servicios…');
      await dev.discoverServices();
      debugPrint('[WIFI-CFG] ${dev.servicesList.length} servicios');

      BluetoothCharacteristic? wifiChr;
      for (final service in dev.servicesList) {
        if (service.uuid.str != kServiceUuid) continue;
        for (final c in service.characteristics) {
          if (c.uuid.str == kUuidWifi) wifiChr = c;
        }
      }
      if (wifiChr == null) {
        throw Exception(
            'Este nodo no soporta configuración WiFi (actualiza su firmware)');
      }
      return await action(wifiChr);
    } finally {
      if (dev.isConnected) await dev.disconnect();
    }
  }

  Future<String> _writeAndRead(BluetoothCharacteristic chr, List<int> payload) async {
    await chr.write(payload, timeout: 10);
    try {
      final resp = await chr.read(timeout: 5);
      return utf8.decode(resp, allowMalformed: true).trim().toUpperCase();
    } catch (_) {
      return 'OK';
    }
  }

  /// Envía credenciales WiFi (y opcionalmente el ID de nube) al nodo por BLE.
  /// El nodo las guarda en su lista multi-WiFi y las usará en su próximo ciclo.
  Future<void> sendWifiCredentials(
    DiscoveredDevice device,
    String ssid,
    String password, {
    String? cloudId,
  }) async {
    final payload = utf8.encode(jsonEncode({
      'op': 'add',
      'ssid': ssid,
      'pass': password,
      if (cloudId != null && cloudId.isNotEmpty) 'id': cloudId,
    }));
    debugPrint('[WIFI-CFG] payload: ssid="$ssid" id="${cloudId ?? '-'}" '
        '(${payload.length} bytes)');
    final text = await _withWifiChr(
      device,
      (chr) => _writeAndRead(chr, payload),
    );
    debugPrint('[WIFI-CFG] respuesta del nodo: $text');
    if (text.startsWith('ERR')) {
      throw Exception(switch (text) {
        'ERR:JSON' => 'El nodo no entendió los datos',
        'ERR:SSID' => 'Falta el nombre de la red (SSID)',
        'ERR:LEN' => 'La red o contraseña es demasiado larga',
        'ERR:FULL' => 'Memoria llena (5 redes): elimina una antes de agregar otra',
        'ERR:ID' => 'El nodo rechazó el ID de nube',
        _ => 'El nodo rechazó la configuración ($text)',
      });
    }
  }

  /// Lee del nodo la lista de redes WiFi guardadas (sin contraseñas).
  Future<List<String>> readSavedWifiNetworks(DiscoveredDevice device) async {
    final text = await _withWifiChr(device, (chr) async {
      final resp = await chr.read(timeout: 5);
      return utf8.decode(resp, allowMalformed: true).trim();
    });
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) {
        return decoded.whereType<String>().toList();
      }
    } catch (_) {}
    return const [];
  }

  /// Elimina una red guardada en el nodo.
  Future<void> deleteWifiNetwork(DiscoveredDevice device, String ssid) async {
    final payload =
        utf8.encode(jsonEncode({'op': 'del', 'ssid': ssid}));
    final text = await _withWifiChr(
      device,
      (chr) => _writeAndRead(chr, payload),
    );
    if (text == 'ERR:NOTFOUND') throw Exception('Esa red no está guardada');
    if (text.startsWith('ERR')) {
      throw Exception('El nodo rechazó la eliminación ($text)');
    }
  }

  BluetoothDevice _putIfAbsent(BluetoothDevice dev) {
    return _found.putIfAbsent(dev.remoteId.str, () => dev);
  }
}

class BleNodoConnection implements NodoConnection {
  final BluetoothDevice _device;
  BluetoothCharacteristic? _intervalChr;
  BluetoothCharacteristic? _autonomyChr;
  BluetoothCharacteristic? _liveChr;
  BluetoothCharacteristic? _batteryChr;
  BluetoothCharacteristic? _histCountChr;
  BluetoothCharacteristic? _histNextChr;
  BluetoothCharacteristic? _statusChr;
  BluetoothCharacteristic? _valveChr;

  final _controller = StreamController<Reading?>.broadcast();
  StreamSubscription? _liveSub;

  /// Desfase (segundos) a sumar a cada timestamp del nodo porque en modo
  /// "banco" el ESP32 no sincroniza hora (sin NTP) y reporta segundos desde
  /// el boot (~1970). 0 si el nodo tiene reloj real.
  int _clockOffsetSec;

  BleNodoConnection(this._device)
      : _clockOffsetSec = DevicePrefs.instance
            .getClockOffsetSec(_device.remoteId.str) {
    _mapCharacteristics();
    _liveSub = _liveChr?.onValueReceived.listen((value) {
      final r = _parseLive(value);
      if (r != null && !_controller.isClosed) _controller.add(r);
    });
  }

  /// Detecta y guarda el desfase de reloj del nodo usando la lectura en vivo:
  /// si llegó de un nodo sin NTP (timestamp años en el pasado), todo lo que
  /// descarguemos se desplaza para caer en época real. Se llama al conectar.
  Future<void> calibrateClock(DateTime now) async {
    final raw = await _readRawLive();
    if (raw == null) return;
    final diff = now.difference(raw.timestamp);
    // Sincronizado con NTP: el vivo está "ahora" o a minutos. Sin NTP: años/meses.
    if (raw.timestamp.year < 2020 ||
        diff.inDays.abs() > 2) {
      _clockOffsetSec = diff.inSeconds;
      await DevicePrefs.instance
          .setClockOffsetSec(_device.remoteId.str, _clockOffsetSec);
    } else {
      _clockOffsetSec = 0;
      await DevicePrefs.instance
          .setClockOffsetSec(_device.remoteId.str, 0);
    }
  }

  Reading _applyClock(Reading r) {
    if (_clockOffsetSec == 0) return r;
    return r.shifted(Duration(seconds: _clockOffsetSec));
  }

  Future<Reading?> _readRawLive() async {
    final value = await _liveChr?.read();
    if (value == null) return null;
    return _parseLive(value, applyClock: false);
  }

  /// Cambios del estado BLE del hardware (conectado/desconectado).
  Stream<BluetoothConnectionState> get connectionStateStream =>
      _device.connectionState;

  void _mapCharacteristics() {
    for (final service in _device.servicesList) {
      if (service.uuid.str != kServiceUuid) continue;
      for (final characteristic in service.characteristics) {
        switch (characteristic.uuid.str) {
          case kUuidInterval:
            _intervalChr = characteristic;
          case kUuidAutonomy:
            _autonomyChr = characteristic;
          case kUuidLive:
            _liveChr = characteristic;
            characteristic.setNotifyValue(true);
          case kUuidBattery:
            _batteryChr = characteristic;
          case kUuidHistCount:
            _histCountChr = characteristic;
          case kUuidHistNext:
            _histNextChr = characteristic;
          case kUuidStatus:
            _statusChr = characteristic;
          case kUuidValve:
            _valveChr = characteristic;
        }
      }
    }
  }

  Reading? _parseLive(List<int> value, {bool applyClock = true}) {
    final text = utf8.decode(value, allowMalformed: true).trim();
    if (text.isEmpty) return null;
    try {
      final json = jsonDecode(text);
      if (json is Map<String, dynamic>) {
        final r = Reading.fromJsonMap(json);
        return applyClock ? _applyClock(r) : r;
      }
    } catch (_) {}
    return null;
  }

  @override
  Stream<Reading?> get liveReadingStream => _controller.stream;

  @override
  Future<int?> readInterval() async {
    final value = await _intervalChr?.read();
    if (value == null) return null;
    final text = utf8.decode(value, allowMalformed: true).trim();
    return int.tryParse(text);
  }

  @override
  Future<void> setInterval(int intervalMin) async {
    await _intervalChr?.write(utf8.encode('$intervalMin'));
  }

  @override
  Future<String> readAutonomy() async {
    final value = await _autonomyChr?.read();
    if (value == null) return '—';
    return utf8.decode(value, allowMalformed: true).trim();
  }

  @override
  Future<Reading?> readLive() async {
    final value = await _liveChr?.read();
    if (value == null) return null;
    return _parseLive(value);
  }

  @override
  Future<BatteryInfo?> readBattery() async {
    final value = await _batteryChr?.read();
    if (value == null) return null;
    final text = utf8.decode(value, allowMalformed: true).trim();
    final voltageMatch = RegExp(r'(\d+(?:\.\d+)?)V').firstMatch(text);
    final levelMatch = RegExp(r'\((\d+)%\)').firstMatch(text);
    if (voltageMatch == null) return null;
    return BatteryInfo(
      voltage: double.tryParse(voltageMatch.group(1)!) ?? 0,
      level: (double.tryParse(levelMatch?.group(1) ?? '') ?? 0) / 100,
    );
  }

  @override
  Future<int> readHistoryCount() async {
    final value = await _histCountChr?.read();
    if (value == null) return 0;
    return int.tryParse(utf8.decode(value, allowMalformed: true).trim()) ?? 0;
  }

  @override
  Future<List<Reading>> readHistory({
    void Function(int received)? onProgress,
  }) async {
    final readings = <Reading>[];
    var emptyTries = 0;
    final chr = _histNextChr;
    if (chr == null) {
      debugPrint('[BLE] readHistory: característica de historial no encontrada');
      return readings;
    }
    final total = await readHistoryCount();
    debugPrint('[BLE] readHistory: total en nodo = $total');

    // Multiples chunks; cada Read del nodo entrega lo que quepa en una
    // respuesta GATT (~512 B, ~2-3 lecturas). Se termina cuando el nodo
    // devuelve vacío (fin del historial) o al alcanzar [total].
    var safety = 0;
    const int maxReads = 2000;
    while (safety++ < maxReads) {
      if (total > 0 && readings.length >= total) break;
      final chunk = await chr.read();
      final text = utf8.decode(chunk, allowMalformed: true).trim();
      debugPrint('[BLE] readHistory chunk #$safety: "${_clip(text)}" '
          '(${text.length} chars)');

      if (text.isEmpty || text == '[]') {
        emptyTries++;
        if (emptyTries >= 3) break; // el nodo no tiene (más) lecturas
        await Future<void>.delayed(const Duration(milliseconds: 250));
        continue;
      }
      emptyTries = 0;

      final Object? decoded;
      try {
        decoded = jsonDecode(text);
      } catch (_) {
        debugPrint('[BLE] readHistory: respuesta no JSON, cortando');
        break;
      }
      if (decoded is! List) {
        debugPrint('[BLE] readHistory: no es lista, cortando');
        break;
      }
      if (decoded.isEmpty) break;
      for (final item in decoded) {
        if (item is Map<String, dynamic>) {
          readings.add(_applyClock(Reading.fromJsonMap(item)));
        }
      }
      onProgress?.call(readings.length);
    }
    debugPrint('[BLE] readHistory total: ${readings.length} lecturas');
    return readings;
  }

  static String _clip(String s) => s.length <= 120 ? s : '${s.substring(0, 120)}…';

  @override
  Future<ConnectionStatus?> readConnectionStatus() async {
    final value = await _statusChr?.read();
    if (value == null) return null;
    final text = utf8.decode(value, allowMalformed: true).trim();
    if (text.isEmpty) return null;
    try {
      final json = jsonDecode(text);
      if (json is! Map<String, dynamic>) return null;
      WifiLinkInfo? wifi;
      final wifiJson = json['wifi'];
      if (wifiJson is Map<String, dynamic>) {
        wifi = WifiLinkInfo(
          connected: wifiJson['connected'] == true,
          ssid: wifiJson['ssid'] as String?,
          ip: wifiJson['ip'] as String?,
          rssi: (wifiJson['rssi'] as num?)?.toInt() ?? 0,
        );
      }
      return ConnectionStatus(
        bluetooth: json['bt'] == true,
        wifi: wifi,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> setValve(bool on) async {
    await _valveChr?.write(utf8.encode(on ? '1' : '0'), timeout: 10);
  }

  @override
  Future<bool?> readValve() async {
    final value = await _valveChr?.read();
    if (value == null) return null;
    final text = utf8.decode(value, allowMalformed: true).trim();
    if (text.isEmpty) return null;
    return text == '1' || text.toLowerCase() == 'on';
  }

  @override
  Future<void> close() async {
    await _liveSub?.cancel();
    if (!_controller.isClosed) await _controller.close();
    if (_device.isConnected) await _device.disconnect();
  }
}
