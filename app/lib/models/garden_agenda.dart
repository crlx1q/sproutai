import '../core/sprout_core.dart';
import 'models.dart';

/// Rendering adapter for the shared Rust task classifier. The API supplies
/// each plant's due flags; no second Dart classifier or local clock.
enum CareGroup {
  all('pending', 'Все'),
  water('thirsty', 'Полив'),
  feed('fertilizer', 'Подкормка'),
  photo('checkups', 'Фото');

  const CareGroup(this.key, this.title);
  final String key;
  final String title;
}

final class GardenAgenda {
  GardenAgenda(List<Plant> plants)
    : _plants = plants,
      _groups = SproutCore.call<Map>('tasks', [
        for (final p in plants)
          (p.needsWater ? 1 : 0) |
              (p.needsFertilizer ? 2 : 0) |
              (p.needsCheckup ? 4 : 0),
      ]);
  final List<Plant> _plants;
  final Map _groups;
  List<Plant> plants(CareGroup group) => [
    for (final i in (_groups[group.key] as List).cast<int>()) _plants[i],
  ];
  int count(CareGroup group) => (_groups[group.key] as List).length;
  int get actions => _groups['count'] as int;
}
