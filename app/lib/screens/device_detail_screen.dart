import 'dart:async';

import 'package:flutter/material.dart';
import 'package:medidor_humedad/models/device.dart';
import 'package:medidor_humedad/models/reading.dart';
import 'package:medidor_humedad/services/app_firebase.dart';
import 'package:medidor_humedad/services/auth_service.dart';
import 'package:medidor_humedad/services/autonomy.dart';
import 'package:medidor_humedad/services/ble_connection_manager.dart';
import 'package:medidor_humedad/screens/settings_screen.dart';
import 'package:medidor_humedad/services/cloud_service.dart';
import 'package:medidor_humedad/services/device_history_cache.dart';
import 'package:medidor_humedad/services/device_service.dart';
import 'package:medidor_humedad/services/csv_exporter_io.dart' as csv;
import 'package:medidor_humedad/services/nodo_connection.dart';
import 'package:medidor_humedad/widgets/humidity_chart.dart';

class DeviceDetailScreen extends StatefulWidget {
  final DeviceService service;
  final DiscoveredDevice device;

  const DeviceDetailScreen({
    super.key,
    required this.service,
    required this.device,
  });

  @override
  State<DeviceDetailScreen> createState() => _DeviceDetailScreenState();
}

class _DeviceDetailScreenState extends State<DeviceDetailScreen> {
  /// En demo la conexión es local y se cierra al salir. En hardware real la
  /// conexión vive en [BleConnectionManager] y persiste al navegar.
  NodoConnection? _demoConn;
  StreamSubscription<Reading?>? _liveSub;

  bool _connecting = false;
  bool _busy = false;
  String _error = '';

  Reading? _latest;
  List<Reading> _history = [];
  int? _interval;
  String _autonomy = '—';
  BatteryInfo? _battery;
  int? _historyCount;
  int? _totalInNode;
  int _downloadProgress = 0;
  bool _downloading = false;
  ConnectionStatus? _status;

  bool get _isDemo => widget.service.isDemo;
  NodoConnection? get _conn =>
      _isDemo ? _demoConn : BleConnectionManager.instance.conn;

  @override
  void initState() {
    super.initState();
    if (!_isDemo) {
      BleConnectionManager.instance.connected.addListener(_onBtStateChanged);
    }
    _restoreCachedHistory();
    _connect();
  }

  /// Al abrir la pantalla carga el historial previamente descargado/caceteado
  /// del nodo, para que la información persista entre sesiones.
  Future<void> _restoreCachedHistory() async {
    final cached = await DeviceHistoryCache.instance.loadAll(widget.device.id);
    if (!mounted || cached.isEmpty) return;
    setState(() {
      _history = cached;
      _historyCount = cached.length;
    });
  }

  @override
  void dispose() {
    BleConnectionManager.instance.connected.removeListener(_onBtStateChanged);
    _liveSub?.cancel();
    if (_isDemo) _demoConn?.close();
    super.dispose();
  }

  void _onBtStateChanged() {
    if (_isDemo || !mounted) return;
    if (BleConnectionManager.instance.connected.value) return;
    setState(() {
      if (_error.isEmpty) _error = 'Bluetooth desconectado (fuera de alcance).';
      _latest = null;
      _history = [];
      _status = null;
    });
  }

  Future<void> _connect() async {
    if (_connecting) return;
    setState(() {
      _connecting = true;
      _error = '';
    });
    try {
      final NodoConnection conn;
      if (_isDemo) {
        conn = await widget.service.connect(widget.device);
        _demoConn = conn;
      } else {
        final mgr = BleConnectionManager.instance;
        if (!mgr.isConnected) {
          await mgr.connect(widget.service, widget.device);
        }
        final shared = mgr.conn;
        if (shared == null) throw Exception('Sin conexión');
        conn = shared;
      }
      if (!mounted) {
        if (_isDemo) await conn.close();
        return;
      }
      _liveSub?.cancel();
      _liveSub = conn.liveReadingStream.listen((reading) {
        if (reading != null && mounted) {
          setState(() {
            _latest = reading;
            _history.add(reading);
            if (_history.length > 300) _history.removeAt(0);
          });
          unawaited(DeviceHistoryCache.instance.append(widget.device.id, reading));
        }
      });
      await _refreshAll();
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'No se pudo conectar: $e');
      }
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _disconnect() async {
    if (mounted) setState(() => _error = 'Dispositivo desconectado.');
    await BleConnectionManager.instance.disconnect();
  }

