import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../core/sprout_core.dart';
import '../models/models.dart';

class PlantReminder {
  const PlantReminder(
    this.plantId,
    this.type,
    this.name,
    this.dueAt, {
    this.scheduledId,
  });
  final int? scheduledId;
  final String plantId;
  final String type;
  final String name;
  final DateTime dueAt;

  String get cycle => '$plantId:$type:${dueAt.toUtc().toIso8601String()}';
  int get id =>
      scheduledId ?? SproutCore.call<int>('reminderId', '$plantId:$type');

  String get title => switch (type) {
    'watering' => 'Пора полить: $name 💧',
    'fertilizing' => 'Подкормка: $name 🌱',
    _ => 'Еженедельное фото: $name 📸',
  };
  String get body => switch (type) {
    'watering' => 'Проверьте грунт и отметьте полив в Sprout AI.',
    'fertilizing' => 'Отметьте подкормку или отложите напоминание.',
    _ => 'Сделайте фото, чтобы сравнить состояние и сохранить историю роста.',
  };
}

List<PlantReminder> planPlantReminders(List<Plant> plants) {
  final rows = SproutCore.call<List>('reminders', [
    for (final plant in plants)
      {
        'id': plant.id,
        'enabled': plant.reminderEnabled,
        'due': [
          plant.wateringDueAt?.millisecondsSinceEpoch,
          plant.fertilizingDueAt?.millisecondsSinceEpoch,
          plant.checkupDueAt?.millisecondsSinceEpoch,
        ],
      },
  ]);
  return rows.map((entry) {
    final plant = plants[entry[0] as int];
    final type = entry[1] as String;
    final when = switch (type) {
      'watering' => plant.wateringDueAt,
      'fertilizing' => plant.fertilizingDueAt,
      _ => plant.checkupDueAt,
    };
    return PlantReminder(
      plant.id,
      type,
      plant.name,
      when!,
      scheduledId: entry[2] as int,
    );
  }).toList();
}

/// Local fallback when this device cannot use the server's FCM integration.
/// Absolute API timestamps are scheduled in UTC; this avoids an uninitialized
/// tz.local and preserves the correct instant across device timezone changes.
class NotificationService {
  NotificationService._();
  static final instance = NotificationService._();

