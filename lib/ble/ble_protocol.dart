import 'dart:typed_data';


class EmgBleProtocol {
  static const String serviceUuid = '4f1a0001-6d2b-4c4e-9f3a-8b6e2a1c0e50';
  static const String dataUuid = '4f1a0002-6d2b-4c4e-9f3a-8b6e2a1c0e50';
  static const String configUuid = '4f1a0003-6d2b-4c4e-9f3a-8b6e2a1c0e50';

  static const int configLength = 13;
  static const int supportedVersion = 1;
}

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

  final double gain;


  final double offsetMv;

  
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


  double mvToUv(double mv, double offsetMv) => (mv - offsetMv) * 1000.0 / gain;
}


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


class SequenceTracker {
  SequenceTracker({this.maxFillPackets = 250});

  
  final int maxFillPackets;

  int? _last;
  int lostPackets = 0;

 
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

class DcTracker {
  DcTracker({required double initial, required int sampleRateHz, double tauSec = 2.0})
      : value = initial,
        _alpha = 1.0 / (sampleRateHz * tauSec);

  double value;
  final double _alpha;

  double update(double x) => value += _alpha * (x - value);
}
