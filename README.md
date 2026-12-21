# Electromyogram app

This app is recesining real time data from 

There 

We made a simulaion of the signal to test the app's functionality. 

## Signal sources

The app gets its samples from a *signal source*. Every source implements
the same interface, so the rest of the app (RMS envelope, contraction
detector, plots and recording) never needs to know whether the samples come from
the ESP32 over Bluetooth or from the built-in simulator.

```
EmgSource  (lib/signal/emg_source.dart)          ← interface
   ├── SimulatedEmgSource  (lib/signal/simulated_emg_source.dart)
   └── BleEmgSource        (lib/ble/ble_emg_source.dart)
```

### `EmgSource` — the interface

File: [`lib/signal/emg_source.dart`](lib/signal/emg_source.dart)

| Member | Type | Meaning |
|---|---|---|
| `name` | `String` | Human-readable name of the source (e.g. `"Simulator"`). |
| `sampleRateHz` | `int` | Sampling frequency *f*s. The app uses it to convert sample counts to time, to size the 5 s plot buffer, the RMS window and the calibration period. |
| `samplesUv` | `Stream<List<double>>` | The signal itself. Each event is a **batch** of consecutive samples, in **µV at the electrodes** (not ADC counts and not volts at the ADC pin). |
| `start()` | method | Starts producing samples. |
| `stop()` | method | Pauses production. The stream stays open, so the source can be started again. |
| `dispose()` | method | Stops the source and closes the stream for good. Call it when the source is replaced or the page closes. |

Every implementation must follow these rules:

1. **Units:** values are in µV referred to the electrodes. Any conversion
   (ADC → mV → µV, gain, DC offset) happens *inside* the source.
2. **No gaps in time:** consecutive samples are exactly 1/*f*s apart. The app
   does not use timestamps. It computes time as `sampleIndex / sampleRateHz`
   ([`home_page.dart`](lib/ui/home_page.dart), `_onSamples`). A source that loses
   data must fill the gap itself, as `BleEmgSource` does by zero-filling lost
   packets, or the time axis would drift.
3. **Batches:** the batch size is up to the source. The UI repaints once per
   batch, so batches of about 20 ms (50 per second) give a smooth display
   at ≥ 20 fps.

How the app uses a source ([`home_page.dart`](lib/ui/home_page.dart)):

```dart
EmgSource _source = SimulatedEmgSource(sampleRateHz: 1000);
_subscription = _source.samplesUv.listen(_onSamples);  // every batch → _onSamples
_source.start();
```

When the user connects to the ESP32, `_switchSource()` cancels the
subscription, disposes the old source, clears the buffers and subscribes to the
new one. On disconnect it switches back to a new `SimulatedEmgSource`.

### `SimulatedEmgSource` — synthetic sEMG

File: [`lib/signal/simulated_emg_source.dart`](lib/signal/simulated_emg_source.dart)

It generates a realistic-looking surface EMG signal entirely on the phone, so
every part of the app (plots, RMS, calibration, detection, sessions, CSV export)
can be developed and demonstrated **without hardware**, for example on the Android
emulator, which has no Bluetooth.

#### Constructor

```dart
SimulatedEmgSource({int sampleRateHz = 1000, Random? rng})
```

- `sampleRateHz`: sampling rate, 1000 Hz by default (same as the ESP32 firmware).
- `rng`: optional random generator. Passing `Random(42)` makes the signal
  reproducible, which is useful in tests.

#### Timing

`start()` creates a `Timer.periodic` that fires every **20 ms**. Each tick
produces `sampleRateHz × 20 / 1000` samples (= **20 samples** at 1 kHz) and
pushes them to the stream as one batch. This gives 50 batches/s, which is
the same packet rate as the real device (20 samples per BLE notification
every 20 ms), so the app sees the same data rate in both modes.

The stream is a *broadcast* stream. `stop()` cancels the timer, and `dispose()`
also closes the stream.

#### Signal model

Every sample is the sum of four components (`_nextSample()`):

| Component | Formula / parameters | What it imitates |
|---|---|---|
| Mains interference | 12 µV · sin(2π · 50 Hz · t) | 50 Hz pickup from the power grid |
| Baseline noise | (U₁ + U₂ − 1) · 25 µV, U ~ uniform(0,1) → triangular in ±25 µV (σ ≈ 10 µV) | electrode / amplifier noise at rest |
| Contraction burst | A · e(t) · N(0,1) | muscle activity (see below) |
| Artifact spike | uniform in ±600 µV for 20 ms | motion artifact / cable tap |

**Contraction burst.** sEMG during a contraction is close to zero-mean random
noise whose amplitude follows the muscle force. The simulator models it as
Gaussian white noise (Box–Muller, `_gaussian()`) multiplied by:

- an amplitude **A**, random between **150 and 500 µV**, and
- a **trapezoidal envelope e(t)**: 100 ms linear rise, flat top, 100 ms linear fall.
  For bursts shorter than 200 ms the ramps are limited to half the burst each.

The burst lasts a random **800–3000 ms**.

#### Manual triggers

The simulator never contracts by itself. Contractions and artifacts are
triggered from the buttons on the home page (shown only while the
simulator is the active source):

```dart
void triggerContraction({double? amplitudeUv, int? durationMs});
void triggerSpike();
```

- `triggerContraction()` starts a burst with random amplitude and duration, or with
  the given values, for example `triggerContraction(amplitudeUv: 300, durationMs: 1000)`.
- `triggerSpike()` adds a 20 ms high-amplitude artifact. It shows how the
  detector reacts to short artifacts (minimum contraction duration ~50 ms,
  part B3). The RMS window spreads the spike in time: with a 100 ms window,
  a 20 ms spike stays in the envelope for about 120 ms. So a spike can still
  be counted as a contraction, especially with long RMS windows.

This way the user knows exactly when each contraction started, which makes the
simulator a convenient ground truth for testing detection.

#### Limitations

- The noise is white up to *f*s/2 = 500 Hz. Real sEMG is band-limited to about
  20–450 Hz, and its spectrum is not flat.
- There is no DC offset or baseline drift (the real device has one, removed by
  `DcTracker` in `BleEmgSource`).
- `Timer.periodic` is not exact. If the UI thread is busy, ticks may come late
  and the simulated time runs slightly slower than the wall clock. The time axis
  is still consistent, because the app counts samples instead of reading the clock.
- The 50 Hz phase is not reset on `start()`, which has no visible effect.
