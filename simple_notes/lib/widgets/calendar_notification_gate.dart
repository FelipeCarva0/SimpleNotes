import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/notification_providers.dart';
import '../screens/calendar_screen.dart';
import '../l10n/translations.dart';

class CalendarNotificationGate extends ConsumerStatefulWidget {
  final Widget child;

  const CalendarNotificationGate({super.key, required this.child});

  @override
  ConsumerState<CalendarNotificationGate> createState() =>
      _CalendarNotificationGateState();
}

class _CalendarNotificationGateState
    extends ConsumerState<CalendarNotificationGate>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_startScheduler());
    });
  }

  Future<void> _startScheduler() async {
    try {
      await ref
          .read(notificationSchedulerProvider)
          .start(onNotificationTap: _openMark);
    } catch (error, stackTrace) {
      debugPrint(
        tr('Erro ao iniciar lembretes do calendário: $error\n$stackTrace'),
      );
    }
  }

  void _openMark(String payload) {
    final parts = payload.split('|');
    if (parts.length != 2) {
      _showUnavailableSnack();
      return;
    }
    final date = DateTime.tryParse(parts[1]);
    if (date == null || !mounted) {
      _showUnavailableSnack();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CalendarScreen(
          initialMarkId: parts[0],
          initialOccurrenceDate: date,
        ),
      ),
    );
  }

  void _showUnavailableSnack() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('Esta marcação não está disponível.'))),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_rebuildAfterResume());
    }
  }

  Future<void> _rebuildAfterResume() async {
    try {
      await ref.read(notificationSchedulerProvider).rebuildAll();
    } catch (error, stackTrace) {
      debugPrint('Erro ao atualizar lembretes ao retomar: $error\n$stackTrace');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
