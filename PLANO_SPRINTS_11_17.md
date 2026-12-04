# Plano de Sprints 11 a 17 — Arquivo

**Ponto de partida:** Sprint 10 concluída · Spec v5.5 · Schema drift v4
**Destino:** Spec v6.0 · Schema drift v6

---

## 0. Decisões fechadas

| # | Tema | Decisão |
|---|---|---|
| 1 | Modelo do Envelope | **`Message` com `tipo = envelope`** (adicionado ao final do enum) + coluna `envelopeId` auto-referente. O envelope herda `position`, reordenar, seleção, tag, data, exclusão, busca e cifragem do nome (`conteudoTexto`). |
| 2 | "Esvaziar envelope" | **Retira todos os itens e devolve ao contêiner pai** (a conversa, ou o envelope pai se estiver aninhado). O envelope permanece vazio. |
| 3 | Prévia de marcação em conversa protegida | **Nenhum conteúdo de conversa protegida é gravado em claro** em `CalendarMarks`. A prévia é montada ao vivo a partir da mensagem, só com a conversa desbloqueada. Bloqueada: mostra título da conversa (já em claro) + "Conteúdo protegido". Abrir o pop-up exige desbloqueio. Notificações são genéricas. |
| 4 | Editor + conversa bloqueando | **Salva o rascunho da edição** (não altera o arquivo original) e fecha até a Home. Ao reabrir o editor, oferece restaurar o rascunho. |
| 5 | Mensagem excluída com marcação | **A marcação é excluída junto** (mensagem, subárvore de envelope ou conversa). |
| 6 | Backup | **Somente de uma conversa**, restaurada sempre como **nova conversa**. |
| 7 | Testes | **Testes unitários só da lógica pura de maior risco** (lista na seção 9). Sem testes de widget/integração. |
| 8 | Dependências | Sem restrições. `INTERNET` continua proibido no release. |

**Nota sobre a decisão 3:** o texto original do plano dizia que a marcação de conversa protegida "continua mostrando a pré-visualização". Isso conflita com o RF08 (a senha é o portão do conteúdo). A prévia só aparece depois do desbloqueio na sessão. Se preferir uma prévia opt-in persistida, é uma mudança futura e localizada (uma coluna a mais).

---

## 1. Visão geral

| Sprint | Entrega | Schema | Backup |
|---|---|---|---|
| 11 | Edição de texto, Markdown e código (RF15) | v4 | — |
| 12 | Backup e restauração de conversa (RF16) | v4 | formatVersion 1 |
| 13 | Envelopes I: modelo, navegação e itens (RF17) | **v5** | formatVersion 2 |
| 14 | Envelopes II: operações e arrastar (RF17) | v5 | — |
| 15 | Calendário I: marcações e tela (RF18) | **v6** | formatVersion 3 |
| 16 | Calendário II: recorrência e notificações (RF18) | v6 | — |
| 17 | Consolidação | v6 | — |

**Por que essa ordem**
- O backup (12) vem antes das migrações v5 e v6, como rede de segurança.
- Envelopes (13–14) mexem no `ChatScreen` e no repositório, então vêm antes do calendário, que depende de navegar até uma mensagem (inclusive dentro de envelope).
- Cada sprint que muda o schema atualiza o manifest do backup (bump de `formatVersion`) e faz parte da definição de pronto.

**Regras gerais de todas as sprints**
- Antes de editar, ler o arquivo-alvo e seus chamadores diretos (`bussola.txt`). Nunca ler `app_database.g.dart`; nunca ler `chat_screen.dart` inteiro (buscar por símbolo).
- Alterou `tables.dart` → subir `schemaVersion`, bloco em `onUpgrade`, rodar `dart run build_runner build`.
- Ao fim de cada sprint: `SPRINT_N_CHANGES.md` com smoke manual, e atualização do `mapa.txt`.
- `dispose()` nunca usa `ref` (invariante 43). Operações que pausam o app rodam em `shield.run` (invariante 27).

---

## Sprint 11 — Edição de arquivos (RF15)

**Escopo:** editar `.txt`, `.tex`, `.log`, `.md`/`.markdown` e os arquivos de código mapeados em `file_kind.dart`. Ficam fora: `.rtf`, `.csv`/`.tsv`, PDF e mídia.

### Blocos

