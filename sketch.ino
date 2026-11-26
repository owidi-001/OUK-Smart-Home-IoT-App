/*
 * OUK Smart Home - ESP32 climate controller (Wokwi)
 * ==================================================
 *
 * ARCHITECTURE
 *   core 1 / loop()   : CONTROL. Stepper stepping, sensor reads, safety rules,
 *                       AUTO controller and command execution. Never blocks
 *                       on the network, so the fan never stalls.
 *   core 0 / netTask  : NETWORK. WiFi, MQTT (HiveMQ), Firebase REST, NTP.
 *   The two talk only through FreeRTOS queues (commands in, acks out) and a
 *   mutex-guarded state snapshot. The ESP32 is the single authority for the
 *   physical actuator state; the app only ever *requests* changes.
 *
 * COMMUNICATION CONTRACT  (prefix ouk/lab/esp32-01, RTDB devices/esp32-01)
 *   MQTT  …/cmd        app -> dev  {id,target,mode?,on?,speed?,issuedAt}  never retained
 *   MQTT  …/ack        dev -> app  {id,status:"applied"|"rejected",reason?,seq}
 *   MQTT  …/state      dev -> app  confirmed state JSON, RETAINED
 *   MQTT  …/telemetry  dev -> app  sensor JSON, RETAINED
 *   MQTT  …/status     "online"/"offline" (Last Will), RETAINED
 *   MQTT  …/temperature (legacy) plain temperature string
 *   MQTT  …/control/{MODE,HEATER,FAN_TOGGLE,FAN_SPEED} (legacy plain text)
 *   RTDB  control/{mode,fan,heater}  app-written command slots (same JSON as …/cmd)
 *   RTDB  state      confirmed state + lastAck + serverTs heartbeat (15 s)
 *   RTDB  telemetry  latest reading (written on change)
 *   RTDB  history    one {t,h,ts} record appended per minute
 *
 * REPLAY PROTECTION
 *   - every command has a unique id; the last 16 ids are remembered;
 *   - commands older than 30 s (NTP time) are rejected as STALE, and
 *     id-bearing commands are refused until NTP is synced;
 *   - at boot every id already sitting in RTDB control/ is marked as seen
 *     and NOT applied; retained messages on command topics are cleared.
 *
 * SAFETY (enforced here regardless of what any app sends)
 *   - fan and heater are mutually exclusive in AUTO *and* MANUAL (INTERLOCK);
 *   - invalid / out-of-range sensor data -> SENSOR_FAULT: heater forced OFF
 *     (and fan OFF in AUTO), heater-ON requests rejected;
 *   - heater forced OFF at/above MAX_SAFE_TEMP;
 *   - on boot all actuators start OFF until the persisted mode is restored.
 *   These software rules do NOT replace hardware protection: a real heater
 *   still needs a thermal fuse / bimetal cutoff, correctly rated relays and
 *   an electrical interlock.
 *
 * AUDIO CUES (passive buzzer on GPIO32, non-blocking, played with the LEDs)
 *   NORMAL (green)        rising chime C6-E6-G6     "all good"
 *   COLD   (blue)         two low beeps  A4 A4
 *   HOT    (red)          two high beeps A6 A6
 *   Heater ON / OFF       G5->C6 rising / C6->G5 falling  (low register)
 *   Fan    ON / OFF       E6->A6 rising / A6->E6 falling  (high register)
 *   Mode AUTO / MANUAL    one tick / two ticks
 *   SENSOR_FAULT (blink)  three fast alarm beeps, repeated every 10 s
 *   Safety cut-off        two-tone siren x2 (over-temp / interlock)
 *   Boot                  short C6-G6 chirp
 *   Grammar: rising = something switched ON, falling = OFF;
 *   heater sounds low/warm, fan sounds high/airy.
 *
 * SECURITY: broker.hivemq.com is public and the RTDB is accessed without
 * auth. Simulation only - see README "Production hardening".
 */

#define ARDUINOJSON_USE_LONG_LONG 1

#include <WiFi.h>
#include <PubSubClient.h>   // MQTT
#include <DHT.h>            // DHT22
#include "AccelStepper.h"   // Fan (stepper)
#include <WiFiClientSecure.h>
#include <HTTPClient.h>
#include <ArduinoJson.h>
#include <time.h>
#include <sys/time.h>
#include "esp_sntp.h"       // sntp_set_sync_interval

// ---------------------------------------------------------------- config
const char* WIFI_SSID     = "Wokwi-GUEST";
const char* WIFI_PASSWORD = "";

const char* FIREBASE_DB_URL = "https://ouk-smart-fan-default-rtdb.firebaseio.com";
const char* DEVICE_PATH     = "/devices/esp32-01";

const char* MQTT_SERVER  = "broker.hivemq.com";
const int   MQTT_PORT    = 1883;
const char* TOPIC_PREFIX = "ouk/lab/esp32-01";

// Temperature thresholds (unchanged from original: 24 °C ± 1 °C)
const float ROOM_TEMP      = 24.0;
const float TEMP_TOLERANCE = 1.0;
const float HYSTERESIS     = 0.5;                          // deadband
const float HEAT_ON_BELOW  = ROOM_TEMP - TEMP_TOLERANCE;   // 23.0 heater ON
const float HEAT_OFF_AT    = HEAT_ON_BELOW + HYSTERESIS;   // 23.5 heater OFF
const float FAN_ON_ABOVE   = ROOM_TEMP + TEMP_TOLERANCE;   // 25.0 fan ON
const float FAN_OFF_AT     = FAN_ON_ABOVE - HYSTERESIS;    // 24.5 fan OFF
const float MAX_SAFE_TEMP  = 35.0;                         // heater hard cutoff

// DHT22 valid range
const float SENSOR_MIN_T = -40.0, SENSOR_MAX_T = 80.0;
const float SENSOR_MIN_H = 0.0,   SENSOR_MAX_H = 100.0;
const int   SENSOR_FAULT_COUNT = 3;          // consecutive bad reads
const unsigned long SENSOR_STALE_MS = 10000; // no good read for this long

