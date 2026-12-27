import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../l10n/app_strings.dart';
import '../providers/settings_provider.dart';
import '../repositories/settings_repository.dart';
import '../theme/app_theme.dart';
import '../widgets/color_wheel.dart';
import 'calendar_settings_screen.dart';
import 'permissions_screen.dart';
import 'terms_about_screens.dart';
import '../l10n/translations.dart';
import '../widgets/landscape_form_dialog.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final strings = AppStrings.of(settings.language);

    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    return Scaffold(
      appBar: AppBar(
        // Altura padrão até a fonte máxima (1,5); acima, cresce
        // para o título não cortar na vertical.
        toolbarHeight: fontScale <= 1.5 ? null : 36 * fontScale,
        title: Text(strings.settings),
      ),
      body: ListView(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              tr('Aparência'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          _ChoiceTile<AppThemeMode>(
            // ITEM 5 — ícone em todo item de escolha.
            icon: Icons.brightness_6_outlined,
            title: tr('Tema'),
            subtitle: tr('Claro, escuro ou sistema'),
            dropdown: DropdownButton<AppThemeMode>(
              value: settings.themeMode,
              onChanged: (value) {
                if (value != null) {
                  notifier.update(settings.copyWith(themeMode: value));
                }
              },
              items: [
                DropdownMenuItem(
                  value: AppThemeMode.light,
                  child: Row(
                    children: [
                      Icon(Icons.light_mode_outlined),
                      SizedBox(width: 12),
                      Text(tr('Claro')),
                    ],
                  ),
                ),
                DropdownMenuItem(
                  value: AppThemeMode.dark,
                  child: Row(
                    children: [
                      Icon(Icons.dark_mode_outlined),
                      SizedBox(width: 12),
                      Text(tr('Escuro')),
                    ],
                  ),
                ),
                DropdownMenuItem(
                  value: AppThemeMode.system,
                  child: Row(
                    children: [
                      Icon(Icons.settings_outlined),
                      SizedBox(width: 12),
                      Text(tr('Sistema')),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _ChoiceTile<AppLanguage>(
            icon: Icons.language_outlined,
            title: strings.language,
            subtitle: strings.languageSubtitle,
            dropdown: DropdownButton<AppLanguage>(
              value: settings.language,
              onChanged: (value) {
                if (value != null) {
                  notifier.update(settings.copyWith(language: value));
                }
              },
              items: [
                DropdownMenuItem(
                  value: AppLanguage.system,
                  child: Row(
                    children: [
                      const Icon(Icons.settings_outlined),
                      const SizedBox(width: 12),
                      Text(strings.system),
                    ],
                  ),
                ),
                const DropdownMenuItem(
                  value: AppLanguage.portugues,
                  child: Row(
                    children: [
                      Icon(Icons.translate_outlined),
                      SizedBox(width: 12),
                      Text('Português'),
                    ],
                  ),
                ),
                const DropdownMenuItem(
                  value: AppLanguage.espanhol,
                  child: Row(
                    children: [
                      Icon(Icons.translate_outlined),
                      SizedBox(width: 12),
                      Text('Español'),
                    ],
                  ),
                ),
                const DropdownMenuItem(
                  value: AppLanguage.frances,
                  child: Row(
                    children: [
                      Icon(Icons.translate_outlined),
                      SizedBox(width: 12),
                      Text('Français'),
                    ],
                  ),
                ),
                const DropdownMenuItem(
                  value: AppLanguage.english,
                  child: Row(
                    children: [
                      Icon(Icons.translate_outlined),
                      SizedBox(width: 12),
                      Text('English'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              tr('Estilo'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          RadioGroup<AppStyle>(
            groupValue: settings.appStyle,
            onChanged: (value) {
              if (value == null) return;
              if (value == AppStyle.personalizado &&
                  settings.customStyles.isEmpty) {
                final created = CustomStyle(
                  id: 'estilo-${DateTime.now().microsecondsSinceEpoch}',
                  name: tr('Meu estilo'),
                  colors: settings.customPaletteColor == null
                      ? const {}
                      : {
                          CustomStyleElement.botao:
                              settings.customPaletteColor!,
                        },
                );
                notifier.update(
                  settings.copyWith(
                    appStyle: value,
                    customStyles: [created],
                    activeCustomStyleId: created.id,
                  ),
                );
              } else {
                notifier.update(settings.copyWith(appStyle: value));
              }
            },
            child: Column(
              children: [
                for (final style in AppStyle.values) ...[
                  RadioListTile<AppStyle>(
                    controlAffinity: ListTileControlAffinity.trailing,
                    secondary: Icon(_styleIcon(style)),
                    title: Text(_styleLabel(style)),
                    subtitle: Text(_styleSubtitle(style)),
                    value: style,
                  ),
                  // As cores do Padrão logo abaixo dele.
                  if (style == AppStyle.padrao &&
                      settings.appStyle == AppStyle.padrao)
                    Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Wrap(
                    // Alvo de toque de 48 em volta do círculo de
                    // 40; o espaçamento menor compensa o passo.
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      for (var i = 0; i < AppTheme.palettes.length; i++)
                        Semantics(
                          label: tr('Paleta ${i + 1}'),
                          selected: settings.paletteIndex == i,
                          button: true,
                          child: InkWell(
                            onTap: () => notifier.update(
                              settings.copyWith(paletteIndex: i),
                            ),
                            borderRadius: BorderRadius.circular(24),
                            child: SizedBox(
                              width: 48,
                              height: 48,
                              child: Center(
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
                          ),
                        ),
                    ],
                  ),
                ),
                ],
              ],
            ),
          ),
          if (settings.appStyle == AppStyle.personalizado)
            _CustomStyleSection(
              settings: settings,
              strings: strings,
              onChanged: notifier.update,
            ),
          SwitchListTile(
            secondary: const Icon(Icons.contrast_outlined),
            title: Text(tr('Preto AMOLED')),
            subtitle: Text(tr('Usar superfície preta no tema escuro')),
            value: settings.amoled,
            onChanged: (value) =>
                notifier.update(settings.copyWith(amoled: value)),
          ),
          ListTile(
            leading: const Icon(Icons.format_size),
            title: Text(tr('Tamanho da fonte')),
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
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text(
              tr('Notas'),
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          _ChoiceTile<ConversationViewMode>(
            icon: Icons.visibility_outlined,
            title: tr('Visualização padrão'),
            subtitle: tr('Usada quando a nota está em "Seguir global"'),
            dropdown: DropdownButton<ConversationViewMode>(
              value: settings.conversationView,
              onChanged: (value) {
                if (value != null) {
                  notifier.update(settings.copyWith(conversationView: value));
                }
              },
              items: [
                DropdownMenuItem(
                  value: ConversationViewMode.standard,
                  child: Row(
                    children: [
                      Icon(Icons.chat_bubble_outline),
                      SizedBox(width: 12),
                      Text(tr('Padrão')),
                    ],
                  ),
                ),
                DropdownMenuItem(
                  value: ConversationViewMode.notebook,
                  child: Row(
                    children: [
                      Icon(Icons.book_outlined),
                      SizedBox(width: 12),
                      Text(tr('Caderno')),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Rótulo/ícone pelo estado: nomes ocultos (ligado) a opção
          // diz "Mostrar nome da mídia"; visíveis, "Ocultar nome da
          // mídia". O interruptor continua valendo o mesmo: ligado =
          // nomes ocultos (`hideMediaNames`).
          SwitchListTile(
            secondary: Icon(
              settings.hideMediaNames
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
            ),
            title: Text(
              settings.hideMediaNames
                  ? tr('Mostrar nome da mídia')
                  : tr('Ocultar nome da mídia'),
            ),
            subtitle: Text(
              tr('Vale para foto, vídeo, folha e áudio, salvo escolha ') +
              tr('da nota'),
            ),
            value: settings.hideMediaNames,
            onChanged: (value) =>
                notifier.update(settings.copyWith(hideMediaNames: value)),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.photo_size_select_small_outlined),
            title: Text(tr('Mídia em miniatura')),
            subtitle: Text(
              tr('Ligado: foto, vídeo e folha aparecem em prévia grande; ') +
              tr('desligado: ícone do arquivo ') +
              tr('(a folha, em miniatura pequena)'),
            ),
            value: settings.mediaThumbnail,
            onChanged: (value) =>
                notifier.update(settings.copyWith(mediaThumbnail: value)),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: Text(tr('Lembretes do calendário')),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const CalendarSettingsScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.admin_panel_settings_outlined),
            title: Text(tr('Gerenciar permissões')),
            subtitle: Text(
              tr('Ver o que está ativo e ativar ou desativar'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const PermissionsScreen()),
            ),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.restart_alt),
            title: Text(tr('Voltar configuração padrão')),
            subtitle: Text(
              tr('Tema, cores, fonte e visualização voltam ao padrão; ') +
              tr('suas notas não são apagadas'),
            ),
            onTap: () => _confirmResetDefaults(context, notifier, settings),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(tr('Termos de Uso')),
            subtitle: Text(tr('Compromissos de uso e privacidade (LGPD)')),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const TermsOfUseScreen()),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.info_outlined),
            title: Text(tr('Sobre')),
            subtitle: Text(tr('O que é a aplicação e sua versão')),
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
  /// instalação nova (`AppSettings()`), sem tocar nas notas.
  Future<void> _confirmResetDefaults(
    BuildContext context,
    SettingsNotifier notifier,
    AppSettings current,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StandardDialog(
        icon: Icons.restart_alt,
        title: Text(tr('Voltar configuração padrão?')),
        content: Text(
          tr('Tema, cores, tamanho da fonte, visualização e demais ') +
          tr('opções desta tela voltam ao padrão de instalação nova. ') + tr('Suas notas, arquivos e lembretes não são apagados.'),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.pop(ctx, false),
            icon: const Icon(Icons.close),
            label: Text(tr('Cancelar')),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, true),
            icon: const Icon(Icons.restart_alt),
            label: Text(tr('Restaurar')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await notifier.update(
      const AppSettings().copyWith(
        language: current.language,
        customStyles: current.customStyles,
        activeCustomStyleId: current.activeCustomStyleId,
      ),
    );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('Configurações restauradas para o padrão.')),
      ),
    );
  }
}

/// Item de escolha com dropdown (tema, idioma, visualização).
///
/// Em fonte normal o dropdown fica à direita, como sempre. Com a
/// fonte grande ele desce para baixo do subtítulo: à direita, ele
/// espremia título e subtítulo numa coluna estreita de palavras
/// quebradas (e, no limite, estourava a largura da linha).
class _ChoiceTile<T> extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final DropdownButton<T> dropdown;

  const _ChoiceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.dropdown,
  });

  @override
  Widget build(BuildContext context) {
    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    if (fontScale <= 1.3) {
      return ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: dropdown,
      );
    }
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(subtitle),
          const SizedBox(height: 4),
          Align(alignment: Alignment.centerLeft, child: dropdown),
        ],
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
      return tr('Padrão');
    case AppStyle.carvoak:
      return 'CARVOAK';
    case AppStyle.personalizado:
      return tr('Personalizado');
  }
}

String _styleSubtitle(AppStyle style) {
  switch (style) {
    case AppStyle.padrao:
      return tr('O tema atual, sem mudanças');
    case AppStyle.carvoak:
      return tr('Carvão e creme, com âmbar e brasa');
    case AppStyle.personalizado:
      return tr('Seus estilos salvos, elemento a elemento');
  }
}

/// Seção do estilo Personalizado: estilos salvos (um ativo por
/// vez), cor de cada elemento só pela roda de cores, salvar como
/// novo estilo e excluir. Editar um elemento altera o estilo
/// ativo na hora; "Salvar como novo" guarda uma cópia com outro
/// nome e a deixa ativa.
class _CustomStyleSection extends StatelessWidget {
  final AppSettings settings;
  final AppStrings strings;
  final Future<void> Function(AppSettings) onChanged;

  const _CustomStyleSection({
    required this.settings,
    required this.strings,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final active = settings.activeCustomStyle;
    final scheme = Theme.of(context).colorScheme;
    Color effective(CustomStyleElement element) {
      final value = active?.colors[element];
      if (value != null) return Color(value);
      return switch (element) {
        CustomStyleElement.fundo => scheme.surface,
        CustomStyleElement.texto => scheme.onSurface,
        CustomStyleElement.botao => scheme.primary,
        CustomStyleElement.balao => scheme.primaryContainer,
        CustomStyleElement.destaque => scheme.secondary,
      };
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            strings.savedStyles,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        for (final style in settings.customStyles)
          ListTile(
            leading: Icon(
              style.id == active?.id
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
            title: Text(style.name),
            subtitle: style.id == active?.id ? Text(strings.activeStyle) : null,
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: strings.deleteStyle,
              onPressed: () => _delete(style),
            ),
            onTap: () =>
                onChanged(settings.copyWith(activeCustomStyleId: style.id)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: OutlinedButton.icon(
            onPressed: active == null ? null : () => _saveAsNew(context),
            icon: const Icon(Icons.bookmark_add_outlined),
            label: Text(strings.saveAsNewStyle),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Text(
            strings.elementColors,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        for (final element in CustomStyleElement.values)
          ListTile(
            key: Key('custom_element_${element.name}'),
            leading: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: effective(element),
                shape: BoxShape.circle,
                border: Border.all(color: scheme.outline),
              ),
            ),
            title: Text(strings.elementLabel(element)),
            subtitle: Text(colorToHex(effective(element))),
            trailing: const Icon(Icons.color_lens_outlined),
            onTap: active == null
                ? null
                : () async {
                    final chosen = await showColorWheelDialog(
                      context,
                      initialColor: effective(element),
                      title: strings.elementLabel(element),
                    );
                    if (chosen == null) return;
                    final updated = active.withColor(
                      element,
                      chosen.toARGB32(),
                    );
                    await onChanged(
                      settings.copyWith(
                        customStyles: [
                          for (final style in settings.customStyles)
                            style.id == updated.id ? updated : style,
                        ],
                      ),
                    );
                  },
          ),
      ],
    );
  }

  Future<void> _delete(CustomStyle style) async {
    final remaining = settings.customStyles
        .where((s) => s.id != style.id)
        .toList();
    await onChanged(
      settings.copyWith(
        customStyles: remaining,
        activeCustomStyleId: remaining.isEmpty ? null : remaining.first.id,
        clearActiveCustomStyleId: remaining.isEmpty,
      ),
    );
  }

  Future<void> _saveAsNew(BuildContext context) async {
    final active = settings.activeCustomStyle;
    if (active == null) return;
    // O diálogo é dono do controller: descartar aqui, logo após o
    // showDialog devolver, quebrava a animação de saída, que ainda
    // reconstrói o TextField com o controller já descartado.
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => _StyleNameDialog(
        strings: strings,
        initialName: '${active.name} ${settings.customStyles.length + 1}',
      ),
    );
    if (name == null || name.isEmpty) return;
    final created = CustomStyle(
      id: 'estilo-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      colors: active.colors,
    );
    await onChanged(
      settings.copyWith(
        customStyles: [...settings.customStyles, created],
        activeCustomStyleId: created.id,
      ),
    );
  }
}

class _StyleNameDialog extends StatefulWidget {
  final AppStrings strings;
  final String initialName;

  const _StyleNameDialog({required this.strings, required this.initialName});

  @override
  State<_StyleNameDialog> createState() => _StyleNameDialogState();
}

class _StyleNameDialogState extends State<_StyleNameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = widget.strings;
    return LandscapeFormDialog(
      icon: Icons.bookmark_add_outlined,
      title: Text(strings.saveAsNewStyle),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(labelText: strings.styleName),
      ),
      actions: [
        TextButton.icon(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.close),
          label: Text(strings.cancel),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          icon: const Icon(Icons.save_outlined),
          label: Text(strings.save),
        ),
      ],
    );
  }
}
