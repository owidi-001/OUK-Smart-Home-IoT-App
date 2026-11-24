import 'package:flutter_test/flutter_test.dart';
import 'package:smart_home/data/models/device_command.dart';
import 'package:smart_home/data/models/device_state.dart';
import 'package:smart_home/data/models/history_point.dart';
import 'package:smart_home/data/models/json_utils.dart';
import 'package:smart_home/data/models/sensor_data.dart';
import 'package:smart_home/data/models/system_mode.dart';

void main() {
  Map<String, dynamic> validState() => {
    'bootId': 'ab12cd34',
    'seq': 7,
    'ts': 1700000000000,
    'mode': 'MANUAL',
    'fan': {'on': true, 'speed': 300},
    'heater': {'on': false},
    'sensorOk': true,
    'status': 'hot',
  };

  group('DeviceState.fromJson', () {
    test('parses the firmware contract', () {
      final s = DeviceState.fromJson(validState())!;
      expect(s.mode, SystemMode.manual);
      expect(s.fan, const ActuatorState(on: true, speed: 300));
      expect(s.heater.on, isFalse);
      expect(s.status, 'HOT');
    });

    test('rejects malformed payloads', () {
      for (final mutate in <void Function(Map<String, dynamic>)>[
        (m) => m.remove('bootId'),
        (m) => m['seq'] = 'x',
        (m) => m['mode'] = 'TURBO',
        (m) => m['fan'] = 'ON',
        (m) => m['fan'] = {'on': 'yes', 'speed': 1},
        (m) => m['heater'] = {'on': 1},
        (m) => m['fan'] = {'on': true, 'speed': -5},
      ]) {
        final m = validState();
        mutate(m);
        expect(DeviceState.fromJson(m), isNull, reason: '$m');
      }
      expect(DeviceState.fromJson(null), isNull);
    });

    test('fan speed is forced to 0 when off', () {
      final m = validState()..['fan'] = {'on': false, 'speed': 500};
      expect(DeviceState.fromJson(m)!.fan.speed, 0);
    });
  });

  group('ordering (dedupe / stale)', () {
    DeviceState s(String boot, int seq, [int ts = 0]) => DeviceState.fromJson(
      validState()
        ..['bootId'] = boot
        ..['seq'] = seq
        ..['ts'] = ts,
    )!;

    test('same boot: only higher seq supersedes (drops duplicates)', () {
      expect(s('a', 2).supersedes(s('a', 1)), isTrue);
      expect(s('a', 2).supersedes(s('a', 2)), isFalse);
      expect(s('a', 1).supersedes(s('a', 2)), isFalse);
    });

    test('new boot supersedes; late message from old boot does not', () {
      expect(s('b', 0, 2000).supersedes(s('a', 50, 1000)), isTrue);
      expect(s('a', 51, 1500).supersedes(s('b', 1, 2000)), isFalse);
      expect(s('b', 0).supersedes(s('a', 50)), isTrue, reason: 'no clock');
    });
  });

  group('SensorData.fromJson', () {
    test('valid reading', () {
      final d = SensorData.fromJson({
        'bootId': 'b',
        'seq': 1,
        'temperature': 24.5,
        'humidity': 40,
        'sensorOk': true,
      })!;
      expect(d.hasReading, isTrue);
      expect(d.humidity, 40.0);
    });

    test('out-of-range values become a sensor fault, not a reading', () {
      final d = SensorData.fromJson({
        'bootId': 'b',
        'seq': 1,
        'temperature': 150,
        'humidity': 40,
        'sensorOk': true,
      })!;
      expect(d.sensorOk, isFalse);
      expect(d.temperature, isNull);
    });

    test('sensorOk false hides values', () {
      final d = SensorData.fromJson({
        'bootId': 'b',
        'seq': 1,
        'temperature': 22,
        'humidity': 40,
        'sensorOk': false,
      })!;
      expect(d.hasReading, isFalse);
    });

    test('missing identity fields rejected', () {
      expect(SensorData.fromJson({'temperature': 1, 'sensorOk': true}), isNull);
    });
  });

  group('commands and acks', () {
    test('command JSON matches firmware contract', () {
      final c = DeviceCommand.setFan(
        id: 'x',
        on: true,
        speed: 300,
        issuedAt: 5,
      );
      expect(c.toJson(), {
        'id': 'x',
        'target': 'fan',
        'issuedAt': 5,
        'on': true,
        'speed': 300,
      });
      expect(
        DeviceCommand.setMode(
          id: 'm',
          mode: SystemMode.auto,
          issuedAt: 1,
        ).toJson(),
        {'id': 'm', 'target': 'mode', 'issuedAt': 1, 'mode': 'AUTO'},
      );
      expect(
        DeviceCommand.setFan(id: 'o', on: false, speed: 999, issuedAt: 1).speed,
        0,
      );
    });

    test('ack parsing', () {
      final a = CommandAck.fromJson({
        'id': 'x',
        'status': 'rejected',
        'reason': 'INTERLOCK',
        'seq': 3,
      })!;
      expect(a.applied, isFalse);
      expect(a.reasonText, contains('same time'));
      expect(CommandAck.fromJson({'id': 'x', 'status': 'maybe'}), isNull);
      expect(CommandAck.fromJson({'status': 'applied'}), isNull);
    });
  });

  group('HistoryPoint.fromJson', () {
    test('valid and invalid records', () {
      expect(
        HistoryPoint.fromJson({'t': 22.5, 'h': 40, 'ts': 1700000000000}),
        isNotNull,
      );
      expect(HistoryPoint.fromJson({'t': 22.5, 'h': 40}), isNull);
      expect(HistoryPoint.fromJson({'t': 999, 'h': 40, 'ts': 1}), isNull);
      expect(HistoryPoint.fromJson({'t': 'x', 'h': 40, 'ts': 1}), isNull);
    });
  });

  test('decodeJsonObject rejects non-objects and garbage', () {
    expect(decodeJsonObject('{"a":1}'), {'a': 1});
    expect(decodeJsonObject('[1,2]'), isNull);
    expect(decodeJsonObject('not json'), isNull);
    expect(asJsonMap({1: 'x'}), isNull);
  });
}