// Fan (steps/second)
const int MIN_FAN_SPEED = 150;
const int MAX_FAN_SPEED = 1000;
const float SPEED_FACTOR = 75.0;
const int FAN_SPEED_DEADBAND = 25;           // ignore smaller AUTO changes

const unsigned long HEATER_MIN_DWELL_MS = 10000; // anti short-cycling (AUTO)
const unsigned long SENSOR_INTERVAL     = 2000;
const unsigned long BOOT_HOLD_MAX_MS    = 20000; // give up restoring mode

// Network timing
// Buzzer
const bool BUZZER_ENABLED = true;                  // false = silent
const unsigned long FAULT_BEEP_REPEAT_MS = 10000;  // fault alarm repeat

const unsigned long FB_POLL_MS       = 2000;
const unsigned long FB_HEARTBEAT_MS  = 15000;
const unsigned long HISTORY_MS       = 60000;
const unsigned long MQTT_BACKOFF_MIN = 1000;
const unsigned long MQTT_BACKOFF_MAX = 30000;
const long long CMD_MAX_AGE_MS    = 30000;
const long long CMD_MAX_FUTURE_MS = 60000;

// Pins
#define DHT_PIN 33
#define DHT_TYPE DHT22
#define DIR_PIN 19
#define STEP_PIN 18
#define MOTOR_INTERFACE_TYPE 1
#define R_LED 26
#define G_LED 27
#define B_LED 14
#define HEATER_PIN 21
#define BUZZER_PIN 32

// ------------------------------------------------------------ shared types
// (Types used in function signatures must be declared up here: the Arduino
// builder inserts auto-generated prototypes before the first function.)
struct Note { uint16_t freq; uint16_t ms; };          // buzzer; freq 0 = rest
struct Pattern { const Note* notes; uint8_t len; };   // buzzer cue
enum Target : uint8_t { TGT_MODE = 0, TGT_FAN = 1, TGT_HEATER = 2 };

struct Command {
  char id[40];
  uint8_t target;
  bool on;
  int speed;
  bool manual;     // for TGT_MODE
  bool restore;    // boot-time mode restore (internal)
  bool wantAck;
};

struct Ack {
  char id[40];
  bool applied;
  char reason[16];
  uint32_t seq;
};

struct Snapshot {
  uint32_t seq;
  uint32_t telemSeq;
  bool manual;
  bool fanOn;
  int fanSpeed;
  bool heaterOn;
  bool sensorOk;
  float temp;
  float hum;
  char status[14];
};

QueueHandle_t cmdQueue;
QueueHandle_t ackQueue;
portMUX_TYPE snapMux = portMUX_INITIALIZER_UNLOCKED;
Snapshot snap;                       // guarded by snapMux
volatile bool stateDirty = true;     // set by control, cleared by net
volatile bool telemDirty = true;
volatile bool bootRestoreQueued = false;
char bootId[9];

// ------------------------------------------------------------ instances
DHT dht(DHT_PIN, DHT_TYPE);
AccelStepper stepper(MOTOR_INTERFACE_TYPE, STEP_PIN, DIR_PIN);
WiFiClient mqttNet;
PubSubClient mqttClient(mqttNet);
WiFiClientSecure fbNet;
HTTPClient fbHttp;

String T_CMD, T_ACK, T_STATE, T_TELEMETRY, T_STATUS, T_LEGACY_TEMP, T_LEGACY_CTRL;

// ===================================================================
//                         CONTROL  (core 1)
// ===================================================================
bool controlManual = false;
bool bootHold = true;                // actuators OFF until mode restored
unsigned long bootStartMs = 0;
bool fanOn = false;
int  fanSpeedSps = 0;
bool heaterOn = false;
bool sensorOk = false;
float currentTemp = NAN;
float currentHumidity = NAN;
const char* sysStatus = "INIT";
uint32_t stateSeq = 0;
uint32_t telemSeq = 0;
int invalidReads = 0;
unsigned long lastValidReadMs = 0;
unsigned long lastSensorRead = 0;
unsigned long heaterChangedMs = 0;
float lastPubTemp = NAN, lastPubHum = NAN;

void publishSnapshot(bool telemetryChanged) {
  portENTER_CRITICAL(&snapMux);
  snap.seq = stateSeq;
  snap.telemSeq = telemSeq;
  snap.manual = controlManual;
  snap.fanOn = fanOn;
  snap.fanSpeed = fanSpeedSps;
  snap.heaterOn = heaterOn;
  snap.sensorOk = sensorOk;
  snap.temp = currentTemp;
  snap.hum = currentHumidity;
  strncpy(snap.status, sysStatus, sizeof(snap.status) - 1);
  snap.status[sizeof(snap.status) - 1] = '\0';
  portEXIT_CRITICAL(&snapMux);
  stateDirty = true;
  if (telemetryChanged) telemDirty = true;
}

void bumpState() {
  stateSeq++;
  publishSnapshot(false);
}

void setLED(bool r, bool g, bool b) {
  digitalWrite(R_LED, r ? HIGH : LOW);
  digitalWrite(G_LED, g ? HIGH : LOW);
  digitalWrite(B_LED, b ? HIGH : LOW);
}

// ------------------------------------------------------------- buzzer
// Non-blocking pattern player (core 1 only): loop() must keep stepping the
// fan, so notes are timed with millis() instead of delay().

// Note frequencies (Hz)
#define N_A4  440
#define N_G5  784
#define N_C6 1047
#define N_E6 1319
#define N_G6 1568
#define N_A6 1760
#define N_ALARM 2637   // E7: piercing, reserved for faults
#define N_TICK  2093   // C7: short click

