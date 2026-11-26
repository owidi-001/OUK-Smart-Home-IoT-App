import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/models/connection_status.dart';
import '../data/models/device_command.dart';
import '../data/models/system_mode.dart';
import '../state/advice.dart';
import '../state/cubit/smart_home_cubit.dart';
import '../state/states/smart_home_state.dart';
import '../utils/painter_options.dart' show TopographicPainter;
import '../widgets/component_card.dart';
import '../widgets/fan_speed_control.dart';
import '../widgets/temperature_gauge.dart' show IoTTemperatureGauge;

/// Route names (kept in one place so the drawer and MaterialApp agree).
abstract final class Routes {
  static const home = '/';
  static const history = '/history';
}

/// Home dashboard. Pure presentation: all state comes from [SmartHomeCubit]
/// and every user action is forwarded to it.
class HomePage extends StatelessWidget {
  const HomePage({super.key, this.deviceId = 'esp32-01'});

  final String deviceId;

  void _showAutoLockedNotice(BuildContext context) {
    final s = context.read<SmartHomeCubit>().state;
    final message = !s.isOnline
        ? 'Device is offline. Controls are unavailable.'
        : s.isPending(CommandTarget.mode)
        ? 'Mode change in progress, please wait.'
        : SmartHomeCubit.autoLockedMessage;
    _snack(context, message);
  }

  static void _snack(BuildContext context, String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
      );
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<SmartHomeCubit, SmartHomeState>(
      listenWhen: (a, b) => b.notice != null && a.notice != b.notice,
      listener: (context, state) => _snack(context, state.notice!.message),
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          centerTitle: false,
          // Builder gives a context *below* the Scaffold so openDrawer works.
          leading: Builder(
            builder: (context) => IconButton(
              tooltip: 'Menu',
              onPressed: () => Scaffold.of(context).openDrawer(),
              icon: const Icon(Icons.menu),
            ),
          ),
          // Scales down (instead of truncating) to make room for the
          // mode selector on narrow phones.
          title: const FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              'Smart Home',
              style: TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w700,
                color: Colors.black87,
                letterSpacing: -0.5,
              ),
            ),
          ),
          actions: const [
            Padding(
              padding: EdgeInsets.only(right: 12),
              child: _ModeSelector(),
            ),
          ],
        ),
        drawer: const _HomeDrawer(),
        body: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: TopographicPainter(
                  color: Theme.of(context).colorScheme.onSurface,
                  lineCount: 20,
                ),
              ),
            ),
            SafeArea(
              child: BlocBuilder<SmartHomeCubit, SmartHomeState>(
                buildWhen: (a, b) => a.isLoading != b.isLoading,
                builder: (context, state) {
                  if (state.isLoading) return _LoadingView(deviceId: deviceId);
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _StatusBanner(deviceId: deviceId),
                        const _AdviceBanner(),
                        _ActuatorCard(
                          target: CommandTarget.fan,
                          onDisabledTap: () => _showAutoLockedNotice(context),
                        ),
                        const SizedBox(height: 16),
                        _ActuatorCard(
                          target: CommandTarget.heater,
                          onDisabledTap: () => _showAutoLockedNotice(context),
                        ),
                        const Expanded(child: _Gauge()),
                        _FanSpeed(
                          onDisabledTap: () => _showAutoLockedNotice(context),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeDrawer extends StatelessWidget {
  const _HomeDrawer();

  @override
  Widget build(BuildContext context) {
    return Drawer(
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          const DrawerHeader(
            decoration: BoxDecoration(color: Colors.blue),
            child: Text('OUK IoT'),
          ),
          ListTile(
            leading: const Icon(Icons.home_outlined),
            title: const Text('Home'),
            selected: true,
            // Already on Home: just close the drawer.
            onTap: () => Navigator.of(context).pop(),
          ),
          ListTile(
            leading: const Icon(Icons.show_chart),
            title: const Text('History'),
            onTap: () {
              final navigator = Navigator.of(context);
              navigator.pop(); // close drawer first
              navigator.pushNamed(Routes.history);
            },
          ),
        ],
      ),
    );
  }
}

class _LoadingView extends StatelessWidget {
  const _LoadingView({required this.deviceId});
  final String deviceId;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(color: Colors.black87),
          const SizedBox(height: 14),
          Text(
            'Syncing $deviceId state...',
            style: TextStyle(
              fontSize: 13,
              color: Colors.grey.shade600,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _ModeSelector extends StatelessWidget {
  const _ModeSelector();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SmartHomeCubit, SmartHomeState>(
      buildWhen: (a, b) =>
          a.mode != b.mode ||
          a.isOnline != b.isOnline ||
          a.isPending(CommandTarget.mode) != b.isPending(CommandTarget.mode),
      builder: (context, state) {
        final cubit = context.read<SmartHomeCubit>();
        final isManual = state.isManual;
        final pending = state.isPending(CommandTarget.mode);
        final enabled = state.device != null && state.isOnline && !pending;
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pending)
              const Padding(
                padding: EdgeInsets.only(right: 8),
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment<bool>(
                  value: false,
                  icon: Icon(Icons.autorenew, size: 14),
                  label: Text('AUTO'),
                ),
                ButtonSegment<bool>(
                  value: true,
                  icon: Icon(Icons.pan_tool_alt_outlined, size: 14),
                  label: Text('MAN'),
                ),
              ],
              // Always the CONFIRMED mode; empty until the device reports.
              selected: state.mode == null ? <bool>{} : <bool>{isManual},
              emptySelectionAllowed: state.mode == null,
              showSelectedIcon: false,
              style: ButtonStyle(
                visualDensity: VisualDensity.standard,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: WidgetStateProperty.all(
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                ),
                textStyle: WidgetStateProperty.resolveWith(
                  (states) => TextStyle(
                    fontSize: 11,
                    letterSpacing: 0.5,
                    fontWeight: states.contains(WidgetState.selected)
                        ? FontWeight.w800
                        : FontWeight.w500,
                  ),
                ),
                // Selected segment is a solid fill (green = AUTO, indigo =
                // MANUAL) and stays visible even while the control is
                // disabled (offline / mode change pending).
                backgroundColor: WidgetStateProperty.resolveWith((states) {
                  if (!states.contains(WidgetState.selected)) {
                    return Colors.transparent;
                  }
                  final fill = isManual
                      ? const Color(0xFF3949AB)
                      : const Color(0xFF2E7D32);
                  return states.contains(WidgetState.disabled)
                      ? fill.withValues(alpha: 0.55)
                      : fill;
                }),
                foregroundColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? Colors.white
                      : Colors.grey.shade500,
                ),
                iconColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.selected)
                      ? Colors.white
                      : Colors.grey.shade500,
                ),
                side: WidgetStateProperty.all(
                  BorderSide(color: Colors.grey.shade400),
                ),
              ),
              onSelectionChanged: enabled
                  ? (selection) {
                      if (selection.isEmpty) return;
                      selection.first
                          ? cubit.setManualMode()
                          : cubit.setAutomaticMode();
                    }
                  : null,
            ),
          ],
        );
      },
    );
  }
}

