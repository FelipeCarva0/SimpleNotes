import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/models/tag.dart';
import 'package:simple_notes/providers/settings_provider.dart';
import 'package:simple_notes/repositories/settings_repository.dart';
import 'package:simple_notes/screens/calendar_screen.dart';
import 'package:simple_notes/screens/destination_picker_screen.dart';
import 'package:simple_notes/screens/settings_screen.dart';
import 'package:simple_notes/search/message_filter.dart';
import 'package:simple_notes/widgets/attachment_picker_sheet.dart';
import 'package:simple_notes/widgets/search_options_sheet.dart';

/// ITEM 5 — todo item de escolha/opção tem ícone + texto.
///
/// Não usa pumpAndSettle: as árvores montam sheets/diálogos animados;
/// bombeamento fixo de quadros, como nos testes das sprints 22-25.
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Repositório de settings em memória: evita SharedPreferences e deixa
/// o estado inicial do teste determinístico.
class _FakeSettingsRepository extends SettingsRepository {
  _FakeSettingsRepository(this.initial);

  final AppSettings initial;
  AppSettings saved = const AppSettings();

  @override
  Future<AppSettings> load() async => initial;

  @override
  Future<void> save(AppSettings settings) async {
    saved = settings;
  }
}

/// Abre [open] a partir de um botão e aguarda o sheet/diálogo montar.
Future<void> _openFromButton(
  WidgetTester tester,
  Future<void> Function(BuildContext context) open,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => ElevatedButton(
            onPressed: () => open(context),
            child: const Text('Abrir'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Abrir'));
  await _pumpFrames(tester);
}

/// O [ListTile] que contém [label] tem ao menos um [Icon] descendente.
void _expectTileWithIcon(WidgetTester tester, String label) {
  final tile = find.ancestor(
    of: find.text(label),
    matching: find.byType(ListTile),
  );
  expect(tile, findsOneWidget, reason: 'ListTile de "$label" não encontrado');
  expect(
    find.descendant(of: tile, matching: find.byType(Icon)),
    findsWidgets,
    reason: 'Item "$label" sem ícone',
  );
}

void main() {
  group('ícone em todo item de escolha (item 5)', () {
    testWidgets('sheet de anexo: todos os tipos têm ícone', (tester) async {
      await _openFromButton(
        tester,
        (context) => showAttachmentPickerSheet(context),
      );

      for (final label in [
        'Abrir câmera',
        'Galeria (fotos e vídeos)',
        'Gravar áudio',
        'Documentos',
        'Criar documento',
        'Criar folha',
      ]) {
        _expectTileWithIcon(tester, label);
      }
      // "Áudio do dispositivo" foi removido das opções de anexo.
      expect(find.text('Áudio do dispositivo'), findsNothing);
    });

    testWidgets('bottom sheet "Marcar no calendário": 3 opções com ícone',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => Consumer(
                  builder: (context, ref, _) => ElevatedButton(
                    onPressed: () => createCalendarMarksForMessages(
                      context,
                      ref,
                      [
                        Message(
                          id: 'm1',
                          conversationId: 'c1',
                          position: 0,
                          tipo: MessageType.texto,
                          conteudoTexto: 'oi',
                          data: DateTime(2026, 12, 11),
                        ),
                      ],
                    ),
                    child: const Text('Abrir'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Abrir'));
      await _pumpFrames(tester);

      _expectTileWithIcon(tester, 'Na data da anotação');
      _expectTileWithIcon(tester, 'Na data de hoje');
      _expectTileWithIcon(tester, 'Escolher data');
      expect(find.text('Marcação futura'), findsNothing);
    });

    testWidgets('filtros de busca: chips de tipo e de tag têm ícone',
        (tester) async {
      await _openFromButton(
        tester,
        (context) => showSearchFilterSheet(
          context,
          filter: MessageFilter.empty,
          availableTags: const [
            Tag(
              id: 't1',
              conversationId: 'c1',
              nome: 'TRABALHO',
              cor: '#1E88E5',
            ),
          ],
        ),
      );

      // Um ícone por tipo de anotação.
      for (final icon in [
        Icons.text_fields_outlined,
        Icons.image_outlined,
        Icons.videocam_outlined,
        Icons.audiotrack_outlined,
        Icons.insert_drive_file_outlined,
        Icons.mail_outline,
        Icons.draw_outlined,
      ]) {
        expect(find.byIcon(icon), findsOneWidget);
      }
      // Chip da tag: ícone na cor da tag + nome.
      final tagChip = find.ancestor(
        of: find.text('TRABALHO'),
        matching: find.byType(FilterChip),
      );
      expect(tagChip, findsOneWidget);
      expect(
        find.descendant(of: tagChip, matching: find.byType(Icon)),
        findsWidgets,
      );
    });

    testWidgets('encaminhar: opções têm ícone', (tester) async {
      await _openFromButton(
        tester,
        (context) => showForwardOptionsDialog(
          context,
          messageCount: 1,
          sourceProtected: false,
          destinationProtected: false,
        ),
      );

      expect(find.byIcon(Icons.event_outlined), findsOneWidget);
      expect(find.byIcon(Icons.label_outline), findsOneWidget);
    });

    testWidgets('configurações: linhas e dropdowns têm ícone',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(
              _FakeSettingsRepository(const AppSettings()),
            ),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await _pumpFrames(tester);

      // Linhas da tela (Tema, Estilo, AMOLED, fonte, visualização, nomes).
      for (final icon in [
        Icons.brightness_6_outlined,
        Icons.style_outlined,
        Icons.local_fire_department_outlined,
        Icons.color_lens_outlined,
        Icons.contrast_outlined,
        Icons.format_size,
        Icons.visibility_outlined,
        Icons.visibility_off_outlined,
      ]) {
        expect(find.byIcon(icon), findsWidgets, reason: '$icon ausente');
      }

      // Dropdown de tema aberto: cada opção tem seu ícone.
      await tester.tap(find.byType(DropdownButton<AppThemeMode>));
      await _pumpFrames(tester);
      expect(find.byIcon(Icons.light_mode_outlined), findsWidgets);
      expect(find.byIcon(Icons.dark_mode_outlined), findsWidgets);
      expect(find.byIcon(Icons.settings_outlined), findsWidgets);
      await tester.tap(find.text('Claro'));
      await _pumpFrames(tester);

      // Dropdown de visualização padrão aberto: Padrão e Caderno.
      await tester.tap(find.byType(DropdownButton<ConversationViewMode>));
      await _pumpFrames(tester);
      expect(find.byIcon(Icons.chat_bubble_outline), findsWidgets);
      expect(find.byIcon(Icons.book_outlined), findsWidgets);
    });
  });
}
