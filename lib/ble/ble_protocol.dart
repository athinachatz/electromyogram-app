import 'dart:typed_data';

/// The BLE protocol of the sEMG device. Keep in sync with
/// firmware/src/main.cpp, which documents the same format.
///
/// Data characteristic (NOTIFY, every 20 ms, 42 bytes, little-endian):
///   uint16 seq, uint16 sample[20] in millivolts at the ADC input.
/// Config characteristic (READ, 13 bytes, little-endian):
///   uint8 version, uint8 samplesPerPacket, uint16 sampleRateHz,
///   float32 gain, float32 offsetMv, uint8 sourceMode.
class EmgBleProtocol {
  static const String serviceUuid = '4f1a0001-6d2b-4c4e-9f3a-8b6e2a1c0e50';
  static const String dataUuid = '4f1a0002-6d2b-4c4e-9f3a-8b6e2a1c0e50';
  static const String configUuid = '4f1a0003-6d2b-4c4e-9f3a-8b6e2a1c0e50';

  static const int configLength = 13;
  static const int supportedVersion = 1;
}

/// What the device reports about itself: how to turn its samples into
/// voltage at the electrodes.
class EmgDeviceConfig {
  const EmgDeviceConfig({
    required this.version,
    required this.samplesPerPacket,
    required this.sampleRateHz,
    required this.gain,
    required this.offsetMv,
    required this.isSynthetic,
  });

  final int version;
  final int samplesPerPacket;
  final int sampleRateHz;

  /// Total analog gain from the electrodes to the ADC input.
  final double gain;

  /// ADC input voltage that corresponds to 0 V at the electrodes.
  final double offsetMv;

  /// True when the firmware sends its built-in test signal.
  final bool isSynthetic;

  int get packetLength => 2 + 2 * samplesPerPacket;

  factory EmgDeviceConfig.parse(List<int> bytes) {
    if (bytes.length < EmgBleProtocol.configLength) {
      throw FormatException(
          'Config is ${bytes.length} bytes, expected ${EmgBleProtocol.configLength}.');
    }
    final ByteData d = ByteData.sublistView(Uint8List.fromList(bytes));
    final EmgDeviceConfig c = EmgDeviceConfig(
      version: d.getUint8(0),
      samplesPerPacket: d.getUint8(1),
      sampleRateHz: d.getUint16(2, Endian.little),
      gain: d.getFloat32(4, Endian.little),
      offsetMv: d.getFloat32(8, Endian.little),
      isSynthetic: d.getUint8(12) == 0,
    );
    if (c.version != EmgBleProtocol.supportedVersion) {
      throw FormatException('Unsupported protocol version ${c.version}.');
    }
    if (c.samplesPerPacket == 0 || c.sampleRateHz == 0 || c.gain <= 0) {
      throw const FormatException('Invalid device config values.');
    }
    return c;
  }

  /// Converts an ADC input voltage to voltage at the electrodes:
  ///   uV = (mV - offset) * 1000 / gain
  double mvToUv(double mv, double offsetMv) => (mv - offsetMv) * 1000.0 / gain;
}

/// One decoded data notification.
class EmgPacket {
  const EmgPacket(this.seq, this.samplesMv);

  final int seq;
  final List<int> samplesMv;

  factory EmgPacket.parse(List<int> bytes, int samplesPerPacket) {
    final int expected = 2 + 2 * samplesPerPacket;
    if (bytes.length != expected) {
      throw FormatException('Packet is ${bytes.length} bytes, expected $expected.');
    }
    final ByteData d = ByteData.sublistView(Uint8List.fromList(bytes));
    return EmgPacket(
      d.getUint16(0, Endian.little),
      List<int>.generate(
          samplesPerPacket, (i) => d.getUint16(2 + 2 * i, Endian.little)),
    );
  }
}

/// Detects lost packets from the 16-bit sequence number (which wraps from
/// 65535 to 0).
class SequenceTracker {
  SequenceTracker({this.maxFillPackets = 250});

  /// Gaps longer than this (250 packets = 5 s at 20 ms each) are treated
  /// as a restart of the stream (e.g. the device rebooted), not as loss.
  final int maxFillPackets;

  int? _last;
  int lostPackets = 0;

  /// Returns how many packets are missing before [seq].
  int gapBefore(int seq) {
    final int? last = _last;
    _last = seq;
    if (last == null) return 0;
    final int gap = (seq - last - 1) & 0xFFFF;
    if (gap == 0 || gap > maxFillPackets) return 0;
    lostPackets += gap;
    return gap;
  }

  void reset() => _last = null;
}

/// Follows the slowly varying DC level of the ADC signal (exponential
/// moving average) so that it can be subtracted.
///
/// The configured level shift is only nominal: resistor tolerances and
/// electrode offsets move it. A DC error would add to every sample and
/// inflate the RMS envelope. With a 2 s time constant this acts as a
/// ~0.08 Hz high-pass, far below the 20–450 Hz sEMG band.
class DcTracker {
  DcTracker({required double initial, required int sampleRateHz, double tauSec = 2.0})
      : value = initial,
        _alpha = 1.0 / (sampleRateHz * tauSec);

  double value;
  final double _alpha;

  double update(double x) => value += _alpha * (x - value);
}
