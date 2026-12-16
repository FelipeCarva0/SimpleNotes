import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/l10n/app_strings.dart';
import 'package:simple_notes/l10n/translations.dart';
import 'package:simple_notes/l10n/translations_es.dart';
import 'package:simple_notes/l10n/translations_fr.dart';
import 'package:simple_notes/screens/terms_about_screens.dart';

void main() {
  group('cobertura dos dicionários', () {
    test('espanhol e francês têm as mesmas chaves do inglês', () {
      expect(esTranslations.keys.toSet(), enTranslations.keys.toSet());
      expect(frTranslations.keys.toSet(), enTranslations.keys.toSet());
      expect(esPhrases.keys.toSet(), enPhrases.keys.toSet());
      expect(frPhrases.keys.toSet(), enPhrases.keys.toSet());
    });

    test('nenhuma tradução está vazia', () {
      for (final dict in [
        enTranslations,
        esTranslations,
        frTranslations,
        enPhrases,
        esPhrases,
        frPhrases,
      ]) {
        for (final entry in dict.entries) {
          expect(
            entry.value.trim(),
            isNotEmpty,
            reason: 'tradução vazia para "${entry.key}"',
          );
        }
      }
    });
  });

  group('Termos e Sobre por idioma', () {
    tearDown(() => AppStrings.currentCode = 'pt');

    Future<void> pumpScreen(
      WidgetTester tester,
      String code,
      Widget screen,
    ) async {
      AppStrings.currentCode = code;
      await tester.pumpWidget(MaterialApp(home: screen));
      await tester.pump();
    }

    testWidgets('espanhol abre Termos e Sobre em espanhol', (tester) async {
      await pumpScreen(tester, 'es', const TermsOfUseScreen());
      expect(find.text('Términos de uso y privacidad'), findsOneWidget);
      expect(find.textContaining('Última actualización'), findsOneWidget);

      await pumpScreen(tester, 'es', const AboutScreen());
      expect(find.textContaining('Versión 1.0.0'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Sin conexión por diseño'),
        200,
      );
      expect(find.text('Sin conexión por diseño'), findsOneWidget);
    });

    testWidgets('francês abre Termos e Sobre em francês', (tester) async {
      await pumpScreen(tester, 'fr', const TermsOfUseScreen());
      expect(
        find.text('Conditions d’utilisation et confidentialité'),
        findsOneWidget,
      );
      expect(find.textContaining('Dernière mise à jour'), findsOneWidget);

      await pumpScreen(tester, 'fr', const AboutScreen());
      expect(find.textContaining('Version 1.0.0'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Hors ligne par conception'),
        200,
      );
      expect(find.text('Hors ligne par conception'), findsOneWidget);
    });
  });
}
