/// Static addressing for one ESP32 node. These values MUST match `sketch.ino`.
///
/// SECURITY: `broker.hivemq.com` is a public, unauthenticated broker and the
/// topic namespace below is guessable. That is acceptable for the Wokwi
/// simulation only. See README "Production hardening" before deploying.
class DeviceConfig {
  const DeviceConfig({
    this.deviceId = 'esp32-01',
    this.mqttHost = 'broker.hivemq.com',
    this.mqttPort = 1883,
    this.topicPrefix = 'ouk/lab/esp32-01',
  });

  final String deviceId;
  final String mqttHost;
  final int mqttPort;
  final String topicPrefix;

  /// Firebase RTDB root of this device.
  String get firebaseRoot => 'devices/$deviceId';

  // ---- MQTT topics (see README "Communication contract") ----
  /// App -> ESP32 commands. QoS1, never retained.
  String get cmdTopic => '$topicPrefix/cmd';

  /// ESP32 -> App command acknowledgements. Not retained.
  String get ackTopic => '$topicPrefix/ack';

  /// ESP32 -> App confirmed actuator/mode state. Retained.
  String get stateTopic => '$topicPrefix/state';

  /// ESP32 -> App sensor telemetry JSON. Retained.
  String get telemetryTopic => '$topicPrefix/telemetry';

  /// ESP32 availability: "online" / "offline" (LWT). Retained.
  String get statusTopic => '$topicPrefix/status';

  // ---- Firmware limits mirrored for instant UI feedback. The ESP32 is the
  // authority and enforces these independently. ----
  static const int minFanSpeed = 150;
  static const int maxFanSpeed = 1000;
}
