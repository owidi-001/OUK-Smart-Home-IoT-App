import 'package:equatable/equatable.dart';

import '../../data/models/history_point.dart';

enum HistoryRange {
  hour1('1H', Duration(hours: 1)),
  hours6('6H', Duration(hours: 6)),
  hours24('24H', Duration(hours: 24)),
  days7('7D', Duration(days: 7));

  const HistoryRange(this.label, this.duration);
  final String label;
  final Duration duration;
}

enum HistoryStatus { loading, loaded, empty, error }

class HistoryState extends Equatable {
  const HistoryState({
    this.range = HistoryRange.hours6,
    this.status = HistoryStatus.loading,
    this.points = const [],
    this.from,
    this.to,
    this.error,
  });

  final HistoryRange range;
  final HistoryStatus status;
  final List<HistoryPoint> points;
  final DateTime? from;
  final DateTime? to;
  final String? error;

  @override
  List<Object?> get props => [range, status, points, from, to, error];
}
