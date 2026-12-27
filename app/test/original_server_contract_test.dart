import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sprout_ai/core/api.dart';
import 'package:sprout_ai/core/config.dart';
import 'package:sprout_ai/providers/auth_provider.dart';
import 'package:sprout_ai/providers/plants_provider.dart';
import 'api_session_test.dart' show MemoryTokens, StubAdapter, jsonResponse;

class _NoSession extends AuthNotifier {
  @override
  AuthState build() => const AuthLoggedOut();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // Both origins use the in-memory adapter: the test never opens a socket.
  for (final origin in [ApiConfig.originalServer, 'https://private-fixture.test']) {
    test('one write per action, compatible shape: $origin', () async {
      final writes = <RequestOptions>[];
      final dio = Dio(BaseOptions(baseUrl: origin))
        ..httpClientAdapter = StubAdapter((r) async {writes.add(r); return jsonResponse(200, {});});
      final container = ProviderContainer(overrides: [
        authProvider.overrideWith(_NoSession.new),
        apiProvider.overrideWithValue(ApiClient(MemoryTokens(), client: dio)),
      ]);
      addTearDown(container.dispose);
      await container.read(plantsProvider.future);
      final plants = container.read(plantsProvider.notifier);
      final observed = DateTime.utc(2026, 10, 4);
      await plants.water('fixture', observed: observed, guard: true);
      await plants.fertilize('fixture', observed: observed, guard: true);
      expect(writes.map((r) => r.path).toList(), ['/api/plants/fixture/water','/api/plants/fixture/fertilize']);
      for (final r in writes) {
        expect(r.method, 'POST');
        expect(r.uri.origin, origin);
        expect(r.data, origin == ApiConfig.originalServer ? isNull : equals({'observedAt': observed.toIso8601String()}));
      }
    });
  }
}
