# OUK Smart Home: ESP32 climate control and Flutter app

An ESP32 (simulated in [Wokwi](https://wokwi.com/projects/480234800698594305)) reads a DHT22 sensor and drives a **fan** (a stepper motor) and a **heater** (GPIO 21). The Flutter app shows live readings, switches between AUTO and MANUAL, sends manual commands, and charts the history.

## Architecture

```
            ┌──────────── MQTT (broker.hivemq.com) ────────────┐
 Flutter    │  …/cmd  ───────────────────────────────────────► │   ESP32
 app        │  ◄─── …/state (retained) …/telemetry …/ack        │   netTask (core 0)
 (Cubit)    │  ◄─── …/status  online/offline (LWT, retained)    │     │ queues / snapshot
            └──────────────────────────────────────────────────┘     ▼
            ┌──────────── Firebase RTDB devices/esp32-01 ───────┐   loop() (core 1)
            │  control/{mode,fan,heater}  ─────── polled 2 s ──►│   control + safety
            │  ◄─── state (+lastAck, heartbeat 15 s) telemetry  │   stepper / heater / LEDs
            │  ◄─── history/{pushId} {t,h,ts} every 60 s        │
            └──────────────────────────────────────────────────┘
```

### Source of truth

| Concern | Owner | Notes |
|---|---|---|
| Physical actuator state and mode | **ESP32** | Published as `state`. The app shows only confirmed state. |
| User intent (commands) | App | Not retained. Each command carries an `id` and an `issuedAt`. |
| Sensor readings | ESP32 | `telemetry` is written on change (≥0.1 °C / ≥0.5 %RH). |
| History | ESP32 → RTDB | Appended once a minute while the sensor is healthy. |

- The app **sends every command over both channels**: MQTT is the fast path and RTDB is the durable one. The ESP32 drops duplicates by `id`.
- Incoming state, telemetry and acks from both channels are merged in `SmartHomeRepositoryImpl`. A message is accepted only if it is newer than the last one, judged by `bootId` and `seq`, falling back to the device timestamp `ts` across reboots. This removes duplicate, out-of-order and stale messages, so the two channels never compete.

### Payloads

```jsonc
// command   (MQTT …/cmd, RTDB control/{target})
{"id":"a1f3-7-lx9k2","target":"fan","on":true,"speed":300,"issuedAt":1764000000000}
{"id":"…","target":"mode","mode":"MANUAL","issuedAt":…}
// ack       (MQTT …/ack, RTDB state/lastAck)
{"id":"a1f3-7-lx9k2","status":"rejected","reason":"INTERLOCK","seq":42}
// state     (MQTT …/state retained, RTDB state)
{"bootId":"9c1e22aa","seq":42,"ts":1764000000123,"mode":"MANUAL",
 "fan":{"on":true,"speed":300},"heater":{"on":false},"sensorOk":true,"status":"HOT"}
// telemetry (MQTT …/telemetry retained, RTDB telemetry)
{"bootId":"9c1e22aa","seq":17,"ts":…,"temperature":26.4,"humidity":48.5,"sensorOk":true,"status":"HOT"}
```

Rejection reasons:
- `MODE_AUTO`: the device is in AUTO mode.
- `INTERLOCK`: the fan and heater cannot both be on.
- `SENSOR_FAULT`: the heater is locked out because the sensor has failed.
- `OVER_TEMP`: the heater is locked out at 35 °C or above.
- `STALE`: the command was issued more than 30 s ago.
- `INVALID`: the command is malformed.
- `BUSY`: the device is still booting or NTP hasn't synced.

The legacy plain-text topics `…/control/{MODE,HEATER,FAN_TOGGLE,FAN_SPEED}` and `…/temperature` still work. The legacy commands go through the same validation. Manual LED commands were removed because the LEDs now only show status.

### Operating modes

- **AUTO** (thresholds unchanged at 24 °C ± 1 °C, with a 0.5 °C hysteresis band):
  - The heater turns ON below 23.0 °C and OFF at 23.5 °C.
  - The fan turns ON above 25.0 °C and OFF at 24.5 °C. Its speed is `(T − 25) × 75`, clamped to 150..1000 steps/s, and changes smaller than 25 steps/s are ignored.
  - The heater stays in each state for at least 10 s.
  - The fan and heater are never both ON.
- **MANUAL**: AUTO decisions are suspended. The fan and heater can each be switched by the user, but they remain **mutually exclusive**, and the safety rules below still apply.
  - **Advice:** the app and the Node-RED dashboard suggest a fix (with a one-tap button) when an actuator works against the device's `status`:

    | Situation | Suggestion |
    |---|---|
    | Fan ON while COLD | Switch to heater: fan OFF, then heater ON once the device confirms the fan is off |
    | Fan ON while NORMAL | Turn the fan off |
    | Heater ON while HOT or NORMAL | Turn the heater off |

    Advice is hidden while a command is pending, the device is offline, or the sensor has a fault. A dismissed suggestion stays hidden until the situation changes. The rules live in `lib/state/advice.dart` and in the `ADVICE` snippet in `node-red/build_flows.py`, and the two must be kept in sync.
- **AUTO → MANUAL:** the outputs stay as they are, so manual control starts from the confirmed state.
- **MANUAL → AUTO:** the controller re-evaluates immediately, and any queued manual commands are rejected with `MODE_AUTO`.
- **Reboot:**
  - The actuators start OFF.
  - The mode is restored from RTDB `state/mode`, falling back to AUTO after 20 s if the network isn't reachable.
  - Command IDs already sitting in RTDB `control/` are marked as seen and are never applied.
  - Retained messages on the command topics are cleared.

### Safety (enforced on the ESP32, independently of the app)

- A reading is invalid if it is NaN, the temperature is outside −40..80 °C, or the humidity is outside 0..100 %. After 3 invalid reads in a row, or 10 s without a valid read, the device enters `SENSOR_FAULT`:
  - The heater is forced OFF, and the fan too in AUTO.
  - Heater-ON commands are rejected.
  - The red LED blinks.
- At 35 °C or above, the heater is forced OFF in every mode.
- **These are software safeguards only.** A real heater still needs a thermal fuse or bimetal cutoff, correctly rated relays or SSRs, and a hardware interlock between the fan and heater supplies.

## Flutter app structure

```
lib/
  config/device_config.dart        topics, ids, firmware limits
  data/models/                     typed, defensively-parsed payloads
  data/services/                   mqtt_service (backoff 1→30 s, resubscribe), firebase_service
  data/repositories/               smart_home_repository(_impl) merge+dedupe+availability, history_repository
  state/cubit/                     SmartHomeCubit (commands, pending, timeouts), HistoryCubit
  pages/                           home_page (original UI, wired to the cubit), history_page
  widgets/                         component_card, fan_speed_control, temperature_gauge, history_line_chart
```

- **Command lifecycle:** the app checks the command locally (mode, online, interlock). It is then marked *pending* and sent. It is confirmed by an `applied` ack plus a state update with `seq ≥ ack.seq`. It is rolled back on a rejection, on a send failure, or after **8 s without confirmation**. The toggles always show the *confirmed* state, and only one command per target can be in flight.
- **Device availability** combines three signals:
  - the MQTT LWT status topic,
  - the RTDB heartbeat (`state.serverTs`, judged against Firebase's server clock offset),
  - live (non-retained) MQTT traffic.

  "Offline" is shown separately from an actuator being OFF.

## Setup

1. **Wokwi:** paste `sketch.ino` into the project. The required libraries are unchanged: PubSubClient, DHT sensor library, AccelStepper and ArduinoJson. The sketch works with ArduinoJson v6 and v7.
2. **Firebase RTDB:** add an index so history queries are filtered on the server:
   ```json
   { "rules": { "devices": { "$id": { "history": { ".indexOn": ["ts"] } } } } }
   ```
   Merge this into your existing rules. Without it the SDK downloads the whole `history` node and filters on the device.
3. **App:** run `flutter pub get`, then `flutter run`. It targets Android and iOS (`firebase_options.dart`). Web is not supported because the MQTT client uses TCP.
4. **One-time data change:** the old `control` keys (`fanToggle`, `fanSpeed`, `redLed`, plain-string `mode` and `heater`) are ignored by the new firmware. You can delete them from the console.

History is recorded only while the simulation is running, and gaps are shown as breaks in the chart.

## Production hardening (required before real deployment)

- Replace the public broker with an authenticated TLS broker: port 8883, a username and password or client certificates, and **per-device topic ACLs**. Today anyone can publish to `ouk/lab/esp32-01/cmd`.
- Lock down Firebase: authenticate the device (a custom token or a service-account-backed function) and the app users. Use rules so that only the device writes `state`, `telemetry` and `history`, and only authorised users write `control`.
- Pin the Firebase root CA on the ESP32 instead of using `setInsecure()`.
- Add a retention policy for `history`, such as a scheduled function that deletes records older than N days.

## Testing

- `flutter analyze` and `flutter test` cover the models, repository merge and dedupe, the Cubit command lifecycle, history processing and widget flows.
- The firmware logic was tested on the host with a stub harness that includes `sketch.ino` unchanged. It covers hysteresis, interlock, safety cutoffs, mode transitions, dedupe and stale or malformed commands.
- Wokwi run checklist, with the serial lines to look for:

| Scenario | Expected serial output |
|---|---|
| Boot | `[BOOT] sync ok, mode …` → `[MODE] restored … (actuators OFF)` |
| DHT slider to 22 °C (AUTO) | `[ACT] Heater ON (auto)`; at 23.5 °C `Heater OFF` |
| DHT slider to 26 °C | `[ACT] Fan ON 150 steps/s (auto)`; at 24.5 °C `Fan OFF` |
| App → MAN, fan ON | `[MODE] -> MANUAL`, `[ACT] Fan ON … (manual)`, `[CMD] … applied` |
| Heater ON while fan ON | `[CMD] … rejected INTERLOCK` (app shows the reason) |
| Slider to 36 °C with heater ON | `[ACT] Heater OFF (safety: over-temperature)` |
| Stop the sim | App shows the device as offline within ~45 s (LWT is usually faster) |
| Restart the sim | No old command re-applied; mode restored; actuators start OFF |
