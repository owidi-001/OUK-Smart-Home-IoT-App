import 'dart:async';

import 'package:firebase_database/firebase_database.dart';

import '../models/device_command.dart';
import '../models/json_utils.dart';

/// Owns every Firebase RTDB reference used by the app. Returns raw maps;
/// parsing/validation is the repository's job.
///
/// Layout under `devices/{deviceId}` (see README):
///  - `state`     ESP32-written confirmed state (+ `lastAck`, `serverTs`)
///  - `telemetry` ESP32-written latest sensor reading (+ `serverTs`)
///  - `control/{mode|fan|heater}` app-written commands (fallback channel)
///  - `history/{pushId}` ESP32-appended `{t,h,ts}` log
class FirebaseService {
  FirebaseService({required this.root, FirebaseDatabase? database})
    : _db = database ?? FirebaseDatabase.instance;

  final String root;
  final FirebaseDatabase _db;

  DatabaseReference get _rootRef => _db.ref(root);

  Stream<Map<String, dynamic>?> stateStream() =>
      _rootRef.child('state').onValue.map((e) => asJsonMap(e.snapshot.value));

  Stream<Map<String, dynamic>?> telemetryStream() => _rootRef
      .child('telemetry')
      .onValue
      .map((e) => asJsonMap(e.snapshot.value));

  /// RTDB's own socket state (`.info/connected`).
  Stream<bool> connectedStream() =>
      _db.ref('.info/connected').onValue.map((e) => e.snapshot.value == true);

  /// Estimated (server time - local time) in ms; used to correct command
  /// timestamps and judge heartbeat freshness despite phone clock skew.
  Stream<int> serverTimeOffsetStream() => _db
      .ref('.info/serverTimeOffset')
      .onValue
      .map((e) => asInt(e.snapshot.value) ?? 0);

  /// Writes a command into its per-target slot. Overwrites the slot, so an
  /// old command can never be queued behind a new one.
  Future<void> writeCommand(DeviceCommand cmd) => _rootRef
      .child('control')
      .child(cmd.target.wire)
      .set(cmd.toJson())
      .timeout(const Duration(seconds: 5));

  /// History records with `ts >= fromMs`, newest [limit] only.
  /// Requires `".indexOn": ["ts"]` on `history` for server-side filtering.
  Future<List<Map<String, dynamic>>> fetchHistory({
    required int fromMs,
    required int limit,
  }) async {
    final snap = await _rootRef
        .child('history')
        .orderByChild('ts')
        .startAt(fromMs)
        .limitToLast(limit)
        .get()
        .timeout(const Duration(seconds: 15));
    final out = <Map<String, dynamic>>[];
    for (final child in snap.children) {
      final m = asJsonMap(child.value);
      if (m != null) out.add(m);
    }
    return out;
  }
}
