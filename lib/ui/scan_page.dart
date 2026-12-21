import 'dart:async';

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:material_ui/material_ui.dart';

import '../ble/ble_emg_source.dart';
import '../ble/ble_protocol.dart';

/// Scan for the sEMG device and connect to it (Section B1).
/// Pops with a connected [BleEmgSource], or null if the user backs out.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  StreamSubscription<BluetoothAdapterState>? _adapterSub;
  StreamSubscription<List<ScanResult>>? _resultsSub;
  StreamSubscription<bool>? _scanningSub;

  BluetoothAdapterState _adapterState = BluetoothAdapterState.unknown;
  List<ScanResult> _results = <ScanResult>[];
  bool _isScanning = false;
  String? _connectingId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    if (!await FlutterBluePlus.isSupported) {
      setState(() => _error = 'This phone does not support Bluetooth LE.');
      return;
    }
    _resultsSub = FlutterBluePlus.scanResults.listen((r) {
      if (mounted) setState(() => _results = r);
    });
    _scanningSub = FlutterBluePlus.isScanning.listen((s) {
      if (mounted) setState(() => _isScanning = s);
    });
    _adapterSub = FlutterBluePlus.adapterState.listen((s) {
      if (!mounted) return;
      setState(() => _adapterState = s);
      if (s == BluetoothAdapterState.on) _startScan();
    });
  }

  Future<void> _startScan() async {
    setState(() => _error = null);
    try {
      await FlutterBluePlus.startScan(
        withServices: <Guid>[Guid(EmgBleProtocol.serviceUuid)],
        timeout: const Duration(seconds: 15),
      );
    } catch (e) {
      if (mounted) setState(() => _error = 'Scan failed: $e');
    }
  }

  Future<void> _connect(ScanResult r) async {
    await FlutterBluePlus.stopScan();
    setState(() {
      _connectingId = r.device.remoteId.toString();
      _error = null;
    });
    try {
      final BleEmgSource source = await BleEmgSource.connect(r.device);
      if (!mounted) {
        source.dispose();
        return;
      }
      Navigator.of(context).pop(source);
    } catch (e) {
      if (mounted) {
        setState(() {
          _connectingId = null;
          _error = 'Could not connect: $e';
        });
      }
    }
  }

  @override
  void dispose() {
    _adapterSub?.cancel();
    _resultsSub?.cancel();
    _scanningSub?.cancel();
    FlutterBluePlus.stopScan();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Connect sEMG device'),
        actions: [
          if (_isScanning)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            IconButton(
              tooltip: 'Scan again',
              onPressed: _adapterState == BluetoothAdapterState.on &&
                      _connectingId == null
                  ? _startScan
                  : null,
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_adapterState != BluetoothAdapterState.on &&
                _adapterState != BluetoothAdapterState.unknown)
              Card(
                color: theme.colorScheme.errorContainer,
                child: ListTile(
                  leading: const Icon(Icons.bluetooth_disabled),
                  title: const Text('Bluetooth is off'),
                  trailing: TextButton(
                    onPressed: () => FlutterBluePlus.turnOn().catchError((_) {}),
                    child: const Text('Turn on'),
                  ),
                ),
              ),
            if (_error != null)
              Card(
                color: theme.colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_error!),
                ),
              ),
            Text(
              _isScanning
                  ? 'Searching for sEMG devices…'
                  : 'Only devices running the sEMG firmware are listed.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _results.isEmpty
                  ? Center(
                      child: Text(
                        _isScanning
                            ? 'No device found yet.\nIs the ESP32 powered on?'
                            : 'No device found. Tap ⟳ to scan again.',
                        textAlign: TextAlign.center,
                      ),
                    )
                  : ListView(
                      children: [
                        for (final ScanResult r in _results)
                          Card(
                            child: ListTile(
                              leading: const Icon(Icons.sensors),
                              title: Text(r.device.advName.isNotEmpty
                                  ? r.device.advName
                                  : 'Unnamed sEMG device'),
                              subtitle: Text(
                                  '${r.device.remoteId}   ${r.rssi} dBm'),
                              trailing: _connectingId ==
                                      r.device.remoteId.toString()
                                  ? const SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : const Icon(Icons.chevron_right),
                              onTap: _connectingId == null
                                  ? () => _connect(r)
                                  : null,
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
