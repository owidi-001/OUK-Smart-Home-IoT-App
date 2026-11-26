import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../data/models/history_series.dart';
import '../state/cubit/history_cubit.dart';
import '../state/states/history_state.dart';
import '../utils/painter_options.dart' show TopographicPainter;
import '../widgets/history_line_chart.dart';

/// Temperature + humidity history from Firebase `devices/{id}/history`.
class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  static const _muted = Color(0xFF757575); // grey.shade600

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: Colors.black87,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        title: const Text(
          'History',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: Colors.black87,
            letterSpacing: -0.5,
          ),
        ),
        actions: [
          BlocBuilder<HistoryCubit, HistoryState>(
            buildWhen: (a, b) => a.status != b.status,
            builder: (context, state) => IconButton(
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
              onPressed: state.status == HistoryStatus.loading
                  ? null
                  : () => context.read<HistoryCubit>().load(),
            ),
          ),
        ],
      ),
      // Same contour background as the home page.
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
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                children: [
                  const _RangeSelector(),
                  const SizedBox(height: 12),
                  Expanded(
                    child: BlocBuilder<HistoryCubit, HistoryState>(
                      builder: (context, state) => switch (state.status) {
                        HistoryStatus.loading => const Center(
                          child: CircularProgressIndicator(),
                        ),
                        HistoryStatus.error => _Message(
                          icon: Icons.cloud_off,
                          text: state.error ?? 'Could not load history.',
                          onRetry: () => context.read<HistoryCubit>().load(),
                        ),
                        HistoryStatus.empty => _Message(
                          icon: Icons.insights_outlined,
                          text:
                              'No readings logged in the last ${state.range.label}.\n'
                              'History is recorded once a minute while the device '
                              'is running.',
                          onRetry: () => context.read<HistoryCubit>().load(),
                        ),
                        HistoryStatus.loaded => _Charts(state: state),
                      },
                    ),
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

class _RangeSelector extends StatelessWidget {
  const _RangeSelector();

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<HistoryCubit, HistoryState>(
      buildWhen: (a, b) => a.range != b.range,
      builder: (context, state) => SegmentedButton<HistoryRange>(
        showSelectedIcon: false,
        segments: [
          for (final r in HistoryRange.values)
            ButtonSegment(value: r, label: Text(r.label)),
        ],
        selected: {state.range},
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected)
                ? Colors.white
                : Colors.black54,
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected)
                ? const Color(0xFFD68D54)
                : Colors.white.withValues(alpha: 0.6),
          ),
          side: WidgetStateProperty.all(
            BorderSide(color: Colors.grey.shade300),
          ),
        ),
        onSelectionChanged: (s) => context.read<HistoryCubit>().load(s.first),
      ),
    );
  }
}

class _Charts extends StatelessWidget {
  const _Charts({required this.state});
  final HistoryState state;

  @override
  Widget build(BuildContext context) {
    final from = state.from!;
    final to = state.to!;
    final showDate = state.range.duration > const Duration(hours: 24);
    // Device logs every 60 s; > 3 missed samples is treated as a gap.
    final temp = buildSeries(state.points, (p) => p.temperature);
    final hum = buildSeries(state.points, (p) => p.humidity);

    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth > 720;
        final tempChart = HistoryLineChart(
          title: 'Temperature',
          unit: '°C',
          samples: temp,
          from: from,
          to: to,
          color: const Color(0xFFFB8C00),
          band: (23, 25), // firmware comfort band (24 ± 1 °C)
          showDate: showDate,
        );
        final humChart = HistoryLineChart(
          title: 'Relative humidity',
          unit: '%',
          samples: hum,
          from: from,
          to: to,
          color: const Color(0xFF0288D1),
          fixedMinY: 0,
          fixedMaxY: 100,
          showDate: showDate,
          decimals: 0,
        );
        final caption = Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            '${state.points.length} readings · gaps mean the device was offline',
            style: const TextStyle(color: HistoryPage._muted, fontSize: 11),
          ),
        );
        if (wide) {
          return Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(child: tempChart),
                    const SizedBox(width: 12),
                    Expanded(child: humChart),
                  ],
                ),
              ),
              caption,
            ],
          );
        }
        return Column(
          children: [
            Expanded(child: tempChart),
            const SizedBox(height: 12),
            Expanded(child: humChart),
            caption,
          ],
        );
      },
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.onRetry});
  final IconData icon;
  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: HistoryPage._muted, size: 40),
          const SizedBox(height: 12),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: HistoryPage._muted),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ],
      ),
    );
  }
}
