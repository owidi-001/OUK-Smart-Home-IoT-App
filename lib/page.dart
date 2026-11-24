import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:smart_home/utils/painter_options.dart' show TopographicPainter;
import 'package:smart_home/widgets/component_card.dart' show ComponentCard;
import 'package:smart_home/widgets/temperature_gauge.dart'
    show IoTTemperatureGauge;

class SmartFanPage extends StatefulWidget {
  final String deviceId;
  const SmartFanPage({super.key, this.deviceId = 'esp32-01'});

  @override
  State<SmartFanPage> createState() => _SmartFanPageState();
}

class _SmartFanPageState extends State<SmartFanPage> {
  static const double minSpeed = 150.0;
  static const double maxSpeed = 1000.0;
  static const double minTempScale = 10.0;
  static const double maxTempScale = 40.0;
  static const Duration staleThreshold = Duration(seconds: 8);

  late final DatabaseReference _telemetryRef;
  late final DatabaseReference _controlRef;
  StreamSubscription<DatabaseEvent>? _telemetrySub;
  StreamSubscription<DatabaseEvent>? _controlSub;
  Timer? _staleCheckTimer;

  // Initial snapshot readiness flags
  bool _telemetryLoaded = false;
  bool _controlLoaded = false;

  // Telemetry freshness tracking
  DateTime? _lastTelemetryAt;
  bool _isTelemetryStale = false;

  // Live telemetry from ESP32
  double? _temperature;
  double? _humidity;
  String _status = '---';

  // Local device state synced with Firebase
  bool _fanOn = false;
  double _fanSpeed = 0; // 0 = OFF, 150..1000 = steps/sec
  bool _heaterOn = false;
  String _mode = 'AUTO';
  String _ledStatus = 'OFF';

  bool _isDraggingSlider = false;

  bool get _isLoading => !(_telemetryLoaded && _controlLoaded);
  bool get _isManual => _mode == 'MANUAL';