const Note PAT_BOOT[]       = {{N_C6, 70}, {0, 40}, {N_G6, 110}};
const Note PAT_NORMAL[]     = {{N_C6, 80}, {0, 20}, {N_E6, 80}, {0, 20}, {N_G6, 160}};
const Note PAT_COLD[]       = {{N_A4, 120}, {0, 80}, {N_A4, 120}};
const Note PAT_HOT[]        = {{N_A6, 120}, {0, 80}, {N_A6, 120}};
const Note PAT_HEATER_ON[]  = {{N_G5, 110}, {0, 30}, {N_C6, 170}};
const Note PAT_HEATER_OFF[] = {{N_C6, 110}, {0, 30}, {N_G5, 170}};
const Note PAT_FAN_ON[]     = {{N_E6, 90}, {0, 30}, {N_A6, 140}};
const Note PAT_FAN_OFF[]    = {{N_A6, 90}, {0, 30}, {N_E6, 140}};
const Note PAT_MODE_AUTO[]  = {{N_TICK, 35}};
const Note PAT_MODE_MAN[]   = {{N_TICK, 35}, {0, 70}, {N_TICK, 35}};
const Note PAT_FAULT[]      = {{N_ALARM, 90}, {0, 70}, {N_ALARM, 90}, {0, 70}, {N_ALARM, 90}};
const Note PAT_SAFETY[]     = {{N_A6, 220}, {N_E6, 220}, {N_A6, 220}, {N_E6, 220}};

#define PAT(p) p, (uint8_t)(sizeof(p) / sizeof(p[0]))
#define BUZZ_QUEUE_LEN 6
#define CUE_GAP_MS 120   // silence between consecutive patterns

Pattern buzzQueue[BUZZ_QUEUE_LEN];
uint8_t buzzHead = 0, buzzCount = 0;
const Note* buzzNotes = nullptr;   // pattern currently playing
uint8_t buzzLen = 0, buzzIdx = 0;
unsigned long buzzNoteEnd = 0;
bool buzzInGap = false;
unsigned long lastFaultBeepMs = 0;   // fault alarm repeat timer

/** Queues a cue. [urgent] drops everything queued/playing and plays now. */
void buzz(const Note* notes, uint8_t len, bool urgent = false) {
  if (!BUZZER_ENABLED) return;
  if (urgent) {
    buzzCount = 0;
    buzzNotes = nullptr;
    buzzInGap = false;
    noTone(BUZZER_PIN);
  }
  if (buzzCount == BUZZ_QUEUE_LEN) return;   // full: drop (never block)
  buzzQueue[(buzzHead + buzzCount) % BUZZ_QUEUE_LEN] = {notes, len};
  buzzCount++;
}

void startNote(const Note& n) {
  if (n.freq) tone(BUZZER_PIN, n.freq);
  else noTone(BUZZER_PIN);
  buzzNoteEnd = millis() + n.ms;
}

/** Call every loop(): advances the current pattern without blocking. */
void buzzerUpdate() {
  if (!BUZZER_ENABLED) return;
  if (buzzNotes || buzzInGap) {
    if ((long)(millis() - buzzNoteEnd) < 0) return;   // note still sounding
    if (buzzNotes && ++buzzIdx < buzzLen) return startNote(buzzNotes[buzzIdx]);
    if (buzzNotes) {                                   // pattern done: short gap
      buzzNotes = nullptr;
      noTone(BUZZER_PIN);
      buzzInGap = true;
      buzzNoteEnd = millis() + CUE_GAP_MS;
      return;
    }
    buzzInGap = false;
  }
  if (buzzCount == 0) return;
  Pattern p = buzzQueue[buzzHead];
  buzzHead = (buzzHead + 1) % BUZZ_QUEUE_LEN;
  buzzCount--;
  buzzNotes = p.notes;
  buzzLen = p.len;
  buzzIdx = 0;
  startNote(buzzNotes[0]);
}

/** Cue for a temperature-status change (same moments the LED changes). */
void statusCue(const char* s) {
  if (strcmp(s, "NORMAL") == 0)    buzz(PAT(PAT_NORMAL));
  else if (strcmp(s, "COLD") == 0) buzz(PAT(PAT_COLD));
  else if (strcmp(s, "HOT") == 0)  buzz(PAT(PAT_HOT));
}

/** Returns true if the output actually changed. */
bool applyHeater(bool on, const char* why) {
  if (heaterOn == on) return false;
  heaterOn = on;
  heaterChangedMs = millis();
  digitalWrite(HEATER_PIN, on ? HIGH : LOW);
  Serial.printf("[ACT] Heater %s (%s)\n", on ? "ON" : "OFF", why);
  if (on) buzz(PAT(PAT_HEATER_ON)); else buzz(PAT(PAT_HEATER_OFF));
  return true;
}

bool applyFan(bool on, int speed, const char* why) {
  int target = on ? constrain(speed, MIN_FAN_SPEED, MAX_FAN_SPEED) : 0;
  if (fanOn == on && fanSpeedSps == target) return false;
  if (fanOn != on) {  // on/off only, not speed changes
    if (on) buzz(PAT(PAT_FAN_ON)); else buzz(PAT(PAT_FAN_OFF));
  }
  fanOn = on;
  fanSpeedSps = target;
  stepper.setSpeed(target);
  if (on) Serial.printf("[ACT] Fan ON %d steps/s (%s)\n", target, why);
  else    Serial.printf("[ACT] Fan OFF (%s)\n", why);
  return true;
}

/** Original proportional formula, clamped to the motor limits. */
int calculateFanSpeed(float temp) {
  float speed = (temp - ROOM_TEMP - TEMP_TOLERANCE) * SPEED_FACTOR;
  return (int)constrain(speed, (float)MIN_FAN_SPEED, (float)MAX_FAN_SPEED);
}

/** COLD/NORMAL/HOT with the same hysteresis as the actuators. */
const char* classify(float t) {
  bool wasCold = strcmp(sysStatus, "COLD") == 0;
  bool wasHot  = strcmp(sysStatus, "HOT") == 0;
  if (t < HEAT_ON_BELOW || (wasCold && t < HEAT_OFF_AT)) return "COLD";
  if (t > FAN_ON_ABOVE  || (wasHot  && t > FAN_OFF_AT))  return "HOT";
  return "NORMAL";
}

