import 'package:equatable/equatable.dart';

import 'json_utils.dart';

/// Latest environmental reading published by the ESP32.
///
/// Wire format (MQTT `…/telemetry` and Firebase `telemetry`):
/// `{bootId, seq, ts, temperature, humidity, sensorOk, status}`
/// `ts` is the device's NTP epoch in ms (0 when the device clock is unsynced).
/// `temperature`/`humidity` are null/absent when `sensorOk` is false.
class SensorData extends Equatable {
  const SensorData({
    required this.bootId,
    required this.seq,
    required this.sensorOk,
    required this.status,
    this.ts = 0,
    this.temperature,
    this.humidity,
  });

  // DHT22 operating range; anything outside is treated as invalid.
  static const double minTemp = -40, maxTemp = 80;
  static const double minHumidity = 0, maxHumidity = 100;

  final String bootId;
  final int seq;
  final int ts;
  final double? temperature;
  final double? humidity;
  final bool sensorOk;

  /// COLD / NORMAL / HOT / SENSOR_FAULT / INIT.
  final String status;

  bool get hasReading => sensorOk && temperature != null && humidity != null;

  /// Returns null when the payload is malformed.
  static SensorData? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final bootId = asNonEmptyString(json['bootId']);
    final seq = asInt(json['seq']);
    final sensorOk = asBool(json['sensorOk']);
    if (bootId == null || seq == null || sensorOk == null) return null;

    var t = asFiniteDouble(json['temperature']);
    var h = asFiniteDouble(json['humidity']);
    if (t != null && (t < minTemp || t > maxTemp)) t = null;
    if (h != null && (h < minHumidity || h > maxHumidity)) h = null;
    final ok = sensorOk && t != null && h != null;

    return SensorData(
      bootId: bootId,
      seq: seq,
      ts: asInt(json['ts']) ?? 0,
      temperature: ok ? t : null,
      humidity: ok ? h : null,
      sensorOk: ok,
      status: asNonEmptyString(json['status'])?.toUpperCase() ?? '---',
    );
  }

  /// True if this reading should replace [previous] (newer or from a new boot).
  bool supersedes(SensorData? previous) => isNewer(
    previous == null ? null : (previous.bootId, previous.seq, previous.ts),
    (bootId, seq, ts),
  );

  @override
  List<Object?> get props => [
    bootId,
    seq,
    ts,
    temperature,
    humidity,
    sensorOk,
    status,
  ];
}

/// Ordering rule shared by all device-originated messages.
///
/// Within one boot the monotonic `seq` decides. Across boots (different
/// `bootId`) the device epoch `ts` decides when both clocks are synced, so a
/// late-arriving message from a previous boot cannot overwrite fresh state.
bool isNewer((String, int, int)? previous, (String, int, int) incoming) {
  if (previous == null) return true;
  final (prevBoot, prevSeq, prevTs) = previous;
  final (boot, seq, ts) = incoming;
  if (boot == prevBoot) return seq > prevSeq;
  if (ts > 0 && prevTs > 0) return ts >= prevTs;
  return true;
}
