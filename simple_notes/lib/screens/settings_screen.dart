import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';
import '../theme/app_theme.dart';
import 'calendar_settings_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Eu')),
      body: ListView(
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Aparência',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          ListTile(
            title: const Text('Tema'),
            subtitle: const Text('Claro, escuro ou sistema'),
            trailing: DropdownButton<AppThemeMode>(
              value: settings.themeMode,
              onChanged: (value) {
                if (value != null) {
                  notifier.update(settings.copyWith(themeMode: value));
                }
              },
              items: const [
                DropdownMenuItem(
                  value: AppThemeMode.light,
                  child: Text('Claro'),
                ),
                DropdownMenuItem(
                  value: AppThemeMode.dark,
                  child: Text('Escuro'),
                ),
                DropdownMenuItem(
                  value: AppThemeMode.system,
                  child: Text('Sistema'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Wrap(
              spacing: 12,
              children: [
                for (var i = 0; i < AppTheme.palettes.length; i++)
                  Semantics(
                    label: 'Paleta ${i + 1}',
                    selected: settings.paletteIndex == i,
                    button: true,
                    child: InkWell(
                      onTap: () =>
                          notifier.update(settings.copyWith(paletteIndex: i)),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppTheme.palettes[i],
                          shape: BoxShape.circle,
                          border: settings.paletteIndex == i
                              ? Border.all(
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurface,
                                  width: 3,
                                )
                              : null,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SwitchListTile(
            title: const Text('Preto AMOLED'),
            subtitle: const Text('Usar superfície preta no tema escuro'),
            value: settings.amoled,
            onChanged: (value) =>
                notifier.update(settings.copyWith(amoled: value)),
          ),
          ListTile(
            title: const Text('Tamanho da fonte'),
            subtitle: Slider(
              value: settings.fontScale,
              min: 0.85,
              max: 1.5,
              divisions: 13,
              label: '${(settings.fontScale * 100).round()}%',
              onChanged: (value) =>
                  notifier.update(settings.copyWith(fontScale: value)),
            ),
          ),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Conversas',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          ListTile(
            title: const Text('Visualização padrão'),
            subtitle: const Text('Aplicada na Sprint 21'),
            trailing: DropdownButton<ConversationViewMode>(
              value: settings.conversationView,
              onChanged: (value) {
                if (value != null) {
                  notifier.update(settings.copyWith(conversationView: value));
                }
              },
              items: const [
                DropdownMenuItem(
                  value: ConversationViewMode.standard,
                  child: Text('Padrão'),
                ),
                DropdownMenuItem(
                  value: ConversationViewMode.notebook,
                  child: Text('Caderno'),
                ),
              ],
            ),
          ),
          SwitchListTile(
            title: const Text('Ocultar nome de foto e vídeo'),
            subtitle: const Text('Aplicado na Sprint 21'),
            value: settings.hideMediaNames,
            onChanged: (value) =>
                notifier.update(settings.copyWith(hideMediaNames: value)),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Lembretes do calendário'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CalendarSettingsScreen()),
            ),
          ),
        ],
      ),
    );
  }
}
