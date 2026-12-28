import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/widgets/top_notices.dart';

Widget _app() {
  return MaterialApp(
    navigatorObservers: [TopNoticeRouteObserver()],
    builder: (context, child) =>
        TopScaffoldMessenger(child: child ?? const SizedBox.shrink()),
    home: Builder(
      builder: (context) => Scaffold(
        body: Column(
          children: [
            TextButton(
              onPressed: () {
                final messenger = ScaffoldMessenger.of(context);
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('aviso um'),
                    duration: Duration(seconds: 10),
                  ),
                );
                messenger.showSnackBar(
                  const SnackBar(content: Text('aviso dois')),
                );
              },
              child: const Text('mostrar'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      const Scaffold(body: Text('outra tela')),
                ),
              ),
              child: const Text('trocar de tela'),
            ),
            TextButton(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const AlertDialog(content: Text('diálogo')),
              ),
              child: const Text('abrir diálogo'),
            ),
          ],
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('aviso dura no máximo 4 segundos', (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('aviso um'), findsOneWidget);

    // O original pedia 10s; com o teto, em ~4s ele sai e o
    // enfileirado entra no lugar.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('aviso um'), findsNothing);
    expect(find.text('aviso dois'), findsOneWidget);
  });

  testWidgets('aviso com ação também vence no timer', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) =>
            TopScaffoldMessenger(child: child ?? const SizedBox.shrink()),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: const Text('Itens movidos para o envelope.'),
                  duration: const Duration(seconds: 5),
                  action: SnackBarAction(label: 'Desfazer', onPressed: () {}),
                ),
              ),
              child: const Text('mostrar'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Itens movidos para o envelope.'), findsOneWidget);

    // Teto de 4s: mesmo com ação, o aviso sai sozinho.
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Itens movidos para o envelope.'), findsNothing);
  });

  testWidgets('trocar de tela mata o aviso e a fila', (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('aviso um'), findsOneWidget);

    await tester.tap(find.text('trocar de tela'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('outra tela'), findsOneWidget);
    expect(find.text('aviso um'), findsNothing);
    // Nem o enfileirado pode aparecer na tela nova.
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('aviso dois'), findsNothing);
  });

  testWidgets('horizontal: aviso centrado na direita com 27,5% da largura',
      (tester) async {
    tester.view.physicalSize = const Size(800, 360);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_app());
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final rect = tester.getRect(find.text('aviso um'));
    // Cartão de 220 (27,5% de 800) centrado em 600 (centro da
    // metade direita); o texto fica dentro dele.
    expect(rect.center.dx, greaterThan(500));
    expect(rect.center.dx, lessThan(700));
    expect(tester.takeException(), isNull);
  });

  testWidgets('diálogo sobre a mesma tela não mata o aviso',
      (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.text('mostrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('aviso um'), findsOneWidget);

    await tester.tap(find.text('abrir diálogo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('diálogo'), findsOneWidget);
    expect(find.text('aviso um'), findsOneWidget);
  });
}
