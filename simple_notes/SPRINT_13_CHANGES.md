# Sprint 13 — Envelopes I (RF17)

## Implementado

- Schema Drift v5: `MessageType.envelope` no final do enum e `envelope_id`
  autorreferente, com migração de bancos v3/v4.
- Mensagens e anexos consultados, ordenados e paginados no contêiner atual;
  buscas e resultados continuam abrangendo a conversa inteira.
- `ChatScreen` reutilizada para envelopes aninhados, com breadcrumb, envio de
  texto/anexos, criação e renomeação de envelopes.
- Balão de envelope com nome, contador e navegação para seu conteúdo.
- Exclusão de envelope/mensagem coleta a subárvore via CTE recursiva, apaga os
  registros e arquivos e remove rascunhos associados.
- Resultados de busca exibem o caminho do envelope e abrem o contêiner correto
  já posicionado na mensagem.
- Encaminhamento/compartilhamento de envelopes é bloqueado com aviso; outros
  itens selecionados continuam no fluxo.
- Playlist de mídia filtrada pelo contêiner de origem; detalhes exibem o
  contêiner e o total de itens do envelope.
- Backup passa a `formatVersion: 2`, grava `envelopeId`, restaura pais antes
  dos filhos e continua aceitando backups v1.
- Capturas recuperadas após encerramento do app preservam o contêiner onde
  foram iniciadas.
- Funções puras de detecção de ciclo e coleta de subárvore, com testes.

## Arquivos principais

- `lib/database/tables.dart`
- `lib/database/app_database.dart`
- `lib/repositories/conversation_repository.dart`
- `lib/screens/chat_screen.dart`
- `lib/widgets/message_bubble.dart`
- `lib/services/backup_service.dart`
- `lib/backup/backup_manifest.dart`
- `test/envelope/`

## Validação

- `flutter pub run build_runner build --delete-conflicting-outputs`
- `flutter test test\envelope test\backup`
- `flutter analyze --no-fatal-infos`

O analyzer concluiu sem erros ou warnings novos; permanecem dois infos
preexistentes em `lib/utils/text_encoding_test.dart` e
`lib/widgets/file_viewers.dart`.
