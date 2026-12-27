import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sprout_ai/core/api.dart';
import 'package:sprout_ai/main.dart' show SproutApp;

import 'api_session_test.dart' show MemoryTokens, stub, jsonResponse;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeDateFormatting('ru');
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    final emojiFile = Platform.environment['SPROUT_EMOJI_FONT'];
    if (emojiFile != null) {
      final bytes = await File(emojiFile).readAsBytes();
      await (FontLoader(
        'Noto Color Emoji',
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
    for (final family in ['WorkSans', 'Literata', 'NotoSans']) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('assets/fonts/$family.ttf'))).load();
    }
  });
  testWidgets('login from onboarding → garden task → detail', (tester) async {
    SharedPreferences.setMockInitialValues({'themeMode': 'light'});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final vault = MemoryTokens()
      ..access = null
      ..refresh = null;
    const id = '0123456789abcdef01234567';
    final plant = {
      '_id': id,
      'name': 'Драцена',
      'species': 'Dracaena',
      'location': 'indoor',
      'needsWater': true,
      'needsFertilizer': false,
      'needsCheckup': false,
      'care': {'waterAmountMl': 250, 'wateringIntervalDays': 6},
      'healthScore': 86,
      'createdAt': '2026-09-02T06:00:00Z',
      'wateringDueAt': '2026-09-08T06:00:00Z',
    };
    final calls = <String>[];
    final api = ApiClient(
      vault,
      client: stub((options) async {
        calls.add(options.path);
        if (options.path == '/api/auth/login') {
          expect(options.headers['Authorization'], isNull);
          return jsonResponse(200, {
            'accessToken': 'qa',
            'refreshToken': 'qa-refresh',
            'user': {'id': '1', 'name': 'Алия', 'email': 'tester@example.test'},
          });
        }
        expect(options.headers['Authorization'], 'Bearer qa');
        return switch (options.path) {
          '/api/plants' => jsonResponse(200, {
            'plants': [
              plant,
              {
                ...plant,
                '_id': '0123456789abcdef01234568',
                'name': 'Фикус',
                'species': 'Ficus',
                'needsWater': false,
                'wateringDueAt': '2030-01-01T00:00:00Z',
              },
            ],
          }),
          '/api/plants/$id' => jsonResponse(200, {
            'plant': plant,
            'journal': [],
            'reminders': [],
          }),
          '/api/scan/quota' => jsonResponse(200, {
            'used': 1,
            'limit': 5,
            'remaining': 4,
            'plan': 'free',
          }),
          _ => jsonResponse(404, {}),
        };
      }),
    );
    final boundary = GlobalKey();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tokenStorageProvider.overrideWithValue(vault),
          apiProvider.overrideWithValue(api),
        ],
        child: RepaintBoundary(key: boundary, child: const SproutApp()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Пропустить'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'tester@example.test',
    );
    await tester.enterText(find.byType(TextFormField).last, 'local-only');
    await tester.ensureVisible(find.text('Войти'));
    await tester.tap(find.text('Войти'));
    await tester.pumpAndSettle();
    expect(calls, contains('/api/auth/login'));
    expect(find.text('Привет, Алия!'), findsOneWidget);
    expect(find.text('Полить'), findsOneWidget);
    expect(find.text('1 растение ждёт внимания'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final dir = Platform.environment['SPROUT_PREVIEW_DIR'];
    if (dir != null) {
      final layer =
          boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final img = await layer.toImage(pixelRatio: 2);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '$dir/garden-light.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
        img.dispose();
      });
    }
    await tester.tap(find.text('Полить'));
    await tester.pumpAndSettle();
    expect(calls, contains('/api/plants/$id'));
    expect(find.text('Моё растение'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