  @override
  void initState() {
    super.initState();
    final root = FirebaseDatabase.instance.ref('devices/${widget.deviceId}');
    _telemetryRef = root.child('telemetry');
    _controlRef = root.child('control');

    _listenToTelemetry();
    _listenToControl();

    _staleCheckTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _evaluateStaleness();
    });
  }

  @override
  void dispose() {
    _staleCheckTimer?.cancel();
    _telemetrySub?.cancel();
    _controlSub?.cancel();
    super.dispose();
  }

  void _evaluateStaleness() {
    if (!mounted || !_telemetryLoaded) return;
    final stale =
        _lastTelemetryAt == null ||
        DateTime.now().difference(_lastTelemetryAt!) > staleThreshold;
    if (stale != _isTelemetryStale) {
      setState(() => _isTelemetryStale = stale);
    }
  }

  void _applyMode(String? rawMode) {
    if (rawMode == null || rawMode.trim().isEmpty) return;
    final normalized = rawMode.trim().toUpperCase();
    if (normalized == 'AUTO' || normalized == 'MANUAL') {
      _mode = normalized;
    }
  }

  void _refreshLedFromStatus() {
    if (_status == 'HOT') {
      _ledStatus = 'RED LED';
    } else if (_status == 'NORMAL') {
      _ledStatus = 'GREEN LED';
    } else if (_status == 'COLD') {
      _ledStatus = 'BLUE LED';
    } else {
      _ledStatus = 'OFF';
    }
  }

  void _listenToTelemetry() {
    _telemetrySub = _telemetryRef.onValue.listen(
      (event) {
        final data = event.snapshot.value;
        if (!mounted) return;

        setState(() {
          _telemetryLoaded = true;
          if (data is! Map) {
            _isTelemetryStale = true;
            return;
          }

          _lastTelemetryAt = DateTime.now();
          _isTelemetryStale = false;

          _applyMode(data['mode']?.toString());

          final t = data['temperature'];
          final h = data['humidity'];
          _temperature = t is num ? t.toDouble() : null;
          _humidity = h is num ? h.toDouble() : null;
          _status = (data['status'] ?? '---').toString().toUpperCase();

          if (!_isDraggingSlider && data['fanSpeed'] is num) {
            _fanSpeed = (data['fanSpeed'] as num).toDouble().clamp(0, maxSpeed);
            _fanOn = _fanSpeed > 0;
          }

          if (data['heater'] != null) {
            _heaterOn = data['heater'].toString().toUpperCase() == 'ON';
          }

          _refreshLedFromStatus();
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() {
          _telemetryLoaded = true;
          _isTelemetryStale = true;
        });
      },
    );
  }

  void _listenToControl() {
    _controlSub = _controlRef.onValue.listen(
      (event) {
        final data = event.snapshot.value;
        if (!mounted) return;

        setState(() {
          _controlLoaded = true;
          if (data is! Map) return;

          _applyMode(data['mode']?.toString());

          if (_isManual && !_isDraggingSlider) {
            final toggle = (data['fanToggle'] ?? '').toString().toUpperCase();
            if (data['fanSpeed'] is num) {
              _fanSpeed = (data['fanSpeed'] as num).toDouble().clamp(
                0,
                maxSpeed,
              );
              _fanOn = _fanSpeed > 0;
            } else if (toggle == 'ON') {
              _fanOn = true;
              if (_fanSpeed < minSpeed) _fanSpeed = minSpeed;
            } else if (toggle == 'OFF') {
              _fanOn = false;
              _fanSpeed = 0;
            }

            if (data['heater'] != null) {
              _heaterOn = data['heater'].toString().toUpperCase() == 'ON';
            }
          }
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() => _controlLoaded = true);
      },
    );
  }

  void _showAutoLockedNotice() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text(
            'AUTO mode is active. Switch to MANUAL to use manual controls.',
          ),
          duration: Duration(seconds: 2),
        ),
      );
  }

  Future<void> _setFanToggle(bool turnOn) async {
    if (!_isManual) {
      _showAutoLockedNotice();
      return;
    }

    final targetSpeed = turnOn
        ? (_fanSpeed >= minSpeed ? _fanSpeed.round() : minSpeed.round())
        : 0;

    setState(() {
      _fanOn = turnOn;
      _fanSpeed = targetSpeed.toDouble();
    });

    await _controlRef.update({
      'fanToggle': turnOn ? 'ON' : 'OFF',
      'fanSpeed': targetSpeed,
    });
  }

  Future<void> _setHeaterToggle(bool turnOn) async {
    if (!_isManual) {
      _showAutoLockedNotice();
      return;
    }

    setState(() {
      _heaterOn = turnOn;
    });

    await _controlRef.update({'heater': turnOn ? 'ON' : 'OFF'});
  }

  Future<void> _commitFanSpeed(double speed) async {
    if (!_isManual) {
      _showAutoLockedNotice();
      return;
    }

    final rounded = speed.round();
    final turnOn = rounded > 0;

    setState(() {
      _fanSpeed = rounded.toDouble();
      _fanOn = turnOn;
    });

    await _controlRef.update({
      'fanToggle': turnOn ? 'ON' : 'OFF',
      'fanSpeed': rounded,
    });
  }

  Future<void> _toggleAutoMode() async {
    final nextMode = _mode == 'AUTO' ? 'MANUAL' : 'AUTO';
    setState(() {
      _mode = nextMode;
    });
    await _controlRef.update({'mode': nextMode});
  }

  Color _ledBadgeColor() {
    if (_ledStatus.contains('RED')) return Colors.redAccent;
    if (_ledStatus.contains('GREEN')) return Colors.green;
    if (_ledStatus.contains('BLUE')) return Colors.blueAccent;
    return Colors.grey;
  }

  double _tempFraction() {
    if (_temperature == null) return 0.0;
    return ((_temperature! - minTempScale) / (maxTempScale - minTempScale))
        .clamp(0.0, 1.0);
  }

  String _staleSecondsLabel() {
    if (_lastTelemetryAt == null) return 'No telemetry';
    final secs = DateTime.now().difference(_lastTelemetryAt!).inSeconds;
    return 'Stale (${secs}s)';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        title: const Text(
          'Smart Home',
          style: TextStyle(
            fontSize: 30,
            fontWeight: FontWeight.w700,
            color: Colors.black87,
            letterSpacing: -0.5,
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Text(
                //   _status,
                //   style: const TextStyle(
                //     fontSize: 12,
                //     fontWeight: FontWeight.w600,
                //   ),
                // ),
                // const SizedBox(width: 8),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment<bool>(
                      value: false,
                      label: Text(
                        'AUTO',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    ButtonSegment<bool>(
                      value: true,
                      label: Text(
                        'MAN',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                  selected: <bool>{_isManual},
                  showSelectedIcon: false,
                  style: ButtonStyle(
                    visualDensity: VisualDensity.standard,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: WidgetStateProperty.all(
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                    backgroundColor: WidgetStateProperty.resolveWith((states) {
                      if (states.contains(WidgetState.selected)) {
                        return _isManual
                            ? const Color(0xFFE0F2FE)
                            : const Color(0xFFF3F4F6);
                      }
                      return Colors.transparent;
                    }),
                  ),
                  onSelectionChanged: _isLoading
                      ? null
                      : (Set<bool> newSelection) {
                          if (newSelection.first != _isManual) {
                            _toggleAutoMode();
                          }
                        },
                ),
              ],
            ),
          ),
        ],
      ),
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
            child: _isLoading
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(color: Colors.black87),
                        const SizedBox(height: 14),
                        Text(
                          'Syncing ${widget.deviceId} state...',
                          style: TextStyle(
                            fontSize: 13,
                            color: Colors.grey.shade600,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 12,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_isTelemetryStale) ...[
                          Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF3C7).withAlpha(80),
                              borderRadius: BorderRadius.circular(0),
                              border: Border.all(
                                color: const Color(0xFFF59E0B),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  size: 18,
                                  color: Color(0xFFB45309),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${widget.deviceId} telemetry hasn\'t updated recently (${_staleSecondsLabel()}).',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF92400E),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],

                        // New Fan Component
                        ComponentCard(
                          title: "Fan",
                          subtitle: "Control Fan",
                          image: "fan.png",
                          flag: _fanOn,
                          action: _setFanToggle,
                        ),
                        SizedBox(height: 16),
                        // New Heater Componet
                        ComponentCard(
                          title: "Heater",
                          subtitle: "Control Heater",
                          image: "heater.png",
                          flag: _heaterOn,
                          action: (flag) {},
                          // action: _setHeaterToggle(_heaterOn),
                        ),
                        Expanded(
                          child: IoTTemperatureGauge(
                            temperature: _temperature ?? 0, // Points straight into the green room-temp zone
                            humidity:
                                _humidity ??
                                0, // Displays "58%" in the bottom digital box
                            size: 320,
                          ),
                        ),

                        // Bottom Fan Speed Slider (0 .. 1000 steps/sec)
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
                              '${_fanSpeed.round()} stp/s',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: Colors.black87,
                              ),
                            ),
                          ],
                        ),
                        Opacity(
                          opacity: _isManual ? 1.0 : 0.45,
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: Colors.black87,
                              inactiveTrackColor: Colors.grey.shade300,
                              thumbColor: Colors.black87,
                              trackHeight: 3,
                            ),
                            child: Slider(
                              min: 0,
                              max: maxSpeed,
                              value: _fanSpeed.clamp(0, maxSpeed),
                              onChangeStart: _isManual
                                  ? (_) => _isDraggingSlider = true
                                  : null,
                              onChanged: _isManual
                                  ? (val) => setState(() {
                                      _fanSpeed = val;
                                      _fanOn = val > 0;
                                    })
                                  : null,
                              onChangeEnd: _isManual
                                  ? (val) {
                                      _isDraggingSlider = false;
                                      _commitFanSpeed(val);
                                    }
                                  : null,
                            ),
                          ),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Off',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            Text(
                              '${minSpeed.round()}',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            Text(
                              '500',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade600,
                              ),
                            ),
                            Text(
                              '${maxSpeed.round()}',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _PillSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const _PillSwitch({required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 62,
        height: 34,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: value ? Colors.black87 : Colors.grey.shade300,
          borderRadius: BorderRadius.circular(20),
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 180),
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 26,
            height: 26,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}

class _TemperatureRiseArc extends StatelessWidget {
  final double fraction; // 0.0 (cool) -> 1.0 (hot)
  final double? temperature;

  const _TemperatureRiseArc({
    required this.fraction,
    required this.temperature,
  });

  static const double _startAngle = -math.pi * 0.38;
  static const double _sweepAngle = math.pi * 0.76;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Hot',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFFFF4500),
          ),
        ),
        Expanded(
          child: CustomPaint(
            size: Size.infinite,
            painter: _TempGradientArcPainter(
              fraction: fraction,
              hasReading: temperature != null,
            ),
          ),
        ),
        const Text(
          'Cool',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Color(0xFF1E88E5),
          ),
        ),
      ],
    );
  }
}

