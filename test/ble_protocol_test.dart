import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:emg_app/ble/ble_protocol.dart';

/// Builds bytes exactly as the firmware's packed structs would.
List<int> configBytes({
  int version = 1,
  int spp = 20,
  int fs = 1000,
  double gain = 1000,
  double offsetMv = 1300,
  int mode = 0,
}) {
  final ByteData d = ByteData(13)
    ..setUint8(0, version)
    ..setUint8(1, spp)
    ..setUint16(2, fs, Endian.little)
    ..setFloat32(4, gain, Endian.little)
    ..setFloat32(8, offsetMv, Endian.little)
    ..setUint8(12, mode);
  return d.buffer.asUint8List();
}

List<int> packetBytes(int seq, List<int> samples) {
  final ByteData d = ByteData(2 + 2 * samples.length)
    ..setUint16(0, seq, Endian.little);
  for (int i = 0; i < samples.length; i++) {
    d.setUint16(2 + 2 * i, samples[i], Endian.little);
  }
  return d.buffer.asUint8List();
}

void main() {
  group('EmgDeviceConfig', () {
    test('parses the 13-byte config', () {
      final c = EmgDeviceConfig.parse(configBytes(mode: 1));
      expect(c.version, 1);
      expect(c.samplesPerPacket, 20);
      expect(c.sampleRateHz, 1000);
      expect(c.gain, 1000);
      expect(c.offsetMv, 1300);
      expect(c.isSynthetic, isFalse);
      expect(c.packetLength, 42);
    });

    test('mV to uV: gain 1000 means 1 mV at the ADC = 1 uV at electrodes', () {
      final c = EmgDeviceConfig.parse(configBytes(gain: 1000));
      expect(c.mvToUv(1300, 1300), 0.0);
      expect(c.mvToUv(1800, 1300), 500.0);
      expect(c.mvToUv(1000, 1300), -300.0);
    });

    test('mV to uV with gain 500', () {
      final c = EmgDeviceConfig.parse(configBytes(gain: 500));
      expect(c.mvToUv(1400, 1300), 200.0);
    });

    test('rejects short, unknown-version and invalid configs', () {
      expect(() => EmgDeviceConfig.parse([1, 2, 3]), throwsFormatException);
      expect(() => EmgDeviceConfig.parse(configBytes(version: 2)),
          throwsFormatException);
      expect(() => EmgDeviceConfig.parse(configBytes(gain: 0)),
          throwsFormatException);
    });
  });

  group('EmgPacket', () {
    test('decodes seq and 20 little-endian samples', () {
      final samples = List<int>.generate(20, (i) => 1000 + i * 37);
      final p = EmgPacket.parse(packetBytes(0xBEEF, samples), 20);
      expect(p.seq, 0xBEEF);
      expect(p.samplesMv, samples);
    });

    test('rejects a packet of the wrong length', () {
      expect(() => EmgPacket.parse(List<int>.filled(23, 0), 20),
          throwsFormatException);
    });
  });

  group('SequenceTracker', () {
    test('no gap for consecutive packets', () {
      final t = SequenceTracker();
      expect(t.gapBefore(10), 0);
      expect(t.gapBefore(11), 0);
      expect(t.gapBefore(12), 0);
      expect(t.lostPackets, 0);
    });

    test('counts missing packets', () {
      final t = SequenceTracker();
      t.gapBefore(10);
      expect(t.gapBefore(14), 3); // 11, 12, 13 lost
      expect(t.lostPackets, 3);
    });

    test('handles the 16-bit wrap-around', () {
      final t = SequenceTracker();
      t.gapBefore(65534);
      expect(t.gapBefore(65535), 0);
      expect(t.gapBefore(0), 0);
      expect(t.gapBefore(2), 1);
    });

    test('a huge jump is a stream restart, not loss', () {
      final t = SequenceTracker();
      t.gapBefore(30000);
      expect(t.gapBefore(0), 0);
      expect(t.lostPackets, 0);
    });
  });

  group('DcTracker', () {
    test('converges to the true DC level and ignores a zero-mean signal', () {
      final dc = DcTracker(initial: 1300, sampleRateHz: 1000);
      // True level 1350 mV with a +-200 mV square wave on top, 20 s.
      for (int i = 0; i < 20000; i++) {
        dc.update(1350.0 + ((i ~/ 5).isEven ? 200 : -200));
      }
      expect(dc.value, closeTo(1350, 5));
    });
  });
}
