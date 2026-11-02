import 'package:flutter/material.dart';
import 'package:medidor_humedad/models/cloud_device.dart';
import 'package:medidor_humedad/models/crop.dart';
import 'package:medidor_humedad/models/reading.dart';
import 'package:medidor_humedad/models/sector.dart';
import 'package:medidor_humedad/services/app_settings.dart';
import 'package:medidor_humedad/services/auth_service.dart';
import 'package:medidor_humedad/services/device_history_cache.dart';
import 'package:medidor_humedad/services/ble_live_store.dart';
import 'package:medidor_humedad/services/cloud_service.dart';
import 'package:medidor_humedad/widgets/metrics_chart.dart';
import 'package:medidor_humedad/widgets/signal_bars.dart';

import 'cloud_device_detail_screen.dart';

class SectorDetailScreen extends StatefulWidget {
  final Sector sector;
  final List<CloudDevice> devices;
  final Crop? crop;

  const SectorDetailScreen({
    super.key,
    required this.sector,
    required this.devices,
    this.crop,
  });

  @override
  State<SectorDetailScreen> createState() => _SectorDetailScreenState();
}

class _SectorDetailScreenState extends State<SectorDetailScreen> {
  late List<CloudDevice> _devices;
  late Future<List<Reading>> _comparisonFuture;
  int _rangeHours = 24;
  bool _refreshing = false;

  /// Umbral de riego: el propio del sector si está definido, si no el del cultivo.
  double? get _threshold {
    final own = widget.sector.irrigateBelow;
    if (own != null) return own;
    final crop = widget.crop?.irrigateBelow;
    return (crop ?? 0) > 0 ? crop : null;
  }

  static const _ranges = [
    (hours: 24, label: '24 h'),
    (hours: 168, label: '7 días'),
    (hours: 720, label: '30 días'),
  ];

  @override
  void initState() {
    super.initState();
    _devices = widget.devices;
    _comparisonFuture = _loadComparison();
  }

  /// Recarga las sondas del sector desde la nube y actualiza la comparativa.
  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final uid = AuthService.instance.currentUser?.uid;
      if (uid != null) {
        List<CloudDevice> updated = [];
        try {
          final all = await CloudService.instance.myDevices(uid);
          updated = all
              .where((d) =>
                  d.fieldId == widget.sector.fieldId &&
                  d.sectorId == widget.sector.id)
              .toList();
        } catch (_) {}
        if (updated.isNotEmpty && mounted) {
          setState(() => _devices = updated);
        }
      }
      if (!mounted) return;
      setState(() => _comparisonFuture = _loadComparison());
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<List<Reading>> _loadComparison() async {
    final since = DateTime.now().subtract(Duration(hours: _rangeHours));
    final now = DateTime.now();
    final results = await Future.wait([
      for (final d in _devices)
        CloudService.instance.readingsFor(d.deviceId,
            from: since, limit: 1000)
            .then<List<Reading>>((list) async => list.isNotEmpty
                ? list
                : DeviceHistoryCache.instance.loadWindow(d.deviceId, since, now))
            .catchError((_) => DeviceHistoryCache.instance.loadWindow(d.deviceId, since, now)),
    ]);
    return results.expand((r) => r).toList();
  }

