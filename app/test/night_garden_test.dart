import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:sprout_ai/core/api.dart';
import 'package:sprout_ai/core/theme.dart';
import 'package:sprout_ai/models/models.dart';
import 'package:sprout_ai/providers/auth_provider.dart';
import 'package:sprout_ai/screens/home_screen.dart';
import 'package:sprout_ai/screens/plant_screen.dart';
import 'api_session_test.dart' show MemoryTokens, stub, jsonResponse;

class _SignedIn extends AuthNotifier {
  @override
  AuthState build() => AuthLoggedIn(
    User(
      id: 'synthetic-id',
      email: 'qa@example.test',
      name: 'Алия',
      plan: 'free',
      role: 'user',
      scansUsed: 0,
    ),
  );
}

const id = '0123456789abcdef01234567';
final plant = {
  '_id': id,
  'name': 'Мой фикус',
  'createdAt': '2026-12-17T09:00:00Z',
  'healthScore': 90,
  'healthStatus': 'thriving',
};

Future<void> capture(WidgetTester t, GlobalKey key, String name) async {
  final dir = Platform.environment['SPROUT_PREVIEW_DIR'];
  if (dir == null) return;
  final rb = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final img = await rb.toImage(pixelRatio: 1.5);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    await File('$dir/$name').writeAsBytes(bytes!.buffer.asUint8List());
    img.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeDateFormatting('ru');
    final emoji = Platform.environment['SPROUT_EMOJI_FONT'];
    if (emoji != null) {
      final b = await File(emoji).readAsBytes();
      await (FontLoader(
        'Noto Color Emoji',
      )..addFont(Future.value(ByteData.sublistView(b)))).load();
    }
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    for (final family in ['WorkSans', 'Literata', 'NotoSans']) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('assets/fonts/$family.ttf'))).load();
    }
  });
  for (final dark in [false, true]) {
    testWidgets(
      'real HomeScreen snapshots on network loss and recovers through retry; dark=$dark',
      (t) async {
        final key = GlobalKey();
        t.view.physicalSize = Size(dark ? 320 : 390, 844);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        var online = true;
        var n = 0;
        final writes = <String>[];
        final api = ApiClient(
          MemoryTokens(),
          client: stub((o) async {
            if (o.method != 'GET') writes.add(o.method);
            if (o.path != '/api/plants') return jsonResponse(404, {});
            n++;
            if (!online)
              throw DioException.connectionError(
                requestOptions: o,
                reason: 'fixture offline',
              );
            return jsonResponse(200, {
              'plants': [plant],
            });
          }),
        );
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              authProvider.overrideWith(_SignedIn.new),
              apiProvider.overrideWithValue(api),
            ],
            child: RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: dark ? AppTheme.dark() : AppTheme.light(),
                home: const HomeScreen(),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('Мой фикус'), findsOneWidget);
        expect(find.text('Пока без оценки'), findsOneWidget);
        online = false;
        final refresh = t.state<RefreshIndicatorState>(
          find.byType(RefreshIndicator),
        );
        refresh.show();
        await t.pumpAndSettle();
        expect(find.text('Сад без связи'), findsOneWidget);
        expect(find.text('Мой фикус'), findsOneWidget);
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(
          find.text('Добавьте первое растение — начнём заботиться.'),
          findsNothing,
        );
        await capture(
          t,
          key,
          dark ? 'garden-offline-dark.png' : 'garden-offline-light.png',
        );
        online = true;
        await t.tap(find.text('Повторить'));
        await t.pumpAndSettle();
        expect(find.text('Сад без связи'), findsNothing);
        expect(find.text('Мой фикус'), findsOneWidget);
        expect(writes, isEmpty);
        expect(n, greaterThanOrEqualTo(3));
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
      },
    );
  }
  testWidgets(
    'bulk watering response from another device shows no invented success count',
    (t) async {
      var posts = 0;
      final api = ApiClient(
        MemoryTokens(),
        client: stub((o) async {
          if (o.path == '/api/plants/water-all' && o.method == 'POST') {
            posts++;
            return jsonResponse(200, {'watered': 0});
          }
          if (o.path == '/api/plants') {
            return jsonResponse(200, {
              'plants': [
                {...plant, 'needsWater': posts == 0},
              ],
            });
          }
          return jsonResponse(404, {});
        }),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_SignedIn.new),
            apiProvider.overrideWithValue(api),
          ],
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await t.pumpAndSettle();
      final mark = find.text('Отметить полив');
      await t.ensureVisible(mark);
      await t.tap(mark);
      await t.pumpAndSettle();
      expect(posts, 1);
      expect(find.text('Сейчас полив не требуется'), findsOneWidget);
      expect(find.text('Полито растений: 0 💧'), findsNothing);
    },
  );
  testWidgets(
    'cold failure is not an empty garden; retry loads a genuine empty garden',
    (t) async {
      var ok = false;
      final api = ApiClient(
        MemoryTokens(),
        client: stub(
          (o) async =>
              ok ? jsonResponse(200, {'plants': []}) : jsonResponse(503, {}),
        ),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_SignedIn.new),
            apiProvider.overrideWithValue(api),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            home: const HomeScreen(),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Не удалось открыть сад'), findsOneWidget);
      expect(
        find.text('Добавьте первое растение — начнём заботиться.'),
        findsNothing,
      );
      ok = true;
      await t.tap(find.text('Повторить'));
      await t.pumpAndSettle();
      expect(
        find.text('Добавьте первое растение — начнём заботиться.'),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'real plant detail does not present schema default 90 as analysis; care request includes null revision',
    (t) async {
      Object? body;
      var watered = false;
      final api = ApiClient(
        MemoryTokens(),
        client: stub((o) async {
          if (o.path == '/api/plants/$id/water') {
            body = o.data;
            watered = true;
            return jsonResponse(200, {'plant': plant});
          }
          if (o.path == '/api/plants/$id')
            return jsonResponse(200, {
              'plant': {
                ...plant,
                if (watered) 'lastWateredAt': '2026-12-17T10:00:00Z',
              },
              'journal': [],
              'reminders': [],
            });
          if (o.path == '/api/plants')
            return jsonResponse(200, {
              'plants': [plant],
            });
          if (o.path == '/api/scan/quota')
            return jsonResponse(200, {
              'used': 0,
              'limit': 5,
              'remaining': 5,
              'plan': 'free',
            });
          return jsonResponse(404, {});
        }),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            authProvider.overrideWith(_SignedIn.new),
            apiProvider.overrideWithValue(api),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            home: const PlantScreen(plantId: id),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('Пока без оценки'),
        140,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('90/100'), findsNothing);
      await t.scrollUntilVisible(
        find.text('Полил(а)'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await t.tap(find.text('Полил(а)'));
      await t.pumpAndSettle();
      expect(body, {'observedAt': null});
      expect(watered, isTrue);
      expect(t.takeException(), isNull);
    },
  );
}
