import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api.dart';
import '../core/config.dart';
import '../core/garden_read.dart';
import '../models/models.dart';
import '../models/weekly_history.dart';
import '../services/push_service.dart';
import 'auth_provider.dart';

final plantsProvider = AsyncNotifierProvider<PlantsNotifier, List<Plant>>(
  PlantsNotifier.new,
);

class PlantsNotifier extends AsyncNotifier<List<Plant>> {
  ApiClient get _api => ref.read(apiProvider);
  int _request = 0;
  final _memory = GardenReadMemory<Plant>();

  @override
  Future<List<Plant>> build() {
    final userId = ref.watch(
      authProvider.select((auth) => auth is AuthLoggedIn ? auth.user.id : null),
    );
    final revision = _request = _memory.begin(
      userId == null ? null : '${_api.sessionRevision}:$userId',
    );
    return userId == null ? Future.value([]) : _fetch(revision);
  }

  String? get _userId {
    final auth = ref.read(authProvider);
    return auth is AuthLoggedIn ? auth.user.id : null;
  }

  Future<List<Plant>> _fetch(int revision) async {
    final userId = _userId;
    if (userId == null) return [];
    final plants = await _memory.read(
      ticket: revision,
      transient: isTemporaryReadError,
      request: () async {
        final res = await _api.dio.get('/api/plants');
        return (res.data['plants'] as List)
            .map((e) => Plant.fromJson(e as Map<String, dynamic>))
            .toList();
      },
    );
    if (!ref.mounted || _userId != userId || revision != _request) return [];
    // A stale snapshot must never re-arm last session's notification cycles.
    if (plants is! GardenView<Plant> || !plants.stale) {
      await PushService.instance.syncReminders(plants);
    }
    if (!ref.mounted || _userId != userId || revision != _request) return [];
    return plants;
  }

  Future<void> reload() async {
    final userId = _userId;
    final revision = _request = _memory.begin(
      userId == null ? null : '${_api.sessionRevision}:$userId',
    );
    try {
      final plants = await _fetch(revision);
      if (ref.mounted && revision == _request && userId == _userId) {
        state = AsyncData(plants);
      }
    } catch (error, stack) {
      if (ref.mounted && revision == _request && userId == _userId) {
        state = AsyncError(error, stack);
      }
      rethrow;
    }
  }

  Future<void> _reloadAfterMutation() async {
    try {
      await reload();
    } catch (_) {
      // The write succeeded. A failed refresh must not invite a duplicate write.
    }
  }

  Future<Plant> addPlant({
    required String name,
    String? species,
    String location = 'indoor',
    MultipartFile? photo,
    Map<String, dynamic>? care,
    String origin = 'existing',
    String? stage,
    DateTime? plantedAt,
    String? growthGoal,
  }) async {
    final form = FormData.fromMap({
      'name': name,
      if (species != null) 'species': species,
      'location': location,
      'origin': origin,
      if (stage != null) 'stage': stage,
      if (plantedAt != null) 'plantedAt': plantedAt.toUtc().toIso8601String(),
      if (growthGoal != null && growthGoal.isNotEmpty) 'growthGoal': growthGoal,
      if (photo != null) 'photo': photo,
      if (care != null) 'care': jsonEncode(care),
    });
    final res = await _api.dio.post('/api/plants', data: form);
    if (photo != null && ref.mounted) ref.invalidate(scanQuotaProvider);
    await _reloadAfterMutation();
    return Plant.fromJson(res.data['plant'] as Map<String, dynamic>);
  }

  Future<void> water(
    String plantId, {
    DateTime? observed,
    bool guard = false,
  }) => _markCare(plantId, 'water', observed, guard);

  Future<void> fertilize(
    String plantId, {
    DateTime? observed,
    bool guard = false,
  }) => _markCare(plantId, 'fertilize', observed, guard);

  Future<void> _markCare(
    String id,
    String action,
    DateTime? observed,
    bool guard,
  ) async {
    try {
      await _api.dio.post(
        '/api/plants/$id/$action',
        // The original server expects an unguarded mutation. Never retry writes.
        data: guard && _api.dio.options.baseUrl != ApiConfig.originalServer
            ? {'observedAt': observed?.toUtc().toIso8601String()}
            : null,
      );
    } on DioException catch (error) {
      if (ref.mounted &&
          (isTemporaryReadError(error) || error.response?.statusCode == 409)) {
        ref.invalidate(plantDetailsProvider(id));
      }
      rethrow;
    }
    await _reloadAfterMutation();
    if (ref.mounted) ref.invalidate(plantDetailsProvider(id));
  }