**11.0 Limpeza**
- Remover `lib/diff/line_diff_engine.dart` (sem uso).
- Remover a exceção JVM 1.8 em `android/build.gradle.kts` (usar `JVM_17` para todos) e revisar `kotlin.jvm.target.validation.mode`.

**11.1 `MediaStorage.overwrite(relativePath, bytes)`**
- Escreve em arquivo temporário na mesma pasta e faz `rename` atômico sobre o original.
- Caminho e extensão do arquivo não mudam. Apaga o temporário se falhar.
- Apaga o thumbnail associado, se existir.

**11.2 `ConversationRepository.updateAttachmentContent(messageId, bytes)`**
- Chama `storage.overwrite` e atualiza **apenas `arquivoTamanhoBytes`**.
- Mantém `id`, `position`, `tagId`, `data` e `atualizadoEm` (mesmo padrão de `updateMessageContent`).
- Bytes ficam em claro (D7): sem cifragem e sem invalidar o `_plaintextCache`.

**11.3 `lib/screens/file_editor_screen.dart` (nova)**
- `TextField` multilinha monoespaçado, com `UndoHistoryController` (desfazer/refazer no AppBar).
- Estado "sujo" e `PopScope` pedindo confirmação ao sair com alterações (Salvar / Descartar / Continuar editando).
- Markdown: alternância **Editar / Visualizar**, reaproveitando o render de `MarkdownFileViewer`.
- Código: fonte monoespaçada, sem destaque de sintaxe durante a edição (o destaque continua no visualizador).
- Preserva **BOM**, **CRLF vs LF** e a **quebra de linha final**. Detecção e reaplicação em funções puras (`lib/utils/text_encoding.dart`), testáveis.

**11.4 Travas de segurança do arquivo**
- Não abre para edição se o arquivo passar de **1 MB**: o visualizador trunca nesse limite, e salvar um arquivo truncado destruiria o restante.
- Não abre se o UTF-8 for inválido (o visualizador usa `allowMalformed`; salvar corromperia o arquivo).
- Não abre se parecer binário (byte nulo nos primeiros 4 KB).
- Nos três casos, mostra um aviso claro e oferece "Abrir em outro app".

**11.5 Ponto de entrada e atualização do viewer**
- Botão "Editar" no AppBar do `FileViewerScreen`, apenas para `FileKind` editável e mensagem de conversa.
- `ExternalViewerScreen` **não edita**: o usuário salva em uma conversa primeiro.
- Ao voltar do editor, a `_ViewerPage` recarrega (trocar a `ValueKey` para incluir tamanho/versão).

**11.6 Ciclo de vida e rascunho (decisão 4)**
- O editor observa o ciclo de vida como o `FileViewerScreen` (invariante 30) e respeita `shield.isProtecting`.
- **Rascunho da edição:** autosave com debounce (~600 ms) em `<support>/edit_drafts/<messageId>.draft`.
- Ao bloquear a conversa (re-bloqueio / `onGraceExpired`): grava o rascunho imediatamente, fecha até a Home. O arquivo original fica intacto.
- Ao reabrir o editor com rascunho existente: diálogo "Restaurar rascunho / Descartar".
- Rascunho apagado ao salvar, ao descartar, ao excluir a mensagem, ao excluir a conversa, e varrido na abertura se a mensagem não existir mais.
- O rascunho fica em claro, mesma política dos bytes de mídia (D7). Registrar isso no aviso de RF08.

**11.7 (opcional) "Novo arquivo de texto / Markdown"**
- Nova ação em `attachment_picker_sheet.dart`: cria o arquivo vazio em temporário, abre o editor, e ao salvar insere via `appendMessages`.

### Arquivos tocados
`media_storage.dart`, `conversation_repository.dart`, `file_viewer_screen.dart`, `file_kind.dart` (helper `isEditable`), **novos:** `file_editor_screen.dart`, `utils/text_encoding.dart`.

### Invariantes
- **47** O visualizador continua somente leitura; a edição é uma tela separada.
- **48** Salvar edição de arquivo não altera `data`, `position`, `tagId` nem `atualizadoEm`; só `arquivoTamanhoBytes` e os bytes.
- **49** O rascunho de edição nunca substitui o arquivo sem ação explícita de salvar.