  static const _storageKey = 'sprout.reminders.v2';
  static const _channel = AndroidNotificationChannel(
    'watering',
    'Уход за растениями',
    description: 'Полив, подкормка и еженедельные фото растений',
    importance: Importance.high,
  );
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'watering',
      'Уход за растениями',
      channelDescription: 'Полив, подкормка и еженедельные фото растений',
      importance: Importance.high,
      priority: Priority.high,
      icon: 'ic_notification',
    ),
    iOS: DarwinNotificationDetails(),
  );

  final _plugin = FlutterLocalNotificationsPlugin();
  final _plantOpen = StreamController<String>.broadcast();
  Future<void> _queue = Future.value();
  bool _ready = false;
  int _revision = 0;
  String? _pendingPlantId;

  Stream<String> get onPlantOpen => _plantOpen.stream;
  String? takePendingPlantId() {
    final value = _pendingPlantId;
    _pendingPlantId = null;
    return value;
  }

  void openPlant(String? plantId) {
    if (plantId == null || !RegExp(r'^[a-fA-F0-9]{24}$').hasMatch(plantId)) {
      return;
    }
    _pendingPlantId = plantId;
    _plantOpen.add(plantId);
  }

  Future<void> init() async {
    if (_ready || kIsWeb) return;
    try {
      tzdata.initializeTimeZones();
      const settings = InitializationSettings(
        android: AndroidInitializationSettings('ic_notification'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      );
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: (response) =>
            openPlant(response.payload),
      );
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(_channel);
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        openPlant(launch?.notificationResponse?.payload);
      }
      _ready = true;
    } catch (error) {
      debugPrint(
        '[notifications] Initialization unavailable: ${error.runtimeType}',
      );
    }
  }

  Future<bool> requestPermission() async {
    if (!_ready) return false;
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      if (android != null) {
        return await android.requestNotificationsPermission() ?? false;
      }
      final ios = _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >();
      return await ios?.requestPermissions(
            alert: true,
            badge: true,
            sound: true,
          ) ??
          false;
    } catch (error) {
      debugPrint(
        '[notifications] Permission unavailable: ${error.runtimeType}',
      );
      return false;
    }
  }

  Future<void> showNow({
    required int id,
    String? title,
    String? body,
    String? plantId,
  }) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        id: id & 0x0fffffff,
        title: title,
        body: body,
        notificationDetails: _details,
        payload: plantId,
      );
    } catch (error) {
      debugPrint('[notifications] Display failed: ${error.runtimeType}');
    }
  }

  Future<void> _serialize(Future<void> Function() work) {
    _queue = _queue.then((_) => work()).catchError((Object error) {
      debugPrint('[notifications] Schedule failed: ${error.runtimeType}');
    });
    return _queue;
  }

  Future<void> cancelAll() {
    _revision++;
    _pendingPlantId = null;
    return _serialize(() async {
      if (!_ready) return;
      await _plugin.cancelAll();
      await (await SharedPreferences.getInstance()).remove(_storageKey);
    });
  }

  Future<void> cancelReminders() {
    _revision++;
    return _serialize(() async {
      if (!_ready) return;
      final prefs = await SharedPreferences.getInstance();
      final saved = _readSaved(prefs);
      final ids = (await _plugin.pendingNotificationRequests())
          .map((item) => item.id)
          .where(_isReminderId)
          .toSet();
      ids.addAll(saved.keys.map(int.tryParse).whereType<int>());
      for (final id in ids) {
        await _plugin.cancel(id: id);
      }
      await prefs.remove(_storageKey);
    });
  }

  Map<String, dynamic> _readSaved(SharedPreferences prefs) {
    try {
      return jsonDecode(prefs.getString(_storageKey) ?? '{}')
          as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  bool _isReminderId(int id) => id >= 0x20000000 && id <= 0x5fffffff;

  /// Preserves already delivered overdue cycles instead of re-arming on each reload.
  Future<void> syncWateringReminders(List<Plant> plants) {
    final revision = ++_revision;
    return _serialize(() async {
      if (!_ready || revision != _revision) return;
      final prefs = await SharedPreferences.getInstance();
      final previous = _readSaved(prefs);
      final requests = await _plugin.pendingNotificationRequests();
      final pending = requests.map((item) => item.id).toSet();
      final pendingTitles = {for (final item in requests) item.id: item.title};
      final next = <String, String>{};
      final plans = planPlantReminders(plants);
      for (final plan in plans) {
        if (revision != _revision) return;
        final key = '${plan.id}';
        next[key] = plan.cycle;
        // Restore lost future alarms without duplicating an overdue delivery.
        final time = SproutCore.call<int?>('localDecision', {
          'due': plan.dueAt.millisecondsSinceEpoch,
          'now': DateTime.now().millisecondsSinceEpoch,
          'same': previous[key] == plan.cycle,
          'pending': pending.contains(plan.id),
          'sameTitle': pendingTitles[plan.id] == plan.title,
        });
        if (time == null) continue;
        final when = DateTime.fromMillisecondsSinceEpoch(time, isUtc: true);
        await _plugin.zonedSchedule(
          id: plan.id,
          title: plan.title,
          body: plan.body,
          payload: plan.plantId,
          scheduledDate: tz.TZDateTime.from(when, tz.UTC),
          notificationDetails: _details,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }
      for (final id in pending.where(_isReminderId)) {
        if (!next.containsKey('$id')) {
          await _plugin.cancel(id: id);
        }
      }
      if (revision == _revision) {
        await prefs.setString(_storageKey, jsonEncode(next));
      }
    });
  }
}
