import 'package:flutter_test/flutter_test.dart';
import 'package:smart_home/data/models/connection_status.dart';
import 'package:smart_home/data/models/device_command.dart';
import 'package:smart_home/data/models/system_mode.dart';
import 'package:smart_home/data/repositories/smart_home_repository.dart';
import 'package:smart_home/state/cubit/smart_home_cubit.dart';

import 'support/fakes.dart';

void main() {
  late FakeSmartHomeRepository repo;
  late SmartHomeCubit cubit;

  Future<void> boot({
    SystemMode mode = SystemMode.manual,
    bool fanOn = false,
    bool heaterOn = false,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    repo = FakeSmartHomeRepository();
    cubit = SmartHomeCubit(repo, commandTimeout: timeout, clientTag: 't');
    await cubit.start();
    repo.states.add(
      deviceState(
        seq: 1,
        mode: mode,
        fanOn: fanOn,
        fanSpeed: 300,
        heaterOn: heaterOn,
      ),
    );
  }

  tearDown(() => cubit.close());

  group('loading', () {
    test('isLoading until first confirmed state arrives', () async {
      repo = FakeSmartHomeRepository();
      cubit = SmartHomeCubit(repo);
      await cubit.start();
      expect(cubit.state.isLoading, isTrue);
      repo.states.add(deviceState(seq: 1));
      expect(cubit.state.isLoading, isFalse);
      expect(cubit.state.connection.device, DeviceAvailability.online);
    });

    test(
      'load timeout leaves loading state without fabricating data',
      () async {
        repo = FakeSmartHomeRepository();
        cubit = SmartHomeCubit(
          repo,
          loadTimeout: const Duration(milliseconds: 20),
        );
        await cubit.start();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(cubit.state.isLoading, isFalse);
        expect(cubit.state.loadTimedOut, isTrue);
        expect(cubit.state.device, isNull);
      },
    );
  });

  group('AUTO mode', () {
    test('manual actuator commands are refused locally and not sent', () async {
      await boot(mode: SystemMode.auto);
      await cubit.toggleFan(true);
      await cubit.toggleHeater(true);
      expect(repo.sent, isEmpty);
      expect(cubit.state.notice?.message, SmartHomeCubit.autoLockedMessage);
      expect(cubit.state.manualControlsEnabled, isFalse);
    });
  });

  group('command lifecycle', () {
    test('pending -> applied ack -> confirmed by state', () async {
      await boot();
      await cubit.toggleFan(true);

      expect(repo.sent.single.target, CommandTarget.fan);
      expect(repo.sent.single.on, isTrue);
      expect(cubit.state.isPending(CommandTarget.fan), isTrue);
      // UI must still show the CONFIRMED value while pending.
      expect(cubit.state.fanConfirmed.on, isFalse);
      expect(cubit.state.fanRequestedOn, isTrue);

      final id = repo.sent.single.id;
      repo.ackCtrl.add(CommandAck(id: id, applied: true, stateSeq: 2));
      // Ack arrived before the state: still pending, so no flicker back.
      expect(cubit.state.isPending(CommandTarget.fan), isTrue);

      repo.states.add(deviceState(seq: 2, fanOn: true, fanSpeed: 300));
      expect(cubit.state.isPending(CommandTarget.fan), isFalse);
      expect(cubit.state.fanConfirmed.on, isTrue);
    });

    test(
      'state reflecting the request resolves even if the ack is lost',
      () async {
        await boot();
        await cubit.toggleHeater(true);
        repo.states.add(deviceState(seq: 2, heaterOn: true));
        expect(cubit.state.isPending(CommandTarget.heater), isFalse);
        expect(cubit.state.heaterConfirmed.on, isTrue);
        expect(cubit.state.notice, isNull);
      },
    );

    test('rejection rolls back to confirmed state with reason', () async {
      await boot();
      await cubit.toggleHeater(true);
      final id = repo.sent.single.id;
      repo.ackCtrl.add(
        CommandAck(id: id, applied: false, reason: 'SENSOR_FAULT', stateSeq: 1),
      );
      expect(cubit.state.isPending(CommandTarget.heater), isFalse);
      expect(cubit.state.heaterConfirmed.on, isFalse);
      expect(cubit.state.notice!.message, contains('sensor fault'));
    });

    test('timeout without confirmation restores confirmed state', () async {
      await boot(timeout: const Duration(milliseconds: 30));
      await cubit.toggleFan(true);
      expect(cubit.state.isPending(CommandTarget.fan), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(cubit.state.isPending(CommandTarget.fan), isFalse);
      expect(cubit.state.fanConfirmed.on, isFalse);
      expect(cubit.state.notice!.message, contains('No confirmation'));
    });

    test('transport failure is reported, never shown as success', () async {
      await boot();
      repo.sendError = const CommandSendException('No connection');
      await cubit.toggleFan(true);
      expect(cubit.state.isPending(CommandTarget.fan), isFalse);
      expect(cubit.state.fanConfirmed.on, isFalse);
      expect(cubit.state.notice!.message, contains('No connection'));
    });

    test('rapid repeated taps send only one command per target', () async {
      await boot();
      await cubit.toggleFan(true);
      await cubit.toggleFan(false);
      await cubit.toggleFan(true);
      await cubit.setFanSpeed(800);
      expect(repo.sent, hasLength(1));
    });

    test('acks for unknown / already-resolved ids are ignored', () async {
      await boot();
      repo.ackCtrl.add(const CommandAck(id: 'someone-else', applied: true));
      expect(cubit.state.pending, isEmpty);
      expect(cubit.state.notice, isNull);
    });

    test('no-op requests are not sent', () async {
      await boot(heaterOn: true);
      await cubit.toggleHeater(true);
      expect(repo.sent, isEmpty);
    });
  });

  group('interlock (mirrors firmware)', () {
    test('fan ON refused while heater ON', () async {
      await boot(heaterOn: true);
      await cubit.toggleFan(true);
      expect(repo.sent, isEmpty);
      expect(cubit.state.notice!.message, SmartHomeCubit.interlockMessage);
    });

    test('heater ON refused while fan ON request is pending', () async {
      await boot();
      await cubit.toggleFan(true);
      await cubit.toggleHeater(true);
      expect(repo.sent, hasLength(1));
      expect(cubit.state.notice!.message, SmartHomeCubit.interlockMessage);
    });

    test('turning OFF is always allowed', () async {
      await boot(heaterOn: true);
      await cubit.toggleHeater(false);
      expect(repo.sent.single.on, isFalse);
    });
  });

  group('fan speed', () {
    test('speed clamps to firmware range and 0 means off', () async {
      await boot();
      await cubit.setFanSpeed(50);
      expect(repo.sent.single.speed, 150);
      repo.states.add(deviceState(seq: 2, fanOn: true, fanSpeed: 150));
      await cubit.setFanSpeed(0);
      expect(repo.sent.last.on, isFalse);
      expect(repo.sent.last.speed, 0);
    });

    test('toggle ON re-uses last confirmed speed', () async {
      await boot();
      repo.states.add(deviceState(seq: 2, fanOn: true, fanSpeed: 640));
      repo.states.add(deviceState(seq: 3));
      await cubit.toggleFan(true);
      expect(repo.sent.single.speed, 640);
    });
  });

  group('mode transitions', () {
    test(
      'switching to AUTO while a manual command is pending supersedes it',
      () async {
        await boot();
        await cubit.toggleFan(true);
        repo.states.add(deviceState(seq: 2, mode: SystemMode.auto));
        expect(cubit.state.isPending(CommandTarget.fan), isFalse);
        expect(cubit.state.mode, SystemMode.auto);
        expect(cubit.state.notice!.message, contains('AUTO'));
      },
    );

    test('actuator commands blocked while a mode change is pending', () async {
      await boot();
      await cubit.setAutomaticMode();
      expect(repo.sent.single.target, CommandTarget.mode);
      await cubit.toggleHeater(true);
      expect(repo.sent, hasLength(1));
      expect(cubit.state.manualControlsEnabled, isFalse);
    });

    test('mode command resolves when confirmed', () async {
      await boot(mode: SystemMode.auto);
      await cubit.setManualMode();
      final id = repo.sent.single.id;
      repo.ackCtrl.add(CommandAck(id: id, applied: true, stateSeq: 2));
      repo.states.add(deviceState(seq: 2, mode: SystemMode.manual));
      expect(cubit.state.isPending(CommandTarget.mode), isFalse);
      expect(cubit.state.isManual, isTrue);
      expect(cubit.state.manualControlsEnabled, isTrue);
    });
  });

  group('connectivity', () {
    test('offline device blocks commands and disables controls', () async {
      await boot();
      repo.setConnection(
        const ConnectionSnapshot(
          mqtt: LinkStatus.disconnected,
          firebase: LinkStatus.connected,
          device: DeviceAvailability.offline,
        ),
      );
      await cubit.toggleFan(true);
      await cubit.setAutomaticMode();
      expect(repo.sent, isEmpty);
      expect(cubit.state.manualControlsEnabled, isFalse);
      expect(cubit.state.notice!.message, contains('offline'));
      // Last confirmed state is retained (offline != OFF).
      expect(cubit.state.device, isNotNull);
    });

    test('device reboot cancels pending commands', () async {
      await boot();
      await cubit.toggleFan(true);
      repo.states.add(deviceState(bootId: 'boot2', seq: 0));
      expect(cubit.state.pending, isEmpty);
      expect(cubit.state.notice!.message, contains('restarted'));
    });
  });

  test('close cancels timers and subscriptions', () async {
    await boot(timeout: const Duration(milliseconds: 20));
    await cubit.toggleFan(true);
    await cubit.close();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    repo.states.add(deviceState(seq: 9));
    expect(cubit.isClosed, isTrue);
  });
}
