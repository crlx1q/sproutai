import '../core/sprout_core.dart';
import 'models.dart';

class PlantWeek {
  const PlantWeek({
    required this.weekStart,
    required this.weekEnd,
    required this.weekNumber,
    required this.status,
    required this.entries,
  });

  final DateTime weekStart;
  final DateTime weekEnd;
  final int weekNumber;
  final String status;
  final List<JournalEntry> entries;

  List<JournalEntry> get photos =>
      entries.where((entry) => entry.photoUrl?.isNotEmpty == true).toList();

  JournalEntry? get latestPhoto => photos.isEmpty ? null : photos.last;

  factory PlantWeek.fromJson(Map<String, dynamic> json) {
    final entries =
        ((json['entries'] ?? []) as List)
            .map(
              (value) =>
                  JournalEntry.fromJson(Map<String, dynamic>.from(value)),
            )
            .toList()
          ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return PlantWeek(
      weekStart: DateTime.parse(json['weekStart'] as String),
      weekEnd: DateTime.parse(json['weekEnd'] as String),
      weekNumber: (json['weekNumber'] as num).toInt(),
      status: (json['status'] ?? 'upcoming') as String,
      entries: entries,
    );
  }
}

/// Compatibility with an older server. Missing photos stay missing; a note or
/// the current cover image must never be presented as a historical photograph.
List<PlantWeek> buildWeeklyHistory(
  Plant plant,
  List<JournalEntry> journal, {
  DateTime? now,
}) {
  final weeks = SproutCore.call<List>('weeks', {
    'now': (now ?? DateTime.now()).millisecondsSinceEpoch,
    'start': plant.createdAt?.millisecondsSinceEpoch,
    'notes': true,
    'entries': [
      for (final item in journal)
        [
          item.createdAt.millisecondsSinceEpoch,
          item.photoUrl?.isNotEmpty == true,
        ],
    ],
  });
  return List.generate(weeks.length, (index) {
    final row = weeks[index] as List;
    return PlantWeek(
      weekNumber: index + 1,
      weekStart: DateTime.fromMillisecondsSinceEpoch(
        row[0] as int,
        isUtc: true,
      ),
      weekEnd: DateTime.fromMillisecondsSinceEpoch(row[1] as int, isUtc: true),
      status: row[2] as String,
      entries: [for (final i in (row[3] as List).cast<int>()) journal[i]],
    );
  });
}

String healthTrendLabel(String? trend) => switch (trend) {
  'up' => 'Улучшается',
  'down' => 'Стало хуже',
  'same' => 'Без заметных изменений',
  _ => 'Первая оценка',
};

String plantHealthLabel(String status) => switch (status) {
  'thriving' => 'Проблем не обнаружено',
  'needs_attention' => 'Есть проблемы',
  'sick' => 'Нужно лечение',
  _ => 'Нужна проверка',
};
