import 'package:equatable/equatable.dart';

/// Link state of a transport (MQTT broker, Firebase RTDB).
enum LinkStatus { connecting, connected, disconnected }

/// Whether the ESP32 itself is reachable. Distinct from an actuator being OFF.
enum DeviceAvailability { unknown, online, offline }

class ConnectionSnapshot extends Equatable {
  const ConnectionSnapshot({
    this.mqtt = LinkStatus.connecting,
    this.firebase = LinkStatus.connecting,
    this.device = DeviceAvailability.unknown,
  });

  final LinkStatus mqtt;
  final LinkStatus firebase;
  final DeviceAvailability device;

  bool get anyTransportUp =>
      mqtt == LinkStatus.connected || firebase == LinkStatus.connected;

  ConnectionSnapshot copyWith({
    LinkStatus? mqtt,
    LinkStatus? firebase,
    DeviceAvailability? device,
  }) => ConnectionSnapshot(
    mqtt: mqtt ?? this.mqtt,
    firebase: firebase ?? this.firebase,
    device: device ?? this.device,
  );

  @override
  List<Object?> get props => [mqtt, firebase, device];
}