class _ActuatorCard extends StatelessWidget {
  const _ActuatorCard({required this.target, required this.onDisabledTap});

  final CommandTarget target;
  final VoidCallback onDisabledTap;

  bool get _isFan => target == CommandTarget.fan;

  @override
  Widget build(BuildContext context) {
    return BlocSelector<
      SmartHomeCubit,
      SmartHomeState,
      ({bool on, bool enabled, bool pending, String subtitle})
    >(
      selector: (s) {
        final confirmed = _isFan ? s.fanConfirmed.on : s.heaterConfirmed.on;
        final pending = s.isPending(target);
        final requested = _isFan ? s.fanRequestedOn : s.heaterRequestedOn;
        final String subtitle;
        if (s.device == null) {
          subtitle = 'No data from device yet';
        } else if (s.connection.device == DeviceAvailability.unknown) {
          subtitle = 'Checking device… last known ${confirmed ? 'ON' : 'OFF'}';
        } else if (!s.isOnline) {
          subtitle = 'Device offline · last known ${confirmed ? 'ON' : 'OFF'}';
        } else if (pending && requested != null) {
          subtitle = 'Turning ${requested ? 'ON' : 'OFF'}…';
        } else if (s.mode == SystemMode.auto) {
          subtitle = 'Automatic control';
        } else {
          subtitle = _isFan ? 'Control Fan' : 'Control Heater';
        }
        return (
          on: confirmed,
          enabled: s.manualControlsEnabled,
          pending: pending,
          subtitle: subtitle,
        );
      },
      builder: (context, v) {
        final cubit = context.read<SmartHomeCubit>();
        return ComponentCard(
          title: _isFan ? 'Fan' : 'Heater',
          subtitle: v.subtitle,
          image: _isFan ? 'fan.png' : 'heater.png',
          offImage: _isFan ? 'fan-off.png' : 'heater-off.png',
          flag: v.on,
          // Fan = cooling (blue), heater = heating (orange-red).
          activeColor: _isFan
              ? const Color(0xFF1E88E5)
              : const Color(0xFFF4511E),
          enabled: v.enabled,
          pending: v.pending,
          onDisabledTap: onDisabledTap,
          action: _isFan ? cubit.toggleFan : cubit.toggleHeater,
        );
      },
    );
  }
}

