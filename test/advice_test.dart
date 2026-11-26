import 'package:flutter_test/flutter_test.dart';
import 'package:smart_home/data/models/device_command.dart';
import 'package:smart_home/data/models/system_mode.dart';
import 'package:smart_home/state/advice.dart';
import 'package:smart_home/state/cubit/smart_home_cubit.dart';

import 'support/fakes.dart';

AdviceKind? kindFor({
  bool fanOn = false,
  bool heaterOn = false,
  String status = 'NORMAL',
  SystemMode mode = SystemMode.manual,
  bool sensorOk = true,
  bool online = true,
  bool pending = false,
}) => manualAdviceFor(
  deviceState(
    seq: 1,
    mode: mode,
    fanOn: fanOn,
    fanSpeed: 300,
    heaterOn: heaterOn,
    sensorOk: sensorOk,
    status: status,
  ),
  online: online,
  commandPending: pending,
)?.kind;

void main() {
  group('manualAdviceFor', () {
    test('fan on + COLD -> switch to heater', () {
      expect(kindFor(fanOn: true, status: 'COLD'), AdviceKind.switchToHeater);
    });
    test('fan on + NORMAL -> fan off', () {
      expect(kindFor(fanOn: true, status: 'NORMAL'), AdviceKind.fanOff);
    });
    test('heater on + HOT or NORMAL -> heater off', () {
      expect(kindFor(heaterOn: true, status: 'HOT'), AdviceKind.heaterOff);
      expect(kindFor(heaterOn: true, status: 'NORMAL'), AdviceKind.heaterOff);
    });
    test('no advice when actuators suit the temperature', () {
      expect(kindFor(fanOn: true, status: 'HOT'), isNull);
      expect(kindFor(heaterOn: true, status: 'COLD'), isNull);
      expect(kindFor(status: 'COLD'), isNull);
      expect(kindFor(status: 'HOT'), isNull);
    });
    test('no advice in AUTO, offline, sensor fault or while pending', () {
      expect(
        kindFor(fanOn: true, status: 'COLD', mode: SystemMode.auto),
        isNull,
      );
      expect(kindFor(fanOn: true, status: 'COLD', online: false), isNull);
      expect(kindFor(fanOn: true, status: 'COLD', sensorOk: false), isNull);
      expect(kindFor(fanOn: true, status: 'COLD', pending: true), isNull);
    });
  });

  group('SmartHomeCubit advice', () {
    late FakeSmartHomeRepository repo;
    late SmartHomeCubit cubit;

    Future<void> boot({
      bool fanOn = false,
      bool heaterOn = false,
      String status = 'NORMAL',
      Duration timeout = const Duration(seconds: 8),
    }) async {
      repo = FakeSmartHomeRepository();
      cubit = SmartHomeCubit(repo, commandTimeout: timeout, clientTag: 't');
      await cubit.start();
      repo.states.add(
        deviceState(
          seq: 1,
          fanOn: fanOn,
          fanSpeed: 300,
          heaterOn: heaterOn,
          status: status,
        ),
      );
    }

    tearDown(() => cubit.close());

    test('switch to heater: fan OFF, then heater ON after confirm', () async {
      await boot(fanOn: true, status: 'COLD');
      expect(cubit.state.advice?.kind, AdviceKind.switchToHeater);

      await cubit.applyAdvice();
      expect(repo.sent.single.target, CommandTarget.fan);
      expect(repo.sent.single.on, isFalse);
      expect(cubit.state.advice, isNull); // hidden while pending

      repo.states.add(deviceState(seq: 2, status: 'COLD'));
      expect(repo.sent, hasLength(2));
      expect(repo.sent.last.target, CommandTarget.heater);
      expect(repo.sent.last.on, isTrue);
    });

    test('no heater ON when fan OFF is rejected', () async {
      await boot(fanOn: true, status: 'COLD');
      await cubit.applyAdvice();
      repo.ackCtrl.add(
        CommandAck(id: repo.sent.single.id, applied: false, reason: 'BUSY'),
      );
      repo.states.add(deviceState(seq: 2, status: 'COLD'));
      expect(repo.sent, hasLength(1));
    });

    test('no heater ON when fan OFF times out', () async {
      await boot(
        fanOn: true,
        status: 'COLD',
        timeout: const Duration(milliseconds: 20),
      );
      await cubit.applyAdvice();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      repo.states.add(deviceState(seq: 2, status: 'COLD'));
      expect(repo.sent, hasLength(1));
    });

    test('no heater ON if it warmed up meanwhile', () async {
      await boot(fanOn: true, status: 'COLD');
      await cubit.applyAdvice();
      repo.states.add(deviceState(seq: 2, status: 'NORMAL'));
      expect(repo.sent, hasLength(1));
    });

    test('fan off advice sends fan OFF', () async {
      await boot(fanOn: true);
      await cubit.applyAdvice();
      expect(repo.sent.single.target, CommandTarget.fan);
      expect(repo.sent.single.on, isFalse);
    });

    test('heater off advice sends heater OFF', () async {
      await boot(heaterOn: true, status: 'HOT');
      await cubit.applyAdvice();
      expect(repo.sent.single.target, CommandTarget.heater);
      expect(repo.sent.single.on, isFalse);
    });

    test('dismiss hides advice until it changes', () async {
      await boot(heaterOn: true);
      expect(cubit.state.advice, isNotNull);
      cubit.dismissAdvice();
      expect(cubit.state.advice, isNull);

      // Same situation, new state message: stays dismissed.
      repo.states.add(deviceState(seq: 2, heaterOn: true));
      expect(cubit.state.advice, isNull);

      // Different situation (now HOT): shown again.
      repo.states.add(deviceState(seq: 3, heaterOn: true, status: 'HOT'));
      expect(cubit.state.advice?.message, contains('hot'));
    });
  });
}
