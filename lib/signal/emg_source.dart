/// Anything that produces sEMG samples: the simulator now, the BLE
/// electromyograph later. The rest of the app only talks to this interface,
/// so swapping the source does not touch the processing or the UI.
abstract class EmgSource {
  /// Human-readable name shown in the UI.
  String get name;

  /// Samples per second delivered by [samplesUv].
  int get sampleRateHz;

  /// Batches of consecutive samples, in microvolts at the electrodes.
  Stream<List<double>> get samplesUv;

  void start();
  void stop();
  void dispose();
}
