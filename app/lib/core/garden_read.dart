// The most recent authenticated garden stays in RAM only while this session
// lives. Stale snapshots are explicitly marked; no credentials or plants are
// written to disk. An old or superseded request cannot enter the new session.
import 'dart:collection';
import 'sprout_core.dart';

class GardenView<T> extends UnmodifiableListView<T> {
  GardenView(Iterable<T> entries, {required this.checkedAt, this.stale = false})
    : super(List<T>.unmodifiable(entries));

  final DateTime checkedAt;
  final bool stale;
}

class GardenReadMemory<T> {
  String? _owner;
  int _generation = 0;
  GardenView<T>? _latest;
  final DateTime Function() _clock;

  GardenReadMemory({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  int begin(String? owner) {
    if (_owner != owner || owner == null) _latest = null;
    _owner = owner;
    return ++_generation;
  }

  Future<List<T>> read({
    required int ticket,
    required Future<List<T>> Function() request,
    required bool Function(Object) transient,
  }) async {
    if (_owner == null || ticket != _generation) return const [];
    try {
      final rows = await request();
      if (_owner == null || ticket != _generation) return const [];
      return _latest = GardenView(rows, checkedAt: _clock().toUtc());
    } catch (e) {
      if (_owner == null || ticket != _generation) return const [];
      final prior = _latest;
      if (transient(e) && prior != null) {
        return GardenView(prior, checkedAt: prior.checkedAt, stale: true);
      }
      if (!transient(e)) _latest = null;
      rethrow;
    }
  }
}

// Count local calendar midnights, not complete 24-hour periods. Works across
// offset changes as well as midnight in countries without DST.
int localDayDistance(DateTime from, DateTime to) {
  final a = from.toLocal(), b = to.toLocal();
  return SproutCore.call<int>('civilDayDistance', [
    [a.year, a.month, a.day],
    [b.year, b.month, b.day],
  ]);
}
