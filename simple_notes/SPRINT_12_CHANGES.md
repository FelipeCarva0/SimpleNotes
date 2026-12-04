# Sprint 12 — Backup e restauração (RF16)

## Implementado

- Exportação de uma conversa para ZIP com `manifest.json` e mídia em
  `media/<nome-no-zip>`.
- Manifesto com versão do formato, schema do app, criação, conversa completa,
  tags, mensagens e arquivos físicos ausentes.
- Conversas protegidas exigem desbloqueio antes do export; mídia é avisada
  explicitamente como conteúdo em claro no ZIP.
- Restauração valida formato, versão e schema, rejeita nomes inseguros de ZIP
  e gera novos ids para conversa, tags e mensagens.
- Restauração preserva posição, datas, rascunho, proteção, senha/salt e
  remapeia tagId; mensagens sem arquivo ficam restauradas como indisponíveis.
- UI na Home com "Fazer backup" no menu da conversa e "Restaurar backup" no AppBar.
- Canal Android `simple_notes/storage/getAvailableBytes` usa `StatFs`.
- Varredura de `share_tmp` e `restore_tmp` na abertura.
- Restauração de anexos protegidos preserva o MIME cifrado do manifest; uma
  descriptografia de regressão confirma que a conversa restaurada abre.
- Leitura e extração do ZIP ocorrem em isolate e escrevem cada entrada em
  streaming, sem materializar arquivos grandes em memória.
- A restauração mostra progresso e aviso para não fechar/interromper o app;
  o fluxo não oferece cancelamento durante a gravação.
- A checagem de espaço usa o total descomprimido das mídias e considera a
  cópia temporária e a cópia final.

## Arquivos principais

- `lib/backup/backup_manifest.dart`
- `lib/services/backup_service.dart`
- `lib/repositories/conversation_repository.dart`
- `lib/screens/home_screen.dart`
- `lib/widgets/lost_capture_gate.dart`
- `lib/providers/conversation_providers.dart`
- `android/app/src/main/kotlin/com/example/simple_notes/MainActivity.kt`
- `test/backup/manifest_test.dart`
- `test/backup/restore_protected_test.dart`

## Smoke manual

1. Criar conversa com texto, tag e dois anexos.
2. Fazer backup pelo menu ⋮ da conversa e compartilhar o ZIP.
3. Excluir a conversa original.
4. Restaurar pelo AppBar da Home e confirmar nova conversa com título
   "(restaurada)", tags, ordem, datas e arquivos.
5. Para conversa protegida, desbloquear antes do backup e confirmar que a
   restauração volta protegida e exige a mesma senha.
6. Testar ZIP com entrada `../arquivo.txt` e schema mais novo; ambos devem ser
   recusados.
7. Confirmar que temporários de backup/restauração não permanecem após o fluxo.
8. Restaurar um backup grande e confirmar que o progresso permanece visível
   durante a extração e cópia dos arquivos.