void refreshLeds() {
  if (!sensorOk) return;  // fault blink handled in loop()
  if (strcmp(sysStatus, "COLD") == 0)        setLED(false, false, true);
  else if (strcmp(sysStatus, "HOT") == 0)    setLED(true, false, false);
  else if (strcmp(sysStatus, "NORMAL") == 0) setLED(false, true, false);
  else                                    setLED(false, false, false);
}

void readSensor() {
  float h = dht.readHumidity();
  float t = dht.readTemperature();
  unsigned long now = millis();
  bool valid = !isnan(h) && !isnan(t) &&
               t >= SENSOR_MIN_T && t <= SENSOR_MAX_T &&
               h >= SENSOR_MIN_H && h <= SENSOR_MAX_H;

  if (valid) {
    invalidReads = 0;
    lastValidReadMs = now;
    currentTemp = t;
    currentHumidity = h;
    bool changed = !sensorOk || isnan(lastPubTemp) ||
                   fabs(t - lastPubTemp) >= 0.1 || fabs(h - lastPubHum) >= 0.5;
    if (!sensorOk) {
      sensorOk = true;
      Serial.println("[SENSOR] OK");
      stateSeq++;
    }
    const char* s = classify(t);
    if (s != sysStatus) { sysStatus = s; stateSeq++; changed = true; statusCue(s); }
    if (changed) {
      lastPubTemp = t;
      lastPubHum = h;
      telemSeq++;
      publishSnapshot(true);
    }
    refreshLeds();
    return;
  }

  invalidReads++;
  Serial.printf("[SENSOR] invalid read #%d (t=%.2f h=%.2f)\n", invalidReads, t, h);
  bool fault = invalidReads >= SENSOR_FAULT_COUNT ||
               (lastValidReadMs != 0 && now - lastValidReadMs > SENSOR_STALE_MS) ||
               (lastValidReadMs == 0 && now > SENSOR_STALE_MS);
  if (fault && sensorOk) {
    sensorOk = false;
    currentTemp = NAN;
    currentHumidity = NAN;
    sysStatus = "SENSOR_FAULT";
    Serial.println("[SAFETY] SENSOR_FAULT - heater locked out");
    buzz(PAT(PAT_FAULT), true);
    lastFaultBeepMs = millis();
    telemSeq++;
    stateSeq++;
    publishSnapshot(true);
  } else if (fault && strcmp(sysStatus, "SENSOR_FAULT") != 0) {
    sysStatus = "SENSOR_FAULT";   // never had a good reading since boot
    buzz(PAT(PAT_FAULT), true);
    lastFaultBeepMs = millis();
    telemSeq++;
    stateSeq++;
    publishSnapshot(true);
  }
}

/** Safety rules that apply in every mode. */
void enforceSafety() {
  bool changed = false;
  if (!sensorOk) {
    changed |= applyHeater(false, "safety: sensor fault");
    if (!controlManual) changed |= applyFan(false, 0, "safety: sensor fault");
  } else if (currentTemp >= MAX_SAFE_TEMP) {
    if (applyHeater(false, "safety: over-temperature")) {
      changed = true;
      buzz(PAT(PAT_SAFETY), true);   // replaces the plain heater-off cue
    }
  }
  if (heaterOn && fanOn) {  // must never happen; resolve towards cooling
    changed |= applyHeater(false, "safety: interlock");
    buzz(PAT(PAT_SAFETY), true);
  }
  if (changed) bumpState();
}

/** AUTO controller with hysteresis; fan and heater never both ON. */
void autoControl() {
  if (!sensorOk || bootHold) return;
  float t = currentTemp;
  bool wantHeat = heaterOn ? (t < HEAT_OFF_AT) : (t < HEAT_ON_BELOW);
  bool wantFan  = fanOn    ? (t > FAN_OFF_AT)  : (t > FAN_ON_ABOVE);
  if (t >= MAX_SAFE_TEMP) wantHeat = false;
  if (wantHeat && wantFan) wantHeat = false;  // unreachable with these bands

  // Minimum dwell to avoid relay short-cycling (safety OFF bypasses this).
  if (wantHeat != heaterOn && millis() - heaterChangedMs < HEATER_MIN_DWELL_MS) {
    wantHeat = heaterOn;
  }

  bool changed = false;
  // Turn things OFF first so both are never ON at the same instant.
  if (!wantFan)  changed |= applyFan(false, 0, "auto");
  if (!wantHeat) changed |= applyHeater(false, "auto");
  if (wantHeat && !fanOn) changed |= applyHeater(true, "auto");
  if (wantFan && !heaterOn) {
    int target = calculateFanSpeed(t);
    if (!fanOn || abs(target - fanSpeedSps) >= FAN_SPEED_DEADBAND) {
      changed |= applyFan(true, target, "auto");
    }
  }
  if (changed) bumpState();
}

void sendAck(const Command& c, bool applied, const char* reason) {
  if (!c.wantAck) return;
  Ack a;
  strncpy(a.id, c.id, sizeof(a.id));
  a.id[sizeof(a.id) - 1] = '\0';
  a.applied = applied;
  strncpy(a.reason, reason ? reason : "", sizeof(a.reason));
  a.reason[sizeof(a.reason) - 1] = '\0';
  a.seq = stateSeq;
  if (xQueueSend(ackQueue, &a, 0) != pdTRUE) {
    Serial.println("[CMD] ack queue full, ack dropped");
  }
  Serial.printf("[CMD] %s %s%s%s\n", c.id, applied ? "applied" : "rejected",
                reason ? " " : "", reason ? reason : "");
}

