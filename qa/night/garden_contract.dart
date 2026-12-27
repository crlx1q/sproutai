// Standalone Dart, real production read-memory and date helper.
// No Flutter test doubles are substituted for the production logic here.
import 'dart:async';
import 'dart:io';
import '../../app/lib/core/garden_read.dart';

void require(bool ok, String name) {
  if (!ok) throw StateError(name);
  stdout.writeln('OK: $name');
}

Future<void> main() async {
  final t = DateTime.utc(2026, 3, 7, 11);
  final mem = GardenReadMemory<String>(clock: () => t);
  Future<List<String>> get(int id, Future<List<String>> Function() req) =>
      mem.read(ticket: id, request: req, transient: (e) => e == 'offline');
  final first = await get(mem.begin('1:A'), () async => ['Фикус']);
  require(
    first is GardenView<String> && !first.stale && first.checkedAt == t,
    'first confirmed read',
  );
  final cached = await get(mem.begin('1:A'), () async => throw 'offline');
  require(
    cached is GardenView<String> &&
        cached.stale &&
        cached.single == 'Фикус' &&
        cached.checkedAt == t,
    'loss after successful read preserves exact snapshot',
  );
  try {
    await get(mem.begin('1:A'), () async => throw 'forbidden');
    throw StateError('must deny');
  } catch (e) {
    require(e == 'forbidden', 'permission failure is never stale success');
  }
  try {
    await get(mem.begin('1:A'), () async => throw 'offline');
    throw StateError('must not reuse forbidden content');
  } catch (e) {
    require(e == 'offline', 'forbidden content purged');
  }
  await get(mem.begin('1:A'), () async => ['old']);
  final old = Completer<List<String>>();
  final slow = get(mem.begin('1:A'), () => old.future);
  final current = await get(mem.begin('1:A'), () async => ['new']);
  old.complete(['stale response']);
  require(
    (await slow).isEmpty && current.single == 'new',
    'late previous request ignored',
  );
  final switched = Completer<List<String>>();
  final abandoned = get(mem.begin('1:A'), () => switched.future);
  await get(mem.begin('2:B'), () async => ['plant B']);
  switched.complete(['late A']);
  require(
    (await abandoned).isEmpty &&
        (await get(mem.begin('2:B'), () async => throw 'offline')).single ==
            'plant B',
    'account switch isolation',
  );
  mem.begin(null);
  try {
    await get(mem.begin('3:B'), () async => throw 'offline');
    throw StateError('must not restore prior session');
  } catch (e) {
    require(e == 'offline', 'logout clears memory even for same user');
  }
  require(
    localDayDistance(DateTime(2026, 3, 8, 0, 15), DateTime(2026, 3, 9, 0, 5)) ==
        1,
    'spring DST counts calendar dates',
  );
  require(
    localDayDistance(
          DateTime(2026, 11, 1, 0, 5),
          DateTime(2026, 11, 1, 23, 55),
        ) ==
        0,
    'fall DST counts one long local date as today',
  );
  require(
    localDayDistance(
          DateTime(2026, 8, 17, 23, 56),
          DateTime(2026, 8, 18, 0, 4),
        ) ==
        1,
    'across midnight: yesterday eight minutes later',
  );
  require(
    localDayDistance(DateTime(2026, 12, 31, 23), DateTime(2027, 1, 1, 0)) == 1,
    'new year',
  );
  require(
    localDayDistance(
          DateTime(2026, 10, 31, 23, 55),
          DateTime(2026, 10, 31, 23, 55).toUtc(),
        ) ==
        0,
    'same instant as local and UTC',
  );
}
