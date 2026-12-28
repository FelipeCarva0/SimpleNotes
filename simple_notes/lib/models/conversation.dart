import '../l10n/translations.dart';
import 'message.dart';

class Conversation {
  final String id;
  final String titulo;
  final DateTime criadoEm;
  final DateTime atualizadoEm;
  final bool protegidoPorSenha;
  final String rascunho;
  final DateTime? fixadaEm;
  final int? modoVisualizacao;
  final int? ocultarNomesMidia;
  final bool tituloAutomatico;

  const Conversation({
    required this.id,
    required this.titulo,
    required this.criadoEm,
    required this.atualizadoEm,
    this.protegidoPorSenha = false,
    this.rascunho = '',
    this.fixadaEm,
    this.modoVisualizacao,
    this.ocultarNomesMidia,
    this.tituloAutomatico = false,
  });

  /// Título para mostrar na interface. Nota de título automático
  /// não tem nome do usuário: o gravado é só o marcador canônico
  /// ('Sem título') e a exibição acompanha o idioma selecionado,
  /// mudando junto se o idioma trocar depois. Título escrito
  /// pelo usuário é devolvido como está, nunca traduzido.
  String get tituloExibido => tituloAutomatico ? tr('Sem título') : titulo;
}

class ConversationSummary {
  final Conversation conversation;
  final int messageCount;

  /// Tamanho total atual da nota, em bytes: soma de todas as
  /// anotações (inclusive dentro de envelopes) — arquivo pelo
  /// tamanho gravado, texto/envelope pelo texto em UTF-8.
  final int totalBytes;
  final String? lastPreview;

  /// Última anotação (pra prévia visual da grade). `null` em nota
  /// protegida ou vazia.
  final Message? lastMessage;

  const ConversationSummary({
    required this.conversation,
    required this.messageCount,
    this.totalBytes = 0,
    this.lastPreview,
    this.lastMessage,
  });
}
