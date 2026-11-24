import 'package:equatable/equatable.dart';

import 'json_utils.dart';
import 'system_mode.dart';

enum CommandTarget {
  mode,
  fan,
  heater;

  String get wire => name;
}

/// A single user intent sent to the ESP32. Commands are never retained and
/// carry a unique [id] (deduplicated by the device) and an [issuedAt] epoch
/// (ms, server-corrected) so the device can reject stale replays.
class DeviceCommand extends Equatable {
  const DeviceCommand._({
    required this.id,
    required this.target,
    required this.issuedAt,
    this.mode,
    this.on,
    this.speed,
  });

  factory DeviceCommand.setMode({
    required String id,
    required SystemMode mode,
    required int issuedAt,
  }) => DeviceCommand._(
    id: id,
    target: CommandTarget.mode,
    mode: mode,
    issuedAt: issuedAt,
  );

  factory DeviceCommand.setFan({
    required String id,
    required bool on,
    required int speed,
    required int issuedAt,
  }) => DeviceCommand._(
    id: id,
    target: CommandTarget.fan,
    on: on,
    speed: on ? speed : 0,
    issuedAt: issuedAt,
  );

  factory DeviceCommand.setHeater({
    required String id,
    required bool on,
    required int issuedAt,
  }) => DeviceCommand._(
    id: id,
    target: CommandTarget.heater,
    on: on,
    issuedAt: issuedAt,
  );

  final String id;
  final CommandTarget target;
  final int issuedAt;
  final SystemMode? mode;
  final bool? on;
  final int? speed;

  DeviceCommand withIssuedAt(int value) => DeviceCommand._(
    id: id,
    target: target,
    issuedAt: value,
    mode: mode,
    on: on,
    speed: speed,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'target': target.wire,
    'issuedAt': issuedAt,
    if (mode != null) 'mode': mode!.wire,
    if (on != null) 'on': on,
    if (speed != null) 'speed': speed,
  };

  @override
  List<Object?> get props => [id, target, issuedAt, mode, on, speed];
}

/// Device response to a command. Wire: `{id, status:"applied"|"rejected",
/// reason?, seq}` where `seq` is the state sequence that reflects the result.
class CommandAck extends Equatable {
  const CommandAck({
    required this.id,
    required this.applied,
    this.reason,
    this.stateSeq,
  });

  final String id;
  final bool applied;
  final String? reason;
  final int? stateSeq;

  static CommandAck? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final id = asNonEmptyString(json['id']);
    final status = asNonEmptyString(json['status'])?.toLowerCase();
    if (id == null || (status != 'applied' && status != 'rejected')) {
      return null;
    }
    return CommandAck(
      id: id,
      applied: status == 'applied',
      reason: asNonEmptyString(json['reason']),
      stateSeq: asInt(json['seq']),
    );
  }

  /// Human readable explanation for firmware rejection codes.
  String get reasonText => switch (reason) {
    'MODE_AUTO' => 'Device is in AUTO mode',
    'INTERLOCK' => 'Fan and heater cannot run at the same time',
    'SENSOR_FAULT' => 'Heater locked out: temperature sensor fault',
    'OVER_TEMP' => 'Heater locked out: over-temperature protection',
    'STALE' => 'Command expired before reaching the device',
    'INVALID' => 'Device rejected an invalid command',
    'BUSY' => 'Device busy, try again',
    _ => reason ?? 'Rejected by device',
  };

  @override
  List<Object?> get props => [id, applied, reason, stateSeq];
}
