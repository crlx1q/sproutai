import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_ai/core/api.dart';
import 'package:sprout_ai/core/sprout_core.dart';
import 'package:sprout_ai/models/models.dart';
import 'package:sprout_ai/providers/auth_provider.dart';
import 'package:sprout_ai/providers/community_provider.dart';
import 'package:sprout_ai/providers/plants_provider.dart';

// A temporary token vault is all that replaces Android here. The production
// providers, Dio, both Rust backends and MongoDB are connected end to end.
class _Vault extends TokenStorage {
  String? access;
  String? refresh;
  @override
  Future<String?> get accessToken async => access;
  @override
  Future<String?> get refreshToken async => refresh;
  @override
  Future<void> save(String a, String r) async {
    access = a;
    refresh = r;
  }

  @override
  Future<void> clear() async {
    access = null;
    refresh = null;
  }
}

void main() {
  test(
    'Real Flutter providers → HTTP → MongoDB, native Rust client',
    () async {
      final endpoint = Platform.environment['SPROUT_TEST_API']!;
      final url = Uri.parse(endpoint);
      if (url.host != '127.0.0.1' || url.scheme != 'http' || !url.hasPort) {
        throw StateError('Only an isolated local fixture may be tested.');
      }
      final vault = _Vault();
      Dio dio() => Dio(
        BaseOptions(
          baseUrl: endpoint,
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      final api = ApiClient(vault, client: dio(), refreshClient: dio());
      final c = ProviderContainer(
        overrides: [
          tokenStorageProvider.overrideWithValue(vault),
          apiProvider.overrideWithValue(api),
        ],
      );
      addTearDown(() {
        c.dispose();
        api.dio.close(force: true);
      });
      final backend = await api.dio.get('/api/health');
      expect(backend.data['ok'], isTrue);
      if (Platform.environment['SPROUT_REFERENCE_BACKEND'] == '1') {
        expect(backend.data.containsKey('engine'), isFalse);
      } else {
        expect(
          backend.data['engine']['version'],
          SproutCore.call<Map>('info', {})['version'],
        );
      }
      final restored = Completer<void>();
      c.listen(authProvider, (_, value) {
        if (value is AuthLoggedOut && !restored.isCompleted) {
          restored.complete();
        }
      }, fireImmediately: true);
      await restored.future.timeout(const Duration(seconds: 3));
      final auth = c.read(authProvider.notifier);
      final pass = Platform.environment['SPROUT_TEST_PASS']!;
      const email = 'mobile@example.test';
      await auth.register('Мой сад', email, pass);
      expect((c.read(authProvider) as AuthLoggedIn).user.name, 'Мой сад');
      await auth.logout();
      expect(vault.refresh, isNull);
      await auth.login(email, pass);
      expect((c.read(authProvider) as AuthLoggedIn).user.email, email);
      vault.access = 'expired';
      expect(await c.read(plantsProvider.future), isEmpty);
      expect(vault.access, isNot('expired'));
      final file = Platform.environment['SPROUT_TEST_IMAGE']!;
      final photo = await MultipartFile.fromFile(file, filename: 'scan.jpg');
      final upload = FormData.fromMap({'image': photo});
      final response = await api.dio.post('/api/scan', data: upload);
      final scanned = ScanOutcome.fromJson(response.data);
      expect(scanned.isPlant, isTrue);
      expect(scanned.healthScore, 69);
      expect(scanned.scansRemaining, 4);
      final plants = c.read(plantsProvider.notifier);
      final plant = await plants.addPlant(
        name: 'Мята',
        care: {'waterAmountMl': 25000},
      );
      expect(plant.care.waterAmountMl, 25000);
      await plants.snooze(plant.id, 'watering', days: 12);
      if (Platform.environment['SPROUT_REFERENCE_BACKEND'] == '1') {
        await plants.water(plant.id);
        await plants.fertilize(plant.id);
      } else {
        expect(plant.lastWateredAt, isNull);
        await plants.water(
          plant.id,
          observed: plant.lastWateredAt,
          guard: true,
        );
        final after = await c.read(plantDetailsProvider(plant.id).future);
        final mark = after.plant.lastWateredAt;
        expect(mark, isNotNull);
        await expectLater(
          plants.water(plant.id, observed: plant.lastWateredAt, guard: true),
          throwsA(
            isA<DioException>().having(
              (e) => e.response?.statusCode,
              'status',
              409,
            ),
          ),
        );
        final same = await c.read(plantDetailsProvider(plant.id).future);
        expect(same.plant.lastWateredAt, mark);
        await plants.fertilize(
          plant.id,
          observed: same.plant.lastFertilizedAt,
          guard: true,
        );
      }
      await plants.updatePlant(plant.id, {'name': 'Мята у окна'});
      await plants.addJournal(plant.id, note: 'Первый лист');
      await plants.checkup(
        plant.id,
        await MultipartFile.fromFile(file, filename: 'checkup.jpg'),
      );
      final details = await c.read(plantDetailsProvider(plant.id).future);
      expect(details.plant.name, 'Мята у окна');
      expect(details.plant.care.waterAmountMl, 25000);
      expect(details.plant.lastDiagnosis?.title, 'Проверка');
      expect(details.weeklyHistory.last.photos, hasLength(1));
      expect(details.journal, hasLength(2));
      expect(details.reminders, hasLength(3));
      expect((await c.read(scanQuotaProvider.future)).remaining, 3);
      expect(await c.read(feedProvider.future), isEmpty);
      final feed = c.read(feedProvider.notifier);
      await feed.createPost(text: 'Это тест');
      final active = c.read(feedProvider).requireValue.single;
      await feed.toggleLike(active.id);
      expect(c.read(feedProvider).requireValue.single.likesCount, 1);
      await feed.toggleLike(active.id);
      expect(c.read(feedProvider).requireValue.single.likedByMe, false);
      await plants.deletePlant(plant.id);
      expect(c.read(plantsProvider).requireValue, isEmpty);
      await auth.logout();
      expect(c.read(authProvider), isA<AuthLoggedOut>());
      expect(vault.access, isNull);
    },
    timeout: const Timeout(Duration(seconds: 25)),
  );
}
