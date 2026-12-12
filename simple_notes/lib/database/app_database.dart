import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'tables.dart';
import 'package:uuid/uuid.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [Conversations, Messages, Tags, CalendarMarks, MarkReminders],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase() : super(_openConnection());
  AppDatabase.forTesting(super.executor);

  @override
  int get schemaVersion => 7;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) async {
      await m.createAll();
    },
    onUpgrade: (m, from, to) async {
      if (from < 3) {
        await m.database.customStatement('DROP TABLE IF EXISTS blocks');
        await m.database.customStatement('DROP TABLE IF EXISTS lines');
        await m.database.customStatement('DROP TABLE IF EXISTS pages');
        await m.createTable(conversations);
        await m.createTable(messages);
        await m.createTable(tags);
      }

      // v3 -> v4: tags passam a pertencer a uma Conversa (RF04).
      // `from >= 3` evita rodar em quem veio da v2, cujas tabelas acabaram de
      // ser criadas já no formato novo pelo bloco acima.
      if (from >= 3 && from < 4) {
        await m.database.customStatement(
          'ALTER TABLE tags ADD COLUMN conversation_id TEXT '
          'REFERENCES conversations (id)',
        );

        // Cada par (tag, conversa) em uso vira uma tag própria da conversa.
        final pairs = await m.database
            .customSelect(
              'SELECT DISTINCT tag_id, conversation_id FROM messages '
              'WHERE tag_id IS NOT NULL',
            )
            .get();

        const uuid = Uuid();
        for (final r in pairs) {
          final oldTagId = r.read<String>('tag_id');
          final convId = r.read<String>('conversation_id');
          final newId = uuid.v4();

          await m.database.customStatement(
            'INSERT INTO tags (id, nome, cor, conversation_id) '
            'SELECT ?, nome, cor, ? FROM tags WHERE id = ?',
            [newId, convId, oldTagId],
          );
          await m.database.customStatement(
            'UPDATE messages SET tag_id = ? WHERE tag_id = ? AND conversation_id = ?',
            [newId, oldTagId, convId],
          );
        }

        // Sobraram só as tags antigas (sem conversa): nenhuma mensagem aponta mais para elas.
        await m.database.customStatement(
          'DELETE FROM tags WHERE conversation_id IS NULL',
        );
      }

      // v4 -> v5: messages may belong to a nested envelope.
      // Databases upgraded from before v3 have just recreated the table
      // using the latest schema above.
      if (from >= 3 && from < 5) {
        await m.database.customStatement(
          'ALTER TABLE messages ADD COLUMN envelope_id TEXT '
          'REFERENCES messages (id) ON DELETE CASCADE',
        );
      }

      if (from < 6) {
        await m.createTable(calendarMarks);
        await m.createTable(markReminders);
      }
      if (from < 7) {
        await m.database.customStatement(
          'ALTER TABLE conversations ADD COLUMN fixada_em INTEGER',
        );
        await m.database.customStatement(
          'ALTER TABLE conversations ADD COLUMN modo_visualizacao INTEGER',
        );
        await m.database.customStatement(
          'ALTER TABLE conversations ADD COLUMN ocultar_nomes_midia INTEGER',
        );
        await m.database.customStatement(
          'ALTER TABLE conversations ADD COLUMN titulo_automatico INTEGER '
          'NOT NULL DEFAULT 0',
        );
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA secure_delete = ON');
      // Índices das consultas quentes, criados fora do schema (sem
      // bump de versão): a Home (watchSummaries) filtra mensagens por
      // conversa/envelope ordenando por position; envelopes listam por
      // envelope_id; calendário filtra marcações por data, conversa e
      // mensagem; lembretes e tags filtram pela chave do pai. Sem eles,
      // cada consulta varria a tabela inteira.
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_messages_conversation '
        'ON messages (conversation_id, envelope_id, position, id)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_messages_envelope '
        'ON messages (envelope_id, position, id)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_messages_tag '
        'ON messages (tag_id)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_tags_conversation '
        'ON tags (conversation_id, nome)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_calendar_marks_data '
        'ON calendar_marks (data, hora_minutos)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_calendar_marks_conversation '
        'ON calendar_marks (conversation_id)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_calendar_marks_message '
        'ON calendar_marks (message_id)',
      );
      await customStatement(
        'CREATE INDEX IF NOT EXISTS idx_mark_reminders_mark '
        'ON mark_reminders (mark_id)',
      );
    },
  );
}

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    // Nome de arquivo também rebatizado (era 'secure_notes.sqlite'); como a
    // migração acima já é destrutiva, não há motivo para manter o nome
    // antigo do bloco de notas.
    final file = File(p.join(dbFolder.path, 'arquivo.sqlite'));
    return NativeDatabase.createInBackground(file);
  });
}