### Pronto quando
Editar e salvar `.md`, `.py` e `.txt` com CRLF mantém o line ending; arquivo > 1 MB e arquivo binário são recusados; bloquear a conversa no meio da edição preserva o rascunho e ele é restaurado; testes de `text_encoding` passam.

---

## Sprint 12 — Backup e restauração (RF16)

**Escopo:** backup de **uma conversa** em `.zip`; restauração sempre como **nova conversa**.

### Formato do zip
```
manifest.json
media/<nome-no-zip>        (um por arquivo físico)
```
`manifest.json`:
- `format: "arquivo-backup"`, `formatVersion`, `appSchema`, `createdAt`
- `conversation` (todas as colunas, inclusive `senhaHash`, `salt`, `protegidoPorSenha`, `rascunho`, datas)
- `tags[]`, `messages[]` (todas as colunas)
- `missingFiles[]` (ids de mensagens cujo arquivo físico não existia na origem)

Compressão: mídia já comprimida entra sem compressão; só o manifest usa deflate. Verificar na versão adotada do `package:archive` se há escrita em streaming; se não houver, montar o zip arquivo a arquivo para não carregar tudo em memória.

### Conversa protegida
- As linhas são exportadas **como estão no banco** (campos já cifrados) junto com `senhaHash` e `salt`.
- Exige a conversa **desbloqueada** (`runUnlockFlow`) antes de exportar.
- Aviso explícito: a **mídia vai em claro** dentro do zip (D7), no padrão do aviso S7-8.
- Na restauração, a conversa volta protegida **com a senha original**. A **biometria não é restaurada** (o cofre do Keystore é por aparelho); o usuário reativa pelo menu.

### Blocos

**12.1 `lib/services/backup_service.dart` — export**
- Monta o zip em `share_tmp/` (invariante 25) e entrega por `SharePlus` dentro de `shield.run`.
- Progresso "N de M" e botão Cancelar. Temporário apagado no `finally`.

**12.2 Checagem de espaço livre**
- Antes de exportar (espaço ≈ tamanho total da mídia + manifest) e antes de restaurar (zip extraído + cópia final). Fecha a pendência aberta desde a Sprint 7. Se não houver como consultar o espaço livre no Flutter sem plugin, usar um canal nativo mínimo em `MainActivity` (`StatFs`).

**12.3 Restore — validação**
- Valida `format`, `formatVersion` e `appSchema`. Se o backup vier de schema **mais novo** que o do app, recusa com mensagem clara.
- Lê o zip por entradas (sem extrair tudo cegamente) e **protege contra zip-slip** (rejeita nomes com `..`, caminhos absolutos ou separadores inesperados). Função pura `isSafeEntryName`, testável.
- Extrai para `cache/restore_tmp/<uuid>/`.

**12.4 Restore — gravação atômica**
- Gera **ids novos** para conversa, mensagens e tags e remapeia `tagId`.
- Preserva `position`, `data`, `dataEditadaManualmente`, `criadoEm`, `atualizadoEm`, `rascunho`, `protegidoPorSenha`, `senhaHash`, `salt`.
- Move os arquivos para `media/<novaConversa>/<uuid>.<ext>` e grava as linhas em **uma transação**. Em qualquer falha, desfaz o banco e apaga os arquivos já movidos.
- Título: se já existir conversa com o mesmo título, sufixo " (restaurada)".
- Mensagens em `missingFiles` são restauradas sem arquivo e aparecem como "Arquivo indisponível".

**12.5 UI**
- Menu ⋮ do tile na Home: **"Fazer backup"**.
- AppBar da Home: **"Restaurar backup"** (file picker `.zip`).
- "Abrir com" em `.zip` com `format` reconhecido: oferecer restaurar (reaproveita o `OpenWithGate`). Opcional nesta sprint.

**12.6 Varredura de temporários**
- `cache/restore_tmp` e os zips em `share_tmp` varridos na abertura (mesmo padrão dos invariantes 38/39).

### Arquivos tocados
`home_screen.dart`, `conversation_repository.dart` (métodos de leitura/inserção cruas para backup), `tag_repository.dart`, `lost_capture_gate.dart` (varredura), `MainActivity.kt` (espaço livre, se necessário), **novos:** `backup_service.dart`, `backup_manifest.dart`.

