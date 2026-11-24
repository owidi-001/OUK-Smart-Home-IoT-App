import 'package:flutter_test/flutter_test.dart';
import 'package:smart_home/data/models/history_point.dart';
import 'package:smart_home/data/models/history_series.dart';
import 'package:smart_home/state/cubit/history_cubit.dart';
import 'package:smart_home/state/states/history_state.dart';

import 'support/fakes.dart';

HistoryPoint p(DateTime t, double temp) =>
    HistoryPoint(time: t, temperature: temp, humidity: 50);

void main() {
  final t0 = DateTime(2026, 11, 24, 10);

  group('buildSeries', () {
    test('empty input -> empty series', () {
      expect(buildSeries(const [], (p) => p.temperature), isEmpty);
    });

    test('regular samples kept as-is, sorted', () {
      final pts = [p(t0.add(const Duration(minutes: 1)), 21), p(t0, 20)];
      final s = buildSeries(pts, (p) => p.temperature);
      expect(s.map((e) => e.value), [20, 21]);
    });

    test('gap larger than threshold is marked, nothing interpolated', () {
      final pts = [
        p(t0, 20),
        p(t0.add(const Duration(minutes: 1)), 21),
        p(t0.add(const Duration(minutes: 30)), 25),
      ];
      final s = buildSeries(pts, (p) => p.temperature);
      expect(s.map((e) => e.value), [20, 21, null, 25]);
      expect(s.where((e) => !e.isGap), hasLength(3));
    });

    test('downsamples to at most maxPoints buckets with averaged values', () {
      final pts = [
        for (var i = 0; i < 1000; i++)
          p(t0.add(Duration(minutes: i)), i.isEven ? 20 : 22),
      ];
      final s = buildSeries(pts, (p) => p.temperature, maxPoints: 100);
      final real = s.where((e) => !e.isGap).toList();
      expect(real.length, lessThanOrEqualTo(100));
      expect(s.any((e) => e.isGap), isFalse);
      for (final e in real) {
        expect(e.value, inInclusiveRange(20, 22));
      }
    });
  });

  group('HistoryCubit', () {
    test('loaded with data', () async {
      final repo = FakeHistoryRepository(result: [p(t0, 20)]);
      final cubit = HistoryCubit(repo, clock: () => t0);
      await cubit.load();
      expect(cubit.state.status, HistoryStatus.loaded);
      expect(repo.requestedFrom.single, t0.subtract(const Duration(hours: 6)));
      await cubit.close();
    });

    test('empty dataset', () async {
      final cubit = HistoryCubit(FakeHistoryRepository(), clock: () => t0);
      await cubit.load(HistoryRange.hour1);
      expect(cubit.state.status, HistoryStatus.empty);
      expect(cubit.state.range, HistoryRange.hour1);
      await cubit.close();
    });

    test('retrieval failure surfaces an error', () async {
      final cubit = HistoryCubit(
        FakeHistoryRepository(error: Exception('permission denied')),
        clock: () => t0,
      );
      await cubit.load();
      expect(cubit.state.status, HistoryStatus.error);
      expect(cubit.state.error, contains('permission denied'));
      await cubit.close();
    });
  });
}
