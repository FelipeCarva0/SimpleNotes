import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/widgets/audio_message_player.dart';
import 'package:simple_notes/widgets/message_bubble.dart';
import 'package:simple_notes/widgets/notebook_entry.dart';

/// Bombeamento fixo de quadros (nada de `pumpAndSettle` com player:
/// em teste não há player nativo, a inicialização falha e cai no
/// fallback — a estrutura botão + faixa/nome continua na tela).
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('Áudio tocável na conversa', () {
    late Directory tempDir;
    late MediaStorage storage;

    final audio = Message(
      id: 'a1',
      conversationId: 'c1',
      position: 1000,
      tipo: MessageType.audio,
      arquivoPath: 'media/c1/gravacao.mp3',
      arquivoNomeOriginal: 'gravacao.mp3',
      arquivoNomeExibicao: 'reunião de ontem.mp3',
      arquivoTamanhoBytes: 2048,
      data: DateTime(2026, 12, 12),
    );

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('audio_player');
      storage = MediaStorage.withBaseDir(() async => tempDir);
      final file = File('${tempDir.path}/media/c1/gravacao.mp3');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(utf8.encode('áudio falso'));
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> pumpBubble(
      WidgetTester tester, {
      required bool hideMediaName,
      bool selectionMode = false,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              body: MessageBubble(
                message: audio,
                hideMediaName: hideMediaName,
                selectionMode: selectionMode,
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
    }

    Future<void> pumpEntry(
      WidgetTester tester, {
      required bool hideMediaName,
      required bool mediaThumbnail,
      bool selectionMode = false,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              body: NotebookEntry(
                message: audio,
                hideMediaName: hideMediaName,
                mediaThumbnail: mediaThumbnail,
                selectionMode: selectionMode,
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
    }

    testWidgets('Padrão nome visível: botão + nome + tamanho + progresso',
        (tester) async {
      await pumpBubble(tester, hideMediaName: false);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.textContaining('reunião de ontem.mp3'), findsOneWidget);
      expect(find.textContaining('2.0 KB'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(find.byType(AudioWaveform), findsNothing);
    });

    testWidgets('Padrão nome oculto: botão + faixa, sem nome e sem tamanho',
        (tester) async {
      await pumpBubble(tester, hideMediaName: true);
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.byType(AudioWaveform), findsOneWidget);
      expect(find.textContaining('reunião'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);
      // Sem player nativo em teste, a duração fica no placeholder;
      // no aparelho, mostra a duração (e a posição ao tocar).
      expect(find.text('--:--'), findsOneWidget);
    });

    testWidgets(
        'Caderno nome oculto: faixa nos dois estados da miniatura',
        (tester) async {
      for (final mediaThumbnail in [true, false]) {
        await pumpEntry(
          tester,
          hideMediaName: true,
          mediaThumbnail: mediaThumbnail,
        );
        expect(find.byIcon(Icons.play_arrow), findsOneWidget);
        expect(find.byType(AudioWaveform), findsOneWidget);
        expect(find.text('audio.mp3'), findsNothing);
        expect(find.textContaining('reunião'), findsNothing);
        expect(find.textContaining('2.0 KB'), findsNothing);
      }
    });

    testWidgets('Caderno nome visível: botão + nome + tamanho, sem faixa',
        (tester) async {
      await pumpEntry(
        tester,
        hideMediaName: false,
        mediaThumbnail: false,
      );
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.byType(AudioWaveform), findsNothing);
      expect(find.textContaining('reunião de ontem.mp3'), findsOneWidget);
      expect(find.textContaining('2.0 KB'), findsOneWidget);
    });

    testWidgets('modo seleção: botão dentro do IgnorePointer',
        (tester) async {
      await pumpEntry(
        tester,
        hideMediaName: true,
        mediaThumbnail: true,
        selectionMode: true,
      );
      final ignoring = find.ancestor(
        of: find.byIcon(Icons.play_arrow),
        matching: find.byWidgetPredicate(
          (widget) => widget is IgnorePointer && widget.ignoring,
        ),
      );
      expect(ignoring, findsWidgets);
    });

    test('barrinhas da faixa são determinísticas por semente', () {
      final a = audioWaveformBars('a1|media/c1/gravacao.mp3|2048');
      final b = audioWaveformBars('a1|media/c1/gravacao.mp3|2048');
      final outra = audioWaveformBars('a2|media/c1/outra.mp3|4096');

      // Mesma semente, mesma faixa — toda vez que abrir.
      expect(a, b);
      expect(a, hasLength(36));
      expect(a, isNot(outra));
      for (final height in a) {
        expect(height, inInclusiveRange(0.15, 1.0));
      }
    });
  });
}
