import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart'
    hide Message;
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../calendar/calendar_mark.dart';
import '../models/conversation.dart';
import '../models/message.dart';
import '../utils/format.dart';
import '../calendar/recurrence.dart';
import '../repositories/calendar_repository.dart';
import '../repositories/conversation_repository.dart';
import '../l10n/translations.dart';

class NotificationScheduler extends ChangeNotifier {
  static const _defaultTimeKey = 'calendar_default_reminder_minutes';
  static const _channelId = 'calendar_reminders';
  static String get _channelName => tr('Lembretes do calendário');
  static const maxScheduledNotifications = 400;
  static const _schedulingWindow = Duration(days: 90);

  final CalendarRepository _calendar;
  final ConversationRepository _conversations;
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  StreamSubscription<void>? _changesSubscription;
  Timer? _rebuildTimer;
  Future<void>? _initialization;
  Future<void>? _rebuild;
  ValueChanged<String>? _onNotificationTap;
  int _defaultTimeMinutes = 9 * 60;
  int _pendingCount = 0;
  String? _lastError;
  bool _isInitialized = false;

  NotificationScheduler({
    required CalendarRepository calendar,
    required ConversationRepository conversations,
  }) : _calendar = calendar,
       _conversations = conversations;

  int get defaultTimeMinutes => _defaultTimeMinutes;
  int get pendingCount => _pendingCount;
  String? get lastError => _lastError;

  Future<void> initialize({required ValueChanged<String> onNotificationTap}) {
    _onNotificationTap = onNotificationTap;
    return _initialization ??= _initialize();
  }

