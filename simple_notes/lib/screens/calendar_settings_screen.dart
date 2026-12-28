import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/notification_providers.dart';
import '../services/notification_scheduler.dart';
import '../providers/security_providers.dart';
import '../l10n/translations.dart';

class CalendarSettingsScreen extends ConsumerStatefulWidget {
  const CalendarSettingsScreen({super.key});

  @override
  ConsumerState<CalendarSettingsScreen> createState() =>
      _CalendarSettingsScreenState();
}

class _CalendarSettingsScreenState
    extends ConsumerState<CalendarSettingsScreen> {
  bool _busy = false;
  late Future<bool?> _enabledFuture;
  late Future<bool?> _exactFuture;

  @override
  void initState() {
    super.initState();
    _refreshPermissions();
  }

  void _refreshPermissions() {
    final scheduler = ref.read(notificationSchedulerProvider);
    _enabledFuture = scheduler.notificationsEnabled();
    _exactFuture = scheduler.exactAlarmsEnabled();
  }

  Future<void> _requestPermissions() async {
    final scheduler = ref.read(notificationSchedulerProvider);
    await _runWithShield(() async {
      await scheduler.requestPermissions();
      await scheduler.rebuildAll();
    });
  }

  Future<void> _openSystemSettings() async {
    final scheduler = ref.read(notificationSchedulerProvider);
    await _runWithShield(scheduler.openNotificationSettings);
  }

  Future<void> _reschedule() async {
    await _runWithShield(
      () => ref.read(notificationSchedulerProvider).rebuildAll(),
    );
  }

  Future<void> _runWithShield(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await ref.read(appLockShieldProvider).run(action);
    } catch (error, stackTrace) {
      debugPrint(tr('Erro nas configurações de lembretes: $error\n$stackTrace'));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(tr('Não foi possível atualizar as configurações.')),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _refreshPermissions();
        });
      }
    }
  }

  Future<void> _chooseDefaultTime() async {
    final scheduler = ref.read(notificationSchedulerProvider);
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: scheduler.defaultTimeMinutes ~/ 60,
        minute: scheduler.defaultTimeMinutes % 60,
      ),
    );
    if (selected == null || !mounted) return;
    await _runWithShield(() async {
      await scheduler.setDefaultTime(selected.hour * 60 + selected.minute);
    });
  }

  String _permissionLabel(bool? enabled) => switch (enabled) {
    true => tr('Ativadas'),
    false => tr('Desativadas'),
    null => tr('Indisponível nesta plataforma'),
  };

  @override
  Widget build(BuildContext context) {
    final scheduler = ref.watch(notificationSchedulerProvider);
    final defaultTime = TimeOfDay(
      hour: scheduler.defaultTimeMinutes ~/ 60,
      minute: scheduler.defaultTimeMinutes % 60,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          tr('Lembretes do calendário'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: ListView(
        children: [
          ListTile(
            // ITEM 5 — ícone em todo item de escolha.
            leading: const Icon(Icons.schedule_outlined),
            title: Text(tr('Horário padrão')),
            subtitle: Text(
              tr('Usado quando a marcação não tem horário definido.'),
            ),
            trailing: Text(
              MaterialLocalizations.of(context).formatTimeOfDay(defaultTime),
            ),
            onTap: _busy ? null : _chooseDefaultTime,
          ),
          FutureBuilder<bool?>(
            future: _enabledFuture,
            builder: (context, snapshot) => ListTile(
              leading: const Icon(Icons.notifications_outlined),
              title: Text(tr('Permissão de notificações')),
              subtitle: Text(
                snapshot.hasError
                    ? tr('Não foi possível consultar a permissão.')
                    : _permissionLabel(snapshot.data),
              ),
            ),
          ),
          FutureBuilder<bool?>(
            future: _exactFuture,
            builder: (context, snapshot) => ListTile(
              leading: const Icon(Icons.alarm_outlined),
              title: Text(tr('Alarmes exatos')),
              subtitle: Text(
                snapshot.hasError
                    ? tr('Não foi possível consultar a permissão.')
                    : _permissionLabel(snapshot.data),
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.notifications_active_outlined),
            title: Text(tr('Solicitar permissões')),
            onTap: _busy ? null : _requestPermissions,
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: Text(tr('Abrir configurações do sistema')),
            onTap: _busy ? null : _openSystemSettings,
          ),
          ListTile(
            leading: const Icon(Icons.sync),
            title: Text(tr('Reagendar lembretes')),
            subtitle: Text(
              '${scheduler.pendingCount} ${tr('alarmes agendados')} '
              '(${tr('limite')} ${NotificationScheduler.maxScheduledNotifications})',
            ),
            onTap: _busy ? null : _reschedule,
          ),
          if (_busy) const LinearProgressIndicator(),
          if (scheduler.lastError case final error?)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              tr('Os lembretes são agendados para os próximos 90 dias. Abra o ') +
              tr('aplicativo periodicamente para estender esse período.'),
            ),
          ),
        ],
      ),
    );
  }
}