### Invariantes
- **50** Restauração nunca reaproveita ids; é atômica; não deixa arquivo órfão.
- **51** Nenhum temporário de backup/restauração sobrevive ao fluxo (apagado no `finally`, varrido na abertura).
- **52** O backup nunca abre rede (comunicação apenas via `Intent`/share sheet).

### Pronto quando
Backup → apagar a conversa → restaurar devolve mensagens, tags, ordem, datas e arquivos idênticos; conversa protegida restaurada abre com a senha original; zip com `../` é recusado; schema mais novo é recusado; testes de manifest e zip-slip passam.

---

## Sprint 13 — Envelopes I (RF17)

**Escopo:** modelo, navegação e itens dentro de envelopes. Operações avançadas ficam na Sprint 14.

### Modelo
- `enum MessageType { texto, imagem, video, audio, documento, envelope }`: **só adicionar ao final** (persistido por índice).
- `Messages.envelopeId TEXT NULL REFERENCES messages(id)`. `null` = raiz da conversa.
- Nome do envelope em `conteudoTexto` (cifrado em conversa protegida pelo caminho existente).
- O item **mantém sua `position`** ao entrar no envelope; é isso que permite "voltar à origem".

### Blocos

**13.1 Schema v5**
- `tables.dart`: enum + coluna. `app_database.dart`: `schemaVersion = 5`, `if (from < 5) ALTER TABLE messages ADD COLUMN envelope_id TEXT REFERENCES messages (id)`. Rodar build_runner.
- Atualizar `models/message.dart` (`envelopeId`, `tipo.envelope`).

**13.2 Filtros por contêiner no repositório**
- `watchMessagesPaginated`, `watchMessages`, `watchMessageCount`, `countMessages`, `getMessageIds`, `getAttachmentMessages` ganham `envelopeId` (`null` = raiz).
- Contagem de itens do envelope: `countInEnvelope(envelopeId)` e stream equivalente.
- **Desempate de ordem:** ordenar por `position` e depois por `id`, porque itens que voltam de um envelope podem empatar `position` com vizinhos.

**13.3 `ChatScreen` parametrizado por `envelopeId`**
- Mesmo widget, para que os itens "funcionem normalmente com todas as operações da conversa".
- AppBar com **breadcrumb** (Conversa › Envelope A › Envelope B) para aninhamento; voltar sobe um nível.
- Enviar texto/anexo/importação dentro do envelope grava com `envelopeId` do contêiner atual. O **rascunho** continua sendo da conversa (não por envelope).
- `appendMessages` e `NewMessage` ganham `envelopeId`.
- Seleção, busca por palavra e reordenar passam a operar no contêiner atual.

**13.4 Balão do envelope**
- `_EnvelopeContent` em `message_bubble.dart`: ícone de pasta, nome e contador de itens. Toque abre o envelope.
- Criar envelope: ação "Novo envelope" no menu de anexos e/ou no ⋮ normal.

**13.5 Exclusão em subárvore**
- `deleteMessage`, `deleteMessagesMany` e `delete(conversa)` coletam **todos os descendentes** (CTE recursiva via `customSelect`), apagam as linhas e os **arquivos físicos**, mantendo os blocos de 500.
- Preparar o ponto de extensão para apagar marcações do calendário (Sprint 15).

**13.6 Busca**
- `searchMessages` e a lista de resultados varrem **toda a conversa**, inclusive envelopes. O resultado mostra o caminho ("Em: Envelope A › B").
- Tocar no resultado abre o envelope correto e rola até a mensagem (`_goToMessage` com `envelopeId`).
- "Ir para uma data" e "Faixa de datas" também cobrem envelopes.

**13.7 Backup (formatVersion 2)**
- Manifest inclui `envelopeId` e o remapeamento acontece na restauração (envelopes são mensagens, então já estão no manifest; ordem de inserção: pais antes dos filhos, ou desligar FK dentro da transação).
- Backup `formatVersion 1` continua restaurável (sem `envelopeId`).

**13.8 Forward, share e visualizador**
- **Encaminhar/compartilhar envelope:** nesta sprint, **bloqueia com aviso** ("Envelopes ainda não podem ser encaminhados"). Os demais itens da seleção seguem normalmente.
- Playlist do visualizador restrita ao **contêiner** onde o anexo foi aberto.
- `message_details_sheet` mostra "Contêiner" e, para envelope, contagem de itens.