class _TempGradientArcPainter extends CustomPainter {
  final double fraction;
  final bool hasReading;

  _TempGradientArcPainter({required this.fraction, required this.hasReading});

  static const double _startAngle = -math.pi * 0.38;
  static const double _sweepAngle = math.pi * 0.76;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(-size.width * 0.15, size.height * 0.5);
    final radius = math.min(size.width * 1.15, size.height * 0.46);
    final rect = Rect.fromCircle(center: center, radius: radius);

    final gradient = SweepGradient(
      startAngle: _startAngle,
      endAngle: _startAngle + _sweepAngle,
      colors: const [
        Color(0xFFFF3D00),
        Color(0xFFFF9100),
        Color(0xFF29B6F6),
        Color(0xFF1565C0),
      ],
      stops: const [0.0, 0.35, 0.72, 1.0],
    );

    final trackPaint = Paint()
      ..shader = gradient.createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(rect, _startAngle, _sweepAngle, false, trackPaint);

    if (!hasReading) return;

    final markerAngle = (_startAngle + _sweepAngle) - (_sweepAngle * fraction);
    final markerPos = Offset(
      center.dx + radius * math.cos(markerAngle),
      center.dy + radius * math.sin(markerAngle),
    );

    final markerColor = Color.lerp(
      const Color(0xFF1565C0),
      const Color(0xFFFF3D00),
      fraction,
    )!;

    canvas.drawCircle(markerPos, 8.0, Paint()..color = Colors.white);
    canvas.drawCircle(markerPos, 6.0, Paint()..color = markerColor);
  }

  @override
  bool shouldRepaint(covariant _TempGradientArcPainter oldDelegate) {
    return oldDelegate.fraction != fraction ||
        oldDelegate.hasReading != hasReading;
  }
}
