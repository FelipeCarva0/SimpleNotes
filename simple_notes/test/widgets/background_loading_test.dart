import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/services/open_with_receiver.dart';
import 'package:simple_notes/services/share_receiver.dart';
import 'package:simple_notes/widgets/background_loading.dart';

void main() {
  setUp(BackgroundLoading.resetForTest);
  tearDown(BackgroundLoading.resetForTest);

  test('run não vaza contador em erro', () async {
    await expectLater(
      BackgroundLoading.run('x', (_) async => throw StateError('boom')),
      throwsStateError,
    );
    expect(BackgroundLoading.tasks.value, isEmpty);
  });

  test('múltiplas operações: só some na última', () async {
    final a = Completer<void>();
    final b = Completer<void>();
    final fa = BackgroundLoading.run('a', (_) => a.future);
    final fb = BackgroundLoading.run('b', (_) => b.future);
    expect(BackgroundLoading.tasks.value, hasLength(2));
    a.complete();
    await fa;
    expect(BackgroundLoading.tasks.value, hasLength(1));
    b.complete();
    await fb;
    expect(BackgroundLoading.tasks.value, isEmpty);
  });

  testWidgets('overlay aparece após o limiar, some ao terminar e não '
      'bloqueia toque', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: BackgroundLoadingOverlay(
          child: Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => taps++,
                child: const Text('tocar'),
              ),
            ),
          ),
        ),
      ),
    );

    final task = BackgroundLoading.begin('Importando arquivos...', total: 10);
    task.update(current: 3);
    await tester.pump();
    // Abaixo do limiar: ainda não aparece (não pisca em operação rápida).
    expect(find.textContaining('Importando'), findsNothing);

    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('Importando arquivos... 3'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // Não bloqueia o resto da tela.
    await tester.tap(find.text('tocar'));
    expect(taps, 1);

    task.end();
    await tester.pump();
    expect(find.textContaining('Importando'), findsNothing);
  });

  testWidgets('pílula fica na parte superior, no padrão dos avisos',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: BackgroundLoadingOverlay(child: Scaffold(body: SizedBox())),
      ),
    );
    final task =
        BackgroundLoading.begin('Carregando dados...', showImmediately: true);
    await tester.pump();
    final rect = tester.getRect(find.textContaining('Carregando dados'));
    // Vertical: topo da tela, abaixo da barra do app (64), não embaixo.
    expect(rect.top, greaterThanOrEqualTo(64));
    expect(rect.center.dy, lessThan(200));
    task.end();
    await tester.pump();

    // Horizontal: centrada na metade direita, como o aviso.
    tester.view.physicalSize = const Size(800, 360);
    final task2 =
        BackgroundLoading.begin('Carregando dados...', showImmediately: true);
    await tester.pump();
    final rect2 = tester.getRect(find.textContaining('Carregando dados'));
    expect(rect2.center.dx, greaterThan(500));
    expect(rect2.center.dx, lessThan(700));
    expect(rect2.center.dy, lessThan(120));
    task2.end();
    await tester.pump();
  });

  test('aninhada não aparece nem reinicia o progresso da externa',
      () async {
    final outer = BackgroundLoading.begin('Enviando arquivos...', total: 600);
    // Lotes internos de 10: suprimidos, externa manda.
    for (var batch = 0; batch < 3; batch++) {
      await BackgroundLoading.run(
        'Importando arquivos...',
        (inner) async {
          inner.update(current: 10, total: 10);
        },
        total: 10,
        nested: true,
      );
      outer.update(current: (batch + 1) * 10, total: 600);
      expect(BackgroundLoading.tasks.value, hasLength(1));
      expect(BackgroundLoading.tasks.value.single.label,
          'Enviando arquivos...');
      expect(BackgroundLoading.tasks.value.single.current, (batch + 1) * 10);
    }
    // Progresso monotônico: valor menor não volta a barra.
    outer.update(current: 5, total: 600);
    expect(outer.current, 30);
    // Chega ao total e não passa dele.
    outer.update(current: 999, total: 600);
    expect(outer.current, 600);
    outer.end();
    expect(BackgroundLoading.tasks.value, isEmpty);
  });

  test('segunda operação mostra a si mesma, não a primeira', () async {
    final first = BackgroundLoading.begin('Primeira...', total: 10);
    first.update(current: 10, total: 10);
    first.end();
    expect(BackgroundLoading.tasks.value, isEmpty);

    final second = BackgroundLoading.begin('Segunda...', total: 20);
    second.update(current: 7, total: 20);
    expect(BackgroundLoading.tasks.value, hasLength(1));
    expect(BackgroundLoading.tasks.value.single.label, 'Segunda...');
    expect(BackgroundLoading.tasks.value.single.current, 7);
    second.end();
    expect(BackgroundLoading.tasks.value, isEmpty);
  });

  test('token do share morre com payload vazio e no watchdog', () async {
    ShareReceiver.debugSimulateShareStarted(total: 5);
    expect(BackgroundLoading.tasks.value, hasLength(1));
    // Payload vazio/inválido: o handler encerra antes de parsear.
    ShareReceiver.debugSimulateShareArrived();
    expect(BackgroundLoading.tasks.value, isEmpty);

    // Payload que nunca chega: watchdog mata o aviso órfão.
    final original = ShareReceiver.receivingWatchdog;
    ShareReceiver.receivingWatchdog = const Duration(milliseconds: 30);
    try {
      ShareReceiver.debugSimulateShareStarted(total: 5);
      expect(BackgroundLoading.tasks.value, hasLength(1));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(BackgroundLoading.tasks.value, isEmpty);
    } finally {
      ShareReceiver.receivingWatchdog = original;
      ShareReceiver.debugSimulateShareArrived();
    }
  });

  test('app frio: getInitialShare mostra barra N de total e morre '
      'quando o payload chega', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('arquivo/share_in');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    Future<void> nativeEvent(String method, Object? args) =>
        messenger.handlePlatformMessage(
          'arquivo/share_in',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, args),
          ),
          (_) {},
        );

    // Android a frio: durante o getInitialShare emite started e
    // progresso arquivo a arquivo, depois devolve o payload.
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'getInitialShare') return null;
      await nativeEvent('onShareStarted', {'total': 116});
      expect(BackgroundLoading.tasks.value, hasLength(1));
      expect(BackgroundLoading.tasks.value.single.total, 116);

      await nativeEvent('onShareProgress', {'done': 58, 'total': 116});
      expect(BackgroundLoading.tasks.value, hasLength(1));
      expect(BackgroundLoading.tasks.value.single.current, 58);

      await nativeEvent('onShareProgress', {'done': 116, 'total': 116});
      expect(BackgroundLoading.tasks.value.single.current, 116);
      return {'text': null, 'files': <Object?>[], 'failed': 0};
    });
    try {
      final payload = await const ShareReceiver().getInitialPayload();
      expect(payload, isNotNull);
      // Payload chegou: pílula da cópia morreu.
      expect(BackgroundLoading.tasks.value, isEmpty);
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      ShareReceiver.debugSimulateShareArrived();
    }
  });

  test('fração por bytes: monotônica, com texto, arquivo único', () {
    final task = BackgroundLoading.begin('Recebendo arquivos...', total: 1);
    task.update(fraction: 0.5, progressText: '1.0 GB de 2.0 GB');
    expect(task.fraction, 0.5);
    expect(task.progressText, '1.0 GB de 2.0 GB');
    // Não volta.
    task.update(fraction: 0.25);
    expect(task.fraction, 0.5);
    // Não passa de 1.
    task.update(fraction: 1.5);
    expect(task.fraction, 1.0);
    task.end();
  });

  testWidgets('overlay mostra barra e texto de bytes no arquivo único',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: BackgroundLoadingOverlay(child: Scaffold(body: SizedBox())),
      ),
    );
    final task = BackgroundLoading.begin('Recebendo arquivos...', total: 1);
    task.update(fraction: 0.5, progressText: '1.0 GB de 2.0 GB');
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('1.0 GB de 2.0 GB'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    task.end();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  test('notificações de progresso são coalescidas', () async {
    var notifications = 0;
    void listener() => notifications++;
    BackgroundLoading.tasks.addListener(listener);
    try {
      final task = BackgroundLoading.begin('Recebendo arquivos...', total: 1);
      final afterBegin = notifications;
      for (var i = 1; i <= 20; i++) {
        task.update(fraction: i / 100);
      }
      // Primeira notifica; as demais dentro do intervalo coalescem.
      expect(notifications - afterBegin, lessThan(5));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      // A notificação agendada entrega o valor mais recente.
      expect(task.fraction, 0.2);
      expect(notifications - afterBegin, lessThan(6));
      task.end();
    } finally {
      BackgroundLoading.tasks.removeListener(listener);
    }
  });

  test('share por bytes alimenta fração e morre na chegada', () {
    ShareReceiver.debugSimulateShareStarted(total: 1);
    ShareReceiver.debugSimulateShareBytes(1024 * 1024 * 1024, 2 * 1024 * 1024 * 1024);
    final task = BackgroundLoading.tasks.value.single;
    expect(task.fraction, 0.5);
    expect(task.progressText, contains('GB'));
    ShareReceiver.debugSimulateShareArrived();
    expect(BackgroundLoading.tasks.value, isEmpty);
  });

  test('abrir com: pílula por bytes nasce, avança e morre', () {
    OpenWithReceiver.debugSimulateViewStarted();
    expect(BackgroundLoading.tasks.value, hasLength(1));
    OpenWithReceiver.debugSimulateViewBytes(512 * 1024 * 1024, 1024 * 1024 * 1024);
    expect(BackgroundLoading.tasks.value.single.fraction, 0.5);
    OpenWithReceiver.debugSimulateViewArrived();
    expect(BackgroundLoading.tasks.value, isEmpty);
  });

  testWidgets(
    'showImmediately aparece sem esperar o anti-flicker e some '
    'ao liberar o token',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: BackgroundLoadingOverlay(
            child: Scaffold(body: SizedBox()),
          ),
        ),
      );

      // Seleção de arquivo: a espera já é visível, o aviso não
      // pode esperar 300 ms para nascer.
      final task = BackgroundLoading.begin(
        'Carregando dados...',
        showImmediately: true,
      );
      await tester.pump();
      expect(find.text('Carregando dados...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Cancelamento do seletor / fim do trabalho: token liberado,
      // nada fica preso na tela.
      task.end();
      await tester.pump();
      expect(find.text('Carregando dados...'), findsNothing);
      expect(BackgroundLoading.tasks.value, isEmpty);
    },
  );

  test('run com showImmediately não vaza token em erro', () async {
    await expectLater(
      BackgroundLoading.run(
        'Carregando dados...',
        (_) async => throw StateError('boom'),
        showImmediately: true,
      ),
      throwsStateError,
    );
    expect(BackgroundLoading.tasks.value, isEmpty);
  });

  testWidgets('botão de cancelar da pílula recebe toque', (tester) async {
    var cancels = 0;
    await tester.pumpWidget(
      const MaterialApp(
        home: BackgroundLoadingOverlay(child: Scaffold(body: SizedBox())),
      ),
    );
    final task = BackgroundLoading.begin(
      'Restaurando...',
      showImmediately: true,
      onCancel: () => cancels++,
    );
    await tester.pump();
    expect(find.byIcon(Icons.close), findsOneWidget);
    // Regressão: o X ficava dentro de um IgnorePointer ancestral e
    // o toque nunca chegava ao IconButton.
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(cancels, 1);
    task.end();
    await tester.pump();
    expect(find.byIcon(Icons.close), findsNothing);
  });

  test('total menor numa fase nova não deixa atual acima do total', () {
    final task = BackgroundLoading.begin('Extraindo...', total: 100);
    task.update(current: 100, total: 100);
    task.update(current: 0, total: 50);
    expect(task.current, lessThanOrEqualTo(task.total!));
    task.end();
    expect(BackgroundLoading.tasks.value, isEmpty);
  });
}
