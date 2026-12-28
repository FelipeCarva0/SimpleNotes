import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/conversation.dart';
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/models/tag.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/providers/settings_provider.dart';
import 'package:simple_notes/providers/tag_providers.dart';
import 'package:simple_notes/repositories/settings_repository.dart';
import 'package:simple_notes/screens/home_screen.dart';
import 'package:simple_notes/screens/main_shell.dart';
import 'package:simple_notes/screens/permissions_screen.dart';
import 'package:simple_notes/screens/search_results_screen.dart';
import 'package:simple_notes/screens/settings_screen.dart';
import 'package:simple_notes/search/message_filter.dart';
import 'package:simple_notes/services/permissions_service.dart';
import 'package:simple_notes/widgets/search_options_sheet.dart';
import 'package:simple_notes/widgets/tag_chip.dart';
import 'package:simple_notes/widgets/tag_picker_many_sheet.dart';
import 'package:simple_notes/widgets/tag_ribbon.dart';

/// Área 1 da varredura de fonte máxima: home, shell, configurações,
/// permissões, busca e tags em 150% (máximo do app) e além (200% e
/// 250%, margem), retrato estreito e paisagem. Nenhum overflow pode
/// aparecer; o que é reticências por desenho continua reticências.

class _FakePermissionsService extends PermissionsService {
  const _FakePermissionsService();

  @override
  Future<List<AppPermissionInfo>> status() async => const [
    AppPermissionInfo(key: 'camera', status: AppPermissionStatus.denied),
    AppPermissionInfo(
      key: 'notifications',
      status: AppPermissionStatus.granted,
    ),
    AppPermissionInfo(key: 'exactAlarm', status: AppPermissionStatus.denied),
  ];
}

class _FakeSettingsRepository extends SettingsRepository {
  _FakeSettingsRepository(this.initial);

  final AppSettings initial;

  @override
  Future<AppSettings> load() async => initial;

  @override
  Future<void> save(AppSettings settings) async {}
}

Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void _setView(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// MaterialApp com a fonte aplicada via textScaler, como o app.dart.
Widget _app(double scale, Widget home, {List<Override> overrides = const []}) {
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: home,
    ),
  );
}

const _tag = Tag(
  id: 't1',
  conversationId: 'c1',
  nome: 'TRABALHO IMPORTANTE',
  cor: '#E53935',
);

ConversationSummary _summary({String? preview, MessageType? lastType}) {
  final now = DateTime(2026, 12, 27, 10, 30);
  return ConversationSummary(
    conversation: Conversation(
      id: 'c1',
      titulo: 'Nota com um título bem comprido para a grade',
      criadoEm: now,
      atualizadoEm: now,
    ),
    messageCount: 12,
    lastPreview: preview,
    lastMessage: lastType == null
        ? null
        : Message(
            id: 'm1',
            conversationId: 'c1',
            position: 1000,
            tipo: lastType,
            conteudoTexto: preview,
            data: now,
          ),
  );
}

