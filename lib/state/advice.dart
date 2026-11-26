import 'package:equatable/equatable.dart';

import '../data/models/device_state.dart';
import '../data/models/system_mode.dart';

/// What the one-tap fix of a [ManualAdvice] does.
enum AdviceKind {
  /// Fan running while COLD: fan OFF, then (once confirmed) heater ON.
  switchToHeater,

  /// Fan running while NORMAL: fan OFF.
  fanOff,

  /// Heater running while HOT or NORMAL: heater OFF.
  heaterOff,
}

/// A suggestion shown in MANUAL mode when an actuator works against the
/// current temperature. Purely advisory: the ESP32 does not act on it.
class ManualAdvice extends Equatable {
  const ManualAdvice(this.kind, this.message, this.actionLabel);

  final AdviceKind kind;
  final String message;
  final String actionLabel;

  @override
  List<Object?> get props => [kind, message, actionLabel];
}

/// Returns advice for confirmed [device] state, or null when there is
/// nothing to suggest (not MANUAL, offline, sensor fault, a command in
/// flight, or the actuators already suit the temperature).
///
/// Uses the device's own `status` (COLD/NORMAL/HOT), which applies the same
/// hysteresis as the actuators, so the advice does not flicker at a boundary.
ManualAdvice? manualAdviceFor(
  DeviceState? device, {
  required bool online,
  required bool commandPending,
}) {
  if (device == null || !online || commandPending) return null;
  if (device.mode != SystemMode.manual || !device.sensorOk) return null;

  final status = device.status;
  if (device.fan.on) {
    if (status == 'COLD') {
      return const ManualAdvice(
        AdviceKind.switchToHeater,
        "It's cold and the fan is running. Turn the fan off and the heater on.",
        'Switch to heater',
      );
    }
    if (status == 'NORMAL') {
      return const ManualAdvice(
        AdviceKind.fanOff,
        'Temperature is normal. The fan can be turned off.',
        'Turn fan off',
      );
    }
  }
  if (device.heater.on) {
    if (status == 'HOT') {
      return const ManualAdvice(
        AdviceKind.heaterOff,
        "It's hot and the heater is still on. Turn the heater off.",
        'Turn heater off',
      );
    }
    if (status == 'NORMAL') {
      return const ManualAdvice(
        AdviceKind.heaterOff,
        'Temperature is normal. The heater can be turned off.',
        'Turn heater off',
      );
    }
  }
  return null;
}
