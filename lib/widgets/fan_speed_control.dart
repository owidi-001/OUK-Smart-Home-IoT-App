import 'package:flutter/material.dart';

import '../config/device_config.dart';

/// Fan speed slider (0 = OFF, 150..1000 steps/s). Shows [confirmedSpeed]
/// (or [requestedSpeed] while a command is pending) except while the user is
/// dragging; the value is only committed on release.
class FanSpeedControl extends StatefulWidget {
  const FanSpeedControl({
    super.key,
    required this.confirmedSpeed,
    required this.enabled,
    required this.onCommit,
    this.requestedSpeed,
    this.onDisabledTap,
  });

  final int confirmedSpeed;
  final int? requestedSpeed;
  final bool enabled;
  final ValueChanged<int> onCommit;
  final VoidCallback? onDisabledTap;

  @override
  State<FanSpeedControl> createState() => _FanSpeedControlState();
}

class _FanSpeedControlState extends State<FanSpeedControl> {
  static const double _max = DeviceConfig.maxFanSpeed * 1.0;
  static const double _min = DeviceConfig.minFanSpeed * 1.0;
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final shown =
        (_dragValue ??
                (widget.requestedSpeed ?? widget.confirmedSpeed).toDouble())
            .clamp(0.0, _max);
    final pending = widget.requestedSpeed != null && _dragValue == null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Fan Speed',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: Colors.black87,
              ),
            ),
            Text(
              pending ? '${shown.round()} stp/s…' : '${shown.round()} stp/s',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: Colors.black87,
              ),
            ),
          ],
        ),
        GestureDetector(
          // Explain why the slider is locked instead of silently ignoring.
          onTap: widget.enabled ? null : widget.onDisabledTap,
          behavior: HitTestBehavior.translucent,
          child: Opacity(
            opacity: widget.enabled ? 1.0 : 0.45,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: Colors.black87,
                inactiveTrackColor: Colors.grey.shade300,
                thumbColor: Colors.black87,
                trackHeight: 3,
              ),
              child: Slider(
                min: 0,
                max: _max,
                value: shown,
                onChangeStart: widget.enabled
                    ? (v) => setState(() => _dragValue = v)
                    : null,
                onChanged: widget.enabled
                    ? (v) => setState(() => _dragValue = v)
                    : null,
                onChangeEnd: widget.enabled
                    ? (v) {
                        setState(() => _dragValue = null);
                        // Values between 0 and min snap to OFF or min.
                        final snapped = v < _min / 2
                            ? 0
                            : v.round().clamp(_min.round(), _max.round());
                        widget.onCommit(snapped);
                      }
                    : null,
              ),
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final label in [
              'Off',
              '${_min.round()}',
              '500',
              '${_max.round()}',
            ])
              Text(
                label,
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
              ),
          ],
        ),
      ],
    );
  }
}
