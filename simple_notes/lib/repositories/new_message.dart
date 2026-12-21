import 'dart:io';
import '../database/tables.dart' show MessageType;

/// Sprint 7 (7.1a) — item a inserir por [ConversationRepository.appendMessages].
///
/// Representa **uma** anotação nova, ainda sem `id`/`position` (o repositório
/// atribui). É deliberadamente independente dos models de domínio para deixar
/// claro que não é uma entidade persistida — só o "formato de entrada" da
/// operação de inserção em lote.
///
/// Regras:
/// - `tipo == texto` ou `envelope` => `texto` obrigatório e sem arquivo.
/// - Tipos de anexo => `arquivo` e `nomeOriginal` obrigatórios;
///   `nomeExibicao` é opcional (default = `nomeOriginal`).
/// - `data == null`   => usa "hoje" (dia, sem hora).
/// - `dataEditadaManualmente == true` só faz sentido com `data` explícita.
class NewMessage {
  final MessageType tipo;
  final String? texto;
  final File? arquivo;
  final String? nomeOriginal;
  final String? nomeExibicao;
  final String? mimeTypeOverride;
  final String? envelopeId;

  /// `null` = hoje (dia, sem hora).
  final DateTime? data;
  final bool dataEditadaManualmente;

  /// Tag já resolvida **na nota de destino** (o chamador resolve via
  /// `TagRepository.createOrGet` no encaminhamento). `null` = sem tag.
  final String? tagId;

  /// `true` quando [arquivo] é uma cópia temporária de posse do app
  /// (share recebido, "Abrir com"): o repositório MOVE o arquivo para
  /// a biblioteca em vez de copiar, sem duplicar vários GB nem exigir
  /// o dobro de espaço. NUNCA usar para arquivo do usuário
  /// (picker/galeria/câmera) — a origem some no move.
  final bool arquivoTemporario;

  const NewMessage({
    required this.tipo,
    this.texto,
    this.arquivo,
    this.nomeOriginal,
    this.nomeExibicao,
    this.mimeTypeOverride,
    this.envelopeId,
    this.data,
    this.dataEditadaManualmente = false,
    this.tagId,
    this.arquivoTemporario = false,
  });

  // --- Construtores de conveniência (usados nos blocos 7.3/7.4/7.6) ---

  const NewMessage.texto(
    this.texto, {
    this.data,
    this.dataEditadaManualmente = false,
    this.tagId,
    this.envelopeId,
  })  : tipo = MessageType.texto,
        arquivo = null,
        nomeOriginal = null,
        nomeExibicao = null,
        mimeTypeOverride = null,
        arquivoTemporario = false;

  const NewMessage.arquivo({
    required this.tipo,
    required this.arquivo,
    required this.nomeOriginal,
    this.nomeExibicao,
    this.mimeTypeOverride,
    this.data,
    this.dataEditadaManualmente = false,
    this.tagId,
    this.envelopeId,
    this.arquivoTemporario = false,
  })  : texto = null,
        assert(
          tipo != MessageType.texto && tipo != MessageType.envelope,
          'Use the constructor that matches the message type',
        );

  const NewMessage.envelope(
    this.texto, {
    this.data,
    this.dataEditadaManualmente = false,
    this.tagId,
    this.envelopeId,
  })  : tipo = MessageType.envelope,
        arquivo = null,
        nomeOriginal = null,
        nomeExibicao = null,
        mimeTypeOverride = null,
        arquivoTemporario = false;

  /// Validação de consistência — chamada por
  /// [ConversationRepository.appendMessages].
  /// Devolve `null` se ok, ou a anotação de erro (para `ArgumentError`).
  String? validate() {
    if (tipo == MessageType.texto || tipo == MessageType.envelope) {
      if (texto == null || texto!.trim().isEmpty) {
        return tipo == MessageType.envelope
            ? 'Envelope sem nome.'
            : 'Anotação de texto sem conteúdo.';
      }
      if (arquivo != null) {
        return tipo == MessageType.envelope
            ? 'Envelope não pode ter arquivo.'
            : 'Anotação de texto não pode ter arquivo.';
      }
      return null;
    }
    if (arquivo == null) {
      return 'Anotação de ${tipo.name} sem arquivo.';
    }
    if (nomeOriginal == null || nomeOriginal!.isEmpty) {
      return 'Anotação de ${tipo.name} sem nome original.';
    }
    return null;
  }
}
