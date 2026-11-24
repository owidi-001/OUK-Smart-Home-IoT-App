import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/repositories/history_repository.dart';
import '../states/history_state.dart';

class HistoryCubit extends Cubit<HistoryState> {
  HistoryCubit(this._repo, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now,
      super(const HistoryState());

  final HistoryRepository _repo;
  final DateTime Function() _clock;
  int _request = 0;

  Future<void> load([HistoryRange? range]) async {
    final r = range ?? state.range;
    final to = _clock();
    final from = to.subtract(r.duration);
    final request = ++_request;
    emit(
      HistoryState(range: r, status: HistoryStatus.loading, from: from, to: to),
    );
    try {
      final points = await _repo.fetch(from: from);
      // Ignore results of a superseded request (user switched range).
      if (isClosed || request != _request) return;
      emit(
        HistoryState(
          range: r,
          status: points.isEmpty ? HistoryStatus.empty : HistoryStatus.loaded,
          points: points,
          from: from,
          to: to,
        ),
      );
    } on Object catch (e) {
      if (isClosed || request != _request) return;
      emit(
        HistoryState(
          range: r,
          status: HistoryStatus.error,
          from: from,
          to: to,
          error: e is TimeoutException
              ? 'Timed out loading history. Check your connection.'
              : 'Could not load history ($e).',
        ),
      );
    }
  }
}
