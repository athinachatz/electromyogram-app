import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:emg_app/ble/ble_protocol.dart';

/// Builds a notification exactly as the team's firmware sends it:
/// uint32 counter + 20 × uint16 millivolts, little-endian.
List<int> packetBytes(int seq, List<int> samples) {
  final ByteData d = ByteData(4 + 2 * samples.length)
    ..setUint32(0, seq, Endian.little);
  for (int i = 0; i < samples.length; i++) {
    d.setUint16(4 + 2 * i, samples[i], Endian.little);
  }
  return d.buffer.asUint8List();
}

void main() {
  group('EmgDeviceConfig.team', () {
    const EmgDeviceConfig c = EmgDeviceConfig.team;

    test('matches the hardware: 1000 Hz, gain 546, 44-byte packets', () {
      expect(c.sampleRateHz, 1000);
      expect(c.gain, 546);
      expect(EmgBleProtocol.packetLength, 44);
      expect(EmgBleProtocol.minMtu, 47);
    });

    test('mV at the ADC to µV at the electrodes uses gain 546', () {
      expect(c.mvToUv(1650, 1650), 0.0);
      // 546 mV more at the ADC pin = 1 mV = 1000 µV at the electrodes.
      expect(c.mvToUv(1650 + 546, 1650), closeTo(1000.0, 1e-9));
      expect(c.mvToUv(1650 - 54.6, 1650), closeTo(-100.0, 1e-9));
    });

    test('1 mV resolution at the ADC is about 1.8 µV at the electrodes', () {
      expect(c.mvToUv(1, 0), closeTo(1.832, 0.001));
    });
  });

  group('EmgPacket', () {
    test('decodes the uint32 counter and 20 little-endian samples', () {
      final samples = List<int>.generate(20, (i) => 150 + i * 150); // mV
      final p = EmgPacket.parse(packetBytes(0xDEADBEEF, samples));
      expect(p.seq, 0xDEADBEEF);
      expect(p.samplesMv, samples);
    });

    test('rejects a packet of the wrong length', () {
      expect(() => EmgPacket.parse(List<int>.filled(42, 0)),
          throwsFormatException);
      // 20 bytes = what arrives when the MTU stayed at the default 23.
      expect(() => EmgPacket.parse(List<int>.filled(20, 0)),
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

    test('handles the 32-bit wrap-around', () {
      final t = SequenceTracker();
      t.gapBefore(0xFFFFFFFE);
      expect(t.gapBefore(0xFFFFFFFF), 0);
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
    test('starts at the first sample', () {
      final dc = DcTracker(sampleRateHz: 1000);
      expect(dc.value, isNull);
      expect(dc.update(1700), 1700);
    });

    test('converges to the true DC level and ignores a zero-mean signal', () {
      final dc = DcTracker(sampleRateHz: 1000)..update(1300);
      // True level 1650 mV with a +-200 mV square wave on top, 20 s.
      for (int i = 0; i < 20000; i++) {
        dc.update(1650.0 + ((i ~/ 5).isEven ? 200 : -200));
      }
      expect(dc.value, closeTo(1650, 5));
    });
  });
}