**13.9 Compilação guiada**
Os `switch` exaustivos sobre `MessageType` quebram e servem de checklist: `message_bubble.dart`, `search_results_screen.dart` (`_icon`), `chat_screen.dart` (`_MovePreview`), `message_details_sheet.dart` (`_typeLabel`), `file_kind.dart`, `search_options_sheet.dart` (`_typeLabels`), `attachment_service.dart` (`pickForReplace`).

### Regras novas
- **Sem ciclos:** um envelope não pode ser movido para dentro de si mesmo nem de um descendente. Função pura `wouldCreateCycle(...)`, testável.
- Envelope não é anexo: sem `arquivoPath`, sem "Renomear arquivo"/"Substituir arquivo". "Editar texto" vira "Renomear envelope".

### Invariantes
- **53** Um envelope nunca é descendente de si mesmo.
- **54** Excluir envelope (ou mensagem/conversa que o contenha) exclui toda a subárvore e seus arquivos físicos.
- **55** Mover item para envelope não altera `position`, `data`, `tagId` nem `atualizadoEm`.

### Pronto quando
Criar envelope, aninhar outro, enviar texto/anexo dentro, navegar pelo breadcrumb, buscar algo dentro do envelope e cair no lugar certo, excluir o envelope externo e confirmar que arquivos do disco sumiram, backup/restore preserva a árvore.

---

## Sprint 14 — Envelopes II: operações (RF17)

**14.1 Mover para envelope**
- Menu ⋮ em seleção: **"Mover para envelope…"**. Seletor lista os envelopes da conversa (em árvore, com busca) e oferece **"Novo envelope"**.
- `ConversationRepository.moveToEnvelope(ids, envelopeId)`: blocos de 500, valida cada destino contra ciclos, não altera `position`.

**14.2 Arrastar e soltar sobre o envelope**
- Estende o modo mover (long-press + arrasto): sobre um balão de envelope, a **zona central** é "soltar dentro" (destaque + háptico); as **bordas** continuam sendo a linha de inserção.
- Auto-scroll e preview do cartão continuam como estão. Em seleção múltipla, arrastar move o conjunto.

**14.3 Retirar item(ns)**
- Duas opções: **"Voltar à origem"** (limpa `envelopeId`, mantém `position`) e **"Como próxima mensagem"** (`_nextPosition` do contêiner pai).
- Se, ao voltar à origem, a `position` empatar com um vizinho, recalcular pelo ponto médio (reaproveitar a lógica de `reorderMessage`, com renumeração em colisão).

**14.4 Operações sobre o envelope**
- **Transferir conteúdo** para outro envelope (mover todos os filhos diretos; valida ciclo).
- **Esvaziar** (decisão 2): retira todos os filhos diretos para o **contêiner pai** do envelope, com a opção origem/próxima; o envelope fica vazio. Confirmação mostra a contagem.
- **Excluir envelope com itens**: confirmação com total **incluindo subenvelopes** (usa a subárvore da 13.5).
- **Editar informações**: renomear e, opcionalmente, definir tag/cor pelo mesmo mecanismo das mensagens.

**14.5 Adicionar como cópia / duplicar**
- **Adicionar como cópia** (o item aparece na conversa *e* dentro do envelope) e **Duplicar item** clonam a mensagem com **novo id e novo arquivo físico**, reutilizando `appendMessages`/`forwardMessages` (invariante 21: nenhum arquivo é referenciado por duas mensagens).
- "Adicionar de fato" = mover (14.1).
- Cópias preservam `data`/tag conforme o padrão de `forwardMessages(keepOriginalDate: true, carryTag: true)` dentro da mesma conversa.

**14.6 Desfazer**
- Snack "Desfazer" para mover, retirar e esvaziar (guarda ids + envelopeId/position anteriores em memória; descartado ao sair da tela ou bloquear a conversa).

**14.7 Encaminhar/compartilhar envelope**
- Mantém o bloqueio da Sprint 13 (evolução futura: encaminhar subárvore). Documentar em pendências.

### Arquivos tocados
`chat_screen.dart` (métodos de mover/seleção), `message_bubble.dart`, `conversation_repository.dart`, **novo:** `widgets/envelope_picker_sheet.dart`.

