import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