  Future<void> snooze(String plantId, String type, {int days = 1}) async {
    await _api.dio.post(
      '/api/plants/$plantId/care/snooze',
      data: {'type': type, 'days': days},
    );
    await _reloadAfterMutation();
    if (ref.mounted) ref.invalidate(plantDetailsProvider(plantId));
  }

  Future<void> updatePlant(String plantId, Map<String, dynamic> data) async {
    await _api.dio.patch('/api/plants/$plantId', data: data);
    await _reloadAfterMutation();
    if (ref.mounted) ref.invalidate(plantDetailsProvider(plantId));
  }

  Future<void> addJournal(
    String plantId, {
    String note = '',
    MultipartFile? photo,
    bool analyze = true,
    String kind = 'progress',
  }) async {
    await _api.dio.post(
      '/api/plants/$plantId/journal',
      data: FormData.fromMap({
        'note': note,
        'kind': kind,
        'analyze': analyze.toString(),
        if (photo != null) 'photo': photo,
      }),
    );
    await _reloadAfterMutation();
    if (ref.mounted) ref.invalidate(plantDetailsProvider(plantId));
    if (ref.mounted) ref.invalidate(scanQuotaProvider);
  }

  Future<int> waterAll() async {
    final res = await _api.dio.post('/api/plants/water-all');
    if (ref.mounted) ref.invalidate(plantDetailsProvider);
    await _reloadAfterMutation();
    return (res.data['watered'] ?? 0) as int;
  }

  Future<void> deletePlant(String plantId) async {
    await _api.dio.delete('/api/plants/$plantId');
    await _reloadAfterMutation();
  }

  /// Плановый ИИ-чекап: отправляем свежее фото, ИИ обновляет состояние
  /// растения и добавляет запись в историю. Возвращает тело ответа.
  Future<Map<String, dynamic>> checkup(
    String plantId,
    MultipartFile photo, {
    String? note,
  }) async {
    final form = FormData.fromMap({
      'photo': photo,
      if (note != null && note.isNotEmpty) 'note': note,
    });
    final res = await _api.dio.post('/api/plants/$plantId/checkup', data: form);
    await _reloadAfterMutation();
    if (ref.mounted) ref.invalidate(plantDetailsProvider(plantId));
    if (ref.mounted) ref.invalidate(scanQuotaProvider);
    return res.data as Map<String, dynamic>;
  }
}

class PlantDetails {
  PlantDetails({
    required this.plant,
    required this.journal,
    required this.reminders,
    this.weeklyHistory = const [],
  });

  final Plant plant;
  final List<JournalEntry> journal;
  final List<Reminder> reminders;
  final List<PlantWeek> weeklyHistory;
}

final plantDetailsProvider = FutureProvider.autoDispose
    .family<PlantDetails, String>((ref, plantId) async {
      ref.watch(
        authProvider.select(
          (auth) => auth is AuthLoggedIn ? auth.user.id : null,
        ),
      );
      final api = ref.watch(apiProvider);
      final res = await api.dio.get('/api/plants/$plantId');
      return PlantDetails(
        plant: Plant.fromJson(res.data['plant'] as Map<String, dynamic>),
        journal: (res.data['journal'] as List)
            .map((e) => JournalEntry.fromJson(e as Map<String, dynamic>))
            .toList(),
        reminders: (res.data['reminders'] as List)
            .map((e) => Reminder.fromJson(e as Map<String, dynamic>))
            .toList(),
        weeklyHistory: ((res.data['weeklyHistory'] ?? []) as List)
            .map((e) => PlantWeek.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
    });

final scanQuotaProvider = FutureProvider.autoDispose<ScanQuota>((ref) async {
  ref.watch(
    authProvider.select((auth) => auth is AuthLoggedIn ? auth.user.id : null),
  );
  final api = ref.watch(apiProvider);
  final res = await api.dio.get('/api/scan/quota');
  return ScanQuota.fromJson(res.data as Map<String, dynamic>);
});
