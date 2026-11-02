import 'package:flutter/material.dart';
import 'package:medidor_humedad/models/device.dart';
import 'package:medidor_humedad/services/app_firebase.dart';
import 'package:medidor_humedad/services/app_settings.dart';
import 'package:medidor_humedad/services/auth_service.dart';
import 'package:medidor_humedad/services/ble_device_service.dart';
import 'package:medidor_humedad/services/ble_live_store.dart';
import 'package:medidor_humedad/services/device_prefs.dart';
import 'package:medidor_humedad/services/device_service.dart';
import 'package:medidor_humedad/services/push_notifications.dart';
import 'package:medidor_humedad/widgets/smart_dashboard.dart';

import 'device_detail_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _scanning = false;
  List<DiscoveredDevice> _devices = [];
  int _dashboardVersion = 0;
  final DeviceService _service = BleDeviceService();

  @override
  void initState() {
    super.initState();
    final uid = AuthService.instance.currentUser?.uid;
    if (AppFirebase.configured && uid != null) {
      PushService.instance.init(uid);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await DevicePrefs.instance.load();
      await BleLiveStore.instance.loadPersisted();
      if (mounted) _discover();
      _loadCloud();
    });
  }

  void _loadCloud() {
    final uid = AuthService.instance.currentUser?.uid;
    if (!AppFirebase.configured || uid == null) {
      return;
    }
    setState(() => _dashboardVersion++);
  }

  Future<void> _discover() async {
    setState(() {
      _scanning = true;
      _devices = [];
    });
    try {
      final found = await _service.discover();
      if (mounted) setState(() => _devices = found);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error de escaneo: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  

  /// Pull-to-refresh: re-descubre dispositivos cercanos y recarga el
  /// dashboard en la nube (campos, cultivos, sondas e historial).
  Future<void> _handleRefresh() async {
    await _discover();
    _loadCloud();
  }

  void _openDevice(DiscoveredDevice device) async {
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.bluetooth, color: Colors.blue, size: 40),
        title: Text(device.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('¿Conectar a este dispositivo por Bluetooth?'),
            const SizedBox(height: 8),
            Text(
              'ID: ${device.id}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            if (device.rssi != 0)
              Text(
                'Señal: ${device.rssi} dBm',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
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
            child: const Text('Conectar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DeviceDetailScreen(service: _service, device: device),
      ),
    );
    if (!mounted) return;
    setState(() => _devices = _filterPreferred(_devices));
    _loadCloud();
  }

  /// Filtra la lista visible al nodo vinculado (si existe). Mantiene en
  /// pantalla solo el medidor correcto sin necesidad de reescannear.
  List<DiscoveredDevice> _filterPreferred(List<DiscoveredDevice> devices) {
    final mac = DevicePrefs.instance.preferredBtMac;
    if (mac == null || mac.isEmpty) return devices;
    return devices
        .where((d) => d.id.toUpperCase() == mac.toUpperCase())
        .toList();
  }

  void _onLogout() {
    AuthService.instance.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final user = AuthService.instance.currentUser;
    final showCloud = AppFirebase.configured && user != null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mis Dispositivos'),
        actions: [
          if (showCloud)
            PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'logout') _onLogout();
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  enabled: false,
                  child: Text(
                    user.email ?? 'Usuario',
                    style: const TextStyle(color: Colors.grey, fontSize: 13),
                  ),
                ),
                const PopupMenuDivider(),
                const PopupMenuItem(value: 'logout', child: Text('Cerrar sesión')),
              ],
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _handleRefresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
          ValueListenableBuilder<ConnectionMode>(
            valueListenable: AppSettings.connectionMode,
            builder: (context, mode, _) {
              if (mode != ConnectionMode.wifi) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Card(
                  color: Colors.blue.shade50,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Row(
                      children: [
                        const Icon(Icons.wifi, color: Colors.blue, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Modo internet activo: monitorea tus nodos con WiFi '
                            'desde el Dashboard, estés donde estés.',
                            style: TextStyle(fontSize: 12, color: Colors.blue.shade900),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: FilledButton.icon(
              onPressed: _scanning ? null : _discover,
              icon: _scanning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.bluetooth_searching),
              label: const Text('Buscar dispositivos'),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text(
              'Cercanos (Bluetooth)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
          ),
          if (_devices.isEmpty && !_scanning)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                DevicePrefs.instance.hasPreferred
                    ? 'Tu nodo no aparece: ¿está encendido y cerca?'
                    : 'No se encontraron dispositivos cercanos',
                style: const TextStyle(color: Colors.grey),
              ),
            ),
          if (DevicePrefs.instance.hasPreferred)
            Card(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              color: Colors.blue.shade50,
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.link, color: Colors.blue, size: 20),
                title: const Text(
                  'Solo muestro tu nodo vinculado',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  DevicePrefs.instance.preferredBtName ??
                      DevicePrefs.instance.preferredBtMac!,
                  style: const TextStyle(fontSize: 12),
                ),
                trailing: TextButton(
                  onPressed: () async {
                    await DevicePrefs.instance.clear();
                    _discover();
                  },
                  child: const Text('Cambiar nodo'),
                ),
              ),
            ),
          for (final device in _devices) _deviceCard(device),
          if (showCloud) ...[
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                'Mi campo',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
            SmartDashboard(
              key: ValueKey(_dashboardVersion),
              uid: user.uid,
              onChanged: _loadCloud,
            ),
            const Divider(height: 24),
          ],
        ],
        ),
      ),
    );
  }

  Widget _deviceCard(DiscoveredDevice device) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: ListTile(
        leading: const Icon(Icons.sensors, size: 32),
        title: Text(device.name),
        subtitle: Text('RSSI: ${device.rssi} dBm'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _openDevice(device),
      ),
    );
  }
}