void main() {
  group('TagRibbon e TagChip', () {
    testWidgets('data inteira em 250% numa largura estreita', (tester) async {
      _setView(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          2.5,
          Scaffold(
            body: SizedBox(
              width: 320,
              child: TagRibbon(date: DateTime(2026, 12, 27), tag: _tag),
            ),
          ),
        ),
      );
      await _pumpFrames(tester, 5);
      expect(tester.takeException(), isNull);
      // A data não fica presa nos 25% antigos (80 de 320).
      expect(tester.getSize(find.text('27/12/2026')).width, greaterThan(80));
      expect(
        tester.getSize(find.byType(TagRibbon)).height,
        TagRibbon.heightForScale(2.5),
      );
      // A ponta direita recua para não vazar atrás do balão
      // (a caixa pintada é 12 px mais curta que a linha).
      expect(
        tester
            .getSize(
              find.descendant(
                of: find.byType(TagRibbon),
                matching: find.byType(DecoratedBox),
              ),
            )
            .width,
        320 - TagRibbon.rightInset,
      );
    });

    testWidgets('chip cresce com a fonte em vez de cortar o nome', (
      tester,
    ) async {
      _setView(tester, const Size(360, 640));
      Future<double> chipWidth(double scale) async {
        await tester.pumpWidget(
          _app(
            scale,
            const Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: TagChip(tag: _tag),
              ),
            ),
          ),
        );
        await _pumpFrames(tester, 5);
        expect(tester.takeException(), isNull);
        return tester.getSize(find.byType(TagChip)).width;
      }

      final normal = await chipWidth(1);
      final max = await chipWidth(1.5);
      expect(max, greaterThan(normal));
    });
  });

  group('MainShell', () {
    testWidgets('barra inferior cresce acima da fonte máxima', (tester) async {
      _setView(tester, const Size(360, 640));
      await tester.pumpWidget(_app(2.5, const MainShell()));
      await _pumpFrames(tester, 5);
      expect(tester.takeException(), isNull);
      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.height, 100);
      expect(find.text('Calendário'), findsOneWidget);
    });

    testWidgets('trilho na horizontal com fonte máxima mantém rótulos', (
      tester,
    ) async {
      _setView(tester, const Size(800, 360));
      await tester.pumpWidget(_app(1.5, const MainShell()));
      await _pumpFrames(tester, 5);
      expect(tester.takeException(), isNull);
      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.labelType, NavigationRailLabelType.all);
      expect(rail.minWidth, 88);
      expect(find.text('Calendário'), findsOneWidget);
    });
  });

  group('Home (grade)', () {
    for (final scale in [1.5, 2.0, 2.5]) {
      testWidgets('sem overflow em ${(scale * 100).round()}%', (tester) async {
        _setView(tester, const Size(360, 640));
        await tester.pumpWidget(
          _app(
            scale,
            const HomeScreen(),
            overrides: [
              settingsRepositoryProvider.overrideWithValue(
                _FakeSettingsRepository(const AppSettings()),
              ),
              conversationSummariesProvider.overrideWith(
                (ref) => Stream.value([
                  _summary(
                    preview:
                        'Uma prévia comprida o bastante para ocupar '
                        'as duas linhas da célula da grade sem folga',
                  ),
                  _summary(
                    preview: '- [ ] Comprar material de escritório\n'
                        '- [x] Revisar a lista de tarefas da semana',
                    lastType: MessageType.texto,
                  ),
                ]),
              ),
            ],
          ),
        );
        await _pumpFrames(tester);
        expect(tester.takeException(), isNull);
        final grid = tester.widget<GridView>(find.byType(GridView));
        final delegate =
            grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
        // A célula acompanha a fonte até 2,5 (antes parava em 1,25).
        expect(delegate.childAspectRatio, closeTo(1.35 / scale, 0.001));
      });
    }

    testWidgets('lista na horizontal sem overflow em 250%', (tester) async {
      _setView(tester, const Size(800, 360));
      await tester.pumpWidget(
        _app(
          2.5,
          const HomeScreen(),
          overrides: [
            settingsRepositoryProvider.overrideWithValue(
              _FakeSettingsRepository(
                const AppSettings(
                  conversationListMode: ConversationListMode.details,
                ),
              ),
            ),
            conversationSummariesProvider.overrideWith(
              (ref) => Stream.value([_summary(preview: 'Texto')]),
            ),
          ],
        ),
      );
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
      final grid = tester.widget<GridView>(find.byType(GridView));
      final delegate =
          grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate.mainAxisExtent, 88 * 2.5);
    });
  });

  group('Configurações', () {
    testWidgets('dropdown desce para baixo do subtítulo em 150%', (
      tester,
    ) async {
      _setView(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          1.5,
          const SettingsScreen(),
          overrides: [
            settingsRepositoryProvider.overrideWithValue(
              _FakeSettingsRepository(const AppSettings()),
            ),
          ],
        ),
      );
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
      final subtitle = find.text('Claro, escuro ou sistema');
      final dropdown = find.byType(DropdownButton<AppThemeMode>);
      expect(
        tester.getTopLeft(dropdown).dy,
        greaterThan(tester.getBottomLeft(subtitle).dy - 1),
      );
      // E a visualização padrão, no fim da lista, também não estoura.
      await tester.scrollUntilVisible(find.text('Visualização padrão'), 200);
      await _pumpFrames(tester, 5);
      expect(tester.takeException(), isNull);
      expect(find.byType(DropdownButton<ConversationViewMode>), findsOneWidget);
    });

    testWidgets('em 100% o dropdown continua à direita', (tester) async {
      _setView(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          1,
          const SettingsScreen(),
          overrides: [
            settingsRepositoryProvider.overrideWithValue(
              _FakeSettingsRepository(const AppSettings()),
            ),
          ],
        ),
      );
      await _pumpFrames(tester);
      expect(tester.takeException(), isNull);
      final title = find.text('Tema');
      final dropdown = find.byType(DropdownButton<AppThemeMode>);
      expect(
        tester.getTopLeft(dropdown).dx,
        greaterThan(tester.getTopLeft(title).dx + 100),
      );
    });
  });

  testWidgets('permissões sem overflow em 250%', (tester) async {
    _setView(tester, const Size(360, 640));
    await tester.pumpWidget(
      _app(2.5, const PermissionsScreen(service: _FakePermissionsService())),
    );
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Gerenciar permissões'), findsOneWidget);
    expect(find.text('Ativar'), findsOneWidget);
    expect(find.text('Abrir configurações do sistema'), findsWidgets);
  });

  group('Resultados de busca', () {
    List<Override> overrides() => [
      messagesStreamProvider('c1').overrideWith(
        (ref) => Stream.value([
          Message(
            id: 'm1',
            conversationId: 'c1',
            tagId: 't1',
            position: 1000,
            tipo: MessageType.documento,
            arquivoPath: 'relatorio.pdf',
            arquivoNomeExibicao: 'relatorio-final-do-ano.pdf',
            arquivoTamanhoBytes: 1234567,
            data: DateTime(2026, 12, 27, 10, 30),
          ),
        ]),
      ),
      tagsStreamProvider('c1').overrideWith((ref) => Stream.value([_tag])),
    ];

    for (final scale in [1.5, 2.5]) {
      testWidgets('título e item inteiros em ${(scale * 100).round()}%', (
        tester,
      ) async {
        _setView(tester, const Size(360, 640));
        await tester.pumpWidget(
          _app(
            scale,
            const SearchResultsScreen(
              conversationId: 'c1',
              initialFilter: MessageFilter.empty,
            ),
            overrides: overrides(),
          ),
        );
        await _pumpFrames(tester);
        expect(tester.takeException(), isNull);
        // Título com a largura toda (ações na faixa de baixo).
        expect(find.text('Resultados'), findsOneWidget);
        expect(
          tester.getSize(find.text('Resultados')).width,
          greaterThan(100),
        );
        expect(find.textContaining('27/12/2026'), findsOneWidget);
      });
    }
  });

  testWidgets('folha de filtros sem overflow em 250%', (tester) async {
    _setView(tester, const Size(360, 640));
    await tester.pumpWidget(
      _app(
        2.5,
        Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showSearchFilterSheet(
                context,
                filter: MessageFilter.empty,
                availableTags: const [_tag],
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir'));
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Filtros'), findsOneWidget);
    expect(find.text('Aplicar'), findsOneWidget);
  });

  testWidgets('seletor de tag em lote rola sem estourar em 250%', (
    tester,
  ) async {
    _setView(tester, const Size(800, 360));
    await tester.pumpWidget(
      _app(
        2.5,
        Builder(
          builder: (context) => Scaffold(
            body: FilledButton(
              onPressed: () => showTagPickerManySheet(
                context,
                conversationId: 'c1',
                count: 3,
              ),
              child: const Text('Abrir'),
            ),
          ),
        ),
        overrides: [
          tagsStreamProvider('c1').overrideWith(
            (ref) => Stream.value([
              for (var i = 0; i < 8; i++)
                Tag(
                  id: 't$i',
                  conversationId: 'c1',
                  nome: 'TAG NÚMERO $i COM NOME COMPRIDO',
                  cor: '#E53935',
                ),
            ]),
          ),
        ],
      ),
    );
    await tester.tap(find.text('Abrir'));
    await _pumpFrames(tester);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Tag para 3'), findsOneWidget);
  });
}

