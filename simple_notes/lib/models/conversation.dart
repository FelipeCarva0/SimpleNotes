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
}

class ConversationSummary {
  final Conversation conversation;
  final int messageCount;
  final String? lastPreview;

  /// Última anotação (pra prévia visual da grade). `null` em nota
  /// protegida ou vazia.
  final Message? lastMessage;

  const ConversationSummary({
    required this.conversation,
    required this.messageCount,
    this.lastPreview,
    this.lastMessage,
  });
}