class _Gauge extends StatelessWidget {
  const _Gauge();

  @override
  Widget build(BuildContext context) {
    return BlocSelector<SmartHomeCubit, SmartHomeState, (double?, double?)>(
      selector: (s) {
        final sensor = s.sensor;
        if (sensor == null || !sensor.hasReading) return (null, null);
        return (sensor.temperature, sensor.humidity);
      },
      builder: (context, v) =>
          IoTTemperatureGauge(temperature: v.$1, humidity: v.$2, size: 320),
    );
  }
}

class _FanSpeed extends StatelessWidget {
  const _FanSpeed({required this.onDisabledTap});
  final VoidCallback onDisabledTap;

  @override
  Widget build(BuildContext context) {
    return BlocSelector<
      SmartHomeCubit,
      SmartHomeState,
      ({int confirmed, int? requested, bool enabled})
    >(
      selector: (s) => (
        confirmed: s.fanConfirmed.on ? s.fanConfirmed.speed : 0,
        requested: s.fanRequestedSpeed,
        enabled: s.canControl(CommandTarget.fan),
      ),
      builder: (context, v) => FanSpeedControl(
        confirmedSpeed: v.confirmed,
        requestedSpeed: v.requested,
        enabled: v.enabled,
        onDisabledTap: onDisabledTap,
        onCommit: context.read<SmartHomeCubit>().setFanSpeed,
      ),
    );
  }
}

/// Manual-mode advice (e.g. fan running while cold) with a one-tap fix.
class _AdviceBanner extends StatelessWidget {
  const _AdviceBanner();

  static const _accent = Color(0xFF2563EB);

  @override
  Widget build(BuildContext context) {
    return BlocSelector<SmartHomeCubit, SmartHomeState, ManualAdvice?>(
      selector: (s) => s.advice,
      builder: (context, advice) {
        if (advice == null) return const SizedBox.shrink();
        final cubit = context.read<SmartHomeCubit>();
        return Container(
          key: const Key('adviceBanner'),
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
          decoration: BoxDecoration(
            color: const Color(0xFFDBEAFE).withAlpha(120),
            border: Border.all(color: _accent),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.lightbulb_outline,
                      size: 18,
                      color: _accent,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      advice.message,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Dismiss',
                    visualDensity: VisualDensity.compact,
                    iconSize: 18,
                    onPressed: cubit.dismissAdvice,
                    icon: const Icon(Icons.close, color: Color(0xFF1E3A8A)),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: cubit.applyAdvice,
                  child: Text(advice.actionLabel),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Connectivity / safety banner (same styling as the original stale banner).
class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.deviceId});
  final String deviceId;

  @override
  Widget build(BuildContext context) {
    return BlocSelector<SmartHomeCubit, SmartHomeState, String>(
      selector: (s) {
        final issues = <String>[];
        if (s.device == null && s.loadTimedOut) {
          issues.add('No state received from $deviceId yet.');
        }
        switch (s.connection.device) {
          case DeviceAvailability.offline:
            issues.add('$deviceId is offline. Showing last known state.');
          case DeviceAvailability.unknown:
            issues.add('Waiting for $deviceId availability…');
          case DeviceAvailability.online:
            break;
        }
        if (s.connection.mqtt != LinkStatus.connected) {
          issues.add(
            s.connection.mqtt == LinkStatus.connecting
                ? 'Connecting to MQTT broker…'
                : 'MQTT disconnected. Reconnecting…',
          );
        }
        if (s.connection.firebase == LinkStatus.disconnected) {
          issues.add('Firebase unavailable.');
        }
        final sensor = s.sensor;
        if (sensor != null && !sensor.sensorOk) {
          issues.add('Sensor fault: heater locked out for safety.');
        }
        // A String (not a List) so unchanged banners don't rebuild.
        return issues.join('\n');
      },
      builder: (context, issues) {
        if (issues.isEmpty) return const SizedBox.shrink();
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF3C7).withAlpha(80),
            border: Border.all(color: const Color(0xFFF59E0B)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                size: 18,
                color: Color(0xFFB45309),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  issues,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
