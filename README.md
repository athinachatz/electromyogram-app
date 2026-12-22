# sEMG app: portable electromyograph with a smartphone app

Android app (Flutter) for **Part B** of the project *«Φορητός Ηλεκτρομυογράφος με
Εφαρμογή Smartphone»* (Βιοϊατρική Τεχνολογία, ECE AUTh, 2026-27).

The app receives surface EMG (sEMG) in real time over Bluetooth Low Energy from
the team's ESP32-based acquisition board (Part A). It:

- plots the signal and its RMS envelope;
- detects muscle contractions with a calibrated, hysteresis-based threshold;
- saves measurement sessions on the phone and exports them as CSV.

A built-in **simulator** produces a realistic sEMG signal, so the whole app can
also be used and tested without hardware.

## Contents

- [Features](#features)
- [Building and running](#building-and-running)
- [Using the app](#using-the-app)
- [Safety and privacy](#safety-and-privacy)
- [Project structure](#project-structure)
- [BLE protocol (team ESP32 firmware, Part A)](#ble-protocol-team-esp32-firmware-part-a)
- [Signal sources](#signal-sources)
- [Part B2: real-time display and RMS envelope](#part-b2-real-time-display-and-rms-envelope)
- [Part B4: subjects and session history](#part-b4-subjects-and-session-history)
- [Tests](#tests)

## Features

| Part | What the app does |
|---|---|
| **B1** Connection | Scans for the device (`AUTH_EMG_Team`) and connects to it. Shows the link status (streaming / reconnecting / disconnected) and the number of lost samples. Reconnects automatically (up to 10 attempts, 2 s apart). |
| **B2** Display | 5 s scrolling plot in µV at the electrodes, plus an RMS envelope with an adjustable window (50–250 ms). Up to 50 updates/s. Downsampling is used for display only. |
| **B3** Detection | 4 s rest calibration (μ₀, σ₀). Hysteresis thresholds T_on = μ₀ + hσ₀ and T_off = μ₀ + 0.7hσ₀, with adjustable h (1–6). Minimum contraction duration 50 ms. For each contraction: start, duration, peak RMS, mean RMS. Markers on the plot, a counter and vibration. |
| **B4** Sessions | Separate sessions for each subject code, up to 15 per subject. Records up to 2 min per session with subject code, muscle/side, duration, contraction count, mean contraction duration and the full signal. Session list, CSV export, data stored only on the phone. |

## Building and running

### Requirements

- **Flutter** 3.50 or newer (Dart 3.14), on the `PATH`.
- **Android SDK** with platform 36 and **NDK 28.2** (install from Android Studio →
  SDK Manager, or `sdkmanager "ndk;28.2.13676358"`).
- An Android phone with **Bluetooth LE**, or the Android emulator. The emulator
  has no Bluetooth, so only the simulator works there.

Check the setup with:

```powershell
flutter doctor
```

### Run on a phone

1. On the phone: *Settings → About phone*, tap **Build number** 7 times, then in
   *Developer options* turn on **USB debugging**.
2. Connect the phone with a USB data cable and accept the "Allow USB debugging"
   prompt.
3. In the project folder:

   ```powershell
   flutter pub get
   ```

   ```powershell
   flutter devices
   ```

   ```powershell
   flutter run
   ```

### Build the APK

```powershell
flutter build apk --release
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`. It can be
copied to a phone and installed directly. Android asks to allow installs from
unknown sources. The release build is signed with the debug key, which is fine
for installing on a phone but not for publishing on Google Play.

## Using the app

1. **Connect.** Tap the Bluetooth icon in the app bar, then tap
   **AUTH_EMG_Team** in the list. The first time, Android asks for the
   *Nearby devices* permission. Without a device, the app runs on the
   simulator. Use the **Sim. contraction** and **Sim. spike** buttons to generate events.
2. **Calibrate.** With the muscle **relaxed**, tap **Calibrate** and wait 4 s.
   The thresholds appear on the RMS plot. Calibrate again after any change of
   subject, electrode placement, device or RMS window.
3. **Adjust.** Set **h** (sensitivity) and the **RMS window**. Changing the
   window discards the calibration.
4. **Record.** Choose the **subject** (or add a new code) and the muscle/side, then
   start recording. The RMS window slider is locked while recording.
5. **Review and export.** Open the session list to see saved sessions and
   export them as CSV.

## Safety and privacy

- When electrodes are on a person, the ESP32 board must run **only on battery**.
  Never connect it by USB to a mains-powered computer at the same time.
- Subjects are identified only by a **code** (e.g. `SUB-01`), never by name.
- All data stays **on the phone**, in the app's private storage. Android backup
  is disabled (`allowBackup="false"`), so it is not uploaded to the cloud. Data
  leaves the phone only when the user exports a CSV.

## Project structure

```
lib/
├── main.dart, app.dart          entry point and app theme
├── signal/
│   ├── emg_source.dart          interface of every signal source
│   └── simulated_emg_source.dart  built-in sEMG simulator
├── ble/
│   ├── ble_protocol.dart        packet format, gain, µV conversion, lost-packet and DC tracking
│   └── ble_emg_source.dart      BLE connection, streaming, auto-reconnect   (B1)
├── dsp/
│   ├── rms.dart                 running RMS envelope                         (B2)
│   └── contraction_detector.dart  calibration, hysteresis, min duration      (B3)
├── models/                      contraction, session, summary and subject data
├── storage/
│   ├── session_repository.dart  saves sessions on the phone                  (B4)
│   ├── subject_repository.dart  saves the list of subject codes              (B4)
│   └── csv_exporter.dart        CSV export                                   (B4)
└── ui/
    ├── home_page.dart           main screen: processing loop, controls, status
    ├── scan_page.dart           device scan and connection                   (B1)
    ├── history_sheet.dart       saved sessions of the selected subject       (B4)
    ├── subject_sheet.dart       choose, add or remove a subject              (B4)
    └── widgets/                 EMG and RMS charts, contraction list, chart helpers
test/                            unit tests (DSP, BLE protocol, storage)
```

## BLE protocol (team ESP32 firmware, Part A)

The app talks to the firmware that the team flashed on the ESP32.
Everything about the protocol is in `lib/ble/ble_protocol.dart`.

| Field | Value |
|---|---|
| Device name | `AUTH_EMG_Team` |
| Service UUID | `4fafc201-1fb5-459e-8fcc-c5c9c331914b` |
| Characteristic (NOTIFY) | `beb5483e-36e1-4688-b7f5-ea07361b26a8` (CCCD 0x2902) |
| Packet | 44 bytes, little-endian: `uint32` counter + 20 × `uint16` voltage at the ADC pin in mV |
| Sampling | 2000 Hz hardware timer, i.e. 20 samples per packet and 100 packets/s, **only while a phone is connected** |
| ADC | `analogReadMilliVolts()`, 11 dB attenuation (≈ 0–3.1 V), factory-calibrated |
| Total analog gain | 546 |
| MTU | the app requests 247; at least 47 is required for a 44-byte packet |

The device sends no configuration, so the sampling rate and the gain are
constants in `EmgDeviceConfig.team`. **If the hardware changes, update them
there.**

The firmware restarts the packet counter at 0 on every connection. After an
automatic reconnection the app therefore resets its sequence tracking
(`SequenceTracker.reset()`). The device does not sample while disconnected, so
the time spent disconnected does not appear in the signal: the time axis just
continues.

The service and characteristic UUIDs are those of the ESP32 Arduino
`BLE_server` example, which many projects reuse. The scan page therefore
matches devices by UUID **or** by name. It lists `AUTH_EMG_Team` first and
marks devices with any other name with a "?" icon.

Packets that are lost (detected from gaps in the counter) are replaced by
zeros, so the time axis stays correct. Their number is shown in the
status card.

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

- `sampleRateHz`: sampling rate, 1000 Hz by default (the ESP32 samples at 2000 Hz).
- `rng`: optional random generator. Passing `Random(42)` makes the signal
  reproducible, which is useful in tests.

#### Timing

`start()` creates a `Timer.periodic` that fires every **20 ms**. Each tick
produces `sampleRateHz × 20 / 1000` samples (= **20 samples** at 1 kHz) and
pushes them to the stream as one batch. This gives 50 batches/s. The
real device sends the same batch size twice as often (2000 Hz: 20 samples per BLE
notification every 10 ms).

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

## Part B2: real-time display and RMS envelope

B2 asks for:

1. a scrolling plot of the last ~5 s, in **voltage at the electrodes** (µV);
2. an **RMS envelope** with a window of **50–250 ms**;
3. at least **20 fps**. Downsampling is allowed **for display only**: processing must
   use every sample.

| Requirement | Where it is implemented |
|---|---|
| µV at the electrodes | the signal sources (see *Signal sources* above), `lib/ble/ble_protocol.dart` |
| 5 s scrolling window | `lib/ui/home_page.dart` (`_onSamples`, `build`) |
| RMS envelope | `lib/dsp/rms.dart` (`RunningRms`) |
| RMS window slider 50–250 ms | `lib/ui/home_page.dart` (`_setRmsWindowMs`, parameters card) |
| Plots | `lib/ui/widgets/emg_chart.dart`, `lib/ui/widgets/envelope_chart.dart` |
| Display-only downsampling | `lib/ui/widgets/chart_utils.dart` (`decimateMinMax`) |

### Data flow

```
EmgSource                      batches of 20 samples every 20 ms (simulator) or 10 ms (ESP32), in µV
   │
   ▼
_onSamples(batch)              lib/ui/home_page.dart, for EVERY sample:
   ├─ t = sampleIndex / fs          time from the sample count
   ├─ add to the 5 s plot buffers   raw µV, time
   ├─ rms = _rms.add(x)             RMS envelope            (B2)
   ├─ _detector.processSample(t, rms)  contraction detection (B3)
   └─ append to the recording       if a session is running (B4)
   │
   ├─ trim the plot buffers to the last 5 s
   ▼
setState()                     one update per batch
   │
   ▼
EmgChart / EnvelopeChart       downsample to ≈ 600 points and draw
```

### 1. Voltage at the electrodes

All sources deliver **µV at the electrodes**, so the plots never show
ADC counts or the voltage at the ADC pin:

- **Simulator:** generates µV directly.
- **ESP32 (BLE):** the device sends the **voltage at the ADC pin in mV**. The
  firmware reads it with `analogReadMilliVolts()`, which applies the ESP32's
  factory (eFuse) calibration and corrects the ADC's non-linearity. The app
  converts it with `EmgDeviceConfig.mvToUv` in `lib/ble/ble_protocol.dart`:

  ```
  µV_electrodes = (mV_ADC − DC bias) × 1000 / 546
  ```

  546 is the total gain of the analog front end (Part A), from the electrodes
  to the ADC pin. The device reports whole millivolts, so the resolution is
  1 mV / 546 ≈ 1.8 µV at the electrodes.

  The DC bias of the analog stage is not sent by the device and differs from its
  nominal value (component tolerances, electrode polarisation). `DcTracker`
  therefore follows it with an exponential moving average (τ = 2 s), starting
  from the first sample. This works as a high-pass filter at about 0.08 Hz, far
  below the sEMG band (≈ 20–450 Hz). Without it, any DC error would be added to
  the RMS.

### 2. The 5 s scrolling window

- `windowSeconds = 5.0`. The plot buffers hold `fs × 5` samples (5000 at 1 kHz, 10000 at 2 kHz).
  After each batch the oldest samples beyond this are removed.
- **Time comes from the sample counter**, not from the phone's clock:
  `t = _sampleCounter / sampleRateHz`. BLE packets arrive irregularly, but the
  samples were taken exactly 1/fs apart, so the time axis stays exact.
- The x-axis shows `[tEnd − 5 s, tEnd]`, where `tEnd` is the time of the newest
  sample. During the first 5 s the axis stays fixed at 0–5 s and then starts
  scrolling.

### 3. RMS envelope

```
x_rms[n] = sqrt( (1/N) · Σ_{k=0}^{N−1} x²[n−k] ),     N = window_ms · fs / 1000
```

With a 100 ms window at 1000 Hz, N = 100 samples. Of the two options that B2
allows (RMS, or rectification plus a 3–6 Hz low-pass), we use RMS.

**Implementation: `RunningRms` (`lib/dsp/rms.dart`).** Summing N squares
for every new sample would cost O(N) per sample: up to 250 multiplications ×
1000 samples/s. Instead, `RunningRms` keeps:

- the last N squares in a **ring buffer**, a fixed-size array where the newest
  value overwrites the oldest, and
- their **running sum**.

For each new sample it adds the new square and subtracts the square that leaves
the window. The cost is **O(1) per sample**, independent of the window length.

Floating-point add/subtract slowly accumulates rounding error, so the sum is
recomputed exactly once every N samples, when the ring wraps around. On average
this is still O(1). Until the first N samples have arrived, the RMS is averaged
over the samples available.

**Window slider.** The window can be set from 50 to 250 ms in 10 ms steps.
When it changes, a new `RunningRms` is created and immediately refilled from the
most recent raw samples, so the envelope continues smoothly instead of restarting
from zero. **The slider is locked while recording** (greyed out, with a lock
icon): each saved session stores a single `rmsWindowMs`, which is needed for
comparing RMS windows in part Γ.

**Changing the window discards the calibration.** μ₀ and σ₀ describe the
envelope produced by the window that was active during calibration. A different
window gives a different envelope: a shorter one is noisier, so σ₀ grows. The
old T_on and T_off would therefore be wrong. When the window changes, the app
calls `ContractionDetector.invalidateCalibration()`, which also stops a
calibration in progress. It then shows a message and asks for a new calibration in
the status card ("RMS window changed to … ms — press Calibrate…"). Until then,
no contractions are detected. This also clears the contraction list on screen;
saved sessions are not affected.

### 4. Processing uses every sample, display is downsampled

The RMS and the detector run in `_onSamples` on **every** incoming sample. Only
the plots are downsampled.

`decimateMinMax` (`lib/ui/widgets/chart_utils.dart`) reduces the 5000 samples
of the window to about 600 points:

1. it splits the samples into 300 buckets of about 17 samples each;
2. from each bucket it keeps the **minimum and the maximum**, in time order.

Keeping the extremes means that short peaks stay visible. Simply keeping every
8th sample could hide a 2–3 ms spike. `decimateMinMax` is called only inside the
two chart widgets; its output is never used for processing.

### 5. The plots

Both use the `fl_chart` package.

**`EmgChart`**: raw signal in µV.
- Symmetric y-axis `±yLim`, with `yLim = niceCeil(max(100, 1.1 · max|x|))`, so the
  minimum range is ±100 µV. `niceCeil` rounds up to 1, 2 or 5 × 10ᵏ, which gives
  tidy limits (100, 200, 500, …).
- Height 170 px, x-axis labels every 1 s.

**`EnvelopeChart`**: RMS envelope in µV. It also shows the B3 information:
- y-axis from 0 to `niceCeil(max(20, 1.15 · max))`, where the maximum also includes T_on,
  so the threshold line is always visible;
- **T_on** as a red dashed line and **T_off** as a green dashed line;
- detected contractions as orange shaded bands;
- height 150 px.

In both charts `duration: Duration.zero` turns off fl_chart's built-in
animation. Otherwise each frame would animate towards the next, and the plot
would lag behind the signal.

### 6. Frame rate (≥ 20 fps)

- The sources deliver a batch every 20 ms (simulator) or 10 ms (ESP32). Each batch triggers one `setState()`,
  so the plots are updated **up to 50 times per second**.
- Each chart draws about 600 points instead of 5000, and there is no animation,
  which keeps every frame cheap.
- The RMS costs O(1) per sample, so the processing load does not grow with the
  window length.

### Known limitations

- **The frame rate has not been measured on a phone.** The design targets 50
  updates/s, but the report needs a measured value (e.g. with the Flutter
  DevTools performance overlay).
- `fl_chart` redraws the whole chart on every update. That is fine at about 600 points,
  but it would not scale to drawing all 5000 samples.

## Part B4: subjects and session history

| Requirement | Where it is implemented |
|---|---|
| Session = date/time, muscle and side, duration, contraction count and mean duration, signal | `lib/models/recording_session.dart`, `session_summary.dart` |
| Session list | `lib/ui/history_sheet.dart` |
| CSV export | `RecordingSession.toCsvString`, `lib/storage/csv_exporter.dart` |
| Data stays on the device | `lib/storage/` (the app's private folder) |
| Persons identified by code, not name | `lib/models/subject.dart`, `lib/ui/subject_sheet.dart` |

### Subjects

Each person is a **code** such as `SUB-01`. There is no login or password: the
code only separates the recordings of different people.

- Tap **Subject** on the main screen to choose or add a code. Codes have 2–12
  characters (A–Z, 0–9, `-`, `_`) and must include a digit, which helps to avoid
  typing a name. Case is ignored.
- The session list shows only the sessions of the selected subject.
- The subject cannot be changed while recording.
- Changing the subject **discards the calibration**, because the rest level
  (μ₀, σ₀) differs from person to person.
- Only a subject without sessions can be removed, so removing one never deletes
  a recording.

### Limit of 15 sessions per subject

The limit is `maxSessionsPerSubject` in `lib/models/subject.dart`. At 15 sessions
the app does not start a new recording. It asks the user to export and delete old
ones, and never deletes anything by itself.

### Files on the phone

```
<app documents>/
├── subjects.json          subject codes and the selected one
└── sessions/
    ├── <id>.json          session details (read for the list)
    └── <id>.bin           signal, 17 bytes per sample
```

A 2 min session takes about 2 MB at 1000 Hz and 4 MB at 2000 Hz.

### CSV format

Lines starting with `#` hold the session details. Then there is one row per sample:

```
# Subject Code: SUB-01
# Sample Rate (Hz): 2000
# Contraction Count: 3
...
time_s,emg_raw_uv,emg_rms_uv,contraction_active
5.7890,-509.420,109.444,1
```

## Tests

```powershell
flutter test
```

```powershell
flutter analyze
```

| File | What it checks |
|---|---|
| `test/dsp_test.dart` | `RunningRms` (constant signal, sine → A/√2, window length, no accumulated rounding error) and `ContractionDetector` (calibration, thresholds, minimum duration, hysteresis, counting, invalidating the calibration) |
| `test/ble_protocol_test.dart` | packet decoding, mV → µV with gain 546, lost-packet counting with 32-bit wrap-around, DC tracking |
| `test/session_repository_test.dart` | saving, loading, listing and deleting sessions; corrupt or truncated files |
| `test/subject_test.dart` | subject code rules, 15-session limit per subject, saving the subject list |

The BLE link itself (scan, connect, reconnect) cannot be unit-tested. It was
checked by hand with a phone and the team's ESP32.