### Pronto quando
Arrastar um balão sobre um envelope o move; mover 200 itens selecionados funciona (blocos de 500); transferir, esvaziar e excluir se comportam como descrito; duplicar gera arquivo físico novo; testes de ciclo passam.

---

## Sprint 15 — Calendário I: marcações (RF18)

**Schema v6**, já com todas as colunas finais (recorrência e lembretes), para evitar uma terceira migração.

### Tabelas
**`CalendarMarks`**
`id`, `titulo` (nullable), `descricao` (nullable), `data` (dia), `horaMinutos` (nullable; minutos desde 00:00), `conversationId?`, `messageId?`, `recorrenciaTipo` (0 nenhuma, 1 diária, 2 semanal, 3 mensal, 4 anual), `recorrenciaIntervalo`, `recorrenciaDias` (bitmask), `recorrenciaAte?`, `recorrenciaCount?`, `excecoes` (JSON de datas), `criadoEm`.

**`MarkReminders`**
`id`, `markId`, `offsetMinutos`.

**Sem `previewSnapshot`** (decisão 3).

### Blocos

**15.1 Schema v6 + `CalendarRepository`**
- CRUD, `watchBetween(from, to)`, `byMessage(id)`, `byConversation(id)`.
- Migração `if (from < 6)` cria as duas tabelas.

**15.2 `CalendarScreen`**
- `table_calendar` em pt_BR, pontos nos dias marcados, lista do dia abaixo. Entrada por ícone no AppBar da Home.
- Cada item da lista mostra título, hora e, se ligado a mensagem, o **nome da conversa**.

**15.3 Marcar uma mensagem**
- Pelo ⋮ em seleção ("Marcar no calendário"), pelo sheet de detalhes e pelo balão.
- Opções de data: **data de criação da mensagem**, **data escolhida** (`showDatePicker`) e **marcação futura** (qualquer data posterior, com hora opcional).
- Marcação em lote: uma marcação por mensagem selecionada.

**15.4 Marcação avulsa**
- Sem conversa: título + descrição + data (+ hora). Não depende de nenhuma conversa existir.

**15.5 Pop-up da marcação**
- Marcação ligada a mensagem: mostra conversa e **prévia ao vivo** do conteúdo (texto, ou nome do arquivo/miniatura), e o botão **"Ir para a mensagem"**: abre `ChatScreen(conversationId, initialMessageId)` e usa `_goToMessage`, entrando no envelope certo se a mensagem estiver dentro de um.
- Marcação avulsa: mostra apenas título e descrição.
- `ChatScreen` ganha `initialMessageId` (e `initialEnvelopeId` resolvido pela cadeia de pais).

**15.6 Conversa protegida (decisão 3)**
- Lista e calendário mostram título da conversa + "Conteúdo protegido" enquanto bloqueada.
- Abrir o pop-up exige `runUnlockFlow`; só depois a prévia ao vivo é exibida.
- O título/descrição **digitados pelo usuário** em marcação ligada a conversa protegida **não são aceitos** (a marcação usa a mensagem como conteúdo); campos livres só em marcação avulsa. Isso evita gravar texto sensível em claro.
- Re-bloqueio em background fecha o pop-up e volta à Home (padrão do invariante 33).

**15.7 Gerenciar marcações**
- Editar data/hora, trocar mensagem, excluir. Excluir uma ocorrência isolada de recorrente fica para a Sprint 16.

**15.8 Ligações e ciclo de vida (decisão 5)**
- **Excluir mensagem, subárvore de envelope ou conversa exclui as marcações ligadas**, dentro da mesma transação (ganchos em `deleteMessage`, `deleteMessagesMany`, `delete(conversa)` e na subárvore da 13.5).
- Encaminhar/duplicar **não** copia marcações.
- **Backup (formatVersion 3):** leva as marcações ligadas às mensagens da conversa (ids remapeados) e seus lembretes. Marcações avulsas **não** entram no backup de conversa.

### Invariantes
- **56** Nenhum conteúdo de conversa protegida é persistido em `CalendarMarks`.
- **57** Excluir mensagem/envelope/conversa exclui suas marcações na mesma transação.
- **58** Marcação ligada a conversa protegida só revela a prévia após desbloqueio na sessão.

### Pronto quando
Marcar mensagem pelas três formas de data; marcação avulsa funciona; "Ir para a mensagem" cai no lugar certo inclusive dentro de envelope; conversa protegida pede senha; apagar a mensagem apaga a marcação; backup/restore preserva as marcações.