  Future<void> _initialize() async {
    try {
      tz_data.initializeTimeZones();
      final timezone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(timezone.identifier));
      final preferences = await SharedPreferences.getInstance();
      _defaultTimeMinutes =
          preferences.getInt(_defaultTimeKey) ?? _defaultTimeMinutes;

      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(),
          macOS: DarwinInitializationSettings(),
          linux: LinuxInitializationSettings(defaultActionName: 'Abrir'),
          windows: WindowsInitializationSettings(
            appName: 'SimpleNotes',
            appUserModelId: 'com.example.simple_notes',
            guid: '2a5c5875-f5e2-46c3-aafa-c0264a66a1e2',
          ),
        ),
        onDidReceiveNotificationResponse: (response) {
          final payload = response.payload;
          if (payload != null) _onNotificationTap?.call(payload);
        },
      );
      _isInitialized = true;
      _lastError = null;
      notifyListeners();
    } catch (error, stackTrace) {
      _setError('Falha ao inicializar lembretes: $error');
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  Future<void> start({required ValueChanged<String> onNotificationTap}) async {
    await initialize(onNotificationTap: onNotificationTap);
    _changesSubscription ??= _calendar.watchSchedulingChanges().listen(
      (_) => _queueRebuild(),
      onError: (Object error, StackTrace stackTrace) {
        _setError('Não foi possível observar as marcações: $error');
      },
    );

    final launchDetails = await _plugin.getNotificationAppLaunchDetails();
    final launchPayload = launchDetails?.notificationResponse?.payload;
    if (launchDetails?.didNotificationLaunchApp == true &&
        launchPayload != null) {
      _onNotificationTap?.call(launchPayload);
    }
    await rebuildAll();
  }

  Future<void> rebuildAll() {
    final current = _rebuild;
    if (current != null) return current;
    final next = _rebuildAll();
    _rebuild = next;
    return next.whenComplete(() {
      if (identical(_rebuild, next)) _rebuild = null;
    });
  }

  Future<void> _rebuildAll() async {
    if (!_isInitialized) return;
    try {
      await _plugin.cancelAll();
      final marks = await _calendar.getAll();
      final reminders = await _calendar.allReminders();
      final remindersByMark = <String, List<int>>{};
      for (final reminder in reminders) {
        (remindersByMark[reminder.markId] ??= []).add(reminder.offsetMinutes);
      }

      // Notas e anotações em lote: antes eram até 3 consultas por
      // marcação, sequenciais, a cada rebuild (abertura, resume, edição).
      final marksWithReminders = marks
          .where((m) => (remindersByMark[m.id] ?? const []).isNotEmpty)
          .toList();
      final conversationCache = <String, Conversation?>{};
      for (final mark in marksWithReminders) {
        final conversationId = mark.conversationId;
        if (conversationId != null &&
            !conversationCache.containsKey(conversationId)) {
          conversationCache[conversationId] = await _conversations.getById(
            conversationId,
          );
        }
      }
      final messageIds = marksWithReminders
          .map((m) => m.messageId)
          .whereType<String>()
          .toList();
      final messageCache = {
        for (final message in await _conversations.getMessagesByIds(
          messageIds,
        ))
          message.id: message,
      };

      final now = tz.TZDateTime.now(tz.local);
      final windowEnd = now.add(_schedulingWindow);
      final candidates = <_ScheduledReminder>[];
      for (final mark in marks) {
        final offsets = remindersByMark[mark.id];
        if (offsets == null || offsets.isEmpty) continue;

        final content = _notificationContent(
          mark,
          conversationCache,
          messageCache,
        );
        if (content == null) continue;

        for (final offset in offsets) {
          // Shift the event-date window by this reminder's offset, keeping
          // recurrence generation bounded to the alarm scheduling window.
          final firstEvent = now.add(Duration(minutes: offset));
          final lastEvent = windowEnd.add(Duration(minutes: offset));
          final occurrences = occurrencesBetween(
            mark,
            DateTime(firstEvent.year, firstEvent.month, firstEvent.day),
            DateTime(lastEvent.year, lastEvent.month, lastEvent.day),
          );
          for (final occurrence in occurrences) {
            final reminderTime = mark.timeMinutes ?? _defaultTimeMinutes;
            final eventTime = tz.TZDateTime(
              tz.local,
              occurrence.date.year,
              occurrence.date.month,
              occurrence.date.day,
              reminderTime ~/ 60,
              reminderTime % 60,
            );
            final scheduledAt = eventTime.subtract(Duration(minutes: offset));
            if (scheduledAt.isAfter(now) && !scheduledAt.isAfter(windowEnd)) {
              _retainNearest(
                candidates,
                _ScheduledReminder(
                  at: scheduledAt,
                  title: content.title,
                  body: content.body,
                  payload: '${mark.id}|${isoDateOnly(occurrence.date)}',
                ),
              );
            }
          }
        }
      }

      candidates.sort((a, b) => a.at.compareTo(b.at));
      final count = candidates.length;
      final exactAllowed = Platform.isAndroid
          ? await _plugin
                    .resolvePlatformSpecificImplementation<
                      AndroidFlutterLocalNotificationsPlugin
                    >()
                    ?.canScheduleExactNotifications() ??
                false
          : true;

      for (var index = 0; index < count; index++) {
        final reminder = candidates[index];
        await _plugin.zonedSchedule(
          id: index + 1,
          title: reminder.title,
          body: reminder.body,
          scheduledDate: reminder.at,
          payload: reminder.payload,
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              _channelId,
              _channelName,
              channelDescription: tr('Avisos das marcações do calendário'),
              importance: Importance.high,
              priority: Priority.high,
              visibility: NotificationVisibility.private,
            ),
            iOS: DarwinNotificationDetails(),
            macOS: DarwinNotificationDetails(),
            linux: LinuxNotificationDetails(),
            windows: WindowsNotificationDetails(),
          ),
          androidScheduleMode: exactAllowed
              ? AndroidScheduleMode.exactAllowWhileIdle
              : AndroidScheduleMode.inexactAllowWhileIdle,
        );
      }

      _pendingCount = count;
      _lastError = null;
      notifyListeners();
    } catch (error, stackTrace) {
      _setError('Falha ao reagendar lembretes: $error');
      Error.throwWithStackTrace(error, stackTrace);
    }
  }

  _NotificationContent? _notificationContent(
    CalendarMark mark,
    Map<String, Conversation?> conversationCache,
    Map<String, Message> messageCache,
  ) {
    if (mark.conversationId == null || mark.messageId == null) {
      return _NotificationContent(
        title: mark.title?.isNotEmpty == true ? mark.title! : 'Marcação',
        body: mark.description ?? '',
      );
    }

    final conversation = conversationCache[mark.conversationId!];
    if (conversation == null) return null;
    if (conversation.protegidoPorSenha) {
      return _NotificationContent(
        title: tr('Você tem uma marcação'),
        body: '',
      );
    }

    final message = messageCache[mark.messageId!];
    if (message == null) return null;
    final preview =
        message.conteudoTexto ??
        message.arquivoNomeExibicao ??
        message.arquivoNomeOriginal ??
        'Anexo';
    return _NotificationContent(
      title: conversation.tituloExibido,
      body: preview.length > 180 ? '${preview.substring(0, 177)}...' : preview,
    );
  }

  Future<void> setDefaultTime(int minutes) async {
    if (minutes < 0 || minutes >= 24 * 60) {
      throw ArgumentError.value(minutes, 'minutes', 'Horário inválido.');
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_defaultTimeKey, minutes);
    _defaultTimeMinutes = minutes;
    notifyListeners();
    await rebuildAll();
  }

  Future<bool?> notificationsEnabled() async {
    if (!Platform.isAndroid) return null;
    return _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.areNotificationsEnabled();
  }

  Future<bool?> exactAlarmsEnabled() async {
    if (!Platform.isAndroid) return null;
    return _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.canScheduleExactNotifications();
  }

  Future<bool?> requestPermissions() async {
    if (Platform.isAndroid) {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      final notificationsGranted =
          await android?.requestNotificationsPermission() ?? true;
      if (notificationsGranted) {
        await android?.requestExactAlarmsPermission();
      }
      return notificationsGranted;
    }
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    return ios?.requestPermissions(alert: true, badge: true, sound: true);
  }

  Future<void> openNotificationSettings() async {
    await _plugin.openAppNotificationSettings();
  }

  void _queueRebuild() {
    _rebuildTimer?.cancel();
    _rebuildTimer = Timer(const Duration(milliseconds: 300), () {
      unawaited(
        rebuildAll().catchError((Object error, StackTrace stackTrace) {
          debugPrint('Erro ao reagendar marcações alteradas: $error');
        }),
      );
    });
  }

  void _retainNearest(
    List<_ScheduledReminder> candidates,
    _ScheduledReminder candidate,
  ) {
    if (candidates.length < maxScheduledNotifications) {
      candidates.add(candidate);
      return;
    }
    var latestIndex = 0;
    for (var index = 1; index < candidates.length; index++) {
      if (candidates[index].at.isAfter(candidates[latestIndex].at)) {
        latestIndex = index;
      }
    }
    if (candidate.at.isBefore(candidates[latestIndex].at)) {
      candidates[latestIndex] = candidate;
    }
  }

  void _setError(String message) {
    _lastError = message;
    notifyListeners();
  }

  @override
  void dispose() {
    _rebuildTimer?.cancel();
    unawaited(_changesSubscription?.cancel());
    super.dispose();
  }
}

class _ScheduledReminder {
  final tz.TZDateTime at;
  final String title;
  final String body;
  final String payload;

  const _ScheduledReminder({
    required this.at,
    required this.title,
    required this.body,
    required this.payload,
  });
}

class _NotificationContent {
  final String title;
  final String body;

  const _NotificationContent({required this.title, required this.body});
}
