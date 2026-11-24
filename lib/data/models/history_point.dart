import 'package:equatable/equatable.dart';

import 'json_utils.dart';
import 'sensor_data.dart';

/// One logged reading from Firebase `history/{pushId}`:
/// `{t: °C, h: %RH, ts: server epoch ms}`.
class HistoryPoint extends Equatable {
  const HistoryPoint({
    required this.time,
    required this.temperature,
    required this.humidity,
  });

  final DateTime time;
  final double temperature;
  final double humidity;

  /// Rejects malformed or physically impossible records instead of plotting
  /// them.
  static HistoryPoint? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final ts = asInt(json['ts']);
    final t = asFiniteDouble(json['t']);
    final h = asFiniteDouble(json['h']);
    if (ts == null || ts <= 0 || t == null || h == null) return null;
    if (t < SensorData.minTemp || t > SensorData.maxTemp) return null;
    if (h < SensorData.minHumidity || h > SensorData.maxHumidity) return null;
    return HistoryPoint(
      time: DateTime.fromMillisecondsSinceEpoch(ts),
      temperature: t,
      humidity: h,
    );
  }

  @override
  List<Object?> get props => [time, temperature, humidity];
}
