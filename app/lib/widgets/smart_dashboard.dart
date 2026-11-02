import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:medidor_humedad/models/cloud_device.dart';
import 'package:medidor_humedad/models/crop.dart';
import 'package:medidor_humedad/models/field.dart';
import 'package:medidor_humedad/models/reading.dart';
import 'package:medidor_humedad/models/sector.dart';
import 'package:medidor_humedad/screens/cloud_device_detail_screen.dart';
import 'package:medidor_humedad/screens/irrigation_plan_screen.dart';
import 'package:medidor_humedad/screens/access_share_screen.dart';
import 'package:medidor_humedad/screens/sector_detail_screen.dart';
import 'package:medidor_humedad/screens/settings_screen.dart';
import 'package:medidor_humedad/services/app_settings.dart';
import 'package:medidor_humedad/services/auth_service.dart';
import 'package:medidor_humedad/services/automation_service.dart';
import 'package:medidor_humedad/services/device_history_cache.dart';
import 'package:medidor_humedad/services/ble_connection_manager.dart';
import 'package:medidor_humedad/services/ble_live_store.dart';
import 'package:medidor_humedad/services/cloud_service.dart';
import 'package:medidor_humedad/services/local_notifications.dart';
import 'package:medidor_humedad/services/offline_cache.dart';
import 'package:medidor_humedad/widgets/dashboard_alerts.dart';
import 'package:medidor_humedad/widgets/dashboard_charts.dart';
import 'package:medidor_humedad/widgets/metrics_chart.dart';
import 'package:medidor_humedad/widgets/signal_bars.dart';

// ---- Paleta oscura del dashboard (identidad Gamalier) -----------------------

const kDbg = Color(0xFF0B1220);
const kCard = Color(0xFF131D33);
const kCardHi = Color(0xFF182744);
const kBorder = Color(0xFF223050);
const kText = Color(0xFFE6EDF7);
const kText2 = Color(0xFF94A3B8);
const kText3 = Color(0xFF64748B);
const kGreen = Color(0xFF22C55E);
const kYellow = Color(0xFFFACC15);
const kRed = Color(0xFFEF4444);
const kOrange = Color(0xFFFB923C);
const kBlue = Color(0xFF38BDF8);

class SmartDashboard extends StatefulWidget {
  final String uid;
  final VoidCallback onChanged;

  const SmartDashboard({super.key, required this.uid, required this.onChanged});

  @override
  State<SmartDashboard> createState() => _SmartDashboardState();
}

class _Bundle {
  final Field field;
  final List<Sector> sectors;
  final List<CloudDevice> devices;
  const _Bundle(this.field, this.sectors, this.devices);
}

class _LoadResult {
  final List<Field> fields;
  final Map<String, Crop> cropById;
  final List<_Bundle> bundles;
  final List<CloudDevice> unassigned;
  final String userName;
  final bool fromCache;
  final DateTime? cachedAt;
  const _LoadResult(this.fields, this.cropById, this.bundles, this.unassigned,
      this.userName, {this.fromCache = false, this.cachedAt});
}

class _DevTrend {
  final double lastHum;
  final double? prevHum;
  const _DevTrend(this.lastHum, this.prevHum);
}

class _HistoryResult {
  final List<DailyHumidity> daily;
  final double weeklyAvg;
  final Map<String, double> lastVoltage;
  final Map<String, _DevTrend> trend;
  const _HistoryResult(this.daily, this.weeklyAvg, this.lastVoltage,
      this.trend);
}

class _SectorStat {
  final Sector sector;
  final List<CloudDevice> devices;
  final double? avgHum;
  final double? maxTemp;
  final Crop? crop;
  final int rangeIdx;
  final String statusText;
  final Color statusColor;
  final String? fieldName;
  const _SectorStat(this.sector, this.devices, this.avgHum, this.maxTemp,
      this.crop, this.rangeIdx, this.statusText, this.statusColor,
      [this.fieldName]);
}

class _SmartDashboardState extends State<SmartDashboard> {
  late Future<_LoadResult> _future;
  Future<_HistoryResult>? _historyFuture;
  int _historyDays = 7;
  bool _seeding = false;
  bool _refreshing = false;
  bool _addingSector = false;
  /// Estado de la solicitud del usuario invitado (pending/revoked) si aplica.
  String? _inviteeStatus;
  late DateTime _now;
  Timer? _clock;

  final _secDashboard = GlobalKey();
  final _secEstaciones = GlobalKey();
  final _secHistorial = GlobalKey();
  final _secAlertas = GlobalKey();