  Future<void> _refreshAll() async {
    final conn = _conn;
    if (conn == null) return;
    final interval = await conn.readInterval();
    final autonomy = await conn.readAutonomy();
    final battery = await conn.readBattery();
    final live = await conn.readLive();
    final count = await conn.readHistoryCount();
    ConnectionStatus? status;
    try {
      status = await conn.readConnectionStatus();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _interval = interval;
      _autonomy = autonomy;
      _battery = battery;
      _status = status;
      if (live != null) {
        _latest = live;
        if (_history.isEmpty || _history.last.timestamp != live.timestamp) {
          _history.add(live);
        }
      }
      _historyCount = count;
    });
  }

  Future<void> _selectInterval(int candidate) async {
    if (_interval == candidate) return;
    final capacity = kDefaultBatteryCapacityMah;
    final level = _battery?.level ?? (_latest?.batteryLevel ?? 1.0);
    final days = autonomyDays(candidate, capacity, level);
    final isLow = days < kAutonomyWarningDays;

    final apply = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: Icon(
          isLow ? Icons.warning_amber_rounded : Icons.battery_charging_full,
          color: isLow ? Colors.orange : Colors.green,
          size: 40,
        ),
        title: Text('Intervalo de $candidate min'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Autonomía estimada de batería sin sol: ~${formatAutonomy(days)}.',
            ),
            const SizedBox(height: 12),
            Text(
              isLow
                  ? 'Con lecturas tan frecuentes el consumo sube bastante. '
                      'Deberás revisar y recargar la batería con más frecuencia, '
                      'y el panel solar será crítico.'
                  : 'Las lecturas más frecuentes aumentan el consumo. '
                      'Revisa la autonomía de la batería según tu configuración.',
              style: TextStyle(
                color: isLow ? Colors.orange.shade800 : Colors.grey.shade700,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Aplicar'),
          ),
        ],
      ),
    );

    if (apply != true) return;

    setState(() => _busy = true);
    try {
      await _conn?.setInterval(candidate);
      await _refreshAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Intervalo actualizado a $candidate min')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al cambiar intervalo: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _downloadHistory() async {
    final conn = _conn;
    if (conn == null) return;
    final total = await conn.readHistoryCount();
    if (!mounted) return;
    setState(() {
      _downloading = true;
      _totalInNode = total > 0 ? total : null;
      _downloadProgress = 0;
      _busy = true;
    });
    try {
      final downloaded = await conn.readHistory(
        onProgress: (received) {
          if (mounted) setState(() => _downloadProgress = received);
        },
      );
      if (!mounted) return;

      // Fusiona lo descargado del nodo con lo que ya estaba en caché local Y
      // lo acumulado en memoria. Asi la descarga nunca deja en 0 ni pierde
      // las lecturas en vivo recibidas mientras estaba abierta la pantalla.
      final existing = await DeviceHistoryCache.instance.loadAll(widget.device.id);
      final merged = DeviceHistoryCache.mergeByTimestamp([
        ...downloaded,
        ..._history,
      ], existing);
      await DeviceHistoryCache.instance.saveAll(widget.device.id, merged);
      if (!mounted) return;
      setState(() {
        _history = merged;
        _historyCount = merged.length;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: downloaded.isEmpty
              ? const Text('El nodo no tiene lecturas almacenadas (queda lo descargado antes).')
              : Text('Historial descargado: ${downloaded.length} lecturas (${merged.length} en total)'),
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al descargar historial: $e')),
        );
      }
    } finally {
      if (mounted) setState(() {
        _downloading = false;
        _downloadProgress = 0;
        _totalInNode = null;
        _busy = false;
      });
    }
  }

  bool get _canClaim =>
      AppFirebase.configured && AuthService.instance.currentUser != null;

  Future<void> _claimDevice() async {
    final user = AuthService.instance.currentUser;
    if (user == null) return;
    setState(() => _busy = true);
    try {
      await CloudService.instance.claimDevice(
        user.uid,
        widget.device.id,
        widget.device.name,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Dispositivo vinculado a tu cuenta (en la nube)'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al vincular: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.device.name),
        actions: [
          IconButton(
            onPressed: _connecting || _busy ? null : _refreshAll,
            icon: const Icon(Icons.refresh),
          ),
          if (!_isDemo)
            ValueListenableBuilder<bool>(
              valueListenable: BleConnectionManager.instance.connected,
              builder: (context, on, _) => on
                  ? IconButton(
                      tooltip: 'Desconectar Bluetooth',
                      icon: const Icon(Icons.bluetooth_disabled),
                      onPressed: _connecting || _busy ? null : _disconnect,
                    )
                  : const SizedBox.shrink(),
            ),
        ],
      ),
      body: _connecting
          ? const Center(child: CircularProgressIndicator())
          : _error.isNotEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error_outline, size: 48),
                        const SizedBox(height: 12),
                        Text(_error, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _connect,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                )
              :                     ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    _connectionBadge(context),
                    const SizedBox(height: 16),
                    if (!widget.service.isDemo) ...[
                      _connectionCard(context),
                      const SizedBox(height: 16),
                    ],
                    if (_canClaim) ...[
                      _claimCard(context),
                      const SizedBox(height: 16),
                    ],
                    _statusCard(context),
                    const SizedBox(height: 16),
                    _autonomyCard(context),
                    const SizedBox(height: 16),
                    _intervalCard(context),
                    const SizedBox(height: 16),
                    _historyCard(context),
                  ],
                ),
    );
  }

  Widget _connectionBadge(BuildContext context) {
    final isBle = widget.service.isDemo == false;
    return Card(
      color: isBle
          ? Colors.green.shade50
          : Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(
              isBle ? Icons.bluetooth : Icons.phone_android,
              color: isBle ? Colors.blue : Colors.grey,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isBle ? 'Conectado por Bluetooth' : 'Modo demo (sin hardware)',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: isBle ? Colors.green.shade800 : Colors.grey.shade700,
                    ),
                  ),
                  Text(
                    'ID: ${widget.device.id}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _connectionCard(BuildContext context) {
    final status = _status;
    final wifi = status?.wifi;
    final connected = wifi?.connected == true;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.settings_input_antenna, size: 20),
                const SizedBox(width: 8),
                Text(
                  'Conexión',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.bluetooth, color: Colors.blue, size: 20),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Bluetooth',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  'Conectado',
                  style: TextStyle(
                    color: Colors.green.shade800,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            Row(
              children: [
                Icon(
                  Icons.wifi,
                  color: connected ? Colors.green : Colors.grey,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'WiFi',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      if (status == null)
                        const Text(
                          '—',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        )
                      else if (connected)
                        Text(
                          'Conectado a "${wifi?.ssid ?? ''}"\n'
                          'IP ${wifi?.ip ?? '—'} · señal ${wifi?.rssi ?? 0} dBm',
                          style: TextStyle(fontSize: 12, color: Colors.green.shade800),
                        )
                      else
                        const Text(
                          'Sin conexión WiFi',
                          style: TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.wifi_tethering, color: Colors.blue),
                  tooltip: 'Configurar WiFi del nodo',
                  onPressed: _busy ? null : _openWifiConfig,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openWifiConfig() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF0B1220),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const NodeWifiSheet(),
    );
    if (mounted) _refreshAll();
  }

  Widget _claimCard(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: ListTile(
        leading: const Icon(Icons.cloud_upload_outlined, size: 32),
        title: const Text('Vincular a mi cuenta'),
        subtitle: const Text(
          'El dispositivo aparecerá en tus dispositivos de la nube.',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: _busy ? null : _claimDevice,
      ),
    );
  }

  Widget _statusCard(BuildContext context) {
    final latest = _latest;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Lectura en vivo', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        latest == null
                            ? '—'
                            : '${latest.humidity.toStringAsFixed(1)}%',
                        style: const TextStyle(fontSize: 44, fontWeight: FontWeight.bold),
                      ),
                      const Text('Humedad'),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        latest == null
                            ? '—'
                            : '${latest.batteryVoltage.toStringAsFixed(2)} V',
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                      ),
                      Text(
                        latest == null
                            ? 'Batería'
                            : '${(latest.batteryLevel * 100).toStringAsFixed(0)}%',
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 160,
              child: HumidityChart(readings: _history),
            ),
          ],
        ),
      ),
    );
  }

  Widget _autonomyCard(BuildContext context) {
    final days = _battery?.level != null
        ? autonomyDays(
            _interval ?? 30,
            kDefaultBatteryCapacityMah,
            _battery!.level,
          )
        : null;
    final low = days != null && days < kAutonomyWarningDays;
    return Card(
      child: ListTile(
        leading: Icon(
          low ? Icons.battery_alert : Icons.battery_charging_full,
          color: low ? Colors.orange : Colors.green,
          size: 32,
        ),
        title: const Text('Autonomía de batería'),
        subtitle: Text(
          days != null
              ? '~${formatAutonomy(days)} sin sol a ${_interval ?? 30} min'
              : _autonomy,
        ),
        isThreeLine: false,
      ),
    );
  }

  Widget _intervalCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Intervalo de lectura',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Cada cambio muestra la autonomía de batería estimada.',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final interval in kAllowedIntervals)
                  ChoiceChip(
                    label: Text('$interval min'),
                    selected: _interval == interval,
                    onSelected: _busy ? null : (_) => _selectInterval(interval),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _historyCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.history, size: 24),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _historyCount != null
                        ? '$_historyCount lecturas en el nodo'
                        : 'Descarga el historial del nodo',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (_history.isNotEmpty)
                  Text(
                    '${_history.length} en la app',
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                  ),
              ],
            ),
            if (_history.isNotEmpty) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 160,
                child: HumidityChart(readings: _history),
              ),
              const SizedBox(height: 8),
            ],
            if (_downloading) ...[
              if (_totalInNode != null && _totalInNode! > 0) ...[
                LinearProgressIndicator(
                  value: _downloadProgress / _totalInNode!,
                  minHeight: 4,
                ),
                const SizedBox(height: 4),
                Text(
                  'Descargando... $_downloadProgress / $_totalInNode lecturas',
                  style: const TextStyle(color: Colors.grey, fontSize: 12),
                ),
              ] else ...[
                const LinearProgressIndicator(minHeight: 4),
                const SizedBox(height: 4),
                const Text(
                  'Descargando historial del nodo...',
                  style: TextStyle(color: Colors.grey, fontSize: 12),
                ),
              ],
              const SizedBox(height: 4),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _downloadHistory,
                    icon: _downloading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.download),
                    label: Text(_downloading ? 'Descargando...' : 'Descargar del nodo'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy || _history.isEmpty ? null : _exportCsv,
                    icon: const Icon(Icons.ios_share),
                    label: const Text('Exportar CSV'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportCsv() async {
    if (!mounted) return;
    final controller = TextEditingController(
      text: 'historial_${widget.device.name}',
    );
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Nombre del archivo'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Se compartirá el archivo CSV para que elijas dónde guardarlo.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                suffixText: '.csv',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Exportar'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    final filename = name.endsWith('.csv') ? name : '$name.csv';
    try {
      await csv.saveCsv(_buildCsv(_history), filename);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo exportar: $e')),
        );
      }
    }
  }

  String _buildCsv(List<Reading> readings) {
    final buf = StringBuffer();
    buf.writeln('timestamp,humedad,temperatura_suelo,bateria_v,bateria_pct,rssi');
    for (final r in readings) {
      buf.writeln(
        '${r.timestamp.toIso8601String()},'
        '${r.humidity.toStringAsFixed(1)},'
        '${r.soilTemp.isNaN ? '' : r.soilTemp.toStringAsFixed(1)},'
        '${r.batteryVoltage.toStringAsFixed(2)},'
        '${(r.batteryLevel * 100).toStringAsFixed(0)},'
        '${r.rssi}',
      );
    }
    return buf.toString();
  }
}