  void _setRange(int hours) {
    if (_rangeHours == hours) return;
    setState(() {
      _rangeHours = hours;
      _comparisonFuture = _loadComparison();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.sector;
    final suffix = AppSettings.unitSuffix();

    if (s.number == BleLiveStore.instance.assignedSectorNumber &&
        _threshold != null) {
      BleLiveStore.instance.lowHumidityThreshold = _threshold;
    }

    return Scaffold(
      appBar: AppBar(
        title: Text('${s.name} · ${s.variety}'),
        actions: [
          IconButton(
            tooltip: 'Actualizar datos',
            onPressed: _refreshing ? null : _refresh,
            icon: _refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
        children: [
          _infoCard(s),
          const SizedBox(height: 16),
          _liveReadingCard(s),
          if (widget.crop != null) ...[
            const SizedBox(height: 16),
            _cropCard(widget.crop!),
          ],
          const SizedBox(height: 16),
          Text('Sondas del sector (${_devices.length})',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (_devices.isEmpty)
            const Padding(
              padding: EdgeInsets.all(8),
              child: Text(
                'Sin sondas en la nube. Conecta tu nodo por Bluetooth para '
                'ver su lectura real en la tarjeta azul de arriba.',
                style: TextStyle(color: Colors.grey),
              ),
            )
          else
            for (final d in _devices) _deviceCard(d, suffix),
          const SizedBox(height: 16),
          if (_devices.length > 1) ...[
            Row(
              children: [
                Expanded(
                  child: Text('Comparativa de humedad (últimas $_rangeLabel())',
                      style: Theme.of(context).textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SegmentedButton<int>(
              segments: [
                for (final r in _ranges)
                  ButtonSegment(value: r.hours, label: Text(r.label)),
              ],
              selected: {_rangeHours},
              onSelectionChanged: (s) => _setRange(s.first),
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(height: 8),
            FutureBuilder<List<Reading>>(
              future: _comparisonFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: CircularProgressIndicator(),
                    ),
                  );
                }
                final all = snapshot.data ?? [];
                if (all.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Sin datos para comparar.',
                        style: TextStyle(color: Colors.grey)),
                  );
                }
                final colors = [
                  Colors.blue,
                  Colors.green,
                  Colors.purple,
                  Colors.teal,
                  Colors.indigo,
                  Colors.orange,
                  Colors.pink,
                  Colors.brown,
                ];
                final series = <MetricSeries>[
                  for (var i = 0; i < _devices.length; i++)
                    MetricSeries(
                      label: _devices[i].name,
                      color: colors[i % colors.length],
                      points: [
                        for (final r in all)
                          if (r.humidity > 0) MetricPoint(r.timestamp, r.humidity),
                      ],
                    ),
                ];
                final threshold = _threshold;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MetricsChart(
                      series: series,
                      unitLabel: '%',
                      minY: 0,
                      maxY: 100,
                      showHour: _rangeHours <= 24,
                      thresholdY: threshold,
                      thresholdLabel: threshold == null
                          ? null
                          : 'Umbral riego <${threshold.toStringAsFixed(0)}%',
                    ),
                    if (threshold != null)
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Línea roja: umbral de riego sugerido del cultivo.',
                          style: TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ],
        ),
      ),
    );
  }

  String _rangeLabel() {
    for (final r in _ranges) {
      if (r.hours == _rangeHours) return r.label;
    }
    return '$_rangeHours h';
  }

  Widget _infoCard(Sector s) {
    final rows = <(String, String)>[
      if (s.blocks != null) ('Bloques', s.blocks!),
      ('Superficie', '${s.areaHa.toStringAsFixed(2)} Ha'),
      ('Emisor', s.emitterType),
      if (s.emitterFlowLh != null)
        ('Caudal emisor', '${s.emitterFlowLh!.toStringAsFixed(2)} L/h'),
      if (s.irrigationTimeH != null)
        ('Tiempo riego', '${s.irrigationTimeH!.toStringAsFixed(2)} h'),
      if (s.numLines != null) ('N° líneas', '${s.numLines}'),
      if (s.rowSpacing != null)
        ('Entre hilera', '${s.rowSpacing!.toStringAsFixed(2)} m'),
      if (s.inRowSpacing != null)
        ('Sobre hilera', '${s.inRowSpacing!.toStringAsFixed(1)} m'),
      if (s.emitterSpacing != null)
        ('Sep. emisor', '${s.emitterSpacing!.toStringAsFixed(2)} m'),
      if (s.totalFlowM3h != null)
        ('Caudal total', '${s.totalFlowM3h!.toStringAsFixed(1)} m³/h'),
      if (s.pressureMca != null)
        ('Presión', '${s.pressureMca!.toStringAsFixed(1)} m.c.a.'),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(label,
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(color: Colors.grey)),
                    Text(value,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _liveReadingCard(Sector s) {
    return ValueListenableBuilder<Reading?>(
      valueListenable: BleLiveStore.instance.live,
      builder: (context, live, _) {
        final isAssigned =
            live != null && s.number == BleLiveStore.instance.assignedSectorNumber;
        if (!isAssigned) return const SizedBox.shrink();
        final deviceName = BleLiveStore.instance.deviceName.value;
        final depthEntries = live.humidityByDepth.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key));
        return Card(
          color: Colors.blue.shade50,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.bluetooth, color: Colors.blue),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Humedad en vivo · ${s.name}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    Icon(Icons.sensors, color: Colors.blue.shade700),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${live.humidity.toStringAsFixed(1)}%',
                      style: const TextStyle(
                        fontSize: 40,
                        height: 1,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Lectura del nodo (${deviceName ?? 'Bluetooth'}) '
                        'asignada a este sector en el banco de pruebas.',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                  ],
                ),
                if (depthEntries.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Perfil por profundidad:',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final e in depthEntries)
                        Chip(
                          visualDensity: VisualDensity.compact,
                          backgroundColor: Colors.blue.shade100,
                          label: Text(
                              '${e.key} cm: ${e.value.toStringAsFixed(1)}%'),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                Text(
                  'Última lectura: ${_formatAge(live.timestamp)}',
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _formatAge(DateTime ts) {
    final diff = DateTime.now().difference(ts.toLocal());
    if (diff.inSeconds < 10) return 'hace instantes';
    if (diff.inMinutes < 1) return 'hace ${diff.inSeconds}s';
    if (diff.inHours < 1) return 'hace ${diff.inMinutes} min';
    if (diff.inDays < 1) return 'hace ${diff.inHours} h';
    return 'hace ${diff.inDays} d';
  }

  Widget _cropCard(Crop crop) {
    final rows = <(String, String)>[
      ('Especie/Variedad', crop.name),
      if (crop.kc != null) ('Coef. cultivo (Kc)', '${crop.kc}'),
      if (crop.etpMmDay != null)
        ('ET potencial', '${crop.etpMmDay!.toStringAsFixed(1)} mm/día'),
      if (crop.etActualMmDay != null)
        ('ET actual', '${crop.etActualMmDay!.toStringAsFixed(2)} mm/día'),
      if (crop.efficiencyPct != null)
        ('Eficiencia aplicación', '${crop.efficiencyPct!.toStringAsFixed(0)}%'),
      if (crop.laminaBrutaMmDay != null)
        ('Lámina bruta a reponer',
            '${crop.laminaBrutaMmDay!.toStringAsFixed(1)} mm/día'),
      if (_threshold != null)
        ('Riego sugerido bajo', '< ${_threshold!.toStringAsFixed(0)}%'),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.eco_outlined, color: Colors.green),
                const SizedBox(width: 8),
                Text('Datos del cultivo',
                    style: Theme.of(context).textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 8),
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(label,
                        style: Theme.of(context)
                            .textTheme
                            .bodyMedium
                            ?.copyWith(color: Colors.grey)),
                    Text(value,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _deviceCard(CloudDevice d, String suffix) {
    final threshold = _threshold;
    final hum = d.humidity;
    final soilTemp = d.soilTemp;
    final needsIrrigation =
        threshold != null && hum != null && hum < threshold;

    final tempText = (soilTemp == null || soilTemp.isNaN)
        ? ''
        : ' · Temp: ${AppSettings.toDisplay(soilTemp).toStringAsFixed(1)}$suffix';

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: ListTile(
        leading: Icon(
          Icons.sensors,
          color: needsIrrigation ? Colors.red : Colors.green,
        ),
        title: Text(d.name),
        subtitle: Text(
          'Humedad: ${hum == null ? '—' : '${hum.toStringAsFixed(1)}%'}'
          '$tempText'
          '${needsIrrigation ? '\nRequiere riego (<${threshold.toStringAsFixed(0)}%)' : ''}',
        ),
        isThreeLine: needsIrrigation,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SignalBars(rssi: d.rssi, size: 14),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right),
          ],
        ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => CloudDeviceDetailScreen(device: d),
          ),
        ),
      ),
    );
  }
}
