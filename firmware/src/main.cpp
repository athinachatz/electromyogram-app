// sEMG electromyograph firmware: samples one channel at 1000 Hz and streams it
// to the phone over Bluetooth Low Energy.
//
// BLE protocol (keep in sync with lib/ble/ble_protocol.dart in the app)
// ---------------------------------------------------------------------
// Service  4f1a0001-6d2b-4c4e-9f3a-8b6e2a1c0e50
//   Data    4f1a0002-...  NOTIFY, every 20 ms, 42 bytes, little-endian:
//             uint16 seq          packet counter, wraps at 65535; a jump
//                                 means packets were lost
//             uint16 sample[20]   ADC input voltage in millivolts
//                                 (factory-calibrated, see readAdcMv)
//   Config  4f1a0003-...  READ, 13 bytes, little-endian:
//             uint8   version          = 1
//             uint8   samplesPerPacket = 20
//             uint16  sampleRateHz     = 1000
//             float32 gain             total analog gain of the front end
//             float32 offsetMv         ADC input voltage for 0 V at the
//                                      electrodes (level shift)
//             uint8   sourceMode       0 = synthetic, 1 = ADC
//
// The app converts each sample to voltage at the electrodes with
//   uV = (sample_mV - offsetMv) * 1000 / gain

#include <Arduino.h>
#include <BLE.h>  // arduino-esp32 v4 BLE API (BLE.begin, value handles)
#include <esp_random.h>
#include <esp_timer.h>
#include <math.h>

#ifndef EMG_SOURCE_ADC
#define EMG_SOURCE_ADC 0
#endif

namespace cfg {
constexpr char kDeviceName[] = "sEMG-B";
constexpr char kServiceUuid[] = "4f1a0001-6d2b-4c4e-9f3a-8b6e2a1c0e50";
constexpr char kDataUuid[] = "4f1a0002-6d2b-4c4e-9f3a-8b6e2a1c0e50";
constexpr char kConfigUuid[] = "4f1a0003-6d2b-4c4e-9f3a-8b6e2a1c0e50";

constexpr uint16_t kSampleRateHz = 1000;
constexpr uint8_t kSamplesPerPacket = 20;

// Front-end parameters: set these to the values of the Part A circuit.
constexpr float kGain = 1000.0f;     // total gain, electrodes -> ADC input
constexpr float kOffsetMv = 1300.0f; // level shift: mid-scale of the
                                     // linear ADC range (~150-2450 mV)

constexpr int kAdcPin = 34;  // ADC1_CH6, input-only pin
constexpr int kLedPin = 2;   // on-board LED: on while a phone is connected
}  // namespace cfg

struct __attribute__((packed)) DataPacket {
  uint16_t seq;
  uint16_t samples[cfg::kSamplesPerPacket];
};
static_assert(sizeof(DataPacket) == 42, "data packet must be 42 bytes");

struct __attribute__((packed)) ConfigPacket {
  uint8_t version;
  uint8_t samplesPerPacket;
  uint16_t sampleRateHz;
  float gain;
  float offsetMv;
  uint8_t sourceMode;
};
static_assert(sizeof(ConfigPacket) == 13, "config packet must be 13 bytes");

static const BLEUUID kServiceUuid(cfg::kServiceUuid);
static const BLEUUID kDataUuid(cfg::kDataUuid);
static const BLEUUID kConfigUuid(cfg::kConfigUuid);

static QueueHandle_t gSampleQueue = nullptr;
static BLEServer gServer;
static BLECharacteristic gDataChar;
static volatile bool gConnected = false;
static volatile uint32_t gQueueOverflows = 0;
static uint16_t gSeq = 0;
static uint32_t gPacketsSent = 0;

// ---------------------------------------------------------------------------
// Signal sources
// ---------------------------------------------------------------------------

#if EMG_SOURCE_ADC

// Reads the front end. analogReadMilliVolts() applies the per-chip factory
// calibration stored in eFuse, which corrects most of the ESP32 ADC's
// non-linearity (the assignment asks for this to be handled).
static uint16_t readAdcMv() {
  return static_cast<uint16_t>(analogReadMilliVolts(cfg::kAdcPin));
}

#else

// Synthetic sEMG, in microvolts at the electrodes: 3 s rest, 2 s contraction
// of random strength, repeated. Background = 50 Hz mains + noise.
static float uniform01() {
  return (esp_random() + 0.5f) / 4294967296.0f;
}

static float gaussian() {  // Box-Muller
  return sqrtf(-2.0f * logf(uniform01())) * cosf(2.0f * PI * uniform01());
}

static uint16_t syntheticMv() {
  static uint32_t n = 0;
  static float burstAmpUv = 300.0f;
  constexpr uint32_t kRest = 3 * cfg::kSampleRateHz;
  constexpr uint32_t kBurst = 2 * cfg::kSampleRateHz;
  constexpr uint32_t kRamp = cfg::kSampleRateHz / 10;  // 100 ms

  const uint32_t phase = n % (kRest + kBurst);
  if (phase == kRest) burstAmpUv = 150.0f + 300.0f * uniform01();

  const float t = n / static_cast<float>(cfg::kSampleRateHz);
  float uv = 10.0f * sinf(2.0f * PI * 50.0f * t) + 8.0f * gaussian();
  if (phase >= kRest) {
    const uint32_t k = phase - kRest;
    float env = 1.0f;
    if (k < kRamp) env = k / static_cast<float>(kRamp);
    if (kBurst - k < kRamp) env = (kBurst - k) / static_cast<float>(kRamp);
    uv += burstAmpUv * env * gaussian();
  }
  n++;

  // Same path as the real hardware: gain + level shift -> ADC millivolts.
  const float mv = cfg::kOffsetMv + uv * cfg::kGain / 1000.0f;
  return static_cast<uint16_t>(constrain(mv, 0.0f, 3300.0f));
}

