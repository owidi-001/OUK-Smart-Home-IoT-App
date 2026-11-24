/// Helpers for defensively reading loosely-typed JSON coming from MQTT
/// payloads or Firebase snapshots (which deliver `Map<Object?, Object?>`).
library;

import 'dart:convert';

/// Converts any map-like value into `Map<String, dynamic>`, or null.
Map<String, dynamic>? asJsonMap(Object? value) {
  if (value is! Map) return null;
  final out = <String, dynamic>{};
  for (final entry in value.entries) {
    final key = entry.key;
    if (key is! String) return null;
    out[key] = entry.value;
  }
  return out;
}

/// Decodes a JSON object string; returns null on malformed input.
Map<String, dynamic>? decodeJsonObject(String raw) {
  try {
    return asJsonMap(jsonDecode(raw));
  } on FormatException {
    return null;
  }
}

double? asFiniteDouble(Object? v) {
  if (v is! num) return null;
  final d = v.toDouble();
  return d.isFinite ? d : null;
}

int? asInt(Object? v) {
  if (v is int) return v;
  if (v is double && v.isFinite && v == v.roundToDouble()) return v.toInt();
  return null;
}

bool? asBool(Object? v) => v is bool ? v : null;

String? asNonEmptyString(Object? v) =>
    v is String && v.trim().isNotEmpty ? v.trim() : null;
