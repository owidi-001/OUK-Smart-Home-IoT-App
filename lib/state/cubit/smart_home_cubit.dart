import 'dart:async';
import 'dart:math';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../config/device_config.dart';
import '../../data/models/connection_status.dart';
import '../../data/models/device_command.dart';
import '../../data/models/device_state.dart';
import '../../data/models/sensor_data.dart';
import '../../data/models/system_mode.dart';
import '../../data/repositories/smart_home_repository.dart';
import '../advice.dart';
import '../states/smart_home_state.dart';

/// Coordinates user intents with the device's confirmed state.
///
/// Rules:
/// * The UI always renders CONFIRMED actuator state; requested values live
///   only in [SmartHomeState.pending] until the device confirms them.
/// * One in-flight command per target; extra taps are ignored.
/// * A command is resolved by an "applied" ack plus a state update reflecting
///   it, by a "rejected" ack (rolled back + notice), or by [commandTimeout]
///   (rolled back + notice).
/// * Pre-checks (mode, connectivity, interlock) mirror firmware rules for
///   immediate feedback only; the ESP32 enforces them independently.
class SmartHomeCubit extends Cubit<SmartHomeState> {
  SmartHomeCubit(
    this._repo, {
    this.commandTimeout = const Duration(seconds: 8),
    this.loadTimeout = const Duration(seconds: 12),
    DateTime Function()? clock,
    String? clientTag,
  }) : _clock = clock ?? DateTime.now,
       _clientTag =
           clientTag ??
           Random().nextInt(0xFFFF).toRadixString(16).padLeft(4, '0'),
       super(const SmartHomeState());

  final SmartHomeRepository _repo;
  final Duration commandTimeout;
  final Duration loadTimeout;
  final DateTime Function() _clock;
  final String _clientTag;

  final List<StreamSubscription<dynamic>> _subs = [];
  final Map<CommandTarget, Timer> _timeouts = {};
  Timer? _loadTimer;
  int _cmdCounter = 0;
  int _noticeCounter = 0;
  int _lastFanSpeed = DeviceConfig.minFanSpeed;
  bool _started = false;

  /// Set by [applyAdvice] for [AdviceKind.switchToHeater]: turn the heater on
  /// once the device confirms the fan is off (the interlock forbids both).
  bool _followUpHeaterOn = false;

  static const autoLockedMessage =
      'AUTO mode is active. Switch to MANUAL to use manual controls.';
  static const interlockMessage =
      'Fan and heater cannot run at the same time. Turn the other one off first.';