  /// Sectores que ya avisaron "Requiere riego" en esta sesión (evita spamear
  /// con cada refresco; se limpia cuando el sector vuelve sobre el umbral).
  final Set<String> _notifiedLow = {};

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      setState(() => _now = DateTime.now());
    });
    _future = _load();
    _future.then((r) {
      if (!mounted) return;
      setState(() {
        _historyFuture = _loadHistory(r, _historyDays);
      });
    });
    _loadInviteeStatus();
  }

  /// Si este usuario no es dueño de nada, mira si pidió acceso (invitado) y
  /// muestra el estado correspondiente en vez de la pantalla de "cargar diseño".
  Future<void> _loadInviteeStatus() async {
    try {
      final status = await CloudService.instance.myRequestStatus(widget.uid);
      if (!mounted) return;
      setState(() => _inviteeStatus = status);
    } catch (_) {}
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  Future<_LoadResult> _load() async {
    try {
      final r = await _loadFromCloud();
      unawaited(OfflineCache.instance.save(widget.uid, _resultToJson(r)));
      unawaited(_notifyLowHumidity(r));
      return r;
    } catch (e) {
      debugPrint('[Dashboard] Error de carga, intentando caché offline: $e');
      final payload = await OfflineCache.instance.load(widget.uid);
      if (payload != null) {
        final cachedAt = await OfflineCache.instance.savedAt(widget.uid);
        return _resultFromJson(payload, cachedAt);
      }
      rethrow;
    }
  }

  Future<_LoadResult> _loadFromCloud() async {
    final ownFields = await CloudService.instance.myFields(widget.uid);
    final crops = await CloudService.instance.myCrops(widget.uid);
    var devices = await CloudService.instance.myDevices(widget.uid);
    final email = AuthService.instance.currentUser?.email;
    var fields = ownFields;
    if (email != null) {
      final shared =
          await CloudService.instance.devicesSharedWithEmail(email);
      final ids = devices.map((d) => d.deviceId).toSet();
      devices = [
        ...devices,
        ...shared.where((d) => !ids.contains(d.deviceId)),
      ];
      // Campos compartidos con el correo del invitado aprobado.
      final sharedFields =
          await CloudService.instance.fieldsSharedWithEmail(email);
      final ownIds = ownFields.map((f) => f.id).toSet();
      fields = [
        ...ownFields,
        ...sharedFields.where((f) => !ownIds.contains(f.id)),
      ];
    }
    final cropById = {for (final c in crops) c.id: c};

    // Las sondas de demostración quedaron fuera del dashboard: no son hardware
    // real y distorsionan los conteos, estaciones y sectores.
    devices = devices.where((d) => !d.isDemo).toList();

    final bundles = <_Bundle>[];
    for (final f in fields) {
      final sectors = await CloudService.instance.sectorsFor(f.id);
      final fieldDevices =
          devices.where((d) => d.fieldId == f.id).toList();
      bundles.add(_Bundle(f, sectors, fieldDevices));
    }
    final unassigned = devices.where((d) => d.fieldId == null).toList();
    _runAutomation(bundles);

    final u = AuthService.instance.currentUser;
    final userName = (u?.displayName?.isNotEmpty == true)
        ? u!.displayName!
        : (u?.email?.split('@').first ?? 'Agricultor');
    return _LoadResult(fields, cropById, bundles, unassigned, userName);
  }

  Map<String, dynamic> _resultToJson(_LoadResult r) {
    return {
      'fields': [
        for (final f in r.fields) {'id': f.id, ...f.toMap()},
      ],
      'crops': [
        for (final c in r.cropById.values) {'id': c.id, ...c.toMap()},
      ],
      'sectors': [
        for (final b in r.bundles)
          for (final s in b.sectors) {'id': s.id, ...s.toMap()},
      ],
      'devices': [
        for (final b in r.bundles)
          for (final d in b.devices) {'id': d.deviceId, ...d.toMap()},
        for (final d in r.unassigned) {'id': d.deviceId, ...d.toMap()},
      ],
      'userName': r.userName,
    };
  }

  _LoadResult _resultFromJson(Map<String, dynamic> json, DateTime? cachedAt) {
    final fields = <Field>[
      for (final m in json['fields'] as List? ?? [])
        Field.fromMap(m['id'] as String,
            (m as Map).cast<String, dynamic>()..remove('id')),
    ];
    final crops = <Crop>[
      for (final m in json['crops'] as List? ?? [])
        Crop.fromMap(m['id'] as String,
            (m as Map).cast<String, dynamic>()..remove('id')),
    ];
    final sectors = <String, List<Sector>>{};
    for (final m in json['sectors'] as List? ?? []) {
      final map = (m as Map).cast<String, dynamic>();
      final id = map.remove('id') as String;
      final fieldId = map['fieldId'] as String? ?? '';
      sectors.putIfAbsent(fieldId, () => []).add(Sector.fromMap(id, fieldId, map));
    }
    final devices = <CloudDevice>[
      for (final m in json['devices'] as List? ?? [])
        CloudDevice.fromMap(m['id'] as String,
            (m as Map).cast<String, dynamic>()..remove('id')),
    ];
    final cropById = {for (final c in crops) c.id: c};
    final bundles = <_Bundle>[
      for (final f in fields)
        _Bundle(f, sectors[f.id] ?? const [], devices.where((d) => d.fieldId == f.id).toList()),
    ];
    final unassigned = devices.where((d) => d.fieldId == null).toList();
    final userName = json['userName'] as String? ?? 'Agricultor';
    return _LoadResult(fields, cropById, bundles, unassigned, userName,
        fromCache: true, cachedAt: cachedAt);
  }

  /// Recarga todos los datos del dashboard (campos, cultivos, dispositivos,
  /// historial) para ver las últimas actualizaciones.
  Future<void> _refreshAll() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final r = await _load();
      if (!mounted) return;
      setState(() {
        _future = Future.value(r);
        _historyFuture = _loadHistory(r, _historyDays);
      });
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  /// Evalúa la automatización de cada sonda al cargar el dashboard (trigger
  /// `onDeviceUpdate` equivalente, ejecutado desde la app).
  void _runAutomation(List<_Bundle> bundles) {
    for (final b in bundles) {
      for (final d in b.devices) {
        unawaited(
          AutomationService.instance
              .checkDevice(d.deviceId, lat: b.field.lat, lon: b.field.lon)
              .catchError((_) => const AutomationResult(
                  state: 'unknown', reason: 'Error de red')),
        );
      }
    }
  }

  /// Umbral de riego de un sector: el propio si está definido, si no el del cultivo.
  double _irrigateBelow(Sector s, Crop? crop) =>
      s.irrigateBelow ?? crop?.irrigateBelow ?? 35.0;

  /// Si el sector tiene desactivadas las alertas de riego (default: activas).
  bool _alertsEnabled(Sector s) => s.alertsEnabled ?? true;

  /// Dispara notificaciones locales cuando un sector cae bajo el umbral de
  /// riego (el del sector o el del cultivo). Solo avisa una vez por sector
  /// hasta que se recupere.
  Future<void> _notifyLowHumidity(_LoadResult r) async {
    try {
      final stats = _computeStats(r);
      final lowNow = <String>{};
      for (final st in stats.sectorStats) {
        if (st.avgHum == null || !_alertsEnabled(st.sector)) continue;
        final id = st.sector.id;
        final threshold = _irrigateBelow(st.sector, st.crop);
        if (st.avgHum! < threshold) {
          lowNow.add(id);
          if (!_notifiedLow.contains(id)) {
            _notifiedLow.add(id);
            await LocalNotificationsService.instance.showLowHumidity(
              sectorName: st.sector.name,
              humidity: st.avgHum!,
              threshold: threshold,
            );
          }
        }
      }
      _notifiedLow.removeWhere((id) => !lowNow.contains(id));
    } catch (e) {
      debugPrint('[Notif] Error al evaluar alertas locales: $e');
    }
  }

  Future<_HistoryResult> _loadHistory(_LoadResult r, int days) async {
    final all = <CloudDevice>[
      ...r.bundles.expand((b) => b.devices),
      ...r.unassigned,
    ];

    // El nodo conectado por Bluetooth puede no estar en la nube: se agrega
    // para que su historial (descargado/cacheteado) entre al gráfico histórico.
    final bleId = BleConnectionManager.instance.connectedDeviceId;
    if (bleId != null && !all.any((d) => d.deviceId == bleId)) {
      all.add(CloudDevice(
        deviceId: bleId,
        name: BleConnectionManager.instance.deviceName.value ?? 'Nodo BT',
        owner: '',
      ));
    }

    if (all.isEmpty) {
      return const _HistoryResult([], double.nan, {}, {});
    }
    final now = DateTime.now();
    final from = now.subtract(Duration(days: days));
    final perDevice = await Future.wait([
      for (final d in all)
        CloudService.instance
            // 600 puntos bastan para el promedio diario (30 días × ~20/día);
            // antes eran 3000 por dispositivo en cada carga y quemaba cuota.
            .readingsFor(d.deviceId, from: from, to: now, limit: 600)
            // Si la nube no tiene lecturas (nodo sin WiFi), el historial se
            // grafica desde la caché local bajada por Bluetooth.
            .then<List<Reading>>((list) async => list.isNotEmpty
                ? list
                : _cachedWindow(d.deviceId, from, now))
            .catchError((_) => _cachedWindow(d.deviceId, from, now)),
    ]);

    // Promedio diario por dispositivo y luego promedio global por día.
    final dayTotals = <DateTime, List<double>>{};
    final lastVoltage = <String, double>{};
    final trend = <String, _DevTrend>{};
    for (int i = 0; i < all.length; i++) {
      final dev = all[i];
      final rs = perDevice[i];
      if (rs.isEmpty) continue;
      lastVoltage[dev.deviceId] = rs.last.batteryVoltage;
      final byDay = <DateTime, List<double>>{};
      for (final rd in rs) {
        final day = DateTime(rd.timestamp.year, rd.timestamp.month,
            rd.timestamp.day);
        byDay.putIfAbsent(day, () => []).add(rd.humidity);
      }
      final sortedDays = byDay.keys.toList()..sort();
      if (sortedDays.length >= 2) {
        final last = sortedDays.last;
        final prev = sortedDays[sortedDays.length - 2];
        final lastAvg = _mean(byDay[last]!);
        final prevAvg = _mean(byDay[prev]!);
        trend[dev.deviceId] = _DevTrend(lastAvg, prevAvg);
      } else if (sortedDays.length == 1) {
        trend[dev.deviceId] =
            _DevTrend(_mean(byDay[sortedDays.first]!), null);
      }
      byDay.forEach((day, list) {
        dayTotals.putIfAbsent(day, () => []).add(_mean(list));
      });
    }

    final daysSorted = dayTotals.keys.toList()..sort();
    final daily = <DailyHumidity>[
      for (final d in daysSorted) DailyHumidity(d, _mean(dayTotals[d]!)),
    ];
    final week = daily.length > 7
        ? daily.sublist(daily.length - 7)
        : daily;
    final weeklyAvg = week.isEmpty ? double.nan : _mean(week.map((e) => e.avg));
    return _HistoryResult(daily, weeklyAvg, lastVoltage, trend);
  }

  static double _mean(Iterable<double> v) {
    final l = v.toList();
    if (l.isEmpty) return double.nan;
    return l.reduce((a, b) => a + b) / l.length;
  }

  /// Lee la caché local del historial BLE y filtra por la ventana [from]→[to].
  static Future<List<Reading>> _cachedWindow(
      String deviceId, DateTime from, DateTime to) {
    return DeviceHistoryCache.instance.loadWindow(deviceId, from, to);
  }

  Future<void> _seed() async {
    setState(() => _seeding = true);
    try {
      await CloudService.instance.seedFieldLayout(widget.uid);
      if (!mounted) return;
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo cargar el diseño: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _seeding = false);
    }
  }

  void _scrollTo(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeInOut,
      alignment: 0.1,
    );
  }

  void _pickRange() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Filtrar gráfico histórico',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: kText,
                ),
              ),
              const SizedBox(height: 8),
              for (final d in const [7, 14, 30, 60])
                ListTile(
                  title: Text(
                    'Últimos $d días',
                    style: TextStyle(
                      color: _historyDays == d ? kGreen : kText2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  trailing: _historyDays == d
                      ? const Icon(Icons.check, color: kGreen)
                      : null,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    if (mounted) {
                      setState(() => _historyDays = d);
                      _future.then((r) {
                        if (mounted) {
                          setState(() =>
                              _historyFuture = _loadHistory(r, d));
                        }
                      });
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0B1220), Color(0xFF0E1524)],
        ),
      ),
      child: FutureBuilder<_LoadResult>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (snapshot.hasError) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'No se pudo cargar el campo: ${snapshot.error}',
                style: const TextStyle(color: kOrange),
              ),
            );
          }
          final result = snapshot.data!;
          if (result.fields.isEmpty) {
            return _emptyState();
          }
          return _dashboard(result);
        },
      ),
    );
  }

  Widget _emptyState() {
    final status = _inviteeStatus;
    if (status == 'pending') {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          'Tu solicitud de acceso está pendiente de aprobación por el '
          'dueño del campo. Cuando sea aprobada podrás ver los datos aquí.',
          style: TextStyle(color: kText2),
        ),
      );
    }
    if (status == 'revoked' || status == 'rejected') {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text(
          'Tu acceso fue revocado por el administrador. Contacta al dueño '
          'del campo si necesitas volver a acceder.',
          style: TextStyle(color: kOrange),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Aún no has configurado tu campo. Carga el diseño con sus '
            '8 sectores de riego (manzanos y kiwis):',
            style: TextStyle(color: kText2),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _seeding ? null : _seed,
            style: FilledButton.styleFrom(backgroundColor: kGreen),
            icon: _seeding
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.agriculture_outlined),
            label: const Text('Cargar diseño de mi campo'),
          ),
        ],
      ),
    );
  }

  Widget _dashboard(_LoadResult result) {
    final stats = _computeStats(result);
    BleLiveStore.instance.lowHumidityThreshold =
        _liveThresholdFrom(stats, BleLiveStore.instance.assignedSectorNumber);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (result.fromCache) _offlineBanner(result),
        _header(result),
        _menuChips(result),
        if (result.unassigned.isNotEmpty) _unassignedStrip(result),
        const SizedBox(height: 8),
        _sectionLabel('Panel general', Icons.dashboard_outlined, _secDashboard),
        _kpiRow(stats),
        _bottomStats(stats),
        _rangeRow(stats, onAdd: _addingSector ? null : () => _addEmptySector(result)),
        _sectionLabel('Historial de humedad', Icons.show_chart, _secHistorial),
        _historyCard(result),
        _sectionLabel('Estaciones del predio', Icons.sensors, _secEstaciones),
        _stationsGrid(result),
        _sectionLabel('Alertas recientes', Icons.notifications_outlined, _secAlertas),
        _alertsCard(result),
        const SizedBox(height: 24),
      ],
    );
  }

  // ---- Encabezado -----------------------------------------------------------

  Widget _offlineBanner(_LoadResult result) {
    final when = result.cachedAt;
    final whenText = when != null
        ? '${when.day.toString().padLeft(2, '0')}/${when.month.toString().padLeft(2, '0')} '
            '${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}'
        : 'fecha desconocida';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: kOrange.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: kOrange.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_outlined, size: 18, color: kOrange),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Sin conexión · mostrando datos guardados del $whenText. '
              'Los valores pueden estar desactualizados.',
              style: const TextStyle(fontSize: 12, color: kText2),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(_LoadResult result) {
    final u = AuthService.instance.currentUser;
    final initials = _initials(result.userName);
    final dateStr =
        '${_now.day.toString().padLeft(2, '0')}/${_now.month.toString().padLeft(2, '0')}/${_now.year}';
    final timeStr =
        '${_now.hour.toString().padLeft(2, '0')}:${_now.minute.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth > 640;
          final welcome = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Hola, ${result.userName}',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: kText,
                ),
              ),
              const SizedBox(height: 2),
              const Text(
                'Resumen general del predio · humedad del suelo',
                style: TextStyle(fontSize: 13, color: kText2),
              ),
            ],
          );
          final brand = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.asset(
                  'assets/logo.png',
                  width: 40,
                  height: 40,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Text(
                    'Nicolini',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: kText,
                    ),
                  ),
                  Text(
                    'Riego tecnificado',
                    style: TextStyle(fontSize: 11, color: kText2),
                  ),
                ],
              ),
            ],
          );

          if (wide) {
            return Row(
              children: [
                brand,
                const Spacer(),
                Flexible(child: welcome),
                const SizedBox(width: 16),
                _clockChip(dateStr, timeStr),
                const SizedBox(width: 8),
                _userChip(u?.email, initials),
                const SizedBox(width: 8),
                _filterButton(),
                const SizedBox(width: 8),
                _shareButton(),
                const SizedBox(width: 8),
                _settingsButton(),
                const SizedBox(width: 8),
                _refreshButton(),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  brand,
                  const Spacer(),
                  _userChip(u?.email, initials),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: welcome),
                  _clockChip(dateStr, timeStr),
                  const SizedBox(width: 8),
                  _filterButton(),
                  const SizedBox(width: 8),
                  _shareButton(),
                  const SizedBox(width: 8),
                  _settingsButton(),
                  const SizedBox(width: 8),
                  _refreshButton(),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _clockChip(String date, String time) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            time,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: kText,
            ),
          ),
          Text(
            date,
            style: const TextStyle(fontSize: 11, color: kText2),
          ),
        ],
      ),
    );
  }

  Widget _userChip(String? email, String initials) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 14,
            backgroundColor: kGreen.withValues(alpha: 0.2),
            child: Text(
              initials,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: kGreen,
              ),
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(
              email ?? resultUserNameFallback,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: kText2),
            ),
          ),
        ],
      ),
    );
  }

  String get resultUserNameFallback => 'usuario@predio.cl';

  Widget _filterButton() {
    return IconButton.filled(
      onPressed: _pickRange,
      style: IconButton.styleFrom(
        backgroundColor: kCard,
        foregroundColor: kText,
        side: const BorderSide(color: kBorder),
      ),
      icon: const Icon(Icons.filter_list),
      tooltip: 'Filtrar',
    );
  }

  Widget _refreshButton() {
    return IconButton.filled(
      onPressed: _refreshing ? null : _refreshAll,
      style: IconButton.styleFrom(
        backgroundColor: kCard,
        foregroundColor: kBlue,
        side: const BorderSide(color: kBorder),
      ),
      icon: _refreshing
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2, color: kBlue),
            )
          : const Icon(Icons.refresh),
      tooltip: 'Actualizar datos',
    );
  }

  Widget _settingsButton() {
    return IconButton.filled(
      onPressed: _openSettings,
      style: IconButton.styleFrom(
        backgroundColor: kCard,
        foregroundColor: kText2,
        side: const BorderSide(color: kBorder),
      ),
      icon: const Icon(Icons.tune),
      tooltip: 'Configuración',
    );
  }

  Widget _shareButton() {
    return IconButton.filled(
      onPressed: () async {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => AccessShareScreen(uid: widget.uid),
          ),
        );
      },
      style: IconButton.styleFrom(
        backgroundColor: kCard,
        foregroundColor: kText2,
        side: const BorderSide(color: kBorder),
      ),
      icon: const Icon(Icons.qr_code_2),
      tooltip: 'Compartir acceso',
    );
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SettingsScreen(uid: widget.uid),
      ),
    );
    if (mounted) _refreshAll();
  }

  Widget _menuChips(_LoadResult result) {
    const labels = <String>[
      'Dashboard',
      'Estaciones',
      'Historial',
      'Alertas',
    ];
    const icons = <IconData>[
      Icons.dashboard_outlined,
      Icons.sensors,
      Icons.show_chart,
      Icons.notifications_outlined,
    ];
    final keys = [
      _secDashboard,
      _secEstaciones,
      _secHistorial,
      _secAlertas,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (int i = 0; i < labels.length; i++)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ActionChip(
                  avatar: Icon(icons[i], size: 16, color: kText2),
                  label: Text(
                    labels[i],
                    style: const TextStyle(color: kText2, fontSize: 12),
                  ),
                  backgroundColor: kCard,
                  side: const BorderSide(color: kBorder),
                  onPressed: () => _scrollTo(keys[i]),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ActionChip(
                avatar: const Icon(Icons.calendar_month_outlined,
                    size: 16, color: kGreen),
                label: const Text(
                  'Plan de riego',
                  style: TextStyle(color: kText2, fontSize: 12),
                ),
                backgroundColor: kCard,
                side: const BorderSide(color: kBorder),
                onPressed: () => _openPlan(result),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ValueListenableBuilder<bool>(
                valueListenable: BleConnectionManager.instance.connected,
                builder: (context, on, _) {
                  final name =
                      BleConnectionManager.instance.deviceName.value;
                  return ActionChip(
                    avatar: Icon(
                      on ? Icons.bluetooth_connected : Icons.bluetooth,
                      size: 16,
                      color: on ? kGreen : kText3,
                    ),
                    label: Text(
                      on ? (name ?? 'Bluetooth') : 'Bluetooth',
                      style: TextStyle(
                          color: on ? kGreen : kText3, fontSize: 12),
                    ),
                    backgroundColor: kCard,
                    side: BorderSide(
                        color: on ? kGreen.withValues(alpha: 0.6) : kBorder),
                    onPressed: on ? _confirmDisconnectBt : null,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDisconnectBt() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Desconectar Bluetooth'),
        content: const Text(
          'Se corta la conexión con el nodo y se deja de recibir la lectura '
          'en vivo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Desconectar'),
          ),
        ],
      ),
    );
    if (ok == true) await BleConnectionManager.instance.disconnect();
  }

  void _openPlan(_LoadResult result) {
    final sectors = [
      ...result.bundles.expand((b) => b.sectors),
    ];
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => IrrigationPlanScreen(
          sectors: sectors,
          crops: result.cropById,
        ),
      ),
    );
  }

  // ---- Estadísticas computadas ---------------------------------------------

  _Stats _computeStats(_LoadResult r) {
    final all = [...r.bundles.expand((b) => b.devices), ...r.unassigned];
    final hums = all.map((d) => d.humidity).whereType<double>().toList();
    final temps = all
        .where((d) => d.soilTemp != null && !d.soilTemp!.isNaN)
        .map((d) => d.soilTemp!)
        .toList();
    final avgHum = hums.isEmpty ? double.nan : _mean(hums);
    final avgTemp = temps.isEmpty ? double.nan : _mean(temps);
    final now = DateTime.now();
    final active = all
        .where((d) =>
            d.isDemo ||
            (d.lastReportAt != null &&
                now.difference(d.lastReportAt!) < const Duration(hours: 6)))
        .length;
    final batts = all
        .map((d) => d.batteryLevel)
        .whereType<double>()
        .toList();
    final avgBatt = batts.isEmpty ? double.nan : _mean(batts) * 100;

    final sectorStats = <_SectorStat>[];
    for (final b in r.bundles) {
      for (final s in b.sectors) {
        final devices =
            b.devices.where((d) => d.sectorId == s.id).toList();
        final crop = s.cropId != null ? r.cropById[s.cropId] : null;
        final humsS =
            devices.map((d) => d.humidity).whereType<double>().toList();
        final avgS = humsS.isEmpty ? null : _mean(humsS);
        final tempsS = devices
            .where((d) => d.soilTemp != null && !d.soilTemp!.isNaN)
            .map((d) => d.soilTemp!)
            .toList();
        final maxT =
            tempsS.isEmpty ? null : tempsS.reduce((a, b) => a > b ? a : b);

        Color sc = kGreen;
        String st = 'OK';
        if (devices.isEmpty) {
          sc = kText3;
          st = 'Sin sondas';
        } else if (avgS == null) {
          sc = kOrange;
          st = 'Sin lecturas';
        } else if (avgS < _irrigateBelow(s, crop)) {
          sc = kRed;
          st = 'Requiere riego';
        } else if (crop != null && avgS < crop.minHumidity) {          sc = kOrange;
          st = 'Bajo óptimo';
        } else if (maxT != null && crop != null && maxT > crop.maxTemp) {
          sc = kOrange;
          st = 'Temp. alta';
        }
        sectorStats.add(_SectorStat(
            s, devices, avgS, maxT, crop,
            avgS == null ? -1 : HumRanges.indexOf(avgS), st, sc,
            b.field.name));
      }
    }

    _SectorStat? driest;
    for (final st in sectorStats) {
      if (st.avgHum == null) continue;
      if (driest == null || st.avgHum! < driest.avgHum!) driest = st;
    }
    return _Stats(avgHum, avgTemp, all.length, active, avgBatt, sectorStats,
        driest, all);
  }

  // ---- KPIs -----------------------------------------------------------------

  Widget _kpiRow(_Stats s) {
    final maxTemp = s.all
        .where((d) => d.soilTemp != null && !d.soilTemp!.isNaN)
        .map((d) => d.soilTemp!)
        .toList();
    final avgAmbient = double.nan; // se rellena con clima en tarjeta ambiente
    return LayoutBuilder(
      builder: (context, c) {
        final w = (c.maxWidth - 16 - 24) / 2;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _kpiCard(w, Icons.water_drop_outlined, kBlue, 'Humedad promedio',
                  s.avgHum.isNaN ? '—' : '${s.avgHum.toStringAsFixed(1)}%',
                  onTap: () => _openKpiDetail('Humedad promedio',
                      Icons.water_drop_outlined, kBlue, _kpiHumidityItems(s)),
                  child: _progressBar(
                      s.avgHum.isNaN ? 0 : s.avgHum / 100,
                      kBlue,
                      _capacityLabel(s.avgHum))),
              _kpiCard(w, Icons.thermostat_outlined, kOrange,
                  'Temperatura del suelo',
                  maxTemp.isEmpty
                      ? '—'
                      : '${AppSettings.toDisplay(_mean(maxTemp)).toStringAsFixed(1)}${AppSettings.unitSuffix()}',
                  onTap: () => _openKpiDetail('Temperatura del suelo',
                      Icons.thermostat_outlined, kOrange, _kpiTempItems(s)),
                  child: Text(
                    'Ambiente: ${avgAmbient.isNaN ? '—' : '${AppSettings.toDisplay(avgAmbient).toStringAsFixed(0)}${AppSettings.unitSuffix()}'}',
                    style: const TextStyle(fontSize: 11, color: kText2),
                  )),
              _kpiCard(
                  w, Icons.sensors, kGreen, 'Sensores activos',
                  '${s.active}/${s.total}',
                  onTap: () => _openKpiDetail('Sensores activos',
                      Icons.sensors, kGreen, _kpiActiveItems(s)),
                  child: _progressBar(
                      s.total == 0 ? 0 : s.active / s.total, kGreen,
                      '${s.total == 0 ? 0 : (s.active * 100 / s.total).round()}% operativo')),
              _kpiCard(
                  w,
                  Icons.emergency,
                  kRed,
                  'Sector más seco',
                  s.driest == null ? '—' : s.driest!.sector.name,
                  onTap: () => _openKpiDetail('Sector más seco', Icons.emergency,
                      kRed, _kpiDriestItems(s)),
                  child: s.driest == null
                      ? const Text('Sin datos',
                          style: TextStyle(fontSize: 11, color: kText2))
                      : Row(
                          children: [
                            Text(
                              '${s.driest!.avgHum!.toStringAsFixed(1)}%',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: kRed,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(Icons.warning_amber_rounded,
                                color: kRed, size: 18),
                          ],
                        )),
            ],
          ),
        );
      },
    );
  }

  String _capacityLabel(double? avgHum) {
    if (avgHum == null || avgHum.isNaN) return 'Cap. de campo —';
    final cap = 70.0;
    return 'Cap. de campo ${cap.toStringAsFixed(0)}% · uso ${min(100.0, avgHum * 100 / cap).toStringAsFixed(0)}%';
  }

  Widget _progressBar(double v, Color color, String label) {
    final clamped = v.clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: clamped,
            minHeight: 6,
            backgroundColor: kBorder,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: kText2),
        ),
      ],
    );
  }

  Widget _kpiCard(
      double w, IconData icon, Color color, String label, String value,
      {Widget? child, VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
      width: w,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [kCard, kCardHi],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kBorder),
        boxShadow: const [
          BoxShadow(
              color: Color(0x22000000), blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: color),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 12, color: kText2),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: kText,
            ),
          ),
          ?child,
        ],
      ),
      ),
    );
  }

  // ---- Detalle de KPIs (bottom sheet) ----------------------------------------

  void _openKpiDetail(
      String title, IconData icon, Color color, List<Widget> items) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kCard,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        minChildSize: 0.35,
        maxChildSize: 0.9,
        builder: (context, scrollController) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
              child: Row(
                children: [
                  Icon(icon, color: color, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: kText),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: kText2),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(color: kBorder, height: 1),
            Expanded(
              child: ListView(
                controller: scrollController,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: items,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sheetRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(label,
                style: const TextStyle(color: kText2, fontSize: 13)),
          ),
          Text(
            value,
            style: TextStyle(
                color: valueColor ?? kText,
                fontSize: 13,
                fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _sheetEmpty(String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: Text(message, style: const TextStyle(color: kText3)),
      ),
    );
  }

  bool _isDeviceActive(CloudDevice d, DateTime now) =>
      d.isDemo ||
      (d.lastReportAt != null &&
          now.difference(d.lastReportAt!) < const Duration(hours: 6));

  String _deviceStateLabel(CloudDevice d, DateTime now) {
    final active = _isDeviceActive(d, now);
    final batt = d.batteryLevel != null
        ? ' · ${(d.batteryLevel! * 100).toStringAsFixed(0)}%'
        : '';
    return '${active ? 'Activo' : 'Inactivo'}$batt';
  }

  List<Widget> _kpiHumidityItems(_Stats s) {
    final withData = s.sectorStats.where((e) => e.avgHum != null).toList()
      ..sort((a, b) => b.avgHum!.compareTo(a.avgHum!));
    return [
      _sheetRow('Promedio general',
          s.avgHum.isNaN ? '—' : '${s.avgHum.toStringAsFixed(1)}%'),
      const Divider(color: kBorder, height: 16),
      if (withData.isEmpty)
        _sheetEmpty('Sin lecturas de humedad')
      else
        for (final e in withData)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: HumRanges.colors[
                        e.rangeIdx.clamp(0, HumRanges.colors.length - 1)],
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${e.sector.name}${e.fieldName != null ? ' · ${e.fieldName}' : ''}',
                    style: const TextStyle(color: kText, fontSize: 13),
                  ),
                ),
                Text(
                  '${e.avgHum!.toStringAsFixed(1)}%',
                  style: const TextStyle(
                      color: kText, fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ],
            ),
          ),
    ];
  }

  List<Widget> _kpiTempItems(_Stats s) {
    final temps = s.all
        .where((d) => d.soilTemp != null && !d.soilTemp!.isNaN)
        .toList()
      ..sort((a, b) => b.soilTemp!.compareTo(a.soilTemp!));
    final avgT = temps.isEmpty
        ? double.nan
        : _mean(temps.map((d) => d.soilTemp!).toList());
    return [
      _sheetRow(
          'Promedio del suelo',
          avgT.isNaN
              ? '—'
              : '${AppSettings.toDisplay(avgT).toStringAsFixed(1)}${AppSettings.unitSuffix()}'),
      const Divider(color: kBorder, height: 16),
      if (temps.isEmpty)
        _sheetEmpty('Sin lecturas de temperatura')
      else
        for (final d in temps)
          _sheetRow(
              d.name,
              '${AppSettings.toDisplay(d.soilTemp!).toStringAsFixed(1)}${AppSettings.unitSuffix()}'),
    ];
  }

  List<Widget> _kpiActiveItems(_Stats s) {
    final now = DateTime.now();
    final allOk = s.total > 0 && s.active == s.total;
    return [
      _sheetRow('Operativos', '${s.active}/${s.total}',
          valueColor: allOk ? kGreen : kOrange),
      const Divider(color: kBorder, height: 16),
      if (s.all.isEmpty)
        _sheetEmpty('Sin sensores registrados')
      else
        for (final d in s.all)
          _sheetRow(d.name, _deviceStateLabel(d, now),
              valueColor: _isDeviceActive(d, now) ? kGreen : kText3),
    ];
  }

  List<Widget> _kpiDriestItems(_Stats s) {
    final d = s.driest;
    if (d == null) return [_sheetEmpty('Sin datos de sectores')];
    final threshold = _irrigateBelow(d.sector, d.crop);
    final devs = d.devices.where((x) => x.humidity != null).toList()
      ..sort((a, b) => b.humidity!.compareTo(a.humidity!));
    return [
      _sheetRow('Sector', d.sector.name),
      if (d.fieldName != null) _sheetRow('Campo', d.fieldName!),
      _sheetRow('Humedad promedio',
          d.avgHum == null ? '—' : '${d.avgHum!.toStringAsFixed(1)}%',
          valueColor: d.statusColor),
      _sheetRow('Estado', d.statusText, valueColor: d.statusColor),
      _sheetRow('Umbral de riego', '< ${threshold.toStringAsFixed(0)}%'),
      if (d.crop != null) _sheetRow('Cultivo', d.crop!.name),
      const Divider(color: kBorder, height: 16),
      if (devs.isEmpty)
        _sheetEmpty('Sin lecturas de sondas')
      else
        for (final x in devs)
          _sheetRow(
            x.name,
            '${x.humidity!.toStringAsFixed(1)}%',
            valueColor: x.humidity! < threshold ? kRed : kText,
          ),
    ];
  }

  // ---- Indicadores inferiores ----------------------------------------------

  Widget _bottomStats(_Stats s) {
    final sectorHums =
        s.sectorStats.where((e) => e.avgHum != null).map((e) => e.avgHum!);
    final minH = sectorHums.isEmpty
        ? double.nan
        : sectorHums.reduce((a, b) => a < b ? a : b);
    final maxH = sectorHums.isEmpty
        ? double.nan
        : sectorHums.reduce((a, b) => a > b ? a : b);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: _miniStat(Icons.arrow_downward, kRed, 'Humedad mín',
                    minH.isNaN ? '—' : '${minH.toStringAsFixed(1)}%'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _miniStat(Icons.arrow_upward, kGreen, 'Humedad máxima',
                    maxH.isNaN ? '—' : '${maxH.toStringAsFixed(1)}%'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FutureBuilder<_HistoryResult>(
                  future: _historyFuture,
                  builder: (context, snap) {
                    final weekly = snap.data?.weeklyAvg ?? double.nan;
                    return _miniStat(Icons.calendar_view_week, kBlue,
                        'Promedio semanal',
                        weekly.isNaN ? '—' : '${weekly.toStringAsFixed(1)}%');
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _miniStat(IconData icon, Color color, String label, String value) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: kBorder),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: kText2),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: kText,
            ),
          ),
        ],
      ),
    );
  }

  // ---- Rangos ---------------------------------------------------------------

  Widget _rangeRow(_Stats s, {VoidCallback? onAdd}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: ValueListenableBuilder<Reading?>(
        valueListenable: BleLiveStore.instance.live,
        builder: (context, live, _) {
          final counts = List.filled(5, 0);
          for (final st in s.sectorStats) {
            final isLive = live != null &&
                st.sector.number == BleLiveStore.instance.assignedSectorNumber;
            final idx =
                isLive ? HumRanges.indexOf(live.humidity) : st.rangeIdx;
            if (idx >= 0) counts[idx]++;
          }
          return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Resumen por rango de humedad',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: kText2),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (int i = 0; i < 5; i++)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: HumRanges.colors[i].withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: HumRanges.colors[i].withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        HumRanges.labels[i],
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: HumRanges.colors[i],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${counts[i]}',
                        style: const TextStyle(
                          fontSize: 12,
                          color: kText,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          _dashCard(
            title: 'Distribución de sectores',
            child: SectorCarousel(
                slides: _sectorSlides(s, live: live), onAdd: onAdd),
          ),
          ],
        );
        },
      ),
    );
  }

  /// Umbral de riego del sector que recibe la lectura real en vivo, según el
  /// sector asignado en [BleLiveStore]. Null si el sector no existe o tiene
  /// las alertas desactivadas.
  double? _liveThresholdFrom(_Stats s, int sectorNumber) {
    for (final st in s.sectorStats) {
      if (st.sector.number == sectorNumber) {
        if (!_alertsEnabled(st.sector)) return null;
        return _irrigateBelow(st.sector, st.crop);
      }
    }
    return null;
  }

  List<SectorSlide> _sectorSlides(_Stats s, {Reading? live}) {
    return [
      for (final st in s.sectorStats) _slideFor(st, live),
    ];
  }

  /// Estado (texto/color) de un sector según la lectura real en vivo.
  String _liveStatusText(_SectorStat st, double hum) {
    final threshold = _irrigateBelow(st.sector, st.crop);
    if (hum < threshold) return 'Requiere riego';
    return HumRanges.status[HumRanges.indexOf(hum)
        .clamp(0, HumRanges.status.length - 1)];
  }

  Color _liveStatusColor(_SectorStat st, double hum) {
    final threshold = _irrigateBelow(st.sector, st.crop);
    if (hum < threshold) return kRed;
    return HumRanges.colors[HumRanges.indexOf(hum)
        .clamp(0, HumRanges.colors.length - 1)];
  }

  /// Diapositiva del carousel. Si el sector es el asignado y hay lectura real
  /// del sensor BLE, usa esa lectura (donut y estado) en vez de la nube.
  SectorSlide _slideFor(_SectorStat st, Reading? live) {
    final isLive = live != null &&
        st.sector.number == BleLiveStore.instance.assignedSectorNumber;
    if (isLive) {
      final hum = live.humidity;
      return SectorSlide(
        name: st.sector.name,
        variety: st.sector.variety,
        fieldName: st.fieldName,
        cropName: st.crop?.name,
        humidity: hum,
        tempLabel: null,
        rangeIdx: HumRanges.indexOf(hum),
        statusText: _liveStatusText(st, hum),
        statusColor: _liveStatusColor(st, hum),
        onDelete: () => _deleteSector(st.sector),
        onTap: () => _openSector(st),
      );
    }
    return SectorSlide(
      name: st.sector.name,
      variety: st.sector.variety,
      fieldName: st.fieldName,
      cropName: st.crop?.name,
      humidity: st.avgHum,
      tempLabel: st.maxTemp == null
          ? null
          : '${AppSettings.toDisplay(st.maxTemp!).toStringAsFixed(1)}${AppSettings.unitSuffix()}',
      rangeIdx: st.rangeIdx,
      statusText: st.statusText,
      statusColor: st.statusColor,
      onDelete: () => _deleteSector(st.sector),
      onTap: () => _openSector(st),
    );
  }

  // ---- Gestión de sectores --------------------------------------------------

  /// Crea un sector vacío (número siguiente) para ir incorporando más
  /// sectores en el futuro.
  Future<void> _addEmptySector(_LoadResult r) async {
    if (r.fields.isEmpty) return;
    final field = r.fields.first;
    setState(() => _addingSector = true);
    try {
      final sectors = await CloudService.instance.sectorsFor(field.id);
      var maxNum = 0;
      for (final s in sectors) {
        if (s.number > maxNum) maxNum = s.number;
      }
      final next = maxNum + 1;
      await CloudService.instance.createSector(
        field.id,
        Sector(
          id: '',
          fieldId: field.id,
          number: next,
          name: 'Sector $next',
          variety: '',
          areaHa: 0,
          emitterType: '',
        ),
      );
      if (!mounted) return;
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo añadir el sector: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _addingSector = false);
    }
  }

  /// Elimina un sector de la distribución, con confirmación previa.
  Future<void> _deleteSector(Sector s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Eliminar sector',
            style: TextStyle(color: kText)),
        content: Text(
          '¿Eliminar "${s.name}"? Se quitará de la distribución de sectores.',
          style: const TextStyle(color: kText2),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar', style: TextStyle(color: kText2)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar', style: TextStyle(color: kRed)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await CloudService.instance.deleteSector(s.fieldId, s.id);
      if (!mounted) return;
      setState(() => _future = _load());
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No se pudo eliminar el sector: $e')),
      );
    }
  }

  void _openSector(_SectorStat st) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SectorDetailScreen(
          sector: st.sector,
          devices: st.devices,
          crop: st.crop,
        ),
      ),
    );
  }

  // ---- Historial ------------------------------------------------------------

  Widget _historyCard(_LoadResult r) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: _dashCard(
        title: 'Evolución de humedad promedio',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _liveHistorySection(),
            FutureBuilder<_HistoryResult>(
          future: _historyFuture,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const SizedBox(
                height: 200,
                child: Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              );
            }
            final h = snap.data ?? const _HistoryResult([], double.nan, {}, {});
            return HistoryLineChart(
              points: h.daily,
              days: _historyDays,
              onDaysChanged: (d) {
                if (mounted) {
                  setState(() => _historyDays = d);
                  _future.then((r) {
                    if (mounted) {
                      setState(() =>
                          _historyFuture = _loadHistory(r, d));
                    }
                  });
                }
              },
            );
          },
            ),
          ],
        ),
      ),
    );
  }

  Widget _liveHistorySection() {
    return ValueListenableBuilder<List<Reading>>(
      valueListenable: BleLiveStore.instance.history,
      builder: (context, readings, _) {
        final live = BleLiveStore.instance.live.value;
        if (live == null || readings.length < 2) return const SizedBox.shrink();
        final points = <MetricPoint>[
          for (final r in readings)
            if (r.humidity > 0) MetricPoint(r.timestamp.toLocal(), r.humidity),
        ];
        if (points.length < 2) return const SizedBox.shrink();
        final step = (points.length / 240).ceil().clamp(1, points.length);
        final sampled = [
          for (var i = 0; i < points.length; i += step) points[i],
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.bluetooth, size: 14, color: kBlue),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Sensor en vivo (Bluetooth) · '
                    '${BleLiveStore.instance.deviceName.value ?? 'Nodo'}',
                    style: const TextStyle(
                        color: kText2,
                        fontSize: 12,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            MetricsChart(
              series: [
                MetricSeries(label: 'Humedad', color: kBlue, points: sampled),
              ],
              unitLabel: '%',
              minY: 0,
              maxY: 100,
              showHour: true,
              emptyLabel: 'Sin datos del sensor',
            ),
            const SizedBox(height: 14),
            const Divider(color: kBorder, height: 1),
            const SizedBox(height: 12),
          ],
        );
      },
    );
  }

  // ---- Estaciones -----------------------------------------------------------

  Widget _stationsGrid(_LoadResult r) {
    final all = [...r.bundles.expand((b) => b.devices), ...r.unassigned];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: _dashCard(
        title: 'Mapa esquemático · cada estación cambia de color según su estado',
        child: all.isEmpty
            ? const Text('Sin estaciones',
                style: TextStyle(fontSize: 12, color: kText2))
            : LayoutBuilder(
                builder: (context, c) {
                  final w = (c.maxWidth - 12) / 2;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final d in all) _stationCard(d, w),
                    ],
                  );
                },
              ),
      ),
    );
  }

  Widget _stationCard(CloudDevice d, double w) {
    final now = DateTime.now();
    final disconnected = !d.isDemo &&
        (d.lastReportAt == null ||
            now.difference(d.lastReportAt!) > const Duration(hours: 6));
    final lowBatt = d.batteryLevel != null && d.batteryLevel! < 0.25;
    final irrigating = d.valveState == 'ON';
    final Color border = disconnected
        ? kRed
        : lowBatt
            ? kOrange
            : irrigating
                ? kBlue
                : kGreen;
    final Color dot = disconnected
        ? kRed
        : lowBatt
            ? kOrange
            : irrigating
                ? kBlue
                : kGreen;

    return Container(
      width: w,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: kCardHi,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sensors, size: 18, color: dot),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  d.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: kText,
                  ),
                ),
              ),
              Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: dot,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: dot, blurRadius: 6)],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _kv('Batería',
                    d.batteryLevel == null
                        ? '—'
                        : '${(d.batteryLevel! * 100).round()}%',
                    color: lowBatt ? kRed : null),
              ),
              Expanded(
                child: _kv('Última lectura',
                    _lastReportLabel(d),
                    color: disconnected ? kRed : null),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Señal: ',
                        style: TextStyle(fontSize: 11, color: kText3)),
                    SignalBars(rssi: d.rssi, size: 12),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        d.rssi == null ? '—' : '${d.rssi} dBm',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _rssiColor(d.rssi),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: _kv('N° serie', d.deviceId)),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(child: _kv('Firmware', '—')),
              if (irrigating)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: kBlue.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.water_drop, size: 10, color: kBlue),
                      SizedBox(width: 3),
                      Text('VÁLVULA ON',
                          style: TextStyle(fontSize: 9, color: kBlue)),
                    ],
                  ),
                )
              else
                Text('HW: —',
                    style: const TextStyle(fontSize: 11, color: kText3)),
            ],
          ),
        ],
      ),
    );
  }

  String _lastReportLabel(CloudDevice d) {
    final t = d.lastReportAt;
    return t == null ? '—' : _timeAgo(t);
  }

  Color _rssiColor(int? rssi) {
    if (rssi == null) return kText2;
    if (rssi <= -95) return kRed;
    if (rssi <= -75) return kOrange;
    return kGreen;
  }

  Widget _kv(String label, String value, {Color? color}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          child: Text(
            '$label: ',
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: const TextStyle(fontSize: 11, color: kText3),
          ),
        ),
        Expanded(
          child: Text(
            value,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color ?? kText2,
            ),
          ),
        ),
      ],
    );
  }

  // ---- Alertas --------------------------------------------------------------

  Widget _alertsCard(_LoadResult r) {
    final alerts = _buildAlerts(r);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: _dashCard(
        title: 'Alertas recientes',
        child: AlertsPanel(alerts: alerts),
      ),
    );
  }

  List<DashAlert> _buildAlerts(_LoadResult r) {
    final alerts = <DashAlert>[];
    final stats = _computeStats(r);
    final now = DateTime.now();
    for (final st in stats.sectorStats) {
      if (st.avgHum == null) continue;
      final threshold = _irrigateBelow(st.sector, st.crop);
      if (_alertsEnabled(st.sector) &&
          st.avgHum! < threshold) {
        alerts.add(DashAlert(
          icon: Icons.water_drop,
          color: kRed,
          title: 'Humedad baja en ${st.sector.name}',
          detail:
              'La humedad promedio es ${st.avgHum!.toStringAsFixed(1)}% (límite de riego ${threshold.toStringAsFixed(0)}%).',
          time: _timeAgo(now),
          severity: 3,
        ));
      }
      if (st.maxTemp != null && st.crop != null && st.maxTemp! > st.crop!.maxTemp) {
        alerts.add(DashAlert(
          icon: Icons.thermostat,
          color: kOrange,
          title: 'Temperatura alta en ${st.sector.name}',
          detail:
              'Máxima de ${AppSettings.toDisplay(st.maxTemp!).toStringAsFixed(1)}${AppSettings.unitSuffix()} (límite ${AppSettings.toDisplay(st.crop!.maxTemp).toStringAsFixed(0)}${AppSettings.unitSuffix()}).',
          time: _timeAgo(now),
          severity: 2,
        ));
      }
    }
    for (final d in stats.all) {
      if (d.batteryLevel != null && d.batteryLevel! < 0.25) {
        alerts.add(DashAlert(
          icon: Icons.battery_alert,
          color: kOrange,
          title: 'Batería baja · ${d.name}',
          detail: 'Queda un ${(d.batteryLevel! * 100).round()}% de batería.',
          time: d.lastReportAt == null ? _timeAgo(now) : _timeAgo(d.lastReportAt!),
          severity: 2,
        ));
      }
      if (!d.isDemo &&
          (d.lastReportAt == null ||
              now.difference(d.lastReportAt!) > const Duration(hours: 6))) {
        alerts.add(DashAlert(
          icon: Icons.sensors_off,
          color: kRed,
          title: 'Sensor desconectado · ${d.name}',
          detail: d.lastReportAt == null
              ? 'Sin reportes desde que se registró.'
              : 'Sin reportes desde hace ${_timeAgo(d.lastReportAt!)}.',
          time: _timeAgo(now),
          severity: 3,
        ));
      }
      if (d.valveState == 'ON') {
        alerts.add(DashAlert(
          icon: Icons.water,
          color: kBlue,
          title: 'Riego activo · ${d.name}',
          detail: 'La válvula está abierta. Estado: ${d.automationReason ?? '—'}.',
          time: d.automationStartedAt == null
              ? _timeAgo(now)
              : _timeAgo(d.automationStartedAt!),
          severity: 1,
        ));
      }
      if (d.rssi != null && d.rssi! <= -95) {
        alerts.add(DashAlert(
          icon: Icons.wifi_off,
          color: kRed,
          title: 'Pérdida de comunicación · ${d.name}',
          detail: 'RSSI de ${d.rssi} dBm (fuera de cobertura útil).',
          time: _timeAgo(now),
          severity: 1,
        ));
      }
    }
    return alerts;
  }

  // ---- Utilidades -----------------------------------------------------------

  Widget _sectionLabel(String text, IconData icon, GlobalKey? key) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Container(
        key: key,
        child: Row(
          children: [
            Icon(icon, size: 18, color: kGreen),
            const SizedBox(width: 8),
            Text(
              text,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: kText,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _dashCard({required String title, required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: kText2,
            ),
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }

  Widget _unassignedStrip(_LoadResult r) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            const Icon(Icons.info_outline, size: 16, color: kBlue),
            const SizedBox(width: 6),
            Text(
              '${r.unassigned.length} sonda(s) sin sector asignado.',
              style: const TextStyle(fontSize: 12, color: kText2),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: () => _showUnassigned(r.unassigned),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                visualDensity: VisualDensity.compact,
              ),
              child: const Text('Ver',
                  style: TextStyle(fontSize: 12, color: kBlue)),
            ),
          ],
        ),
      ),
    );
  }

  void _showUnassigned(List<CloudDevice> devices) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Sondas sin sector asignado',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: kText,
                ),
              ),
            ),
            for (final d in devices)
              ListTile(
                leading: const Icon(Icons.sensors, color: kBlue),
                title: Text(d.name,
                    style: const TextStyle(color: kText)),
                subtitle: Text(
                  d.location ?? d.deviceId,
                  style: const TextStyle(color: kText2),
                ),
                trailing: const Icon(Icons.chevron_right, color: kText3),
                onTap: () {
                  Navigator.of(ctx).pop();
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CloudDeviceDetailScreen(device: d),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    if (parts.isEmpty) return 'G';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1))
        .toUpperCase();
  }

  String _timeAgo(DateTime t) {
    final diff = DateTime.now().difference(t);
    if (diff.inSeconds < 60) return 'ahora';
    if (diff.inMinutes < 60) return 'hace ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'hace ${diff.inHours} h';
    return 'hace ${diff.inDays} d';
  }
}

// ---- Tipos auxiliares -------------------------------------------------------

class _Stats {
  final double avgHum;
  final double avgTemp;
  final int total;
  final int active;
  final double avgBatt;
  final List<_SectorStat> sectorStats;
  final _SectorStat? driest;
  final List<CloudDevice> all;
  const _Stats(this.avgHum, this.avgTemp, this.total, this.active,
      this.avgBatt, this.sectorStats, this.driest, this.all);
}
