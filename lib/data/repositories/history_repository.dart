import '../models/history_point.dart';
import '../services/firebase_service.dart';

/// Reads logged readings from Firebase `history`. The ESP32 appends one record
/// per minute, so 7 days ≈ 10k records; [maxRecords] caps the download.
class HistoryRepository {
  HistoryRepository(this._firebase, {this.maxRecords = 2000});

  final FirebaseService _firebase;
  final int maxRecords;

  Future<List<HistoryPoint>> fetch({required DateTime from}) async {
    final raw = await _firebase.fetchHistory(
      fromMs: from.millisecondsSinceEpoch,
      limit: maxRecords,
    );
    final points =
        raw
            .map(HistoryPoint.fromJson)
            .whereType<HistoryPoint>()
            .where((p) => !p.time.isBefore(from))
            .toList()
          ..sort((a, b) => a.time.compareTo(b.time));
    return points;
  }
}
