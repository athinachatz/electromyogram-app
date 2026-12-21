import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../signal/emg_source.dart';
import 'ble_protocol.dart';

enum BleLinkState { connected, reconnecting, disconnected }

/// sEMG samples streamed from the ESP32 over BLE (Section B1).
///
/// Use [BleEmgSource.connect] to create one: it connects, discovers the
/// service and returns a ready source. The device's millivolts are converted
/// to microvolts at the electrodes (see [EmgDeviceConfig]) after removing the
/// tracked DC bias, and lost packets are replaced by zeros so the time axis
/// stays correct.
class BleEmgSource implements EmgSource {
  BleEmgSource._(this.device, this._dataChar)
      : config = EmgDeviceConfig.team,
        _dc = DcTracker(sampleRateHz: EmgDeviceConfig.team.sampleRateHz);

  static const int _mtu = 247;
  static const Duration _connectTimeout = Duration(seconds: 15);

  /// Connects to [device] and prepares streaming. Throws on failure.
  static Future<BleEmgSource> connect(BluetoothDevice device) async {
    await device.connect(
      license: License.nonprofit, // educational use, see the FBP license
      timeout: _connectTimeout,
      mtu: _mtu,
    );
    try {
      final BluetoothCharacteristic data = await _discover(device);
      final BleEmgSource source = BleEmgSource._(device, data);
      source._watchConnection();
      return source;
    } catch (_) {
      await device.disconnect();
      rethrow;
    }
  }

  /// Finds the service and returns the data characteristic. Also asks
  /// Android for a short connection interval, needed for 50 notifications
  /// per second, and checks that the MTU fits a whole 44-byte packet.
  static Future<BluetoothCharacteristic> _discover(
      BluetoothDevice device) async {
    try {
      await device.requestConnectionPriority(
          connectionPriorityRequest: ConnectionPriority.high);
    } catch (_) {
      // Not fatal: some phones refuse, streaming may still keep up.
    }
    if (device.mtuNow < EmgBleProtocol.minMtu) {
      throw StateError('MTU is ${device.mtuNow}, need at least '
          '${EmgBleProtocol.minMtu} for ${EmgBleProtocol.packetLength}-byte packets.');
    }
    final List<BluetoothService> services = await device.discoverServices();
    final BluetoothService service = services.firstWhere(
      (s) => s.uuid == Guid(EmgBleProtocol.serviceUuid),
      orElse: () => throw StateError('This device is not an sEMG sensor.'),
    );
    return service.characteristics.firstWhere(
      (c) => c.uuid == Guid(EmgBleProtocol.dataUuid),
      orElse: () => throw StateError(
          'Missing characteristic ${EmgBleProtocol.dataUuid}.'),
    );
  }

  final BluetoothDevice device;
  final EmgDeviceConfig config;
  BluetoothCharacteristic _dataChar;

  final StreamController<List<double>> _controller =
      StreamController<List<double>>.broadcast();
  final SequenceTracker _seq = SequenceTracker();
  final DcTracker _dc;

  StreamSubscription<List<int>>? _valueSub;
  StreamSubscription<BluetoothConnectionState>? _stateSub;
  bool _wantStreaming = false;
  bool _disposed = false;
  bool _reconnecting = false;

  /// Connection status for the UI.
  final ValueNotifier<BleLinkState> linkState =
      ValueNotifier<BleLinkState>(BleLinkState.connected);

  /// Samples replaced by zeros because their packets never arrived.
  int get lostSamples => _seq.lostPackets * config.samplesPerPacket;

  @override
  String get name =>
      device.advName.isNotEmpty ? device.advName : device.remoteId.toString();

  @override
  int get sampleRateHz => config.sampleRateHz;

  @override
  Stream<List<double>> get samplesUv => _controller.stream;

  @override
  void start() {
    _wantStreaming = true;
    _subscribe();
  }

  @override
  void stop() {
    _wantStreaming = false;
    _valueSub?.cancel();
    _valueSub = null;
    if (device.isConnected) {
      _dataChar.setNotifyValue(false).catchError((_) => false);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wantStreaming = false;
    _valueSub?.cancel();
    _stateSub?.cancel();
    device.disconnect().catchError((_) {});
    linkState.value = BleLinkState.disconnected;
    _controller.close();
  }

  Future<void> _subscribe() async {
    if (_disposed || !device.isConnected) return;
    _valueSub?.cancel();
    _valueSub = _dataChar.onValueReceived.listen(_onPacket);
    try {
      await _dataChar.setNotifyValue(true);
    } catch (e) {
      debugPrint('BLE: enabling notifications failed: $e');
    }
  }

  void _onPacket(List<int> bytes) {
    if (!_wantStreaming || _disposed) return;
    final EmgPacket packet;
    try {
      packet = EmgPacket.parse(bytes, samplesPerPacket: config.samplesPerPacket);
    } on FormatException catch (e) {
      debugPrint('BLE: dropped malformed packet: $e');
      return;
    }

    final int missing = _seq.gapBefore(packet.seq);
    final List<double> out = <double>[
      // Lost packets: keep the time axis right with 0 uV (= baseline).
      ...List<double>.filled(missing * config.samplesPerPacket, 0.0),
      for (final int mv in packet.samplesMv) _toUv(mv.toDouble()),
    ];
    _controller.add(out);
  }

  /// mV at the ADC pin → remove DC bias → µV at the electrodes.
  double _toUv(double mv) => config.mvToUv(mv, _dc.update(mv));

  /// Optional part of B1: reconnect automatically if the link drops.
  void _watchConnection() {
    _stateSub = device.connectionState.listen((BluetoothConnectionState s) {
      if (_disposed) return;
      if (s == BluetoothConnectionState.connected) {
        linkState.value = BleLinkState.connected;
      } else if (s == BluetoothConnectionState.disconnected) {
        _valueSub?.cancel();
        _valueSub = null;
        _reconnect();
      }
    });
  }

  Future<void> _reconnect() async {
    if (_reconnecting || _disposed) return;
    _reconnecting = true;
    linkState.value = BleLinkState.reconnecting;
    try {
      for (int attempt = 1; attempt <= 10 && !_disposed; attempt++) {
        try {
          await device.connect(
            license: License.nonprofit,
            timeout: const Duration(seconds: 10),
            mtu: _mtu,
          );
          _dataChar = await _discover(device);
          // The firmware restarts its packet counter at 0 on every
          // connection, so the old count must not be compared with it.
          // (It also samples only while connected: the time spent
          // disconnected is not in the signal.)
          _seq.reset();
          if (_wantStreaming) await _subscribe();
          linkState.value = BleLinkState.connected;
          return;
        } catch (e) {
          debugPrint('BLE: reconnect attempt $attempt failed: $e');
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
      if (!_disposed) linkState.value = BleLinkState.disconnected;
    } finally {
      _reconnecting = false;
    }
  }
}
