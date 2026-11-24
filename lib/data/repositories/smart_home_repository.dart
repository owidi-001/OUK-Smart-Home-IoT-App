import '../models/connection_status.dart';
import '../models/device_command.dart';
import '../models/device_state.dart';
import '../models/sensor_data.dart';

/// Thrown when a command could not be handed to ANY transport.
class CommandSendException implements Exception {
  const CommandSendException(this.message);
  final String message;
  @override
  String toString() => 'CommandSendException: $message';
}

/// Single, deduplicated view of the device for the rest of the app.
///
/// Implementations merge MQTT and Firebase so neither becomes a competing
/// source of truth: every stream here only emits data that supersedes what
/// was emitted before (ordered by the device's `bootId`/`seq`).
abstract class SmartHomeRepository {
  /// Confirmed device state (mode + actuators). Never contains requested
  /// values.
  Stream<DeviceState> get deviceStates;

  /// Latest sensor reading.
  Stream<SensorData> get telemetry;

  /// Command acknowledgements, each id emitted at most once.
  Stream<CommandAck> get acks;

  /// Transport + device availability.
  Stream<ConnectionSnapshot> get connection;
  ConnectionSnapshot get currentConnection;

  /// Server-corrected epoch ms; use for command timestamps.
  int nowMs();

  Future<void> start();

  /// Delivers [command] over every available transport (the device dedupes by
  /// id). Throws [CommandSendException] if no transport accepted it.
  Future<void> sendCommand(DeviceCommand command);

  Future<void> dispose();
}
