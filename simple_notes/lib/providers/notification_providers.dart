import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/notification_scheduler.dart';
import 'conversation_providers.dart';

final notificationSchedulerProvider =
    ChangeNotifierProvider<NotificationScheduler>((ref) {
      final scheduler = NotificationScheduler(
        calendar: ref.watch(calendarRepositoryProvider),
        conversations: ref.watch(conversationRepositoryProvider),
      );
      return scheduler;
    });