void handleCommand(const Command& c) {
  if (c.target == TGT_MODE) {
    if (c.restore) {
      if (!bootHold) return;  // late restore after timeout: ignore
      controlManual = c.manual;
      bootHold = false;
      Serial.printf("[MODE] restored %s (actuators OFF)\n", c.manual ? "MANUAL" : "AUTO");
      bumpState();
      autoControl();
      return;
    }
    if (bootHold) return sendAck(c, false, "BUSY");
    if (controlManual != c.manual) {
      controlManual = c.manual;
      Serial.printf("[MODE] -> %s\n", c.manual ? "MANUAL" : "AUTO");
      if (c.manual) buzz(PAT(PAT_MODE_MAN)); else buzz(PAT(PAT_MODE_AUTO));
      // AUTO->MANUAL: outputs kept (manual starts from confirmed state).
      // MANUAL->AUTO: AUTO immediately re-evaluates from current outputs;
      // anything still queued is rejected below with MODE_AUTO.
      bumpState();
      if (!controlManual) { enforceSafety(); autoControl(); }
    }
    return sendAck(c, true, nullptr);
  }

  if (bootHold) return sendAck(c, false, "BUSY");
  if (!controlManual) return sendAck(c, false, "MODE_AUTO");

  bool changed = false;
  if (c.target == TGT_FAN) {
    if (c.on && (c.speed < MIN_FAN_SPEED || c.speed > MAX_FAN_SPEED)) {
      return sendAck(c, false, "INVALID");
    }
    if (c.on && heaterOn) return sendAck(c, false, "INTERLOCK");
    changed = applyFan(c.on, c.speed, "manual");
  } else if (c.target == TGT_HEATER) {
    if (c.on) {
      if (!sensorOk) return sendAck(c, false, "SENSOR_FAULT");
      if (currentTemp >= MAX_SAFE_TEMP) return sendAck(c, false, "OVER_TEMP");
      if (fanOn) return sendAck(c, false, "INTERLOCK");
    }
    changed = applyHeater(c.on, "manual");
  } else {
    return sendAck(c, false, "INVALID");
  }
  if (changed) bumpState();
  sendAck(c, true, nullptr);
}

void processCommands() {
  Command c;
  while (xQueueReceive(cmdQueue, &c, 0) == pdTRUE) handleCommand(c);
}

// ===================================================================
//                         NETWORK  (core 0)
// ===================================================================
bool timeSynced = false;
bool bootSynced = false;
int  bootSyncAttempts = 0;
unsigned long mqttNextAttempt = 0;
unsigned long mqttBackoff = MQTT_BACKOFF_MIN;
unsigned long lastWifiAttempt = 0;
unsigned long lastFbPoll = 0, lastFbState = 0, lastHistory = 0;
bool fbStateDirty = true;
bool fbTelemDirty = true;
unsigned long lastTelemAttempt = 0, lastHistoryAttempt = 0;
uint32_t lastMqttStateSeq = UINT32_MAX, lastMqttTelemSeq = UINT32_MAX;
String lastAckJson = "";

char seenIds[16][40];
int seenNext = 0;

bool wasSeen(const char* id) {
  for (int i = 0; i < 16; i++) if (strcmp(seenIds[i], id) == 0) return true;
  return false;
}
void markSeen(const char* id) {
  strncpy(seenIds[seenNext], id, 39);
  seenIds[seenNext][39] = '\0';
  seenNext = (seenNext + 1) % 16;
}

long long epochMs() {
  struct timeval tv;
  gettimeofday(&tv, nullptr);
  return (long long)tv.tv_sec * 1000LL + tv.tv_usec / 1000;
}
long long deviceTs() { return timeSynced ? epochMs() : 0; }

Snapshot readSnapshot() {
  Snapshot s;
  portENTER_CRITICAL(&snapMux);
  s = snap;
  portEXIT_CRITICAL(&snapMux);
  return s;
}

/** Ack generated on the network side (dedupe/staleness/parse errors). */
void netReject(const char* id, const char* reason) {
  Ack a;
  strncpy(a.id, id, sizeof(a.id));
  a.id[sizeof(a.id) - 1] = '\0';
  a.applied = false;
  strncpy(a.reason, reason, sizeof(a.reason));
  a.reason[sizeof(a.reason) - 1] = '\0';
  a.seq = readSnapshot().seq;
  xQueueSend(ackQueue, &a, 0);
  Serial.printf("[CMD] %s rejected %s (network check)\n", id, reason);
}

void enqueue(Command& c) {
  if (xQueueSend(cmdQueue, &c, 0) != pdTRUE) {
    if (c.wantAck) netReject(c.id, "BUSY");
  }
}

/**
 * Validates an id-bearing JSON command (MQTT …/cmd or RTDB control/{slot})
 * and queues it for the control core. [bootScan] only marks ids as seen.
 */
void acceptJsonCommand(JsonObjectConst o, bool bootScan) {
  const char* id = o["id"] | (const char*)nullptr;
  if (!id || strlen(id) == 0 || strlen(id) > 39) return;  // cannot ack
  if (wasSeen(id)) return;                                // duplicate
  markSeen(id);
  if (bootScan) return;

  if (!timeSynced) return netReject(id, "BUSY");
  if (!o["issuedAt"].is<long long>()) return netReject(id, "INVALID");
  long long issuedAt = o["issuedAt"].as<long long>();
  long long now = epochMs();
  if (issuedAt < now - CMD_MAX_AGE_MS || issuedAt > now + CMD_MAX_FUTURE_MS) {
    // delta > 0: command arrived late; delta < 0: device clock is behind.
    Serial.printf("[CMD] %s clock skew: issuedAt=%lld now=%lld delta=%lld ms\n",
                  id, issuedAt, now, now - issuedAt);
    return netReject(id, "STALE");
  }

  Command c = {};
  strncpy(c.id, id, sizeof(c.id) - 1);
  c.wantAck = true;
  const char* target = o["target"] | "";
  if (strcmp(target, "mode") == 0) {
    const char* m = o["mode"] | "";
    if (strcmp(m, "AUTO") != 0 && strcmp(m, "MANUAL") != 0) return netReject(id, "INVALID");
    c.target = TGT_MODE;
    c.manual = strcmp(m, "MANUAL") == 0;
  } else if (strcmp(target, "fan") == 0 || strcmp(target, "heater") == 0) {
    if (!o["on"].is<bool>()) return netReject(id, "INVALID");
    c.target = strcmp(target, "fan") == 0 ? TGT_FAN : TGT_HEATER;
    c.on = o["on"].as<bool>();
    if (c.target == TGT_FAN && c.on) {
      if (!o["speed"].is<int>()) return netReject(id, "INVALID");
      c.speed = o["speed"].as<int>();
    }
  } else {
    return netReject(id, "INVALID");
  }
  enqueue(c);
}

