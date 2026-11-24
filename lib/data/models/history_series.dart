import 'history_point.dart';

/// A plottable sample; `value == null` marks a gap (no data for that span).
class SeriesSample {
  const SeriesSample(this.time, this.value);
  final DateTime time;
  final double? value;

  bool get isGap => value == null;
}

/// Turns raw history into a chart series:
///  1. averages into at most [maxPoints] equal-width time buckets so long
///     ranges stay readable and cheap to render;
///  2. inserts a gap marker wherever consecutive samples are further apart
///     than [gapThreshold] (device was off / offline), so the chart never
///     draws a misleading line across missing data.
///
/// No values are invented: buckets without readings simply produce no sample.
List<SeriesSample> buildSeries(
  List<HistoryPoint> points,
  double Function(HistoryPoint) valueOf, {
  int maxPoints = 300,
  Duration gapThreshold = const Duration(minutes: 3),
}) {
  if (points.isEmpty) return const [];
  final sorted = [...points]..sort((a, b) => a.time.compareTo(b.time));

  List<SeriesSample> samples;
  var effectiveGap = gapThreshold;
  if (sorted.length <= maxPoints) {
    samples = [for (final p in sorted) SeriesSample(p.time, valueOf(p))];
  } else {
    final startMs = sorted.first.time.millisecondsSinceEpoch;
    final spanMs = sorted.last.time.millisecondsSinceEpoch - startMs;
    final bucketMs = (spanMs / maxPoints).ceil().clamp(1, 1 << 62);
    final sums = <int, double>{};
    final counts = <int, int>{};
    final timeSums = <int, int>{};
    for (final p in sorted) {
      final idx = ((p.time.millisecondsSinceEpoch - startMs) ~/ bucketMs).clamp(
        0,
        maxPoints - 1,
      );
      sums[idx] = (sums[idx] ?? 0) + valueOf(p);
      counts[idx] = (counts[idx] ?? 0) + 1;
      timeSums[idx] = (timeSums[idx] ?? 0) + p.time.millisecondsSinceEpoch;
    }
    final keys = sums.keys.toList()..sort();
    samples = [
      for (final k in keys)
        SeriesSample(
          DateTime.fromMillisecondsSinceEpoch(timeSums[k]! ~/ counts[k]!),
          sums[k]! / counts[k]!,
        ),
    ];
    // Adjacent buckets can legitimately be ~2 bucket widths apart.
    final minGap = Duration(milliseconds: bucketMs * 3);
    if (minGap > effectiveGap) effectiveGap = minGap;
  }

  final out = <SeriesSample>[];
  for (final s in samples) {
    if (out.isNotEmpty && s.time.difference(out.last.time) > effectiveGap) {
      out.add(SeriesSample(out.last.time, null));
    }
    out.add(s);
  }
  return out;
}
