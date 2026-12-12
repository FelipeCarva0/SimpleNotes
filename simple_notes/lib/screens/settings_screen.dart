import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/color_wheel.dart';
import 'calendar_settings_screen.dart';
import 'terms_about_screens.dart';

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
            // ITEM 5 — ícone em todo item de escolha.
            leading: const Icon(Icons.brightness_6_outlined),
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
                  child: Row(
                    children: [
                      Icon(Icons.light_mode_outlined),
                      SizedBox(width: 12),
                      Text('Claro'),
                    ],
                  ),
                ),
                DropdownMenuItem(
                  value: AppThemeMode.dark,
                  child: Row(
                    children: [
                      Icon(Icons.dark_mode_outlined),
                      SizedBox(width: 12),
                      Text('Escuro'),
                    ],
                  ),
                ),
                DropdownMenuItem(
                  value: AppThemeMode.system,
                  child: Row(
                    children: [
                      Icon(Icons.settings_outlined),
                      SizedBox(width: 12),
                      Text('Sistema'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              'Estilo',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          RadioGroup<AppStyle>(
            groupValue: settings.appStyle,
            onChanged: (value) {
              if (value != null) {
                notifier.update(settings.copyWith(appStyle: value));
              }
            },
            child: Column(
              children: [
                for (final style in AppStyle.values)
                  RadioListTile<AppStyle>(
                    controlAffinity: ListTileControlAffinity.trailing,
                    secondary: Icon(_styleIcon(style)),
                    title: Text(_styleLabel(style)),
                    subtitle: Text(_styleSubtitle(style)),
                    value: style,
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
                Semantics(
                  label: settings.customPaletteColor == null
                      ? 'Cor personalizada'
                      : 'Cor personalizada ${colorToHex(Color(settings.customPaletteColor!))}',
                  button: true,
                  child: InkWell(
                    key: const Key('custom_palette_color'),
                    onTap: () async {
                      final current = settings.customPaletteColor == null
                          ? AppTheme.palettes[settings.paletteIndex.clamp(
                              0,
                              AppTheme.palettes.length - 1,
                            )]
                          : Color(settings.customPaletteColor!);
                      final chosen = await showColorWheelDialog(
                        context,
                        initialColor: current,
                        title: 'Cor personalizada do tema',
                      );
                      if (chosen != null) {
                        await notifier.update(
                          settings.copyWith(customPaletteColor: chosen.toARGB32()),
                        );
                      }
                    },
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: settings.customPaletteColor == null
                            ? null
                            : Color(settings.customPaletteColor!),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                      child: settings.customPaletteColor == null
                          ? const Icon(Icons.add)
                          : null,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (settings.customPaletteColor != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Cor personalizada ${colorToHex(Color(settings.customPaletteColor!))} — usada como base do tema no estilo Personalizado.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => notifier.update(
                      settings.copyWith(clearCustomPaletteColor: true),
                    ),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Remover'),
                  ),
                ],
              ),
            ),
          SwitchListTile(
            secondary: const Icon(Icons.contrast_outlined),
            title: const Text('Preto AMOLED'),
            subtitle: const Text('Usar superfície preta no tema escuro'),
            value: settings.amoled,
            onChanged: (value) =>
                notifier.update(settings.copyWith(amoled: value)),
          ),
          ListTile(
            leading: const Icon(Icons.format_size),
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
            leading: const Icon(Icons.visibility_outlined),
            title: const Text('Visualização padrão'),
            subtitle: const Text(
              'Usada quando a conversa está em "Seguir global"',
            ),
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
                  child: Row(
                    children: [
                      Icon(Icons.chat_bubble_outline),
                      SizedBox(width: 12),
                      Text('Padrão'),
                    ],
                  ),
                ),
                DropdownMenuItem(
                  value: ConversationViewMode.notebook,
                  child: Row(
                    children: [
                      Icon(Icons.book_outlined),
                      SizedBox(width: 12),
                      Text('Caderno'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.visibility_off_outlined),
            title: const Text('Ocultar nome de foto, vídeo, folha e áudio'),
            subtitle: const Text(
              'Vale para foto, vídeo, folha e áudio, salvo escolha '
              'da conversa',
            ),
            value: settings.hideMediaNames,
            onChanged: (value) =>
                notifier.update(settings.copyWith(hideMediaNames: value)),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.photo_size_select_small_outlined),
            title: const Text('Mídia em miniatura'),
            subtitle: const Text(
              'Ligado: foto, vídeo e folha aparecem em prévia grande; '
              'desligado: ícone do arquivo '
              '(a folha, em miniatura pequena)',
            ),
            value: settings.mediaThumbnail,
            onChanged: (value) =>
                notifier.update(settings.copyWith(mediaThumbnail: value)),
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
          const Divider(),
          ListTile(
            leading: const Icon(Icons.restart_alt),
            title: const Text('Voltar configuração padrão'),
            subtitle: const Text(
              'Tema, cores, fonte e visualização voltam ao padrão; '
              'suas conversas não são apagadas',
            ),
            onTap: () => _confirmResetDefaults(context, notifier),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Termos de Uso'),
            subtitle: const Text('Compromissos de uso e privacidade (LGPD)'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TermsOfUseScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.info_outlined),
            title: const Text('Sobre'),
            subtitle: const Text('O que é a aplicação e sua versão'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const AboutScreen()),
            ),
          ),
        ],
      ),
    );
  }

  /// Confirma e restaura as configurações para o padrão de
  /// instalação nova (`AppSettings()`), sem tocar nas conversas.
  Future<void> _confirmResetDefaults(
    BuildContext context,
    SettingsNotifier notifier,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.restart_alt),
        title: const Text('Voltar configuração padrão?'),
        content: const Text(
          'Tema, cores, tamanho da fonte, visualização e demais '
          'opções desta tela voltam ao padrão de instalação nova. '
          'Suas conversas, arquivos e lembretes não são apagados.',
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.pop(ctx, false),
            icon: const Icon(Icons.close),
            label: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.restart_alt),
            label: const Text('Restaurar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await notifier.update(const AppSettings());
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Configurações restauradas para o padrão.'),
      ),
    );
  }
}

/// Ícone de cada estilo (item 5: toda opção tem ícone + texto).
IconData _styleIcon(AppStyle style) {
  switch (style) {
    case AppStyle.padrao:
      return Icons.style_outlined;
    case AppStyle.carvoak:
      return Icons.local_fire_department_outlined;
    case AppStyle.personalizado:
      return Icons.color_lens_outlined;
  }
}

String _styleLabel(AppStyle style) {
  switch (style) {
    case AppStyle.padrao:
      return 'Padrão';
    case AppStyle.carvoak:
      return 'CARVOAK';
    case AppStyle.personalizado:
      return 'Personalizado';
  }
}

String _styleSubtitle(AppStyle style) {
  switch (style) {
    case AppStyle.padrao:
      return 'O tema atual, sem mudanças';
    case AppStyle.carvoak:
      return 'Carvão e creme, com âmbar e brasa';
    case AppStyle.personalizado:
      return 'Sua cor personalizada como base do tema';
  }
}
