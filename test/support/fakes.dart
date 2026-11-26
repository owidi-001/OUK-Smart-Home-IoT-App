import 'dart:async';

import 'package:smart_home/data/models/connection_status.dart';
import 'package:smart_home/data/models/device_command.dart';
import 'package:smart_home/data/models/device_state.dart';
import 'package:smart_home/data/models/history_point.dart';
import 'package:smart_home/data/models/sensor_data.dart';
import 'package:smart_home/data/models/system_mode.dart';
import 'package:smart_home/data/repositories/history_repository.dart';
import 'package:smart_home/data/repositories/smart_home_repository.dart';

/// In-memory repository driven by the test.
class FakeSmartHomeRepository implements SmartHomeRepository {
  final states = StreamController<DeviceState>.broadcast(sync: true);
  final telemetryCtrl = StreamController<SensorData>.broadcast(sync: true);
  final ackCtrl = StreamController<CommandAck>.broadcast(sync: true);
  final connCtrl = StreamController<ConnectionSnapshot>.broadcast(sync: true);
  final sent = <DeviceCommand>[];
  Object? sendError;
  ConnectionSnapshot conn = online;

  static const online = ConnectionSnapshot(
    mqtt: LinkStatus.connected,
    firebase: LinkStatus.connected,
    device: DeviceAvailability.online,
  );

  @override
  Stream<DeviceState> get deviceStates => states.stream;
  @override
  Stream<SensorData> get telemetry => telemetryCtrl.stream;
  @override
  Stream<CommandAck> get acks => ackCtrl.stream;
  @override
  Stream<ConnectionSnapshot> get connection => connCtrl.stream;
  @override
  ConnectionSnapshot get currentConnection => conn;
  @override
  int nowMs() => 1700000000000;
  @override
  Future<void> start() async {}

  @override
  Future<void> sendCommand(DeviceCommand command) async {
    if (sendError != null) throw sendError!;
    sent.add(command);
  }

  void setConnection(ConnectionSnapshot c) {
    conn = c;
    connCtrl.add(c);
  }

  @override
  Future<void> dispose() async {}
}

DeviceState deviceState({
  String bootId = 'boot1',
  required int seq,
  SystemMode mode = SystemMode.manual,
  bool fanOn = false,
  int fanSpeed = 0,
  bool heaterOn = false,
  bool sensorOk = true,
  String status = 'NORMAL',
}) => DeviceState(
  bootId: bootId,
  seq: seq,
  mode: mode,
  fan: ActuatorState(on: fanOn, speed: fanOn ? fanSpeed : 0),
  heater: ActuatorState(on: heaterOn),
  sensorOk: sensorOk,
  status: status,
);

/// History repository backed by a canned result (or error).
class FakeHistoryRepository implements HistoryRepository {
  FakeHistoryRepository({this.result = const [], this.error});
  List<HistoryPoint> result;
  Object? error;
  final requestedFrom = <DateTime>[];

  @override
  int get maxRecords => 2000;

  @override
  Future<List<HistoryPoint>> fetch({required DateTime from}) async {
    requestedFrom.add(from);
    if (error != null) throw error!;
    return result;
  }
}
