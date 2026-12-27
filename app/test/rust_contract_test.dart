import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_ai/core/api.dart';
import 'package:sprout_ai/core/sprout_core.dart';
import 'package:sprout_ai/models/models.dart';
import 'package:sprout_ai/services/notifications.dart';
import 'package:sprout_ai/services/push_service.dart';

import 'api_session_test.dart' show MemoryTokens, stub, jsonResponse;

class _BrokenAfterRequest extends MemoryTokens {
  int reads = 0;
  @override
  Future<String?> get accessToken async {
    if (++reads > 1) throw StateError('keystore busy');
    return access;
  }
}

void main() {
  test('ABI and Unicode are identical on real native FFI', () {
    expect(SproutCore.call<Map>('info', {})['abi'], 1);
    expect(SproutCore.call<String>('cleanText', '  Алоэ 🌱  '), 'Алоэ 🌱');
    expect(() => SproutCore.call<void>('missing', null), throwsFormatException);
    expect(SproutCore.call<int>('page', 'NaN'), 1);
  });

  test('care survives legacy strings, large pots and old checkup cadence', () {
    final model = PlantCare.fromJson({
      'waterAmountMl': '80000',
      'wateringIntervalDays': '10',
      'checkupIntervalDays': 30,
      'fertilizerIntervalDays': 21.0,
    });
    expect(model.waterAmountMl, 80000);
    expect(model.wateringIntervalDays, 10);
    expect(model.checkupIntervalDays, 7);
    expect(model.fertilizerIntervalDays, 21);
    expect(PlantCare.fromJson(model.toJson()).toJson(), model.toJson());
  });

  test('scan never invents healthy default or leaves invalid list members', () {
    final data = {
      'scanId': 'id',
      'imageUrl': '/uploads/tmp.jpg',
      'result': {
        'isPlant': true,
        'healthScore': 96,
        'severity': 'moderate',
        'treatmentPlan': ['  Уход ', 2, null],
        'diagnosis': {'confidence': 4},
      },
    };
    final result = ScanOutcome.fromJson(data);
    expect(result.isHealthy, false);
    expect(result.healthScore, 69);
    expect(result.confidence, 1);
    expect(result.treatmentPlan, ['Уход']);
    expect(
      () => ScanOutcome.fromJson({
        ...data,
        'result': {'isPlant': true},
      }),
      throwsFormatException,
    );
    expect(
      ScanOutcome.fromJson({
        ...data,
        'result': {'isPlant': false},
      }).isPlant,
      false,
    );
  });

  test(
    'missing free remaining is not unlimited, malformed expiry cannot grant Pro',
    () {
      final free = ScanQuota.fromJson({'plan': 'free', 'limit': 5, 'used': 2});
      expect(free.isUnlimited, false);
      expect(free.remaining, 3);
      expect(ScanQuota.fromJson({'plan': 'pro'}).isUnlimited, true);
      final user = User.fromJson({
        'id': 'u',
        'email': 'u@example.test',
        'name': 'Test',
        'plan': 'pro',
        'proUntil': '?',
      });
      expect(user.isPro, false);
    },
  );

  test(
    'future alarms retain conflicting IDs after dashboard order changes',
    () {
      Plant at(String id) => Plant.fromJson({
        '_id': id,
        'name': 'Фикус',
        'wateringDueAt': '2029-01-01T02:00:00.000Z',
      });
      final a = at('c52a8be632c14c3d3bbc2955');
      final b = at('72803ba091cb55cd784f959e');
      final first = planPlantReminders([a, b, a]);
      final second = planPlantReminders([b, a]);
      expect(first, hasLength(2));
      expect(first.map((e) => e.id).toSet(), hasLength(2));
      expect(
        {for (final e in first) e.plantId: e.id},
        {for (final e in second) e.plantId: e.id},
      );
      expect(
        shouldUseServerReminders(
          firebaseReady: true,
          hasPermission: true,
          token: '',
          registeredToken: '',
          serverPushEnabled: true,
        ),
        isFalse,
      );
    },
  );

  test(
    'secure storage error during 401 handling terminates instead of hanging',
    () async {
      final vault = _BrokenAfterRequest();
      final api = ApiClient(
        vault,
        client: stub((_) async => jsonResponse(401, {})),
      );
      await expectLater(
        api.dio.get('/api/plants').timeout(const Duration(seconds: 3)),
        throwsA(isA<DioException>()),
      );
      expect(vault.refresh, 'refresh-old');
    },
  );

  test(
    'public auth stays public with URL arguments, foreign requests never receive credentials',
    () async {
      var sent = 0;
      final api = ApiClient(
        MemoryTokens(),
        client: stub((options) async {
          sent++;
          expect(options.headers['Authorization'], isNull);
          return jsonResponse(401, {});
        }),
      );
      await expectLater(
        api.dio.post('/api/auth/login?return=1'),
        throwsA(isA<DioException>()),
      );
      await expectLater(
        api.dio.get('https://another.invalid/api/auth/me'),
        throwsA(isA<DioException>()),
      );
      expect(sent, 1);
    },
  );
}
