import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/folha/folha_document.dart';
import 'package:simple_notes/folha/folha_thumbnail.dart';
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/providers/conversation_providers.dart';
import 'package:simple_notes/providers/settings_provider.dart';
import 'package:simple_notes/repositories/settings_repository.dart';
import 'package:simple_notes/screens/settings_screen.dart';
import 'package:simple_notes/storage/media_storage.dart';
import 'package:simple_notes/utils/text_normalize.dart';
import 'package:simple_notes/widgets/audio_message_player.dart';
import 'package:simple_notes/widgets/highlighted_text.dart';
import 'package:simple_notes/widgets/message_bubble.dart';
import 'package:simple_notes/widgets/notebook_entry.dart';

/// PNG 1×1 transparente (mesmo truque dos testes da Sprint 22): serve
/// de foto e de miniatura de vídeo pré-criada — o `Image.file`
/// decodifica pelo conteúdo, não pela extensão.
const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8'
    'Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=';

/// Bombeamento fixo de quadros (nada de `pumpAndSettle` onde há
/// imagem/spinner: o trabalho async real de arquivo e decodificação
/// nem sempre assenta no relógio fake do `flutter_test`).
Future<void> _pumpFrames(WidgetTester tester, [int count = 20]) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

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

void main() {
  group('Mídia em miniatura (configuração global)', () {
    late Directory tempDir;
    late MediaStorage storage;

    final day = DateTime(2026, 12, 12);
    final foto = Message(
      id: 'f1',
      conversationId: 'c1',
      position: 1000,
      tipo: MessageType.imagem,
      arquivoPath: 'media/c1/foto.png',
      arquivoNomeExibicao: 'foto.png',
      arquivoTamanhoBytes: 2048,
      data: day,
    );
    final video = Message(
      id: 'v1',
      conversationId: 'c1',
      position: 2000,
      tipo: MessageType.video,
      arquivoPath: 'media/c1/video.mp4',
      arquivoNomeExibicao: 'video.mp4',
      arquivoTamanhoBytes: 2048,
      data: day,
    );
    final folha = Message(
      id: 'folha1',
      conversationId: 'c1',
      position: 3000,
      tipo: MessageType.folha,
      arquivoPath: 'media/c1/folha.folha',
      arquivoNomeExibicao: 'Folha 20261212.folha',
      arquivoTamanhoBytes: 2048,
      data: day,
    );

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('media_thumb');
      storage = MediaStorage.withBaseDir(() async => tempDir);
      Future<void> write(String relative, List<int> bytes) async {
        final file = File('${tempDir.path}/$relative');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes);
      }

      await write('media/c1/foto.png', base64Decode(_png1x1));
      await write('media/c1/video.mp4', utf8.encode('vídeo falso'));
      // Áudio falso: o player inline resolve o arquivo (a
      // inicialização nativa falha em teste e cai no fallback, mas
      // a estrutura botão + faixa/nome continua na tela).
      await write('media/c1/gravacao.mp3', utf8.encode('áudio falso'));
      // Miniatura do vídeo pré-criada (media_thumbs/<nome>.jpg), para
      // nenhum dos dois modos precisar gerar via plugin no teste.
      await write('media_thumbs/video.jpg', base64Decode(_png1x1));
      await write(
        'media/c1/folha.folha',
        encodeFolhaFile(
          FolhaDocument(
            strokes: [
              FolhaStroke(
                points: [ui.Offset(0, 0), ui.Offset(10, 10)],
                color: 0xFF1565C0,
                width: 4,
              ),
            ],
          ),
        ),
      );
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Future<void> pumpBubble(
      WidgetTester tester,
      Message message, {
      required bool mediaThumbnail,
      bool hideMediaName = false,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              body: MessageBubble(
                message: message,
                mediaThumbnail: mediaThumbnail,
                hideMediaName: hideMediaName,
              ),
            ),
          ),
        ),
      );
      await _pumpFrames(tester);
    }

    Future<void> pumpEntry(
      WidgetTester tester,
      Message message, {
      required bool mediaThumbnail,
      bool hideMediaName = false,
      SearchHighlight? highlight,
    }) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [mediaStorageProvider.overrideWithValue(storage)],
          child: MaterialApp(
            home: Scaffold(
              body: NotebookEntry(
                message: message,
                mediaThumbnail: mediaThumbnail,
                hideMediaName: hideMediaName,
                highlight: highlight,
              ),
            ),
          ),
        ),
      );
      // Mais quadros que o balão: a prévia grande do Caderno espera a
      // decodificação da imagem (proporção) antes de aparecer.
      await _pumpFrames(tester, 30);
    }

    // --- Padrão (balão) ---

    testWidgets('Padrão ligado: foto e vídeo com prévia no balão',
        (tester) async {
      await pumpBubble(tester, foto, mediaThumbnail: true);
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.image_outlined), findsNothing);
      expect(find.text('foto.png'), findsOneWidget);

      await pumpBubble(tester, video, mediaThumbnail: true);
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.play_circle_fill), findsOneWidget);
      expect(find.text('video.mp4'), findsOneWidget);
    });

    testWidgets('Padrão desligado: foto e vídeo viram cartão de ícone',
        (tester) async {
      await pumpBubble(tester, foto, mediaThumbnail: false);
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
      expect(find.text('foto.png'), findsOneWidget);
      expect(find.text('2.0 KB'), findsOneWidget);

      await pumpBubble(tester, video, mediaThumbnail: false);
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
      expect(find.text('video.mp4'), findsOneWidget);
      expect(find.text('2.0 KB'), findsOneWidget);
    });

    testWidgets('Padrão: ocultar nome vale ligado e desligado',
        (tester) async {
      // Ligado: prévia sem legenda.
      await pumpBubble(
        tester,
        foto,
        mediaThumbnail: true,
        hideMediaName: true,
      );
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('foto.png'), findsNothing);

      // Desligado: cartão com rótulo genérico, sem o nome do arquivo.
      await pumpBubble(
        tester,
        foto,
        mediaThumbnail: false,
        hideMediaName: true,
      );
      expect(find.byType(Image), findsNothing);
      expect(find.text('Foto'), findsOneWidget);
      expect(find.text('foto.png'), findsNothing);

      await pumpBubble(
        tester,
        video,
        mediaThumbnail: false,
        hideMediaName: true,
      );
      expect(find.text('Vídeo'), findsOneWidget);
      expect(find.text('video.mp4'), findsNothing);
    });

    testWidgets(
        'Padrão: nome gigante não estica o balão além da foto',
        (tester) async {
      // Nome tipo UUID, sem espaços: a legenda quebra dentro da
      // largura da mídia (200) em vez de alargar o balão e empurrar
      // a foto para a direita com uma margem enorme à esquerda.
      const nomeGigante =
          '0255bc02-24b7-4bcc-81c1-257866c364be789052093261921545.jpg';
      final fotoNomeGigante = Message(
        id: 'f9',
        conversationId: 'c1',
        position: 9000,
        tipo: MessageType.imagem,
        arquivoPath: 'media/c1/foto.png',
        arquivoNomeExibicao: nomeGigante,
        arquivoTamanhoBytes: 2048,
        data: day,
      );
      await pumpBubble(
        tester,
        fotoNomeGigante,
        mediaThumbnail: true,
        hideMediaName: false,
      );
      final image = find.byType(Image);
      final caption = find.text(nomeGigante);
      expect(image, findsOneWidget);
      expect(caption, findsOneWidget);
      expect(tester.getSize(image), const Size(200, 200));
      // Legenda contida na largura da mídia (200 menos o respiro
      // interno de 4+4) e encostada à direita, sob a foto.
      expect(tester.getSize(caption).width, lessThanOrEqualTo(192));
      expect(
        tester.getTopRight(caption).dx,
        closeTo(tester.getTopRight(image).dx - 4, 0.5),
      );
      expect(
        tester.getTopLeft(caption).dx,
        greaterThanOrEqualTo(tester.getTopLeft(image).dx),
      );
    });

    // --- Caderno (fluxo do texto) ---

    testWidgets('Caderno ligado: foto e vídeo em prévia grande',
        (tester) async {
      await pumpEntry(tester, foto, mediaThumbnail: true);
      // Prévia grande, visível sem abrir: a foto de teste é quadrada
      // (1×1), então ocupa a largura máxima (280×280, maior que os
      // 200 do balão) preservando a proporção.
      expect(find.byType(Image), findsOneWidget);
      expect(tester.getSize(find.byType(Image)), const Size(280, 280));
      expect(find.byIcon(Icons.image_outlined), findsNothing);
      // Legenda embaixo: nome · tamanho.
      expect(find.textContaining('foto.png  ·  2.0 KB'), findsOneWidget);

      await pumpEntry(tester, video, mediaThumbnail: true);
      expect(find.byType(Image), findsOneWidget);
      expect(tester.getSize(find.byType(Image)), const Size(280, 280));
      // Selo de play sobre a prévia do vídeo.
      expect(find.byIcon(Icons.play_circle_fill), findsOneWidget);
      expect(find.textContaining('video.mp4  ·  2.0 KB'), findsOneWidget);
    });

    testWidgets('Caderno ligado sem arquivo: cai para a linha com ícone',
        (tester) async {
      final ausente = Message(
        id: 'f2',
        conversationId: 'c1',
        position: 1500,
        tipo: MessageType.imagem,
        arquivoPath: 'media/c1/nao-existe.png',
        arquivoNomeExibicao: 'nao-existe.png',
        arquivoTamanhoBytes: 2048,
        data: day,
      );
      await pumpEntry(tester, ausente, mediaThumbnail: true);
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
      expect(find.textContaining('nao-existe.png'), findsOneWidget);
    });

    testWidgets('Caderno: folha grande ligada, pequena desligada',
        (tester) async {
      await ensureFolhaThumbnail(storage, folha);

      // Ligado: folha grande no fluxo do texto (200×240, como no
      // balão), com o selo "Folha" da moldura e legenda embaixo.
      await pumpEntry(tester, folha, mediaThumbnail: true);
      expect(find.byType(FolhaPaperFrame), findsOneWidget);
      expect(
        tester.getSize(find.byType(FolhaPaperFrame)),
        const Size(200, 240),
      );
      expect(find.text('Folha'), findsOneWidget);
      expect(
        find.textContaining('Folha 20261212.folha  ·  2.0 KB'),
        findsOneWidget,
      );

      // Desligado: miniatura pequena de sempre (36×36), sem selo —
      // folha nunca vira só ícone.
      await pumpEntry(tester, folha, mediaThumbnail: false);
      expect(find.byType(FolhaPaperFrame), findsOneWidget);
      expect(
        tester.getSize(find.byType(FolhaPaperFrame)),
        const Size(36, 36),
      );
      expect(find.text('Folha'), findsNothing);
      expect(find.textContaining('Folha 20261212.folha'), findsOneWidget);

      // Ocultar nome com a folha grande: some a identificação
      // inteira (sem legenda, sem tamanho); o selo da moldura fica.
      await pumpEntry(
        tester,
        folha,
        mediaThumbnail: true,
        hideMediaName: true,
      );
      expect(
        tester.getSize(find.byType(FolhaPaperFrame)),
        const Size(200, 240),
      );
      expect(find.textContaining('Folha 20261212.folha'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);
      expect(find.text('Folha'), findsOneWidget);

      // Ocultar nome com a folha pequena (configuração compacta
      // oculta): moldura fixa à esquerda, sem esticar, ao lado do
      // rótulo genérico folha.folha — sem nome real e sem tamanho.
      await pumpEntry(
        tester,
        folha,
        mediaThumbnail: false,
        hideMediaName: true,
      );
      expect(
        tester.getSize(find.byType(FolhaPaperFrame)),
        const Size(36, 36),
      );
      // À esquerda: só o padding horizontal da entrada (4), sem
      // preencher a largura da tela.
      expect(tester.getTopLeft(find.byType(FolhaPaperFrame)).dx, 4);
      expect(find.text('folha.folha'), findsOneWidget);
      expect(find.textContaining('Folha 20261212.folha'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);
      expect(find.text('Folha'), findsNothing);
    });

    testWidgets('Caderno desligado: linha só com ícone, como sempre',
        (tester) async {
      await pumpEntry(tester, foto, mediaThumbnail: false);
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
      expect(find.textContaining('foto.png'), findsOneWidget);
      expect(find.textContaining('2.0 KB'), findsOneWidget);

      await pumpEntry(tester, video, mediaThumbnail: false);
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
      expect(find.textContaining('video.mp4'), findsOneWidget);
    });

    testWidgets(
        'Caderno: ocultar nome esconde identificação e tamanho, '
        'ligado e desligado', (tester) async {
      // Ligado: prévia grande só com a imagem — sem legenda, sem
      // nome, sem rótulo genérico, sem tamanho.
      await pumpEntry(
        tester,
        foto,
        mediaThumbnail: true,
        hideMediaName: true,
      );
      expect(find.byType(Image), findsOneWidget);
      expect(tester.getSize(find.byType(Image)), const Size(280, 280));
      expect(find.textContaining('foto.png'), findsNothing);
      expect(find.textContaining('Foto'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);

      await pumpEntry(
        tester,
        video,
        mediaThumbnail: true,
        hideMediaName: true,
      );
      expect(find.byType(Image), findsOneWidget);
      expect(find.byIcon(Icons.play_circle_fill), findsOneWidget);
      expect(find.textContaining('video.mp4'), findsNothing);
      expect(find.textContaining('Vídeo'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);

      // Desligado + ocultar (configuração compacta oculta): ícone
      // maior (28) + rótulo genérico tipo.extensão, sem o nome real
      // e sem tamanho.
      final fotoOculta = Message(
        id: 'f-oculta',
        conversationId: 'c1',
        position: 1600,
        tipo: MessageType.imagem,
        arquivoPath: 'media/c1/foto.png',
        arquivoNomeOriginal: 'IMG_0001.PNG',
        arquivoNomeExibicao: 'minhas férias.PNG',
        arquivoTamanhoBytes: 2048,
        data: day,
      );
      await pumpEntry(
        tester,
        fotoOculta,
        mediaThumbnail: false,
        hideMediaName: true,
        // Busca por "png": o destaque é recalculado sobre o rótulo
        // genérico, sem reaproveitar intervalos do nome real.
        highlight: const SearchHighlight(
          matches: [MatchRange(13, 16)],
          query: 'png',
          currentMatch: 0,
        ),
      );
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.image_outlined)).size,
        28,
      );
      expect(find.text('foto.png'), findsOneWidget);
      expect(find.textContaining('férias'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);

      final videoOculto = Message(
        id: 'v-oculto',
        conversationId: 'c1',
        position: 2100,
        tipo: MessageType.video,
        arquivoPath: 'media/c1/video.mp4',
        arquivoNomeOriginal: 'VID_0002.MP4',
        arquivoNomeExibicao: 'aniversário.MP4',
        arquivoTamanhoBytes: 2048,
        data: day,
      );
      await pumpEntry(
        tester,
        videoOculto,
        mediaThumbnail: false,
        hideMediaName: true,
      );
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.videocam_outlined), findsOneWidget);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.videocam_outlined)).size,
        28,
      );
      expect(find.text('video.mp4'), findsOneWidget);
      expect(find.textContaining('aniversário'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);

      // Sem extensão aproveitável: fica só a palavra do tipo.
      final fotoSemExtensao = Message(
        id: 'f-sem-extensao',
        conversationId: 'c1',
        position: 1700,
        tipo: MessageType.imagem,
        arquivoPath: 'media/c1/foto',
        arquivoNomeOriginal: 'foto',
        arquivoNomeExibicao: 'foto',
        arquivoTamanhoBytes: 2048,
        data: day,
      );
      await pumpEntry(
        tester,
        fotoSemExtensao,
        mediaThumbnail: false,
        hideMediaName: true,
      );
      expect(find.text('foto'), findsOneWidget);
    });

    testWidgets(
        'Caderno compacto oculto: documento vira tipo.extensão e '
        'áudio vira faixa; fora dele, nome real', (tester) async {
      final audio = Message(
        id: 'a1',
        conversationId: 'c1',
        position: 4000,
        tipo: MessageType.audio,
        arquivoPath: 'media/c1/gravacao.mp3',
        arquivoNomeOriginal: 'gravacao.MP3',
        arquivoNomeExibicao: 'reunião de ontem.mp3',
        arquivoTamanhoBytes: 2048,
        data: day,
      );
      final documento = Message(
        id: 'd1',
        conversationId: 'c1',
        position: 5000,
        tipo: MessageType.documento,
        arquivoPath: 'media/c1/contrato.pdf',
        arquivoNomeOriginal: 'contrato.PDF',
        arquivoNomeExibicao: 'contrato assinado.pdf',
        arquivoTamanhoBytes: 2048,
        data: day,
      );

      // Miniatura desligada + ocultar ligado: o áudio mostra botão
      // de play/pausa + faixa de barrinhas (substitui o rótulo
      // `audio.mp3` só para o áudio), sem nome real e sem tamanho.
      await pumpEntry(
        tester,
        audio,
        mediaThumbnail: false,
        hideMediaName: true,
      );
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.byType(AudioWaveform), findsOneWidget);
      expect(find.text('audio.mp3'), findsNothing);
      expect(find.textContaining('reunião'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);

      await pumpEntry(
        tester,
        documento,
        mediaThumbnail: false,
        hideMediaName: true,
      );
      expect(
        tester
            .widget<Icon>(find.byIcon(Icons.insert_drive_file_outlined))
            .size,
        28,
      );
      expect(find.text('documento.pdf'), findsOneWidget);
      expect(find.textContaining('assinado'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);

      // Com a miniatura ligada e ocultar ligado, o áudio também
      // mostra a faixa (o ocultar vale nos dois estados da
      // miniatura): sem nome real, sem tamanho.
      await pumpEntry(
        tester,
        audio,
        mediaThumbnail: true,
        hideMediaName: true,
      );
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.byType(AudioWaveform), findsOneWidget);
      expect(find.textContaining('reunião'), findsNothing);
      expect(find.textContaining('2.0 KB'), findsNothing);

      // Ocultar desligado: botão de play/pausa + nome real +
      // tamanho, sem faixa.
      await pumpEntry(
        tester,
        audio,
        mediaThumbnail: true,
        hideMediaName: false,
      );
      expect(find.byIcon(Icons.play_arrow), findsOneWidget);
      expect(find.byType(AudioWaveform), findsNothing);
      expect(find.textContaining('reunião de ontem.mp3'), findsOneWidget);
      expect(find.textContaining('2.0 KB'), findsOneWidget);

      await pumpEntry(tester, documento, mediaThumbnail: false);
      expect(
        tester
            .widget<Icon>(find.byIcon(Icons.insert_drive_file_outlined))
            .size,
        20,
      );
      expect(
        find.textContaining('contrato assinado.pdf  ·  2.0 KB'),
        findsOneWidget,
      );
    });

    // --- Configurações ---

    testWidgets('interruptor nas Configurações grava a escolha',
        (tester) async {
      final fake = _FakeSettingsRepository(const AppSettings());
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(fake),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await _pumpFrames(tester);

      // Ocultar nome da mídia nasce ligado (padrão novo de
      // instalação): com os nomes ocultos, a opção diz "Mostrar
      // nome da mídia" e o interruptor segue ligado.
      final hideTile = find.widgetWithText(
        SwitchListTile,
        'Mostrar nome da mídia',
      );
      await tester.scrollUntilVisible(hideTile, 200);
      await _pumpFrames(tester, 5);
      expect(tester.widget<SwitchListTile>(hideTile).value, isTrue);
      expect(find.byIcon(Icons.visibility_off_outlined), findsWidgets);

      // Desligar mostra os nomes e o rótulo vira "Ocultar nome da
      // mídia", com o ícone do estado visível.
      await tester.tap(hideTile);
      await _pumpFrames(tester, 5);
      expect(fake.saved.hideMediaNames, isFalse);
      final showTile = find.widgetWithText(
        SwitchListTile,
        'Ocultar nome da mídia',
      );
      expect(tester.widget<SwitchListTile>(showTile).value, isFalse);

      final tile = find.widgetWithText(SwitchListTile, 'Mídia em miniatura');
      await tester.scrollUntilVisible(tile, 200);
      await _pumpFrames(tester, 5);

      // Nasce ligado.
      expect(tester.widget<SwitchListTile>(tile).value, isTrue);

      await tester.tap(tile);
      await _pumpFrames(tester, 5);
      expect(fake.saved.mediaThumbnail, isFalse);
      expect(tester.widget<SwitchListTile>(tile).value, isFalse);
    });
  });
}
