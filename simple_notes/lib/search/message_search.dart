import '../database/tables.dart' show MessageType;
import '../models/message.dart';
import '../utils/text_normalize.dart';
import 'message_filter.dart';

/// Uma anotação que casa com o filtro.
class SearchHit {
  /// Posição na lista COMPLETA da nota (usada para navegar até ela).
  final int index;
  final Message message;

  /// Ocorrências da palavra no texto EXIBIDO no balão (conteúdo da anotação
  /// de texto, ou nome de exibição do anexo). Pode ser vazia quando a
  /// anotação casou apenas pelo nome original do arquivo.
  final List<MatchRange> matches;

  const SearchHit({
    required this.index,
    required this.message,
    required this.matches,
  });

  /// Quantos "saltos" esta anotação ocupa na navegação por ocorrência.
  int get steps => matches.isEmpty ? 1 : matches.length;
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Texto que o balão realmente mostra para a anotação.
String shownText(Message m) => m.tipo == MessageType.texto
    ? (m.conteudoTexto ?? '')
    : m.tipo == MessageType.envelope
    ? (m.conteudoTexto ?? '')
    : (m.arquivoNomeExibicao ?? '');

/// RF05 — aplica [filter] sobre a lista completa de anotações da nota,
/// mantendo a ordem original (`position`).
///
/// Com filtro vazio devolve todas as anotações; quem chama decide se isso
/// deve ser tratado como "sem busca".
List<SearchHit> searchMessages(List<Message> messages, MessageFilter filter) {
  var from = filter.from == null ? null : _dateOnly(filter.from!);
  var to = filter.to == null ? null : _dateOnly(filter.to!);
  if (from != null && to != null && from.isAfter(to)) {
    final tmp = from;
    from = to;
    to = tmp;
  }

  final hits = <SearchHit>[];
  for (var i = 0; i < messages.length; i++) {
    final m = messages[i];

    if (filter.types.isNotEmpty && !filter.types.contains(m.tipo)) continue;

    if (filter.tagIds.isNotEmpty &&
        (m.tagId == null || !filter.tagIds.contains(m.tagId))) {
      continue;
    }

    final d = _dateOnly(m.data);
    if (from != null && d.isBefore(from)) continue;
    if (to != null && d.isAfter(to)) continue;

    var matches = const <MatchRange>[];
    if (filter.hasText) {
      matches = findMatches(shownText(m), filter.text);
      if (matches.isEmpty) {
        // RF05: o nome ORIGINAL do arquivo também conta.
        if (m.tipo == MessageType.texto || m.tipo == MessageType.envelope) {
          continue;
        }
        if (findMatches(m.arquivoNomeOriginal ?? '', filter.text).isEmpty) {
          continue;
        }
      }
    }

    hits.add(SearchHit(index: i, message: m, matches: matches));
  }
  return hits;
}

/// Data simples: índice da primeira anotação (na ordem da nota) cuja
/// data é [date], ou null se não houver nenhuma.
int? firstIndexOnDate(List<Message> messages, DateTime date) {
  final target = _dateOnly(date);
  for (var i = 0; i < messages.length; i++) {
    if (_dateOnly(messages[i].data) == target) return i;
  }
  return null;
}

/// Ordem da lista de resultados da busca avançada: por envio
/// (posição na nota), alfabética pelo texto/nome exibido ou por
/// tamanho (espaço ocupado, ver [annotationSizesBytes]).
enum SearchSortMode { sent, alpha, size }

/// Bytes que o texto ocupa em UTF-8, sem alocar a lista de bytes
/// (o conteúdo de uma anotação pode ser grande). Surrogate solitário
/// conta 3 bytes, como o caractere de substituição que o
/// `utf8.encode` gravaria no lugar dele.
int _utf8ByteLength(String text) {
  var bytes = 0;
  final units = text.codeUnits;
  for (var i = 0; i < units.length; i++) {
    final unit = units[i];
    if (unit < 0x80) {
      bytes += 1;
    } else if (unit < 0x800) {
      bytes += 2;
    } else if (unit >= 0xD800 && unit <= 0xDBFF) {
      // Par surrogate (emoji etc.): 4 bytes pelo par inteiro.
      if (i + 1 < units.length &&
          units[i + 1] >= 0xDC00 &&
          units[i + 1] <= 0xDFFF) {
        bytes += 4;
        i++;
      } else {
        bytes += 3;
      }
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

/// Tamanho (espaço ocupado) de cada anotação de [messages], por id:
///
/// - arquivo (foto, vídeo, áudio, documento, Folha): o tamanho real
///   do arquivo gravado no banco na importação/edição
///   (`arquivoTamanhoBytes`) — nenhum `stat` em disco aqui, para a
///   lista não travar sondando arquivo por arquivo;
/// - texto (inclui lista de tarefas e tabela, que são texto
///   estruturado): bytes UTF-8 do conteúdo;
/// - envelope: bytes UTF-8 do nome + a soma de tudo que ele contém,
///   recursivamente.
///
/// `null` quando o tamanho não é conhecido: arquivo antigo sem o
/// tamanho gravado no banco, ou envelope contendo um desses (a soma
/// parcial enganaria). Quem exibe omite o tamanho; quem ordena põe
/// os desconhecidos no fim (ver [sortSearchHits]).
Map<String, int?> annotationSizesBytes(List<Message> messages) {
  final children = <String, List<Message>>{};
  for (final m in messages) {
    final parentId = m.envelopeId;
    if (parentId != null) {
      children.putIfAbsent(parentId, () => []).add(m);
    }
  }

  int? ownBytes(Message m) {
    switch (m.tipo) {
      case MessageType.texto:
      case MessageType.envelope:
        return _utf8ByteLength(m.conteudoTexto ?? '');
      case MessageType.imagem:
      case MessageType.video:
      case MessageType.audio:
      case MessageType.documento:
      case MessageType.folha:
        return m.arquivoTamanhoBytes;
    }
  }

  // Soma dos envelopes com pilha explícita (envelope dentro de
  // envelope pode aninhar fundo numa importação de pastas) e
  // memoização: cada anotação é somada uma vez, O(n) no total.
  final sizes = <String, int?>{};
  final cyclic = <String>{};
  for (final root in messages) {
    if (sizes.containsKey(root.id)) continue;
    final path = <String>{};
    final stack = <(Message, bool)>[(root, false)];
    while (stack.isNotEmpty) {
      final (message, expanded) = stack.removeLast();
      if (!expanded) {
        if (sizes.containsKey(message.id)) continue;
        if (!path.add(message.id)) {
          // Ciclo de envelopes (dado corrompido): o total de quem
          // aponta para o ciclo é desconhecido, sem travar a soma.
          cyclic.add(message.id);
          continue;
        }
        stack.add((message, true));
        for (final child in children[message.id] ?? const <Message>[]) {
          if (!sizes.containsKey(child.id)) stack.add((child, false));
        }
        continue;
      }
      path.remove(message.id);
      final own = ownBytes(message);
      int? total = own == null || cyclic.contains(message.id) ? null : own;
      if (total != null) {
        var sum = total;
        var unknown = false;
        for (final child in children[message.id] ?? const <Message>[]) {
          final childBytes = sizes[child.id];
          if (childBytes == null) {
            unknown = true;
            break;
          }
          sum += childBytes;
        }
        total = unknown ? null : sum;
      }
      sizes[message.id] = total;
    }
  }
  return sizes;
}

/// Ordena [hits] por [mode], crescente ou decrescente. Empate cai
/// para a posição na nota (na mesma direção). Na ordem por tamanho,
/// anotação de tamanho desconhecido ([sizes] sem valor) vai sempre
/// para o fim, nas duas direções — ela não é "a menor" nem "a
/// maior", é desconhecida.
List<SearchHit> sortSearchHits(
  List<SearchHit> hits,
  SearchSortMode mode,
  bool ascending,
  Map<String, int?> sizes,
) {
  final sorted = [...hits];
  // Minúsculas uma vez por resultado, não a cada comparação.
  final alphaKeys = mode == SearchSortMode.alpha
      ? {
          for (final hit in hits)
            hit.message.id: shownText(hit.message).toLowerCase(),
        }
      : const <String, String>{};
  sorted.sort((a, b) {
    if (mode == SearchSortMode.size) {
      final aBytes = sizes[a.message.id];
      final bBytes = sizes[b.message.id];
      if (aBytes == null || bBytes == null) {
        if (aBytes == null && bBytes == null) {
          final tie = a.index.compareTo(b.index);
          return ascending ? tie : -tie;
        }
        return aBytes == null ? 1 : -1;
      }
      final cmp = aBytes.compareTo(bBytes);
      final tie = cmp != 0 ? cmp : a.index.compareTo(b.index);
      return ascending ? tie : -tie;
    }
    final cmp = mode == SearchSortMode.sent
        ? a.index.compareTo(b.index)
        : alphaKeys[a.message.id]!.compareTo(alphaKeys[b.message.id]!);
    final tie = cmp != 0 ? cmp : a.index.compareTo(b.index);
    return ascending ? tie : -tie;
  });
  return sorted;
}
