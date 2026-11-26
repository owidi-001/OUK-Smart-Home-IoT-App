import 'package:equatable/equatable.dart';

import '../../data/models/connection_status.dart';
import '../../data/models/device_command.dart';
import '../../data/models/device_state.dart';
import '../../data/models/sensor_data.dart';
import '../../data/models/system_mode.dart';
import '../advice.dart';

/// A command sent but not yet confirmed by the device.
class PendingCommand extends Equatable {
  const PendingCommand({
    required this.command,
    required this.sentAt,
    this.ackedSeq,
  });

  final DeviceCommand command;
  final DateTime sentAt;

  /// Set once the device acked "applied"; the command stays pending until a
  /// state with `seq >= ackedSeq` arrives so the UI never flips back briefly.
  final int? ackedSeq;

  PendingCommand acked(int? seq) =>
      PendingCommand(command: command, sentAt: sentAt, ackedSeq: seq ?? -1);

  @override
  List<Object?> get props => [command, sentAt, ackedSeq];
}

/// One-shot message for the UI (snackbar). [id] increases so identical
/// messages are still delivered.
class UiNotice extends Equatable {
  const UiNotice(this.id, this.message);
  final int id;
  final String message;
  @override
  List<Object?> get props => [id, message];
}

class SmartHomeState extends Equatable {
  const SmartHomeState({
    this.device,
    this.sensor,
    this.pending = const {},
    this.connection = const ConnectionSnapshot(),
    this.lastSyncAt,
    this.notice,
    this.loadTimedOut = false,
    this.dismissedAdvice,
  });

  /// Last CONFIRMED device state (null until the first one arrives).
  final DeviceState? device;
  final SensorData? sensor;
  final Map<CommandTarget, PendingCommand> pending;
  final ConnectionSnapshot connection;
  final DateTime? lastSyncAt;
  final UiNotice? notice;
  final bool loadTimedOut;

  /// Advice the user dismissed; hidden until the advice changes.
  final ManualAdvice? dismissedAdvice;

  bool get isLoading => device == null && !loadTimedOut;
  bool get isOnline => connection.device == DeviceAvailability.online;

  SystemMode? get mode => device?.mode;
  bool get isManual => mode == SystemMode.manual;

  // Confirmed vs requested actuator state.
  ActuatorState get fanConfirmed => device?.fan ?? ActuatorState.off;
  ActuatorState get heaterConfirmed => device?.heater ?? ActuatorState.off;
  bool? get fanRequestedOn => pending[CommandTarget.fan]?.command.on;
  int? get fanRequestedSpeed => pending[CommandTarget.fan]?.command.speed;
  bool? get heaterRequestedOn => pending[CommandTarget.heater]?.command.on;
  SystemMode? get modeRequested => pending[CommandTarget.mode]?.command.mode;

  bool isPending(CommandTarget t) => pending.containsKey(t);

  /// Manual actuator controls are usable only when the device is confirmed
  /// MANUAL, reachable, and no mode change is in flight.
  bool get manualControlsEnabled =>
      isManual && isOnline && !isPending(CommandTarget.mode);

  bool canControl(CommandTarget t) => manualControlsEnabled && !isPending(t);

  /// Current manual-mode advice, ignoring dismissal.
  ManualAdvice? get rawAdvice => manualAdviceFor(
    device,
    online: isOnline,
    commandPending: pending.isNotEmpty,
  );

  /// Advice to show (null when none or dismissed by the user).
  ManualAdvice? get advice {
    final a = rawAdvice;
    return a == dismissedAdvice ? null : a;
  }

  SmartHomeState copyWith({
    DeviceState? device,
    SensorData? sensor,
    Map<CommandTarget, PendingCommand>? pending,
    ConnectionSnapshot? connection,
    DateTime? lastSyncAt,
    UiNotice? notice,
    bool? loadTimedOut,
    ManualAdvice? dismissedAdvice,
    bool clearDismissedAdvice = false,
  }) => SmartHomeState(
    device: device ?? this.device,
    sensor: sensor ?? this.sensor,
    pending: pending ?? this.pending,
    connection: connection ?? this.connection,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    notice: notice ?? this.notice,
    loadTimedOut: loadTimedOut ?? this.loadTimedOut,
    dismissedAdvice: clearDismissedAdvice
        ? null
        : dismissedAdvice ?? this.dismissedAdvice,
  );

  @override
  List<Object?> get props => [
    device,
    sensor,
    pending,
    connection,
    lastSyncAt,
    notice,
    loadTimedOut,
    dismissedAdvice,
  ];
}
