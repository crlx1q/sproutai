import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sprout_ai/core/api.dart';
import 'package:sprout_ai/core/theme.dart';
import 'package:sprout_ai/models/models.dart';
import 'package:sprout_ai/providers/auth_provider.dart';
import 'package:sprout_ai/providers/community_provider.dart';
import 'package:sprout_ai/screens/home_screen.dart';
import 'package:sprout_ai/screens/community_screen.dart';
import 'api_session_test.dart' show MemoryTokens, stub, jsonResponse;
import 'night_garden_test.dart' show capture;

class SignedIn extends AuthNotifier {
  @override
  AuthState build() => AuthLoggedIn(
    User(
      id: 'fixture',
      name: 'Алия',
      email: 'fixture@example.test',
      plan: 'free',
      role: 'user',
      scansUsed: 0,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeDateFormatting('ru');
    for (final f in ['Literata', 'NotoSans', 'WorkSans', 'MaterialIcons']) {
      await (FontLoader(f)..addFont(
            rootBundle.load(
              f == 'MaterialIcons'
                  ? 'fonts/MaterialIcons-Regular.otf'
                  : 'assets/fonts/$f.ttf',
            ),
          ))
          .load();
    }
  });
  for (final width in [320, 390]) {
    testWidgets('garden filters, badge, show more and scroll at $width', (
      t,
    ) async {
      t.view.physicalSize = Size(width.toDouble(), 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final rows = List.generate(
        5,
        (i) => {
          '_id': 'fixture$i',
          'name': ['Фикус', 'Монстера', 'Клён', 'Плющ', 'Папоротник'][i],
          'needsWater': i < 4,
          'needsFertilizer': i == 4,
          'needsCheckup': i == 1,
        },
      );
      final writes = <String>[];
      final api = ApiClient(
        MemoryTokens(),
        client: stub((o) async {
          if (o.method != 'GET') writes.add(o.method);
          return jsonResponse(200, {'plants': rows});
        }),
      );
      final key = GlobalKey();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(SignedIn.new),
            apiProvider.overrideWithValue(api),
          ],
          child: RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: width == 320 ? AppTheme.dark() : AppTheme.light(),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(width == 320 ? 1.4 : 1),
                ),
                child: child!,
              ),
              home: const HomeScreen(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Все · 5'), findsOneWidget);
      expect(find.text('Полив · 4'), findsOneWidget);
      expect(find.text('Фото · 1'), findsOneWidget);
      await capture(t, key, 'agenda-$width.png');
      final expand = find.byKey(const ValueKey('agenda-expand'));
      await Scrollable.ensureVisible(t.element(expand), alignment: .5);
      await t.pumpAndSettle();
      await t.tap(expand);
      await t.pumpAndSettle();
      expect(find.text('Свернуть список'), findsOneWidget);
      final filter = find.byKey(const ValueKey('care-filter-feed'));
      await Scrollable.ensureVisible(t.element(filter), alignment: .5);
      await t.pumpAndSettle();
      await t.tap(filter);
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('agenda-expand')), findsNothing);
      expect(find.text('Подкормить'), findsOneWidget);
      expect(find.textContaining('Отметить полив'), findsNothing);
      expect(writes, isEmpty);
      expect(t.takeException(), isNull);
    });
  }
  testWidgets(
    'first garden read: loading -> error -> retry -> actionable empty',
    (t) async {
      t.view.physicalSize = const Size(320, 710);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final first = Completer<ResponseBody>();
      int calls = 0;
      bool recovered = false;
      final api = ApiClient(
        MemoryTokens(),
        client: stub(
          (o) async => ++calls == 1
              ? first.future
              : (recovered
                    ? jsonResponse(200, {'plants': []})
                    : jsonResponse(503, {})),
        ),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(SignedIn.new),
            apiProvider.overrideWithValue(api),
          ],
          child: MaterialApp(home: const HomeScreen()),
        ),
      );
      await t.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Задач пока нет'), findsNothing);
      expect(find.byTooltip('Добавить растение'), findsNothing);
      first.complete(jsonResponse(503, {}));
      await t.pumpAndSettle();
      expect(find.text('Не удалось открыть сад'), findsOneWidget);
      recovered = true;
      await t.ensureVisible(find.text('Повторить'));
      await t.pumpAndSettle();
      await t.tap(find.text('Повторить'));
      await t.pumpAndSettle();
      expect(find.text('В саду пока пусто'), findsOneWidget);
      expect(find.text('Добавить растение'), findsOneWidget);
      expect(find.text('Задач пока нет'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'feed: old response cannot erase new one; accessible actions; emoji author',
    (t) async {
      t.view.physicalSize = const Size(320, 780);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final pending = Completer<ResponseBody>();
      int calls = 0;
      ResponseBody posts(String text) => jsonResponse(200, {
        'posts': [
          {
            'id': 'p',
            'author': {'name': '🌿 Алия'},
            'text': text,
            'likesCount': 12345678,
            'commentsCount': 87654321,
            'createdAt': '2026-12-19T10:00:00Z',
          },
        ],
      });
      final api = ApiClient(
        MemoryTokens(),
        client: stub((o) async {
          calls++;
          if (calls == 2) return pending.future;
          return posts(calls == 1 ? 'Начало' : 'Новая запись');
        }),
      );
      final container = ProviderContainer(
        overrides: [
          authProvider.overrideWith(SignedIn.new),
          apiProvider.overrideWithValue(api),
        ],
      );
      addTearDown(container.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark(),
            builder: (c, x) => MediaQuery(
              data: MediaQuery.of(
                c,
              ).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: x!,
            ),
            home: const CommunityScreen(),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Начало'), findsOneWidget);
      final notifier = container.read(feedProvider.notifier);
      notifier.reload();
      await t.pumpAndSettle();
      notifier.reload();
      await t.pumpAndSettle();
      pending.complete(posts('Старая запись'));
      await t.pump();

      await t.pumpAndSettle();
      expect(find.text('Новая запись'), findsOneWidget);
      expect(find.text('Старая запись'), findsNothing);
      expect(find.text('🌿'), findsOneWidget);
      expect(find.byTooltip('Открыть комментарии'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
}
