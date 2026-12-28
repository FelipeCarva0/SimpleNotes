import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/app.dart';
import 'package:simple_notes/l10n/app_strings.dart';
import 'package:simple_notes/l10n/translations.dart';
import 'package:simple_notes/models/conversation.dart';
import 'package:simple_notes/repositories/settings_repository.dart';

/// Filho que lê o idioma do campo estático, sem assinar
/// configuração nenhuma — como a barra inferior e as abas já
/// construídas faziam. Guarda estado para provar que a
/// reaplicação reconstrói sem recriar a tela.
class _StaticLanguageChild extends StatefulWidget {
  const _StaticLanguageChild();

  @override
  State<_StaticLanguageChild> createState() => _StaticLanguageChildState();
}

class _StaticLanguageChildState extends State<_StaticLanguageChild> {
  int _taps = 0;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: () => setState(() => _taps++),
      child: Text('${tr('Calendário')} $_taps'),
    );
  }
}

void main() {
  tearDown(() => AppStrings.currentCode = 'pt');

  testWidgets(
    'trocar a configuração reconstrói quem não assina nada, '
    'preservando o estado',
    (tester) async {
      AppStrings.currentCode = 'es';
      const child = _StaticLanguageChild();
      await tester.pumpWidget(
        const MaterialApp(
          home: SettingsRebuilder(settings: AppSettings(), child: child),
        ),
      );
      expect(find.text('Calendario 0'), findsOneWidget);

      await tester.tap(find.byType(TextButton));
      await tester.pump();
      expect(find.text('Calendario 1'), findsOneWidget);

      // Nova configuração + idioma novo: o filho é o mesmo widget
      // const e não assina nada; mesmo assim tem que atualizar.
      AppStrings.currentCode = 'en';
      await tester.pumpWidget(
        const MaterialApp(
          home: SettingsRebuilder(
            settings: AppSettings(language: AppLanguage.english),
            child: child,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Calendar 1'), findsOneWidget);
    },
  );

  test('título automático acompanha o idioma; o do usuário, não', () {
    final automatic = Conversation(
      id: 'a',
      titulo: 'Sem título',
      criadoEm: DateTime(2026),
      atualizadoEm: DateTime(2026),
      tituloAutomatico: true,
    );
    final named = Conversation(
      id: 'b',
      titulo: 'Sem título',
      criadoEm: DateTime(2026),
      atualizadoEm: DateTime(2026),
    );

    AppStrings.currentCode = 'en';
    expect(automatic.tituloExibido, 'Untitled');
    expect(named.tituloExibido, 'Sem título');

    AppStrings.currentCode = 'es';
    expect(automatic.tituloExibido, 'Sin título');

    AppStrings.currentCode = 'fr';
    expect(automatic.tituloExibido, 'Sans titre');

    AppStrings.currentCode = 'pt';
    expect(automatic.tituloExibido, 'Sem título');
  });
}
