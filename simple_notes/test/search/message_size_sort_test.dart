import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/database/tables.dart' show MessageType;
import 'package:simple_notes/models/message.dart';
import 'package:simple_notes/search/message_search.dart';
import 'package:simple_notes/utils/format.dart';

Message _message(
  String id,
  MessageType tipo, {
  String? texto,
  String? envelopeId,
  int? tamanhoBytes,
  String? nome,
}) {
  return Message(
    id: id,
    conversationId: 'nota-1',
    envelopeId: envelopeId,
    position: 0,
    tipo: tipo,
    conteudoTexto: texto,
    arquivoPath: tamanhoBytes == null && nome == null ? null : 'midia/$id',
    arquivoNomeExibicao: nome,
    arquivoTamanhoBytes: tamanhoBytes,
    data: DateTime(2026, 12, 27),
  );
}

List<SearchHit> _hits(List<Message> messages) => [
  for (var i = 0; i < messages.length; i++)
    SearchHit(index: i, message: messages[i], matches: const []),
];

List<String> _ids(List<SearchHit> hits) =>
    hits.map((hit) => hit.message.id).toList();

void main() {
  group('annotationSizesBytes', () {
    test('texto conta os bytes UTF-8 do conteúdo', () {
      const texto = 'olá, anotação! 📌';
      final sizes = annotationSizesBytes([
        _message('t1', MessageType.texto, texto: texto),
        _message('t2', MessageType.texto, texto: '- [ ] tarefa\n- [x] feita'),
        _message('t3', MessageType.texto),
      ]);
      expect(sizes['t1'], utf8.encode(texto).length);
      expect(sizes['t2'], utf8.encode('- [ ] tarefa\n- [x] feita').length);
      expect(sizes['t3'], 0);
    });

    test('arquivo e Folha usam o tamanho real gravado no banco', () {
      final sizes = annotationSizesBytes([
        _message('foto', MessageType.imagem, tamanhoBytes: 2 * 1024 * 1024),
        _message(
          'video',
          MessageType.video,
          tamanhoBytes: 3 * 1024 * 1024 * 1024,
        ),
        _message('folha', MessageType.folha, tamanhoBytes: 4096),
        _message('doc', MessageType.documento, tamanhoBytes: 1536),
      ]);
      expect(sizes['foto'], 2 * 1024 * 1024);
      expect(sizes['video'], 3 * 1024 * 1024 * 1024);
      expect(sizes['folha'], 4096);
      expect(sizes['doc'], 1536);
    });

    test('envelope soma o nome e tudo que contém, recursivamente', () {
      final sizes = annotationSizesBytes([
        _message('env', MessageType.envelope, texto: 'Pasta'),
        _message(
          'dentro',
          MessageType.envelope,
          texto: 'Sub',
          envelopeId: 'env',
        ),
        _message(
          'foto',
          MessageType.imagem,
          envelopeId: 'dentro',
          tamanhoBytes: 1000,
        ),
        _message('texto', MessageType.texto, texto: 'abc', envelopeId: 'env'),
        _message('fora', MessageType.texto, texto: 'não entra'),
      ]);
      expect(sizes['dentro'], 3 + 1000);
      expect(sizes['env'], 5 + (3 + 1000) + 3);
      expect(sizes['fora'], utf8.encode('não entra').length);
    });

    test('tamanho desconhecido é null, e contamina o envelope', () {
      final sizes = annotationSizesBytes([
        _message('env', MessageType.envelope, texto: 'Pasta'),
        // Arquivo antigo, sem o tamanho gravado no banco.
        _message(
          'antigo',
          MessageType.documento,
          envelopeId: 'env',
          nome: 'a.pdf',
        ),
        _message('ok', MessageType.texto, texto: 'abc', envelopeId: 'env'),
      ]);
      expect(sizes['antigo'], isNull);
      expect(sizes['env'], isNull);
      expect(sizes['ok'], 3);
    });

    test('ciclo de envelopes não trava e o total é desconhecido', () {
      final sizes = annotationSizesBytes([
        _message('a', MessageType.envelope, texto: 'A', envelopeId: 'b'),
        _message('b', MessageType.envelope, texto: 'B', envelopeId: 'a'),
      ]);
      expect(sizes['a'], isNull);
      expect(sizes['b'], isNull);
    });
  });

  group('sortSearchHits por tamanho', () {
    final messages = [
      _message('grande', MessageType.video, tamanhoBytes: 5000, nome: 'v.mp4'),
      _message('pequeno', MessageType.texto, texto: 'oi'),
      _message('medio', MessageType.imagem, tamanhoBytes: 1000, nome: 'f.jpg'),
      _message('desconhecido', MessageType.documento, nome: 'a.pdf'),
    ];
    final sizes = annotationSizesBytes(messages);

    test('crescente: menor primeiro, desconhecido no fim', () {
      final sorted = sortSearchHits(
        _hits(messages),
        SearchSortMode.size,
        true,
        sizes,
      );
      expect(_ids(sorted), ['pequeno', 'medio', 'grande', 'desconhecido']);
    });

    test('decrescente: maior primeiro, desconhecido continua no fim', () {
      final sorted = sortSearchHits(
        _hits(messages),
        SearchSortMode.size,
        false,
        sizes,
      );
      expect(_ids(sorted), ['grande', 'medio', 'pequeno', 'desconhecido']);
    });

    test('empate de tamanho cai para a posição na nota', () {
      final tied = [
        _message(
          'segundo',
          MessageType.imagem,
          tamanhoBytes: 100,
          nome: 'b.jpg',
        ),
        _message(
          'primeiro',
          MessageType.imagem,
          tamanhoBytes: 100,
          nome: 'a.jpg',
        ),
      ];
      // Índices trocados de propósito: a posição manda, não a ordem
      // em que os hits chegaram.
      final hits = [
        SearchHit(index: 7, message: tied[0], matches: const []),
        SearchHit(index: 3, message: tied[1], matches: const []),
      ];
      final tiedSizes = annotationSizesBytes(tied);
      expect(
        _ids(sortSearchHits(hits, SearchSortMode.size, true, tiedSizes)),
        ['primeiro', 'segundo'],
      );
      expect(
        _ids(sortSearchHits(hits, SearchSortMode.size, false, tiedSizes)),
        ['segundo', 'primeiro'],
      );
    });

    test('envelope ordena pela soma do conteúdo', () {
      final withEnvelope = [
        _message('env', MessageType.envelope, texto: 'P'),
        _message(
          'dentro',
          MessageType.video,
          envelopeId: 'env',
          tamanhoBytes: 9000,
        ),
        _message('solto', MessageType.imagem, tamanhoBytes: 100, nome: 'f.jpg'),
      ];
      final sorted = sortSearchHits(
        _hits(withEnvelope),
        SearchSortMode.size,
        true,
        annotationSizesBytes(withEnvelope),
      );
      // Envelope = nome (1) + vídeo (9000): fica depois do próprio
      // vídeo e muito depois da foto solta.
      expect(_ids(sorted), ['solto', 'dentro', 'env']);
    });
  });

  group('sortSearchHits envio/alfabética (sem regressão)', () {
    final messages = [
      _message('b', MessageType.texto, texto: 'banana'),
      _message('a', MessageType.texto, texto: 'Abacaxi'),
      _message('c', MessageType.texto, texto: 'cereja'),
    ];

    test('envio segue a posição e inverte', () {
      expect(
        _ids(
          sortSearchHits(
            _hits(messages),
            SearchSortMode.sent,
            true,
            const {},
          ),
        ),
        ['b', 'a', 'c'],
      );
      expect(
        _ids(
          sortSearchHits(
            _hits(messages),
            SearchSortMode.sent,
            false,
            const {},
          ),
        ),
        ['c', 'a', 'b'],
      );
    });

    test('alfabética ignora maiúsculas e inverte', () {
      expect(
        _ids(
          sortSearchHits(
            _hits(messages),
            SearchSortMode.alpha,
            true,
            const {},
          ),
        ),
        ['a', 'b', 'c'],
      );
      expect(
        _ids(
          sortSearchHits(
            _hits(messages),
            SearchSortMode.alpha,
            false,
            const {},
          ),
        ),
        ['c', 'b', 'a'],
      );
    });
  });

  group('tamanho exibido ao lado da data', () {
    test('formatBytes no padrão do app (B/KB/MB/GB)', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(512), '512 B');
      expect(formatBytes(1536), '1.5 KB');
      expect(formatBytes(2 * 1024 * 1024), '2.0 MB');
      expect(formatBytes(3 * 1024 * 1024 * 1024), '3.0 GB');
      expect(formatBytes(null), '');
    });
  });
}
