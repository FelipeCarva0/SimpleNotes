import 'dart:ui' as ui;

import '../repositories/settings_repository.dart';

/// Textos da interface conforme o idioma escolhido nas
/// configurações. A maior parte da interface usa [tr]
/// (translations.dart); aqui ficam os textos da tela de
/// configurações e o idioma ativo.
class AppStrings {
  /// Código do idioma ativo para [tr] ('pt', 'en', 'es', 'fr'),
  /// atualizado a cada build do app conforme a configuração.
  static String currentCode = 'pt';

  static bool get currentEnglish => currentCode == 'en';

  final String code;

  const AppStrings(this.code);

  factory AppStrings.of(AppLanguage language) {
    return switch (language) {
      AppLanguage.english => const AppStrings('en'),
      AppLanguage.espanhol => const AppStrings('es'),
      AppLanguage.frances => const AppStrings('fr'),
      AppLanguage.portugues => const AppStrings('pt'),
      AppLanguage.system => AppStrings(
        switch (ui.PlatformDispatcher.instance.locale.languageCode) {
          'en' => 'en',
          'es' => 'es',
          'fr' => 'fr',
          _ => 'pt',
        },
      ),
    };
  }

  String _pick(String pt, String en, String es, String fr) =>
      switch (code) { 'en' => en, 'es' => es, 'fr' => fr, _ => pt };

  String get settings => _pick('Eu', 'Settings', 'Ajustes', 'Réglages');
  String get appearance =>
      _pick('Aparência', 'Appearance', 'Apariencia', 'Apparence');
  String get theme => _pick('Tema', 'Theme', 'Tema', 'Thème');
  String get themeSubtitle => _pick(
    'Claro, escuro ou sistema',
    'Light, dark or system',
    'Claro, oscuro o sistema',
    'Clair, sombre ou système',
  );
  String get light => _pick('Claro', 'Light', 'Claro', 'Clair');
  String get dark => _pick('Escuro', 'Dark', 'Oscuro', 'Sombre');
  String get system => _pick('Sistema', 'System', 'Sistema', 'Système');
  String get language => _pick('Idioma', 'Language', 'Idioma', 'Langue');
  String get languageSubtitle => _pick(
    'Idioma da interface',
    'Interface language',
    'Idioma de la interfaz',
    "Langue de l'interface",
  );
  String get style => _pick('Estilo', 'Style', 'Estilo', 'Style');
  String get styleStandard =>
      _pick('Padrão', 'Standard', 'Estándar', 'Standard');
  String get styleStandardSubtitle => _pick(
    'O tema atual, sem mudanças',
    'The current theme, unchanged',
    'El tema actual, sin cambios',
    'Le thème actuel, inchangé',
  );
  String get styleCarvoakSubtitle => _pick(
    'Carvão e creme, com âmbar e brasa',
    'Charcoal and cream, with amber and ember',
    'Carbón y crema, con ámbar y brasa',
    'Charbon et crème, avec ambre et braise',
  );
  String get styleCustom =>
      _pick('Personalizado', 'Custom', 'Personalizado', 'Personnalisé');
  String get styleCustomSubtitle => _pick(
    'Seus estilos salvos, elemento a elemento',
    'Your saved styles, element by element',
    'Tus estilos guardados, elemento a elemento',
    'Vos styles enregistrés, élément par élément',
  );
  String get savedStyles => _pick(
    'Estilos salvos',
    'Saved styles',
    'Estilos guardados',
    'Styles enregistrés',
  );
  String get activeStyle => _pick('Ativo', 'Active', 'Activo', 'Actif');
  String get saveAsNewStyle => _pick(
    'Salvar como novo estilo',
    'Save as new style',
    'Guardar como nuevo estilo',
    'Enregistrer comme nouveau style',
  );
  String get styleName => _pick(
    'Nome do estilo',
    'Style name',
    'Nombre del estilo',
    'Nom du style',
  );
  String get save => _pick('Salvar', 'Save', 'Guardar', 'Enregistrer');
  String get cancel => _pick('Cancelar', 'Cancel', 'Cancelar', 'Annuler');
  String get deleteStyle => _pick(
    'Excluir estilo',
    'Delete style',
    'Eliminar estilo',
    'Supprimer le style',
  );
  String get elementColors => _pick(
    'Cores dos elementos',
    'Element colors',
    'Colores de los elementos',
    'Couleurs des éléments',
  );
  String elementLabel(CustomStyleElement element) {
    return switch (element) {
      CustomStyleElement.fundo =>
        _pick('Fundo', 'Background', 'Fondo', 'Fond'),
      CustomStyleElement.texto => _pick('Texto', 'Text', 'Texto', 'Texte'),
      CustomStyleElement.botao =>
        _pick('Botão', 'Button', 'Botón', 'Bouton'),
      CustomStyleElement.balao => _pick(
        'Balão da nota',
        'Note bubble',
        'Globo de la nota',
        'Bulle de la note',
      ),
      CustomStyleElement.destaque =>
        _pick('Destaque', 'Accent', 'Acento', 'Accent'),
    };
  }

  String get amoled =>
      _pick('Preto AMOLED', 'AMOLED black', 'Negro AMOLED', 'Noir AMOLED');
  String get amoledSubtitle => _pick(
    'Usar superfície preta no tema escuro',
    'Use a black surface in the dark theme',
    'Usar superficie negra en el tema oscuro',
    'Utiliser une surface noire dans le thème sombre',
  );
  String get fontSize => _pick(
    'Tamanho da fonte',
    'Font size',
    'Tamaño de fuente',
    'Taille de police',
  );
  String get notes => _pick('Notas', 'Notes', 'Notas', 'Notes');
}