---

## Sprint 16 — Calendário II: recorrência e notificações

### Blocos

**16.1 Recorrência (lógica pura)**
- `lib/calendar/recurrence.dart`: `occurrencesBetween(mark, from, to)`.
- Regras: diária (intervalo N), semanal (dias da semana), mensal (**clamp no fim do mês**: 31 → 30/28), anual (29/02 cai em 28/02 em ano não bissexto), fim por data **ou** por número de ocorrências, `excecoes` removem ocorrências individuais.
- Alimenta tanto o calendário quanto o agendador.
- UI de edição: "Repetir: nunca / todo dia / toda semana (dias) / todo mês / todo ano", "Termina: nunca / em data / após N vezes".
- Excluir/editar **só esta ocorrência**, **esta e as próximas** ou **todas**.

**16.2 Dependências e permissões Android**
- Pacotes: `flutter_local_notifications`, `timezone`, `flutter_timezone`, `shared_preferences`.
- Manifest: `POST_NOTIFICATIONS` (Android 13+), `RECEIVE_BOOT_COMPLETED`, alarme exato (`USE_EXACT_ALARM` ou `SCHEDULE_EXACT_ALARM`, com fallback para agendamento inexato se negado), receivers do plugin.
- **O app continua sem `INTERNET`** (conferir com `aapt dump permissions` no APK de release).
- Core library desugaring, se exigido pela versão do plugin, em `android/app/build.gradle.kts`.

**16.3 `NotificationScheduler.rebuildAll()`**
- Cancela tudo e agenda as ocorrências futuras numa **janela de 90 dias**, com **teto de ~400 alarmes** (priorizando os mais próximos).
- Roda na abertura, no `resumed`, após criar/editar/excluir marcação e após restaurar backup.
- Limitação documentada: se o app não for aberto por mais que a janela, lembretes além dela não são estendidos. O reboot reagenda via `RECEIVE_BOOT_COMPLETED`.

**16.4 Lembretes**
- Lista de antecedências por marcação: "na hora", "10 min", "1 h", "1 dia", "1 semana" e personalizada.
- Marcação só com data (sem hora) usa um **horário padrão** configurável (padrão 09:00).

**16.5 Conteúdo da notificação (decisão 3)**
- Marcação avulsa: título e descrição.
- Marcação ligada a conversa **não protegida**: título da conversa e começo do conteúdo.
- Marcação ligada a conversa **protegida**: texto genérico ("Você tem uma marcação"), sem conversa, sem prévia.
- `visibility = private` no canal para esconder conteúdo na tela de bloqueio.

**16.6 `NotificationGate`**
- Nos moldes do `OpenWithGate`: tocar na notificação (app frio ou quente) abre o pop-up da marcação, com desbloqueio se for protegida. Se a marcação/mensagem não existir mais, mostra snack e não faz nada.

**16.7 Configurações mínimas**
- Tela simples (ícone na tela do calendário): horário padrão, estado das permissões com atalho para as configurações do sistema, botão "Reagendar lembretes".
- Pedidos de permissão e intents de configurações rodam em `shield.run`.

**16.8 Consistência**
- Apagar marcação, mensagem ou conversa **cancela as notificações** correspondentes (gancho do 15.8).
- Restaurar backup chama `rebuildAll()`.

### Invariantes
- **59** Notificações de marcação em conversa protegida nunca carregam conteúdo.
- **60** Toda alteração/exclusão de marcação (direta ou por cascata) reagenda ou cancela as notificações.
- **61** O release continua sem `INTERNET`.

### Pronto quando
Marcação semanal com lembrete de 1 dia antes dispara no horário certo; reiniciar o aparelho preserva os lembretes; tocar na notificação abre o pop-up; conversa protegida mostra notificação genérica; testes de recorrência passam (31/01 mensal, 29/02 anual, fim por contagem, exceções).

---

## Sprint 17 — Consolidação

