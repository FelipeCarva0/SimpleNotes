import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/calendar/calendar_mark.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/models/tag.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/screens/calendar_screen.dart';
import 'package:simple_notes/services/attachment_service.dart';
import 'package:simple_notes/utils/format.dart';
import 'package:simple_notes/widgets/message_bubble.dart';
import 'package:simple_notes/widgets/tag_ribbon.dart';
import 'package:table_calendar/table_calendar.dart';

/// Bomba um número fixo de quadros em vez de `pumpAndSettle` (lição
/// dos testes da manhã: o relógio fake nem sempre assenta widgets com
/// trabalho async/spinner).
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Message _textMessage() => Message(
  id: 'm1',
  conversationId: 'c1',
  position: 1000,
  tipo: MessageType.texto,
  conteudoTexto: 'Texto original',
  data: DateTime(2026, 12, 11, 10, 30),
);

/// MaterialApp com o tamanho da fonte das configurações aplicado via
/// textScaler, como o `app.dart` faz.
Widget _appWithFontScale(double scale, Widget home) {
  return MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(body: home),
  );
}

void main() {
  group('edição inline: margem interna e quinas do balão', () {
    Future<BorderRadius> pumpBubble(
      WidgetTester tester, {
      required bool editing,
    }) async {
      final editController = editing
          ? TextEditingController(text: 'Texto original')
          : null;
      if (editController != null) addTearDown(editController.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: MessageBubble(
                message: _textMessage(),
                editController: editController,
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
      final container = tester.widget<Container>(
        find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).borderRadius != null,
        ),
      );
      return (container.decoration as BoxDecoration).borderRadius!
          as BorderRadius;
    }

    testWidgets('campo de edição tem margem interna', (tester) async {
      await pumpBubble(tester, editing: true);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(
        field.decoration?.contentPadding,
        const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      );
    });

    testWidgets('editando, o balão diminui o arredondamento das quinas', (
      tester,
    ) async {
      final editing = await pumpBubble(tester, editing: true);
      expect(editing.topLeft, const Radius.circular(8));
      expect(editing.topRight, const Radius.circular(8));
      expect(editing.bottomLeft, const Radius.circular(8));
      expect(editing.bottomRight, const Radius.circular(2));
    });

    testWidgets('fora da edição, o balão continua com raio 14', (
      tester,
    ) async {
      final normal = await pumpBubble(tester, editing: false);
      expect(normal.topLeft, const Radius.circular(14));
      expect(normal.topRight, const Radius.circular(14));
      expect(normal.bottomLeft, const Radius.circular(14));
      expect(normal.bottomRight, const Radius.circular(2));
    });
  });

  group('anexo: filtro de tipos (galeria e áudio)', () {
    PickedAttachment item(String name, MessageType tipo) => PickedAttachment(
      file: File('/tmp/$name'),
      nomeOriginal: name,
      tipo: tipo,
    );

    final mixed = [
      item('foto.jpg', MessageType.imagem),
      item('video.mp4', MessageType.video),
      item('doc.pdf', MessageType.documento),
      item('audio.m4a', MessageType.audio),
      item('folha.folha', MessageType.folha),
    ];

    test('galeria fica só com foto e vídeo', () {
      final kept = AttachmentService.onlyTypes(mixed, {
        MessageType.imagem,
        MessageType.video,
      });
      expect(kept.map((a) => a.nomeOriginal), ['foto.jpg', 'video.mp4']);
    });

    test('áudio fica só com áudio', () {
      final kept = AttachmentService.onlyTypes(mixed, {MessageType.audio});
      expect(kept.map((a) => a.nomeOriginal), ['audio.m4a']);
    });

    test('nada do tipo certo devolve vazio; vazio continua vazio', () {
      expect(
        AttachmentService.onlyTypes([item('doc.pdf', MessageType.documento)], {
          MessageType.imagem,
          MessageType.video,
        }),
        isEmpty,
      );
      expect(
        AttachmentService.onlyTypes(const [], {MessageType.audio}),
        isEmpty,
      );
    });
  });

  group('TagRibbon com fonte grande não dá overflow', () {
    final date = DateTime(2026, 12, 11);
    const tag = Tag(
      id: 't1',
      conversationId: 'c1',
      nome: 'TRABALHO IMPORTANTE',
      cor: '#E53935',
    );

    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('com tag, fonte ${(scale * 100).round()}%', (tester) async {
        await tester.pumpWidget(
          _appWithFontScale(scale, TagRibbon(date: date, tag: tag)),
        );
        await _pumpFrames(tester);
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byType(TagRibbon)).height,
          TagRibbon.heightForScale(scale),
        );
      });

      testWidgets('sem tag, fonte ${(scale * 100).round()}%', (tester) async {
        await tester.pumpWidget(
          _appWithFontScale(scale, TagRibbon(date: date)),
        );
        await _pumpFrames(tester);
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byType(TagRibbon)).height,
          TagRibbon.heightForScale(scale),
        );
      });
    }

    testWidgets('data fica na mesma posição com e sem tag (fonte 150%)', (
      tester,
    ) async {
      await tester.pumpWidget(
        _appWithFontScale(1.5, TagRibbon(date: date, tag: tag)),
      );
      await _pumpFrames(tester);
      final withTag = tester.getTopLeft(find.text(formatDate(date))).dy;

      await tester.pumpWidget(_appWithFontScale(1.5, TagRibbon(date: date)));
      await _pumpFrames(tester);
      final withoutTag = tester.getTopLeft(find.text(formatDate(date))).dy;

      expect(withoutTag, closeTo(withTag, 0.01));
    });
  });

  group('calendário com fonte grande', () {
    testWidgets('dias da semana inteiros e alturas escaladas (150%)', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            calendarMarksProvider.overrideWith(
              (ref) => Stream.value(const <CalendarMark>[]),
            ),
          ],
          child: MaterialApp(
            locale: const Locale('pt', 'BR'),
            supportedLocales: const [Locale('pt', 'BR'), Locale('en', 'US')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: const CalendarScreen(),
          ),
        ),
      );
      await _pumpFrames(tester);

      expect(tester.takeException(), isNull);
      final calendar = tester.widget<TableCalendar>(
        find.byWidgetPredicate((w) => w is TableCalendar),
      );
      // 20 × 1.5 (dias da semana) e 52 × 1.25 (teto da linha do dia).
      expect(calendar.daysOfWeekHeight, 30);
      expect(calendar.rowHeight, 65);
      expect(find.textContaining('dom'), findsWidgets);
      expect(find.textContaining('sáb'), findsWidgets);
    });
  });
}