bool isNumeric(const String& s) {
  if (s.length() == 0 || s.length() > 6) return false;
  for (unsigned i = 0; i < s.length(); i++) if (!isDigit(s[i])) return false;
  return true;
}

/** Legacy plain-text topics, routed through the same validation path. */
void acceptLegacy(const String& sub, String msg) {
  msg.trim();
  msg.toUpperCase();
  if (msg.length() == 0) return;  // our own retained-clear
  Command c = {};
  snprintf(c.id, sizeof(c.id), "legacy-%lu", millis());
  c.wantAck = true;  // logged; nobody listens for legacy acks
  if (sub == "MODE") {
    if (msg != "AUTO" && msg != "MANUAL") return;
    c.target = TGT_MODE; c.manual = msg == "MANUAL";
  } else if (sub == "HEATER") {
    if (msg != "ON" && msg != "OFF") return;
    c.target = TGT_HEATER; c.on = msg == "ON";
  } else if (sub == "FAN_TOGGLE") {
    if (msg != "ON" && msg != "OFF") return;
    c.target = TGT_FAN; c.on = msg == "ON"; c.speed = MIN_FAN_SPEED;
  } else if (sub == "FAN_SPEED") {
    if (!isNumeric(msg)) { Serial.println("[MQTT] legacy FAN_SPEED rejected (not a number)"); return; }
    int v = msg.toInt();
    c.target = TGT_FAN; c.on = v > 0;
    c.speed = v > 0 ? constrain(v, MIN_FAN_SPEED, MAX_FAN_SPEED) : 0;
  } else {
    Serial.printf("[MQTT] unknown legacy control topic %s ignored\n", sub.c_str());
    return;
  }
  enqueue(c);
}

void mqttCallback(char* topic, byte* payload, unsigned int length) {
  String t(topic);
  if (t == T_CMD) {
    if (length == 0) return;  // retained-clear
    StaticJsonDocument<384> doc;
    if (deserializeJson(doc, payload, length) != DeserializationError::Ok ||
        !doc.is<JsonObject>()) {
      Serial.println("[MQTT] malformed command rejected");
      return;
    }
    acceptJsonCommand(doc.as<JsonObjectConst>(), false);
    return;
  }
  String prefix = String(TOPIC_PREFIX) + "/control/";
  if (t.startsWith(prefix)) {
    String msg;
    msg.reserve(length);
    for (unsigned i = 0; i < length && i < 16; i++) msg += (char)payload[i];
    acceptLegacy(t.substring(prefix.length()), msg);
  }
}

void ensureWifi() {
  static bool wasConnected = false;
  if (WiFi.status() == WL_CONNECTED) {
    if (!wasConnected) { wasConnected = true; Serial.printf("[NET] WiFi connected %s\n", WiFi.localIP().toString().c_str()); }
    return;
  }
  if (wasConnected) { wasConnected = false; Serial.println("[NET] WiFi lost"); }
  if (lastWifiAttempt != 0 && millis() - lastWifiAttempt < 15000) return;
  lastWifiAttempt = millis();
  Serial.println("[NET] WiFi connecting...");
  WiFi.disconnect();
  WiFi.begin(WIFI_SSID, WIFI_PASSWORD, 6);
}

void ensureTime() {
  if (timeSynced) return;
  static bool started = false;
  if (!started) {
    // Re-sync every 15 s (SNTP minimum) instead of the 1 h default: under
    // Wokwi the clock advances in simulated time, which runs slower than
    // real time, so it drifts behind and fresh commands fail the STALE check.
    sntp_set_sync_interval(15000);
    configTime(0, 0, "pool.ntp.org", "time.google.com");
    started = true;
  }
  if (time(nullptr) > 1700000000) {
    timeSynced = true;
    Serial.println("[NET] NTP time synced");
    stateDirty = true;
  }
}

void ensureMqtt() {
  if (mqttClient.connected()) return;
  if (millis() < mqttNextAttempt) return;
  // Unique id: Wokwi MACs are identical across users of the public broker.
  String clientId = "ouk-esp32-01-" + String((uint32_t)esp_random(), HEX);
  Serial.printf("[MQTT] connecting as %s...\n", clientId.c_str());
  if (mqttClient.connect(clientId.c_str(), T_STATUS.c_str(), 1, true, "offline")) {
    Serial.println("[MQTT] connected");
    mqttBackoff = MQTT_BACKOFF_MIN;
    mqttClient.publish(T_STATUS.c_str(), "online", true);
    // Clear any retained command so it can never be replayed to us.
    const char* legacy[] = {"MODE", "HEATER", "FAN_TOGGLE", "FAN_SPEED"};
    mqttClient.publish(T_CMD.c_str(), "", true);
    for (auto s : legacy) {
      mqttClient.publish((String(TOPIC_PREFIX) + "/control/" + s).c_str(), "", true);
    }
    mqttClient.subscribe(T_CMD.c_str(), 1);
    mqttClient.subscribe(T_LEGACY_CTRL.c_str(), 1);
    lastMqttStateSeq = UINT32_MAX;  // force republish of retained state
    lastMqttTelemSeq = UINT32_MAX;
  } else {
    Serial.printf("[MQTT] failed (state %d), retry in %lus\n", mqttClient.state(), mqttBackoff / 1000);
    mqttNextAttempt = millis() + mqttBackoff + (esp_random() % 500);
    mqttBackoff = min(mqttBackoff * 2, MQTT_BACKOFF_MAX);
  }
}

