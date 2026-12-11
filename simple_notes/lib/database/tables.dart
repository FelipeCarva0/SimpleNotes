import 'package:drift/drift.dart';

enum MessageType { texto, imagem, video, audio, documento, envelope, folha }

@DataClassName('TagRow')
class Tags extends Table {
  TextColumn get id => text()();
  TextColumn get conversationId => text().references(Conversations, #id)();
  TextColumn get nome => text()();
  TextColumn get cor => text()(); // hex, ex: '#FF5722'

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('ConversationRow')
class Conversations extends Table {
  TextColumn get id => text()();
  TextColumn get titulo => text()();
  DateTimeColumn get criadoEm => dateTime()();
  DateTimeColumn get atualizadoEm => dateTime()();

  /// RF08 — trava o acesso à Conversa inteira (bloqueio/desbloqueio)
  /// Cifra dados de texto,
  /// sem distinção de cifragem por tipo de conteúdo.
  BoolColumn get protegidoPorSenha =>
      boolean().withDefault(const Constant(false))();
  TextColumn get senhaHash => text().nullable()();
  TextColumn get salt => text().nullable()();

  /// RF02.1 — texto ainda não enviado, sem data associada.
  TextColumn get rascunho => text().withDefault(const Constant(''))();

  DateTimeColumn get fixadaEm => dateTime().nullable()();
  IntColumn get modoVisualizacao => integer().nullable()();
  IntColumn get ocultarNomesMidia => integer().nullable()();
  BoolColumn get tituloAutomatico =>
      boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// RF02/RF03 — Mensagem
/// Os campos `arquivo*` só são preenchidos para tipos de anexo.
@DataClassName('MessageRow')
class Messages extends Table {
  TextColumn get id => text()();
  TextColumn get conversationId => text().references(Conversations, #id)();
  TextColumn get envelopeId => text().nullable().references(
    Messages,
    #id,
    onDelete: KeyAction.cascade,
  )();

  /// RF04 — no máximo uma Tag por Mensagem (nullable = sem tag).
  TextColumn get tagId =>
      text().nullable().references(Tags, #id, onDelete: KeyAction.setNull)();

  IntColumn get position => integer()();
  IntColumn get tipo => intEnum<MessageType>().withDefault(const Constant(0))();

  TextColumn get conteudoTexto => text().nullable()();

  TextColumn get arquivoPath => text().nullable()();
  TextColumn get arquivoNomeOriginal => text().nullable()();
  TextColumn get arquivoNomeExibicao => text().nullable()();
  TextColumn get arquivoMimeType => text().nullable()();
  IntColumn get arquivoTamanhoBytes => integer().nullable()();

  /// RF03 — apenas o dia, sem hora; atribuída no momento do envio e imutável
  /// por edição de conteúdo (só muda via exclusão+reenvio ou sobrescrita
  /// manual, ver `dataEditadaManualmente`).
  DateTimeColumn get data => dateTime()();
  BoolColumn get dataEditadaManualmente =>
      boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CalendarMarkRow')
class CalendarMarks extends Table {
  TextColumn get id => text()();
  TextColumn get titulo => text().nullable()();
  TextColumn get descricao => text().nullable()();
  DateTimeColumn get data => dateTime()();
  IntColumn get horaMinutos => integer().nullable()();
  TextColumn get conversationId => text().nullable().references(
    Conversations,
    #id,
    onDelete: KeyAction.cascade,
  )();
  TextColumn get messageId => text().nullable().references(
    Messages,
    #id,
    onDelete: KeyAction.cascade,
  )();
  IntColumn get recurrenciaTipo => integer().withDefault(const Constant(0))();
  IntColumn get recurrenciaIntervalo =>
      integer().withDefault(const Constant(1))();
  IntColumn get recurrenciaDias => integer().withDefault(const Constant(0))();
  DateTimeColumn get recurrenciaAte => dateTime().nullable()();
  IntColumn get recurrenciaCount => integer().nullable()();
  TextColumn get excecoes => text().withDefault(const Constant('[]'))();
  DateTimeColumn get criadoEm => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('MarkReminderRow')
class MarkReminders extends Table {
  TextColumn get id => text()();
  TextColumn get markId =>
      text().references(CalendarMarks, #id, onDelete: KeyAction.cascade)();
  IntColumn get offsetMinutos => integer()();

  @override
  Set<Column> get primaryKey => {id};
}
