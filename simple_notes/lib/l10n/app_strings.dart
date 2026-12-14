import 'dart:ui' as ui;

import '../repositories/settings_repository.dart';

/// Textos da interface conforme o idioma escolhido nas
/// configurações. Começa pela tela de configurações (e pelo
/// locale do app, que já muda datas e widgets do sistema); as
/// demais telas migram para cá aos poucos.
class AppStrings {
  /// Idioma ativo para [tr] (translations.dart), atualizado a
  /// cada build do app conforme a configuração.
  static bool currentEnglish = false;

  final bool english;

  const AppStrings(this.english);

  factory AppStrings.of(AppLanguage language) {
    return switch (language) {
      AppLanguage.english => const AppStrings(true),
      AppLanguage.portugues => const AppStrings(false),
      AppLanguage.system => AppStrings(
        ui.PlatformDispatcher.instance.locale.languageCode == 'en',
      ),
    };
  }

  String get settings => english ? 'Settings' : 'Eu';
  String get appearance => english ? 'Appearance' : 'Aparência';
  String get theme => english ? 'Theme' : 'Tema';
  String get themeSubtitle =>
      english ? 'Light, dark or system' : 'Claro, escuro ou sistema';
  String get light => english ? 'Light' : 'Claro';
  String get dark => english ? 'Dark' : 'Escuro';
  String get system => english ? 'System' : 'Sistema';
  String get language => english ? 'Language' : 'Idioma';
  String get languageSubtitle => english
      ? 'Interface language'
      : 'Idioma da interface';
  String get style => english ? 'Style' : 'Estilo';
  String get styleStandard => english ? 'Standard' : 'Padrão';
  String get styleStandardSubtitle =>
      english ? 'The current theme, unchanged' : 'O tema atual, sem mudanças';
  String get styleCarvoakSubtitle => english
      ? 'Charcoal and cream, with amber and ember'
      : 'Carvão e creme, com âmbar e brasa';
  String get styleCustom => english ? 'Custom' : 'Personalizado';
  String get styleCustomSubtitle => english
      ? 'Your saved styles, element by element'
      : 'Seus estilos salvos, elemento a elemento';
  String get savedStyles => english ? 'Saved styles' : 'Estilos salvos';
  String get activeStyle => english ? 'Active' : 'Ativo';
  String get saveAsNewStyle =>
      english ? 'Save as new style' : 'Salvar como novo estilo';
  String get styleName => english ? 'Style name' : 'Nome do estilo';
  String get save => english ? 'Save' : 'Salvar';
  String get cancel => english ? 'Cancel' : 'Cancelar';
  String get deleteStyle => english ? 'Delete style' : 'Excluir estilo';
  String get elementColors =>
      english ? 'Element colors' : 'Cores dos elementos';
  String elementLabel(CustomStyleElement element) {
    return switch (element) {
      CustomStyleElement.fundo => english ? 'Background' : 'Fundo',
      CustomStyleElement.texto => english ? 'Text' : 'Texto',
      CustomStyleElement.botao => english ? 'Button' : 'Botão',
      CustomStyleElement.balao =>
        english ? 'Note bubble' : 'Balão da nota',
      CustomStyleElement.destaque => english ? 'Accent' : 'Destaque',
    };
  }

  String get amoled => english ? 'AMOLED black' : 'Preto AMOLED';
  String get amoledSubtitle => english
      ? 'Use a black surface in the dark theme'
      : 'Usar superfície preta no tema escuro';
  String get fontSize => english ? 'Font size' : 'Tamanho da fonte';
  String get notes => english ? 'Notes' : 'Notas';
}
