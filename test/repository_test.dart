import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:smart_home/config/device_config.dart';
import 'package:smart_home/data/models/connection_status.dart';
import 'package:smart_home/data/models/device_command.dart';
import 'package:smart_home/data/models/device_state.dart';
import 'package:smart_home/data/repositories/smart_home_repository.dart';
import 'package:smart_home/data/repositories/smart_home_repository_impl.dart';
import 'package:smart_home/data/services/firebase_service.dart';
import 'package:smart_home/data/services/mqtt_service.dart';

class MockMqtt extends Mock implements MqttService {}

class MockFirebase extends Mock implements FirebaseService {}

void main() {
  const config = DeviceConfig();
  late MockMqtt mqtt;
  late MockFirebase firebase;
  late StreamController<MqttInbound> mqttMsgs;
  late StreamController<LinkStatus> mqttStatus;
  late StreamController<bool> fbConnected;
  late StreamController<Map<String, dynamic>?> fbState;
  late StreamController<Map<String, dynamic>?> fbTelemetry;
  late SmartHomeRepositoryImpl repo;
  var mqttLink = LinkStatus.connected;
  var now = DateTime.fromMillisecondsSinceEpoch(1700000000000);

  Map<String, dynamic> state(int seq, {String boot = 'b1', bool fan = false}) =>
      {
        'bootId': boot,
        'seq': seq,
        'mode': 'MANUAL',
        'fan': {'on': fan, 'speed': fan ? 300 : 0},
        'heater': {'on': false},
        'sensorOk': true,
        'status': 'NORMAL',
      };

  setUpAll(() {
    registerFallbackValue(
      DeviceCommand.setHeater(id: 'f', on: false, issuedAt: 0),
    );
  });

  setUp(() async {
    mqtt = MockMqtt();
    firebase = MockFirebase();
    mqttMsgs = StreamController.broadcast(sync: true);
    mqttStatus = StreamController.broadcast(sync: true);
    fbConnected = StreamController.broadcast(sync: true);
    fbState = StreamController.broadcast(sync: true);
    fbTelemetry = StreamController.broadcast(sync: true);
    mqttLink = LinkStatus.connected;
    now = DateTime.fromMillisecondsSinceEpoch(1700000000000);

    when(() => mqtt.messages).thenAnswer((_) => mqttMsgs.stream);
    when(() => mqtt.status).thenAnswer((_) => mqttStatus.stream);
    when(() => mqtt.currentStatus).thenAnswer((_) => mqttLink);
    when(() => mqtt.start()).thenReturn(null);
    when(() => mqtt.dispose()).thenAnswer((_) async {});
    when(() => firebase.connectedStream())
        .thenAnswer((_) => fbConnected.stream);
    when(() => firebase.stateStream()).thenAnswer((_) => fbState.stream);
    when(() => firebase.telemetryStream())
        .thenAnswer((_) => fbTelemetry.stream);
    when(() => firebase.serverTimeOffsetStream())
        .thenAnswer((_) => Stream.value(0));

    repo = SmartHomeRepositoryImpl(
      config: config,
      mqtt: mqtt,
      firebase: firebase,
      clock: () => now,
      evaluateEvery: const Duration(hours: 1),
    );
    await repo.start();
  });

  tearDown(() => repo.dispose());

  void mqttIn(String topic, Object payload, {bool retained = false}) =>
      mqttMsgs.add(
        MqttInbound(
          topic,
          payload is String ? payload : jsonEncode(payload),
          retained: retained,
        ),
      );

  group('merge + dedupe', () {
    test('same state from MQTT and Firebase is emitted once', () async {
      final got = <DeviceState>[];
      repo.deviceStates.listen(got.add);
      mqttIn(config.stateTopic, state(1));
      fbState.add(state(1));
      mqttIn(config.stateTopic, state(1)); // duplicate QoS1 delivery
      await pumpEventQueue();
      expect(got.map((s) => s.seq), [1]);
    });

    test('out-of-order (older seq) messages are dropped', () async {
      final got = <int>[];
      repo.deviceStates.listen((s) => got.add(s.seq));
      fbState.add(state(5));
      mqttIn(config.stateTopic, state(4));
      mqttIn(config.stateTopic, state(6));
      await pumpEventQueue();
      expect(got, [5, 6]);
    });

    test('malformed MQTT payloads are ignored', () async {
      final got = <DeviceState>[];
      repo.deviceStates.listen(got.add);
      mqttIn(config.stateTopic, 'not json');
      mqttIn(config.stateTopic, {'seq': 1});
      await pumpEventQueue();
      expect(got, isEmpty);
    });

    test('acks from both channels are deduplicated by id', () async {
      final got = <CommandAck>[];
      repo.acks.listen(got.add);
      final ack = {'id': 'c1', 'status': 'applied', 'seq': 2};
      mqttIn(config.ackTopic, ack);
      fbState.add({...state(2), 'lastAck': ack});
      await pumpEventQueue();
      expect(got, hasLength(1));
    });
  });

  group('device availability', () {
    test('LWT offline while broker connected -> offline', () {
      mqttIn(config.statusTopic, 'offline', retained: true);
      expect(repo.currentConnection.device, DeviceAvailability.offline);
      mqttIn(config.statusTopic, 'online', retained: true);
      expect(repo.currentConnection.device, DeviceAvailability.online);
    });

    test('stale Firebase heartbeat -> offline; fresh -> online', () {
      mqttLink = LinkStatus.disconnected;
      mqttStatus.add(mqttLink);
      fbState.add({
        ...state(1),
        'serverTs': now.millisecondsSinceEpoch - 120000,
      });
      expect(repo.currentConnection.device, DeviceAvailability.offline);
      fbState.add({...state(2), 'serverTs': now.millisecondsSinceEpoch - 5000});
      expect(repo.currentConnection.device, DeviceAvailability.online);
    });

    test('nothing known yet -> unknown (not "off")', () {
      mqttLink = LinkStatus.connecting;
      mqttStatus.add(mqttLink);
      expect(repo.currentConnection.device, DeviceAvailability.unknown);
    });

    test('retained state alone is not proof the device is live', () {
      mqttIn(config.stateTopic, state(1), retained: true);
      expect(repo.currentConnection.device, DeviceAvailability.unknown);
      mqttIn(config.stateTopic, state(2));
      expect(repo.currentConnection.device, DeviceAvailability.online);
    });
  });

  group('sendCommand', () {
    final cmd = DeviceCommand.setFan(
      id: 'c9',
      on: true,
      speed: 300,
      issuedAt: 1,
    );

    test('publishes on MQTT and writes Firebase when both are up', () async {
      fbConnected.add(true);
      when(() => mqtt.publish(any(), any())).thenReturn(true);
      when(() => firebase.writeCommand(any())).thenAnswer((_) async {});
      await repo.sendCommand(cmd);
      final payload =
          verify(() => mqtt.publish(config.cmdTopic, captureAny()))
                  .captured
                  .single
              as String;
      expect(jsonDecode(payload)['id'], 'c9');
      verify(() => firebase.writeCommand(cmd)).called(1);
    });

    test('falls back to Firebase when MQTT is down', () async {
      fbConnected.add(true);
      when(() => mqtt.publish(any(), any())).thenReturn(false);
      when(() => firebase.writeCommand(any())).thenAnswer((_) async {});
      await repo.sendCommand(cmd);
      verify(() => firebase.writeCommand(cmd)).called(1);
    });

    test('throws when no transport accepted the command', () async {
      fbConnected.add(false);
      when(() => mqtt.publish(any(), any())).thenReturn(false);
      expect(() => repo.sendCommand(cmd), throwsA(isA<CommandSendException>()));
      verifyNever(() => firebase.writeCommand(any()));
    });

    test('Firebase write error with MQTT down throws', () async {
      fbConnected.add(true);
      when(() => mqtt.publish(any(), any())).thenReturn(false);
      when(() => firebase.writeCommand(any()))
          .thenAnswer((_) => Future.error(TimeoutException('x')));
      expect(() => repo.sendCommand(cmd), throwsA(isA<CommandSendException>()));
    });
  });
}
