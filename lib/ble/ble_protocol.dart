import 'dart:typed_data';

/// BLE protocol of the team's ESP32 firmware (Part A).
///
/// - Device name `AUTH_EMG_Team`.
/// - One service with one NOTIFY characteristic (CCCD 0x2902).
/// - Each notification is 44 bytes, little-endian:
///     bytes 0–3   uint32 packet counter (restarts at 0 on every connection)
///     bytes 4–43  20 × uint16 voltage at the ADC pin in mV (0 to ~3100),
///                 from analogReadMilliVolts(), which applies the ESP32's
///                 factory (eFuse) calibration and corrects its non-linearity
/// - Sampled by a 1 kHz hardware timer, only while a phone is connected.
/// - Needs an MTU of at least 47 (44 + 3 bytes ATT header).
///
/// The device sends no configuration, so the sampling rate and the analog
/// gain are fixed in [EmgDeviceConfig.team].
class EmgBleProtocol {
  static const String deviceName = 'AUTH_EMG_Team';
  static const String serviceUuid = '4fafc201-1fb5-459e-8fcc-c5c9c331914b';
  static const String dataUuid = 'beb5483e-36e1-4688-b7f5-ea07361b26a8';

  static const int samplesPerPacket = 20;
  static const int headerLength = 4; // uint32 counter
  static const int packetLength = headerLength + 2 * samplesPerPacket; // 44
  static const int minMtu = packetLength + 3; // 47
}

/// How the device's millivolts become microvolts at the electrodes.
class EmgDeviceConfig {
  const EmgDeviceConfig({
    required this.sampleRateHz,
    required this.samplesPerPacket,
    required this.gain,
  });

  /// Values of the team's hardware (Part A).
  static const EmgDeviceConfig team = EmgDeviceConfig(
    sampleRateHz: 2000,
    samplesPerPacket: EmgBleProtocol.samplesPerPacket,
    gain: 546, // total gain from the electrodes to the ADC pin
  );

  final int sampleRateHz;
  final int samplesPerPacket;

  /// Total analog gain (V at the ADC pin per V at the electrodes).
  final double gain;

  /// Millivolts at the ADC pin → microvolts at the electrodes, after removing
  /// the DC bias [offsetMv] of the analog stage.
  double mvToUv(double mv, double offsetMv) => (mv - offsetMv) * 1000.0 / gain;
}

/// One decoded notification.
class EmgPacket {
  const EmgPacket(this.seq, this.samplesMv);

  /// Packet counter (uint32, wraps around).
  final int seq;

  /// Voltage at the ADC pin, in mV.
  final List<int> samplesMv;

  factory EmgPacket.parse(List<int> bytes,
      {int samplesPerPacket = EmgBleProtocol.samplesPerPacket}) {
    final int expected = EmgBleProtocol.headerLength + 2 * samplesPerPacket;
    if (bytes.length != expected) {
      throw FormatException(
          'Packet is ${bytes.length} bytes, expected $expected.');
    }
    final ByteData d = ByteData.sublistView(Uint8List.fromList(bytes));
    return EmgPacket(
      d.getUint32(0, Endian.little),
      List<int>.generate(
        samplesPerPacket,
        (i) => d.getUint16(EmgBleProtocol.headerLength + 2 * i, Endian.little),
      ),
    );
  }
}

/// Detects lost packets from the counter.
class SequenceTracker {
  SequenceTracker({this.maxFillPackets = 250, this.counterBits = 32});

  /// A bigger jump is treated as a device restart, not as lost packets
  /// (250 packets = 5 s at 50 packets/s).
  final int maxFillPackets;

  /// Width of the counter; it wraps around after 2^bits − 1.
  final int counterBits;

  int? _last;
  int lostPackets = 0;

  /// Returns how many packets are missing before [seq] (0 if none).
  int gapBefore(int seq) {
    final int? last = _last;
    _last = seq;
    if (last == null) return 0;
    final int mask = (1 << counterBits) - 1;
    final int gap = (seq - last - 1) & mask;
    if (gap == 0 || gap > maxFillPackets) return 0;
    lostPackets += gap;
    return gap;
  }

  void reset() => _last = null;
}

/// Follows the DC bias of the analog stage with an exponential moving
/// average (time constant [tauSec]). Acts as a ~0.08 Hz high-pass filter.
/// Starts from the first sample, so there is no long settling at the start.
class DcTracker {
  DcTracker({required int sampleRateHz, double tauSec = 2.0})
      : _alpha = 1.0 / (sampleRateHz * tauSec);

  final double _alpha;
  double? _value;

  double? get value => _value;

  double update(double x) {
    final double? v = _value;
    return _value = v == null ? x : v + _alpha * (x - v);
  }

  void reset() => _value = null;
}
