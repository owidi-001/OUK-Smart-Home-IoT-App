import 'package:equatable/equatable.dart';

import 'json_utils.dart';
import 'sensor_data.dart' show isNewer;
import 'system_mode.dart';

/// Physical actuator state as CONFIRMED by the ESP32.
class ActuatorState extends Equatable {
  const ActuatorState({required this.on, this.speed = 0});

  static const off = ActuatorState(on: false);

  final bool on;

  /// Fan only: steps/second (0 when off).
  final int speed;

  @override
  List<Object?> get props => [on, speed];
}

/// The ESP32's authoritative view of mode + actuators.
///
/// Wire format (MQTT `…/state`, retained; Firebase `state`):
/// `{bootId, seq, ts, mode, fan:{on,speed}, heater:{on}, sensorOk, status,
///   lastAck?:{…}}`
class DeviceState extends Equatable {
  const DeviceState({
    required this.bootId,
    required this.seq,
    required this.mode,
    required this.fan,
    required this.heater,
    required this.sensorOk,
    required this.status,
    this.ts = 0,
  });

  final String bootId;
  final int seq;
  final int ts;
  final SystemMode mode;
  final ActuatorState fan;
  final ActuatorState heater;
  final bool sensorOk;
  final String status;

  static DeviceState? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final bootId = asNonEmptyString(json['bootId']);
    final seq = asInt(json['seq']);
    final mode = SystemMode.tryParse(json['mode']);
    final fanJson = asJsonMap(json['fan']);
    final heaterJson = asJsonMap(json['heater']);
    if (bootId == null || seq == null || mode == null) return null;
    if (fanJson == null || heaterJson == null) return null;

    final fanOn = asBool(fanJson['on']);
    final fanSpeed = asInt(fanJson['speed']);
    final heaterOn = asBool(heaterJson['on']);
    if (fanOn == null || fanSpeed == null || heaterOn == null) return null;
    if (fanSpeed < 0) return null;

    return DeviceState(
      bootId: bootId,
      seq: seq,
      ts: asInt(json['ts']) ?? 0,
      mode: mode,
      fan: ActuatorState(on: fanOn, speed: fanOn ? fanSpeed : 0),
      heater: ActuatorState(on: heaterOn),
      sensorOk: asBool(json['sensorOk']) ?? false,
      status: asNonEmptyString(json['status'])?.toUpperCase() ?? '---',
    );
  }

  bool supersedes(DeviceState? previous) => isNewer(
    previous == null ? null : (previous.bootId, previous.seq, previous.ts),
    (bootId, seq, ts),
  );

  @override
  List<Object?> get props => [
    bootId,
    seq,
    ts,
    mode,
    fan,
    heater,
    sensorOk,
    status,
  ];
}