#endif

// Runs every 1 ms in the esp_timer task (precise period, no drift).
static void onSampleTimer(void*) {
#if EMG_SOURCE_ADC
  const uint16_t mv = readAdcMv();
#else
  const uint16_t mv = syntheticMv();
#endif
  if (xQueueSend(gSampleQueue, &mv, 0) != pdTRUE) {
    gQueueOverflows = gQueueOverflows + 1;  // only this task writes it
  }
}

// ---------------------------------------------------------------------------
// BLE
// ---------------------------------------------------------------------------

// Stops here with a message if a BLE call fails: without BLE the device is
// useless, and a silent failure would be hard to debug.
static void check(BTStatus status, const char* what) {
  if (status) return;
  Serial.printf("BLE error in %s: %s\n", what, status.toString());
  while (true) {
    digitalWrite(cfg::kLedPin, !digitalRead(cfg::kLedPin));  // fast blink
    delay(100);
  }
}

static void setupBle() {
  check(BLE.begin(cfg::kDeviceName), "begin");
  check(BLE.setMTU(247), "setMTU");  // the 42-byte packet needs MTU >= 45

  gServer = BLE.createServer();
  gServer.onConnect([](BLEServer&, const BLEConnInfo&) {
    gConnected = true;
    digitalWrite(cfg::kLedPin, HIGH);
    Serial.println("Phone connected");
  });
  gServer.onDisconnect([](BLEServer&, const BLEConnInfo&, uint8_t reason) {
    gConnected = false;
    digitalWrite(cfg::kLedPin, LOW);
    Serial.printf("Phone disconnected (reason 0x%02X), advertising again\n",
                  reason);
    BLE.startAdvertising();
  });

  BLEService service = gServer.createService(kServiceUuid);

  // Notify-only: the CCCD descriptor (lets the phone enable notifications)
  // is created automatically in the v4 API.
  gDataChar = service.createCharacteristic(kDataUuid, BLEProperty::Notify,
                                           BLEPermission::None);

  const ConfigPacket config = {
      1, cfg::kSamplesPerPacket, cfg::kSampleRateHz, cfg::kGain,
      cfg::kOffsetMv, static_cast<uint8_t>(EMG_SOURCE_ADC ? 1 : 0)};
  BLECharacteristic configChar = service.createCharacteristic(
      kConfigUuid, BLEProperty::Read, BLEPermission::ReadOpen);
  configChar.setValue(reinterpret_cast<const uint8_t*>(&config),
                      sizeof(config));

  check(gServer.start(), "server.start");  // commits the GATT database

  BLEAdvertising adv = BLE.getAdvertising();
  adv.addServiceUUID(kServiceUuid);  // the app filters scans by this
  adv.setScanResponse(true);         // the name goes in the scan response
  adv.setName(cfg::kDeviceName);
  check(adv.start(), "advertising");
}

// ---------------------------------------------------------------------------

void setup() {
  Serial.begin(115200);
  pinMode(cfg::kLedPin, OUTPUT);
  digitalWrite(cfg::kLedPin, LOW);

#if EMG_SOURCE_ADC
  analogReadResolution(12);
  analogSetPinAttenuation(cfg::kAdcPin, ADC_11db);  // ~0-3.1 V input range
#endif

  gSampleQueue = xQueueCreate(10 * cfg::kSamplesPerPacket, sizeof(uint16_t));
  setupBle();

  const esp_timer_create_args_t timerArgs = {
      .callback = &onSampleTimer,
      .arg = nullptr,
      .dispatch_method = ESP_TIMER_TASK,
      .name = "emg_sample",
      .skip_unhandled_events = false,
  };
  esp_timer_handle_t timer;
  ESP_ERROR_CHECK(esp_timer_create(&timerArgs, &timer));
  ESP_ERROR_CHECK(
      esp_timer_start_periodic(timer, 1000000ULL / cfg::kSampleRateHz));

  Serial.printf("sEMG firmware ready: %s, %u Hz, source = %s\n",
                cfg::kDeviceName, cfg::kSampleRateHz,
                EMG_SOURCE_ADC ? "ADC (GPIO34)" : "synthetic");
}

void loop() {
  static DataPacket packet;
  static uint8_t filled = 0;
  static uint32_t lastReportMs = 0;

  uint16_t mv;
  if (xQueueReceive(gSampleQueue, &mv, pdMS_TO_TICKS(100)) == pdTRUE) {
    packet.samples[filled++] = mv;
    if (filled == cfg::kSamplesPerPacket) {
      filled = 0;
      packet.seq = gSeq++;  // counts every packet, sent or not
      if (gConnected && gDataChar.getSubscribedCount() > 0) {
        gDataChar.notify(reinterpret_cast<const uint8_t*>(&packet),
                         sizeof(packet));
        gPacketsSent++;
      }
    }
  }

  if (millis() - lastReportMs >= 5000) {
    lastReportMs = millis();
    Serial.printf("connected=%d sent=%lu queueOverflows=%lu last=%u mV\n",
                  gConnected ? 1 : 0, static_cast<unsigned long>(gPacketsSent),
                  static_cast<unsigned long>(gQueueOverflows), mv);
  }
}