- **Spec v6.0:** RF15 a RF18, invariantes 47 a 61, tabela de sprints completa (hoje ela termina na Sprint 8), modelo de dados com `envelopeId`, `CalendarMarks`, `MarkReminders`, seção de backup, seção de notificações/permissões, pendências.
- **`mapa.txt` e `bussola.txt`:** incluir arquivos novos (editor, backup, envelopes, calendário, notificações). Corrigir referências obsoletas (`showUnlockDialog` → `showPasswordUnlockDialog`/`PasswordUnlockResult`; `receive_sharing_intent`; `line_diff_engine`).
- **Pendências residuais:** avaliar `android:enableOnBackInvokedCallback` (exige testar `PopScope`); revisar `kotlin.jvm.target.validation.mode`.
- **Testes:** consolidar a suíte da seção 9 e rodar `flutter test` completo.
- **Smoke manual de ponta a ponta:** upgrade v4 → v6 com dados reais, backup antes/depois, conversa protegida em todos os fluxos novos, release APK sem `INTERNET`.

---

## 8. Resumo do schema

| Versão | Mudança | Migração |
|---|---|---|
| v4 | atual | — |
| v5 | `MessageType.envelope` (índice 5) + `Messages.envelope_id` | `ALTER TABLE messages ADD COLUMN envelope_id TEXT REFERENCES messages (id)` |
| v6 | `calendar_marks` e `mark_reminders` | `createTable` ×2 |

Cada migração usa o padrão `if (from < N)`. Recomendado fazer **cópia do arquivo `arquivo.sqlite` antes de testar a migração** com dados reais.

## 9. Testes unitários (decisão 7)

Somente lógica pura, em `test/`:

| Arquivo | Cobre |
|---|---|
| `utils/text_encoding_test.dart` | BOM, CRLF/LF, quebra final, UTF-8 inválido (Sprint 11) |
| `backup/manifest_test.dart` | validação de `format`/`formatVersion`/`appSchema`, `isSafeEntryName` (zip-slip), remapeamento de ids (Sprint 12) |
| `envelope/cycle_test.dart` | `wouldCreateCycle`, coleta de subárvore (Sprints 13–14) |
| `calendar/recurrence_test.dart` | todas as regras de recorrência, exceções, fim por data/contagem (Sprint 16) |

A suíte existente (`password_crypto_test.dart`) continua. Testes de banco só se forem triviais com `AppDatabase.forTesting` (já existe).

## 10. Novos invariantes (continuação do mapa, a partir do 47)

| # | Regra |
|---|---|
| 47 | O visualizador é somente leitura; a edição é uma tela separada. |
| 48 | Salvar edição não altera `data`, `position`, `tagId` nem `atualizadoEm`. |
| 49 | O rascunho de edição nunca substitui o arquivo sem ação explícita de salvar. |
| 50 | Restauração gera ids novos, é atômica e não deixa arquivo órfão. |
| 51 | Nenhum temporário de backup/restauração sobrevive ao fluxo. |
| 52 | Backup nunca abre rede. |
| 53 | Um envelope nunca é descendente de si mesmo. |
| 54 | Excluir envelope/mensagem/conversa exclui a subárvore e os arquivos físicos. |
| 55 | Mover para envelope não altera `position`, `data`, `tagId` nem `atualizadoEm`. |
| 56 | Nenhum conteúdo de conversa protegida é persistido em `CalendarMarks`. |
| 57 | Excluir mensagem/envelope/conversa exclui suas marcações na mesma transação. |
| 58 | Marcação em conversa protegida só revela prévia após desbloqueio. |
| 59 | Notificação de conversa protegida nunca carrega conteúdo. |
| 60 | Toda alteração/exclusão de marcação reagenda ou cancela notificações. |
| 61 | O release continua sem `INTERNET`. |

## 11. Dependências novas

| Pacote | Sprint | Uso |
|---|---|---|
| `archive` | 12 | zip do backup |
| `table_calendar` | 15 | UI do calendário |
| `flutter_local_notifications` | 16 | notificações locais |
| `timezone`, `flutter_timezone` | 16 | agendamento com fuso |
| `shared_preferences` | 16 | configurações simples |

## 12. Pendências e evoluções fora deste ciclo

- Encaminhar/compartilhar envelope (subárvore).
- Backup de todas as conversas de uma vez.
- Restaurar biometria no backup (hoje o usuário reativa).
- Prévia opt-in persistida para marcações de conversa protegida.
- Estender lembretes além da janela de 90 dias sem abrir o app (WorkManager).
- Edição de `.rtf`, CSV em tabela e destaque de sintaxe durante a edição.