  // ------------------------------------------------------------- lifecycle

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _subs
      ..add(_repo.deviceStates.listen(_onDeviceState))
      ..add(_repo.telemetry.listen(_onTelemetry))
      ..add(_repo.acks.listen(_onAck))
      ..add(_repo.connection.listen(_onConnection));
    _loadTimer = Timer(loadTimeout, () {
      if (!isClosed && state.device == null) {
        emit(state.copyWith(loadTimedOut: true));
      }
    });
    await _repo.start();
    _onConnection(_repo.currentConnection);
  }

  @override
  Future<void> close() async {
    _loadTimer?.cancel();
    for (final t in _timeouts.values) {
      t.cancel();
    }
    _timeouts.clear();
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    return super.close();
  }

  // ---------------------------------------------------------- user intents

  Future<void> setAutomaticMode() => _setMode(SystemMode.auto);
  Future<void> setManualMode() => _setMode(SystemMode.manual);

  Future<void> _setMode(SystemMode mode) async {
    final error = _connectivityError();
    if (error != null) return _notify(error);
    if (state.isPending(CommandTarget.mode)) return;
    if (state.mode == mode) return;
    await _send(
      DeviceCommand.setMode(id: _nextId(), mode: mode, issuedAt: _repo.nowMs()),
    );
  }

  Future<void> toggleFan(bool on) async {
    final speed = on ? _lastFanSpeed : 0;
    return _requestFan(on: on, speed: speed);
  }

  /// [speed] 0 turns the fan off; otherwise clamped to firmware limits.
  Future<void> setFanSpeed(int speed) {
    if (speed <= 0) return _requestFan(on: false, speed: 0);
    final clamped = speed.clamp(
      DeviceConfig.minFanSpeed,
      DeviceConfig.maxFanSpeed,
    );
    return _requestFan(on: true, speed: clamped);
  }

  Future<void> _requestFan({required bool on, required int speed}) async {
    final error = _actuatorError(CommandTarget.fan, turningOn: on);
    if (error == _ignored) return;
    if (error != null) return _notify(error);
    final current = state.fanConfirmed;
    if (current.on == on && (!on || current.speed == speed)) return;
    if (on) _lastFanSpeed = speed;
    await _send(
      DeviceCommand.setFan(
        id: _nextId(),
        on: on,
        speed: speed,
        issuedAt: _repo.nowMs(),
      ),
    );
  }

  Future<void> toggleHeater(bool on) async {
    final error = _actuatorError(CommandTarget.heater, turningOn: on);
    if (error == _ignored) return;
    if (error != null) return _notify(error);
    if (state.heaterConfirmed.on == on) return;
    await _send(
      DeviceCommand.setHeater(id: _nextId(), on: on, issuedAt: _repo.nowMs()),
    );
  }

  /// Performs the one-tap fix of the advice currently shown, if any.
  Future<void> applyAdvice() async {
    final advice = state.advice;
    if (advice == null) return;
    switch (advice.kind) {
      case AdviceKind.fanOff:
        return toggleFan(false);
      case AdviceKind.heaterOff:
        return toggleHeater(false);
      case AdviceKind.switchToHeater:
        await toggleFan(false);
        // Only wait for confirmation if the fan-off command actually went out.
        _followUpHeaterOn = state.isPending(CommandTarget.fan);
    }
  }

  /// Hides the current advice until the situation changes.
  void dismissAdvice() {
    final advice = state.advice;
    if (advice == null || isClosed) return;
    emit(state.copyWith(dismissedAdvice: advice));
  }

  // ------------------------------------------------------------ validation

  static const _ignored = '\u0000ignored';

  String? _connectivityError() {
    if (state.device == null) return 'Device state not loaded yet.';
    if (!state.isOnline) {
      return 'Device is offline. Commands cannot be confirmed right now.';
    }
    return null;
  }

  String? _actuatorError(CommandTarget target, {required bool turningOn}) {
    final conn = _connectivityError();
    if (conn != null) return conn;
    if (state.isPending(CommandTarget.mode)) {
      return 'Mode change in progress, please wait.';
    }
    if (!state.isManual) return autoLockedMessage;
    if (state.isPending(target)) return _ignored; // duplicate tap
    if (turningOn) {
      final other = target == CommandTarget.fan
          ? CommandTarget.heater
          : CommandTarget.fan;
      final otherOn = other == CommandTarget.fan
          ? state.fanConfirmed.on || (state.fanRequestedOn ?? false)
          : state.heaterConfirmed.on || (state.heaterRequestedOn ?? false);
      if (otherOn) return interlockMessage;
    }
    return null;
  }

  // -------------------------------------------------------------- sending

  String _nextId() =>
      '$_clientTag-${++_cmdCounter}-${_clock().millisecondsSinceEpoch.toRadixString(36)}';

  Future<void> _send(DeviceCommand cmd) async {
    final pending = Map.of(state.pending)
      ..[cmd.target] = PendingCommand(command: cmd, sentAt: _clock());
    emit(state.copyWith(pending: pending));
    _armTimeout(cmd);

    try {
      await _repo.sendCommand(cmd);
    } on Object catch (e) {
      final message = e is CommandSendException
          ? e.message
          : 'Failed to send command';
      _resolve(cmd.target, cmd.id, notice: '$message. Change not applied.');
    }
  }

  void _armTimeout(DeviceCommand cmd) {
    _timeouts.remove(cmd.target)?.cancel();
    _timeouts[cmd.target] = Timer(commandTimeout, () {
      _resolve(
        cmd.target,
        cmd.id,
        notice:
            'No confirmation from the device. Showing last confirmed state.',
      );
    });
  }

  /// Removes the pending command for [target] if it is still [id].
  void _resolve(CommandTarget target, String id, {String? notice}) {
    if (isClosed) return;
    final p = state.pending[target];
    if (p == null || p.command.id != id) return;
    _timeouts.remove(target)?.cancel();
    // A failed fan-off (rejected / timed out / send error) cancels the
    // follow-up heater-on.
    if (notice != null && target == CommandTarget.fan) {
      _followUpHeaterOn = false;
    }
    final pending = Map.of(state.pending)..remove(target);
    emit(
      state.copyWith(
        pending: pending,
        notice: notice == null ? null : _nextNotice(notice),
      ),
    );
  }

  // ---------------------------------------------------------- inbound data

  void _onDeviceState(DeviceState s) {
    if (isClosed) return;
    final prev = state.device;
    final rebooted = prev != null && prev.bootId != s.bootId;
    final pending = Map.of(state.pending);
    String? notice;

    if (rebooted && pending.isNotEmpty) {
      pending.clear();
      notice = 'Device restarted. Pending commands were cancelled.';
    } else {
      // Resolved: acked and reflected, or (ack lost) state already matches.
      pending.removeWhere(
        (_, p) =>
            (p.ackedSeq != null && s.seq >= p.ackedSeq!) ||
            _reflects(s, p.command),
      );
      if (s.mode == SystemMode.auto) {
        final dropped = [CommandTarget.fan, CommandTarget.heater]
            .where((t) => pending[t]?.ackedSeq == null && pending[t] != null)
            .toList();
        pending
          ..remove(CommandTarget.fan)
          ..remove(CommandTarget.heater);
        if (dropped.isNotEmpty) {
          notice = 'Manual command cancelled: device is in AUTO mode.';
        }
      }
    }
    for (final t in CommandTarget.values) {
      if (!pending.containsKey(t)) _timeouts.remove(t)?.cancel();
    }

    if (s.fan.on && s.fan.speed > 0) _lastFanSpeed = s.fan.speed;
    if (rebooted || s.mode != SystemMode.manual) _followUpHeaterOn = false;

    // Drop a dismissal once the underlying advice changes (ignoring transient
    // pending/offline states, which would otherwise re-show it immediately).
    var dismissed = state.dismissedAdvice;
    if (dismissed != null &&
        manualAdviceFor(s, online: true, commandPending: false) != dismissed) {
      dismissed = null;
    }

    emit(
      SmartHomeState(
        device: s,
        sensor: state.sensor,
        pending: pending,
        connection: state.connection,
        lastSyncAt: _clock(),
        notice: notice == null ? state.notice : _nextNotice(notice),
        loadTimedOut: false,
        dismissedAdvice: dismissed,
      ),
    );
    _maybeFollowUpHeater(s);
  }

  void _maybeFollowUpHeater(DeviceState s) {
    if (!_followUpHeaterOn || state.isPending(CommandTarget.fan)) return;
    _followUpHeaterOn = false;
    // Still worth heating? (Conditions may have changed while waiting.)
    if (!s.fan.on && s.sensorOk && s.status == 'COLD' && !s.heater.on) {
      unawaited(toggleHeater(true));
    }
  }

  static bool _reflects(DeviceState s, DeviceCommand c) => switch (c.target) {
    CommandTarget.mode => s.mode == c.mode,
    CommandTarget.heater => s.heater.on == c.on,
    CommandTarget.fan =>
      s.fan.on == c.on && (c.on != true || s.fan.speed == c.speed),
  };

  void _onAck(CommandAck ack) {
    if (isClosed) return;
    final entry = state.pending.entries
        .where((e) => e.value.command.id == ack.id)
        .firstOrNull;
    if (entry == null) return; // not ours, or already resolved

    if (!ack.applied) {
      _resolve(
        entry.key,
        ack.id,
        notice: 'Command rejected: ${ack.reasonText}.',
      );
      return;
    }

    final device = state.device;
    final alreadyReflected =
        device != null && ack.stateSeq != null && device.seq >= ack.stateSeq!;
    if (alreadyReflected) {
      _resolve(entry.key, ack.id);
      _maybeFollowUpHeater(device);
    } else {
      final pending = Map.of(state.pending)
        ..[entry.key] = entry.value.acked(ack.stateSeq);
      emit(state.copyWith(pending: pending));
    }
  }

  void _onTelemetry(SensorData t) {
    if (isClosed) return;
    emit(state.copyWith(sensor: t, lastSyncAt: _clock()));
  }

  void _onConnection(ConnectionSnapshot c) {
    if (isClosed || c == state.connection) return;
    emit(state.copyWith(connection: c));
  }

  // --------------------------------------------------------------- notices

  UiNotice _nextNotice(String message) => UiNotice(++_noticeCounter, message);

  void _notify(String message) {
    if (isClosed) return;
    emit(state.copyWith(notice: _nextNotice(message)));
  }
}