void buildStateJson(const Snapshot& s, JsonDocument& doc) {
  doc["bootId"] = bootId;
  doc["seq"] = s.seq;
  doc["ts"] = deviceTs();
  doc["mode"] = s.manual ? "MANUAL" : "AUTO";
  JsonObject fan = doc["fan"].to<JsonObject>();
  fan["on"] = s.fanOn;
  fan["speed"] = s.fanSpeed;
  JsonObject heater = doc["heater"].to<JsonObject>();
  heater["on"] = s.heaterOn;
  doc["sensorOk"] = s.sensorOk;
  doc["status"] = s.status;
}

void buildTelemetryJson(const Snapshot& s, JsonDocument& doc) {
  doc["bootId"] = bootId;
  doc["seq"] = s.telemSeq;
  doc["ts"] = deviceTs();
  doc["sensorOk"] = s.sensorOk;
  doc["status"] = s.status;
  if (s.sensorOk) {
    doc["temperature"] = roundf(s.temp * 100) / 100.0;
    doc["humidity"] = roundf(s.hum * 10) / 10.0;
  }
}

/** Single reused TLS connection for all Firebase REST calls. */
int fbRequest(const char* method, const char* path, const String& body, String* response) {
  String url = String(FIREBASE_DB_URL) + DEVICE_PATH + path + ".json";
  if (!fbHttp.begin(fbNet, url)) return -1;
  fbHttp.addHeader("Content-Type", "application/json");
  int code = fbHttp.sendRequest(method, body);
  if (code > 0 && response) *response = fbHttp.getString();
  if (code <= 0) Serial.printf("[FB] %s %s failed: %s\n", method, path, fbHttp.errorToString(code).c_str());
  fbHttp.end();
  return code;
}

/** Restore persisted mode + mark existing RTDB command ids as already seen. */
void bootSync() {
  if (bootSynced) return;
  bootSyncAttempts++;
  String resp;
  bool ok = true;

  bool restoreManual = false;
  if (fbRequest("GET", "/state", "", &resp) == 200) {
    StaticJsonDocument<768> doc;
    if (deserializeJson(doc, resp) == DeserializationError::Ok) {
      const char* m = doc["mode"] | "AUTO";
      restoreManual = strcmp(m, "MANUAL") == 0;
    }
  } else ok = false;

  if (fbRequest("GET", "/control", "", &resp) == 200) {
    StaticJsonDocument<1024> doc;
    if (deserializeJson(doc, resp) == DeserializationError::Ok && doc.is<JsonObject>()) {
      for (JsonPairConst kv : doc.as<JsonObjectConst>()) {
        if (kv.value().is<JsonObjectConst>()) acceptJsonCommand(kv.value().as<JsonObjectConst>(), true);
      }
    }
  } else ok = false;

  if (!ok && bootSyncAttempts < 3) return;  // retry next loop

  bootSynced = true;
  if (bootRestoreQueued) {  // control core already fell back to AUTO
    Serial.println("[BOOT] sync finished after hold timeout; keeping current mode");
    return;
  }
  Command c = {};
  strcpy(c.id, "boot-restore");
  c.target = TGT_MODE;
  c.manual = ok ? restoreManual : false;
  c.restore = true;
  c.wantAck = false;
  xQueueSend(cmdQueue, &c, portMAX_DELAY);
  bootRestoreQueued = true;
  Serial.printf("[BOOT] sync %s, mode %s\n", ok ? "ok" : "failed (defaulting)", c.manual ? "MANUAL" : "AUTO");
}

void pollFirebaseCommands() {
  String resp;
  if (fbRequest("GET", "/control", "", &resp) != 200) return;
  StaticJsonDocument<1024> doc;
  if (deserializeJson(doc, resp) != DeserializationError::Ok || !doc.is<JsonObject>()) return;
  // Only id-bearing object slots are commands; legacy string keys
  // (fanToggle, heater:"ON", …) have no id and are ignored on purpose.
  for (JsonPairConst kv : doc.as<JsonObjectConst>()) {
    if (kv.value().is<JsonObjectConst>()) acceptJsonCommand(kv.value().as<JsonObjectConst>(), false);
  }
}

void ackToJson(const Ack& a, JsonDocument& doc) {
  doc["id"] = a.id;
  doc["status"] = a.applied ? "applied" : "rejected";
  if (a.reason[0]) doc["reason"] = a.reason;
  doc["seq"] = a.seq;
}

