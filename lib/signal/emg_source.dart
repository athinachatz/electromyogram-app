abstract class EmgSource {
  
  String get name;
  int get sampleRateHz;
  Stream<List<double>> get samplesUv;

  void start();
  void stop();
  void dispose();
}