void netTask(void*) {
  for (;;) {
    ensureWifi();
    if (WiFi.status() == WL_CONNECTED) {
      ensureTime();
      ensureMqtt();
      if (mqttClient.connected()) mqttClient.loop();
      bootSync();

      // Clear flags BEFORE reading so a concurrent update is never lost.
      bool sChanged = stateDirty;
      bool tChanged = telemDirty;
      stateDirty = false;
      telemDirty = false;
      Snapshot s = readSnapshot();
      if (sChanged) fbStateDirty = true;
      if (tChanged) fbTelemDirty = true;

      // MQTT: state (retained) before acks so the app sees the result first.
      if (mqttClient.connected()) {
        if (s.seq != lastMqttStateSeq || sChanged) {
          StaticJsonDocument<384> doc;
          buildStateJson(s, doc);
          String out; serializeJson(doc, out);
          if (mqttClient.publish(T_STATE.c_str(), out.c_str(), true)) lastMqttStateSeq = s.seq;
        }
        if (s.telemSeq != lastMqttTelemSeq || tChanged) {
          StaticJsonDocument<256> doc;
          buildTelemetryJson(s, doc);
          String out; serializeJson(doc, out);
          if (mqttClient.publish(T_TELEMETRY.c_str(), out.c_str(), true)) {
            lastMqttTelemSeq = s.telemSeq;
            if (s.sensorOk) mqttClient.publish(T_LEGACY_TEMP.c_str(), String(s.temp, 2).c_str());
          }
        }
      }

      Ack a;
      while (xQueueReceive(ackQueue, &a, 0) == pdTRUE) {
        StaticJsonDocument<192> doc;
        ackToJson(a, doc);
        lastAckJson = "";
        serializeJson(doc, lastAckJson);
        if (mqttClient.connected()) mqttClient.publish(T_ACK.c_str(), lastAckJson.c_str());
        fbStateDirty = true;
      }

      unsigned long now = millis();
      if (bootSynced && now - lastFbPoll >= FB_POLL_MS) {
        lastFbPoll = now;
        pollFirebaseCommands();
      }

      if (fbStateDirty || now - lastFbState >= FB_HEARTBEAT_MS) {
        Snapshot fs = readSnapshot();  // must outlive serializeJson: doc keeps a pointer to fs.status
        StaticJsonDocument<768> doc;
        buildStateJson(fs, doc);
        doc["serverTs"][".sv"] = "timestamp";
        if (lastAckJson.length()) {
          StaticJsonDocument<192> ack;
          if (deserializeJson(ack, lastAckJson) == DeserializationError::Ok) {
            doc["lastAck"] = ack.as<JsonObjectConst>();
          }
        }
        String out; serializeJson(doc, out);
        if (fbRequest("PUT", "/state", out, nullptr) == 200) { fbStateDirty = false; lastFbState = now; }
        else lastFbState = now - FB_HEARTBEAT_MS + 3000;  // retry in ~3 s
      }

      if (fbTelemDirty && now - lastTelemAttempt >= 3000) {
        lastTelemAttempt = now;
        Snapshot fs = readSnapshot();  // must outlive serializeJson: doc keeps a pointer to fs.status
        StaticJsonDocument<320> doc;
        buildTelemetryJson(fs, doc);
        doc["serverTs"][".sv"] = "timestamp";
        String out; serializeJson(doc, out);
        if (fbRequest("PUT", "/telemetry", out, nullptr) == 200) fbTelemDirty = false;
      }

      if (s.sensorOk && now - lastHistory >= HISTORY_MS && now - lastHistoryAttempt >= 5000) {
        lastHistoryAttempt = now;
        StaticJsonDocument<160> doc;
        doc["t"] = roundf(s.temp * 100) / 100.0;
        doc["h"] = roundf(s.hum * 10) / 10.0;
        doc["ts"][".sv"] = "timestamp";
        String out; serializeJson(doc, out);
        if (fbRequest("POST", "/history", out, nullptr) == 200) lastHistory = now;
      }
    }
    vTaskDelay(pdMS_TO_TICKS(20));
  }
}

// ===================================================================
void setup() {
  Serial.begin(115200);
  dht.begin();

  pinMode(R_LED, OUTPUT);
  pinMode(G_LED, OUTPUT);
  pinMode(B_LED, OUTPUT);
  setLED(false, false, false);
  pinMode(HEATER_PIN, OUTPUT);
  digitalWrite(HEATER_PIN, LOW);          // safe state: everything OFF
  noTone(BUZZER_PIN);
  buzz(PAT(PAT_BOOT));                    // played by loop() once running
  stepper.setMaxSpeed(MAX_FAN_SPEED);
  stepper.setSpeed(0);

  snprintf(bootId, sizeof(bootId), "%08x", (unsigned)esp_random());
  bootStartMs = millis();
  heaterChangedMs = millis() - HEATER_MIN_DWELL_MS;

  T_CMD         = String(TOPIC_PREFIX) + "/cmd";
  T_ACK         = String(TOPIC_PREFIX) + "/ack";
  T_STATE       = String(TOPIC_PREFIX) + "/state";
  T_TELEMETRY   = String(TOPIC_PREFIX) + "/telemetry";
  T_STATUS      = String(TOPIC_PREFIX) + "/status";
  T_LEGACY_TEMP = String(TOPIC_PREFIX) + "/temperature";
  T_LEGACY_CTRL = String(TOPIC_PREFIX) + "/control/#";
  memset(seenIds, 0, sizeof(seenIds));

  cmdQueue = xQueueCreate(8, sizeof(Command));
  ackQueue = xQueueCreate(8, sizeof(Ack));
  publishSnapshot(true);

  mqttClient.setServer(MQTT_SERVER, MQTT_PORT);
  mqttClient.setCallback(mqttCallback);
  mqttClient.setBufferSize(512);
  mqttClient.setKeepAlive(15);
  mqttClient.setSocketTimeout(5);
  fbNet.setInsecure();                    // simulation only: pin the root CA in production
  fbHttp.setReuse(true);
  fbHttp.setTimeout(5000);
  fbHttp.setConnectTimeout(5000);

  Serial.printf("Temperature Control System Started (boot %s)\n", bootId);
  WiFi.mode(WIFI_STA);
  xTaskCreatePinnedToCore(netTask, "net", 16384, nullptr, 1, nullptr, 0);
}

void loop() {
  stepper.runSpeed();
  processCommands();

  // Never got the persisted mode (no network): fall back to AUTO.
  if (bootHold && !bootRestoreQueued && millis() - bootStartMs > BOOT_HOLD_MAX_MS) {
    Command c = {};
    strcpy(c.id, "boot-timeout");
    c.target = TGT_MODE;
    c.restore = true;
    bootRestoreQueued = true;
    Serial.println("[BOOT] mode restore timed out -> AUTO");
    handleCommand(c);
  }

  if (millis() - lastSensorRead >= SENSOR_INTERVAL) {
    lastSensorRead = millis();
    readSensor();
    enforceSafety();
    if (!controlManual) autoControl();
  }

  if (!sensorOk) {  // fault indication: blinking red + periodic alarm
    bool on = (millis() / 500) % 2;
    setLED(on, false, false);
    if (millis() - lastFaultBeepMs >= FAULT_BEEP_REPEAT_MS) {
      lastFaultBeepMs = millis();
      buzz(PAT(PAT_FAULT));
    }
  }
  buzzerUpdate();
  stepper.runSpeed();
}
