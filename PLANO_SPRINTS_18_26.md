# Plano de Sprints 18–26 — Arquivo (simple_notes)

**Base:** Spec v6.0 · Schema Drift v6 · Sprint 17 concluída
**Destino:** Spec v7.0 · Schema Drift v7 (uma única migração, na Sprint 20)

---

## 1. Decisões confirmadas

| # | Tema | Decisão |
|---|---|---|
| 1 | Listas no texto | **Prefixos em texto puro** (`- `, `• `, `1. `). Sem Markdown renderizado e sem mudança de schema. |
| 2 | Inverter eixo | **Descartado por enquanto.** Fica no backlog. Modos de visualização: **Padrão** e **Caderno**. |
| 3 | Modo Caderno | Sem balão, sem data e **sem tag** (a tag some junto com a data). Escolha **por conversa** e **global** (em Configurações). **Padrão global = Padrão (estilo conversa).** A escolha da conversa sobrepõe a global. |
| 4 | Modo "outro" (tema) | **Paletas de cor + preto AMOLED**, além de claro, escuro e sistema. |
| 5 | Folha | **Mensagem dentro da conversa**, com **canvas infinito**. |
| 6 | Conversa sem título | "+" cria a conversa com **título padrão** e mostra um **aviso** de que está sem título. O título pode ser editado **tocando nele, dentro da conversa**. A conversa é **descartada se estiver totalmente vazia** (sem mensagens e sem rascunho). Com rascunho, ela persiste. |

### Premissas adotadas (confirme se discordar)
- O descarte automático vale **só para conversas criadas por "+" que continuam com o título automático**. Se o usuário renomear, a conversa nunca é descartada automaticamente.
- "Totalmente vazia" = zero mensagens (em qualquer envelope) **e** `rascunho` vazio.
- A opção "ocultar nome de foto e vídeo" existe **global e por conversa** (a conversa pode herdar, forçar ocultar ou forçar mostrar).
- Ordenação das conversas e modo de exibição da lista (lista, grade, detalhes) são preferências **globais**.
- Colar imagem da área de transferência na Folha exige plugin (o `Clipboard` do Flutter só trata texto). **Precisa de aprovação antes da Sprint 24.**

---

## 2. Requisitos novos

| RF | Título | Sprint |
|---|---|---|
| RF20 | Editor de mensagem (tela cheia, desfazer/refazer, listas) e contagem de seleção | 18 |
| RF21 | Home bar (Calendário · Notas · Eu) | 19 |
| RF22 | Configurações (tema, paleta, AMOLED, fonte, padrões de visualização) | 19 |
| RF23 | Lista de conversas: pin, ordenação, lista/grade/detalhes, prévia | 20 |
| RF24 | Conversa sem título (criação direta pelo "+", aviso, edição pelo título, descarte) | 20 |
| RF25 | Modos de visualização da conversa (Padrão/Caderno) e ocultar nome de mídia | 21 |
| RF26 | Pop-up universal de mensagem no calendário | 22 |
| RF27 | Folha (desenho, texto, imagens, canvas infinito) | 23–25 |

---

## 3. Schema v7 (Sprint 20)

Alterações em `Conversations` (todas nullable ou com default, sem perda de dados):

| Coluna | Tipo | Uso |
|---|---|---|
| `fixadaEm` | DateTime? | Pin. Não nulo = fixada; ordena as fixadas entre si por esta data. |
| `modoVisualizacao` | int? | `null` = seguir global; `0` = Padrão; `1` = Caderno. |
| `ocultarNomesMidia` | int? | `null` = seguir global; `0` = mostrar; `1` = ocultar. |
| `tituloAutomatico` | bool (default false) | True enquanto o título é o padrão gerado pelo "+". |

- `MessageType.folha` é adicionado **ao final** do enum (persistido por índice). Não altera o schema, mas exige tratar o novo caso em todo `switch` exaustivo (ver Sprint 23).
- `onUpgrade`: bloco `if (from < 7)` com quatro `ALTER TABLE ... ADD COLUMN`, depois `dart run build_runner build`.
- **Backup formato 4** (Sprint 21): acrescenta `modoVisualizacao` e `ocultarNomesMidia` (opcionais). Restauração continua aceitando formatos 1–3. `fixadaEm` **não** entra no backup (organização do aparelho). A restauração grava `tituloAutomatico = false`.

---

## 4. Plano por sprint

### Sprint 18 — Editor de mensagem e seleção (RF20)

**Escopo**
- `MessageEditorScreen` em **tela cheia**, substituindo o `AlertDialog` de `_editMessage` para mensagens de texto. O renomear de envelope continua em diálogo.
- **Desfazer/refazer** com `UndoHistoryController` no compositor e no editor.
  - O compositor deve **limpar o histórico ao enviar** e ao carregar o rascunho (`_undo.value = UndoHistoryValue.empty`), senão o "desfazer" traz de volta o texto já enviado.
- **Listas em texto puro** (novo `lib/utils/text_lists.dart`):
  - barra de formatação com `-`, `•` e `1.` (botão "Aa" no compositor mostra/oculta a barra);
  - aplicar/remover prefixo nas linhas selecionadas;
  - `TextInputFormatter` de continuação: Enter em item de lista cria o próximo (numeração incrementa); Enter em item vazio encerra a lista;
  - ação "Renumerar" para listas numeradas.
- **Contagem de seleção:** AppBar própria no modo seleção, com **X**, **"N selecionada(s)"** e o `⋮` de ações em lote. O `PopScope` continua saindo da seleção.

**Segurança**
- Em conversa protegida, o editor **não grava rascunho em disco** (o `EditDraftStore` guarda texto puro). Ao bloquear em segundo plano, o editor fecha sem gravar; edição não salva é perdida. Mostrar aviso ao abrir.
- Em conversa não protegida, confirmar saída com alterações não salvas.

**Testes**
- Unitários de `text_lists.dart` (aplicar, remover, continuar, encerrar, renumerar, multilinha).
- Widget: contagem de seleção e saída pelo voltar.

**Aceite:** editar texto em tela cheia, desfazer/refazer funciona, listas continuam com Enter, AppBar mostra "N selecionadas".

---

### Sprint 19 — Home bar e Configurações (RF21, RF22)

**Escopo**
- `MainShell` com `NavigationBar` (**Calendário · Notas · Eu**), `IndexedStack`, **Notas como aba inicial**. Substitui `HomeScreen` como `home` em `app.dart` (gates mantidos por fora).
- A barra aparece só nas telas raiz das abas, porque as demais são empilhadas com `Navigator.push` por cima do shell.
- `CalendarScreen` vira aba (sem botão voltar). O ícone do calendário sai da AppBar da Home; **Restaurar backup** continua na AppBar de Notas.
- Tela **Eu** (Configurações), com `SettingsRepository` + `settingsProvider` em `shared_preferences`:
  - **Tema:** claro · escuro · sistema; **paleta** (seed de cor); **preto AMOLED** (surface preta, só no escuro);
  - **Tamanho da fonte:** controle deslizante (0,85×–1,5×);
  - **Visualização padrão das conversas:** Padrão (default) ou Caderno — apenas gravado agora, aplicado na Sprint 21;
  - **Ocultar nome de foto/vídeo:** gravado agora, aplicado na Sprint 21;
  - acesso a **Lembretes do calendário** (tela existente).
- `AppTheme.light` + novo `AppTheme.dark(palette, amoled)`; `MaterialApp.builder` aplica `textScaler`.

**Cuidados**
- Auditar cores fixas (`Colors.black`, destaque de busca, `_Chip` de vídeo etc.) no tema escuro.
- `TagRibbon` tem altura fixa (30): escalar a altura pelo `textScaler` ou limitar o fator dentro do ribbon.
- `popUntil((r) => r.isFirst)` passa a voltar ao **shell** (aba atual preservada). Revisar `lock_on_background`, viewers, gates e `LostCaptureGate`.
- Bloqueio em segundo plano: a aba Calendário não deve mostrar conteúdo de conversa protegida (comportamento atual preservado).

**Testes:** persistência das configurações; shell mantém aba; tema escuro/AMOLED renderiza sem estouro com fonte 1,5×.

---

### Sprint 20 — Lista de conversas e conversa sem título (RF23, RF24) — **schema v7**

**Migração v7:** ver seção 3.

**RF23 — Lista**
- **Pin:** "Fixar/Desafixar" no menu da conversa; fixadas sempre no topo, em qualquer ordenação, com ícone de pin.
- **Ordenar:** atividade (padrão), título A–Z, criação. Preferência global. (Ordem manual por arrasto fica no backlog.)
- **Modos:** lista, grade e detalhes (preferência global).
  - Detalhes: prévia da última mensagem, quantidade de mensagens, ícones de pin/cadeado.
  - Conversa protegida mostra **"Conteúdo protegido"** e **nunca decifra** para montar prévia.
  - Consulta única de resumo (contagem + última mensagem do nível raiz), em stream, sem N+1.
  - Fecha a pendência de prévia do RF06.

**RF24 — Sem título**
- "+" cria a conversa com título padrão (**"Sem título"**) e `tituloAutomatico = true`, e abre o chat direto.
- Ao abrir, um **aviso** (MaterialBanner dispensável) informa que a conversa está sem título, com ação **"Nomear"**. Reaparece enquanto o título for automático.
- **Editar título no chat:** tocar no título da AppBar abre o diálogo de renomear.
  - Dentro de um envelope, o primeiro item do breadcrumb navega para a raiz; por isso o menu `⋮` ganha **"Renomear conversa"** em qualquer nível.
  - Ao renomear, `tituloAutomatico = false`.
- **Descarte:** conversa com `tituloAutomatico = true`, **0 mensagens e rascunho vazio** é excluída.
  - Cuidado com corrida: hoje o `dispose` do `ChatScreen` grava o rascunho sem `await`. O `ChatScreen` deve **aguardar** `saveDraft` ao sair (`PopScope`) antes de a Home avaliar o descarte.
  - Novo método `ConversationRepository.discardIfEmptyAutoTitled(id)`, chamado pela Home após o `await Navigator.push`.
  - **Varredura na abertura** do app (junto de `LostCaptureGate._recover`) para cobrir morte do processo.
  - Com rascunho, a conversa persiste (mesmo sem mensagens).
- Ajustes de dependentes: restore de backup, rótulos do calendário, `DestinationPickerScreen`, notificações (usar título atual).

**Testes:** migração v6→v7; resumo de conversas; ordenação com pin; descarte (vazia, com rascunho, renomeada, com mensagem); prévia protegida não decifra.

---

### Sprint 21 — Visualização da conversa (RF25)

**Escopo**
- **Refatoração preparatória:** extrair do `ChatScreen` o item da lista para widgets próprios (`_ItemRow`, e `NotebookEntry`), sem mudar comportamento. É o arquivo central; fazer isto antes de acrescentar modos.
- **Modo Caderno:** texto corrido ocupando a tela toda, alinhado à esquerda, **sem balão, sem data e sem tag**.
  - Mídia, documento e envelope aparecem como linhas compactas alinhadas à esquerda.
  - Seleção, mover, reordenar, detalhes, busca/destaque e calendário (pin) continuam funcionando.
  - O swipe de tag/detalhes fica **só no modo Padrão**; no Caderno, tag e detalhes pelo menu de seleção (`⋮`).
- **Escolha do modo:** `⋮` da conversa → "Modo de visualização" (Seguir global · Padrão · Caderno). Resolução: conversa > global > Padrão.
- **Ocultar nome de foto e vídeo** (global e por conversa): oculta a legenda no balão; a busca continua achando pelo nome e os **detalhes continuam mostrando o nome**.
- Backup **formato 4** (ver seção 3).

**Testes:** resolução de modo (conversa/global); widget do Caderno (sem data, sem tag); ocultar nome; backup v4 e restauração de v1–v3.

---

### Sprint 22 — Pop-up universal no calendário (RF26)

**Escopo**
- Extrair `MessageContentView` reutilizável (a partir de `file_viewers.dart`), usado no diálogo de detalhes da marcação:
  - **Texto:** completo e rolável;
  - **Imagem/SVG:** com zoom;
  - **Vídeo:** miniatura + play que abre o `FileViewerScreen`;
  - **Áudio:** player compacto (pausa em segundo plano);
  - **Documento:** ícone, nome, tamanho e abrir;
  - **Envelope:** nome e contagem de itens;
  - **Folha (a partir da Sprint 25):** miniatura + abrir. Até lá, tipo desconhecido cai em "Abrir arquivo".
- "Ir para a mensagem" continua disponível.

**Preservar:** desbloqueio antes de exibir, guarda `_protectedDetailsConversationId`, invariantes 56–59.

**Testes:** um teste de widget por tipo; conversa protegida só revela conteúdo após desbloqueio.

---

### Sprint 23 — Folha I: modelo, desenho e integração mínima (RF27)

**Modelo**
- `MessageType.folha` (final do enum). Tratar o novo caso em todos os `switch` exaustivos: `message_details_sheet`, `_MovePreview` e `_icon` no chat/resultados, `message_bubble`, `file_kind`, `attachment_service`.
- Arquivo `.folha` = **ZIP** (pacote `archive` já presente) com `manifest.json` (traços, caixas de texto, imagens) e `images/`. Caminho relativo, salvo via `MediaStorage`; sobrescrita atômica com `overwrite`.
- Miniatura em `media_thumbs` (reaproveitando `thumbnailFileFor`; `overwrite` já invalida a miniatura).
- Mensagem criada via `appendMessages` (cifra metadados em conversa protegida; bytes em claro, como no D7).

**Editor (`FolhaEditorScreen`)**
- **Canvas infinito** com pan e zoom (`InteractiveViewer`/transformação própria), sem limite de tamanho.
- `CustomPainter` com caneta, borracha, cor e espessura; **desfazer/refazer** (pilha limitada).
- **Desempenho:** guardar só pontos simplificados por traço, `RepaintBoundary`, descartar (culling) o que está fora da área visível; meta: fluidez com milhares de traços.
- Rascunho recuperável (como `EditDraftStore`; **não gravar em disco em conversa protegida**, como na Sprint 18).
- Entrada: "Criar folha" na folha de anexos.

**Testes:** serialização/desserialização do `.folha`; undo/redo; culling; criação pelo `appendMessages`.

---

### Sprint 24 — Folha II: texto e imagens (RF27)

- **Caixas de texto** posicionáveis (mover, redimensionar, editar, remover), com tamanho de fonte e cor.
- **Imagens** da galeria, com mover, redimensionar, girar e remover; arquivos dentro do ZIP (copiados, não referenciados).
- **Colar imagem da área de transferência:** requer plugin (ex.: `super_clipboard`). **Depende de aprovação.** Sem aprovação, a Sprint entrega só texto + galeria.
- Seleção de elementos (laço/toque), z-order básico, desfazer/refazer cobrindo todas as operações.
- Limite prático por imagem (reduzir lado maior ao inserir) para não inflar o `.folha`.

**Testes:** manifest com texto e imagens; undo de mover/redimensionar; tamanho do ZIP após inserir imagens grandes.

---

### Sprint 25 — Folha III: integração completa (RF27)

- **Balão** com miniatura; toque abre o editor (a folha é editável, diferente do visualizador somente leitura — manter separação do invariante 47).
- `file_kind`, detalhes (tipo "Folha", tamanho), busca (por nome), `MessageContentView` (Sprint 22) com miniatura.
- **Encaminhar** (cópia física independente) e **compartilhar** (exporta **PNG** da área com conteúdo, com teto de resolução, e opcionalmente PDF).
- **Backup/restauração:** o `.folha` viaja como mídia; restaurar e validar.
- **Envelopes, mover, copiar, duplicar e excluir** funcionando para folha.
- **Conversa protegida:** bloqueio em segundo plano fecha o editor (rascunho só em memória), `shield.run` em exportação.
- Modo Caderno: folha como linha com miniatura pequena.

**Testes:** encaminhar/compartilhar/backup de folha; exclusão remove arquivo e miniatura; bloqueio fecha editor.

---

### Sprint 26 — Consolidação

- **Spec v7.0**, **mapa.txt** e **bussola.txt** atualizados (novas telas, providers, schema v7, formato de backup 4).
- Suíte completa de testes verde e revisão de `PopScope` e `popUntil` com o shell.
- **Smoke test de upgrade v6→v7 com cópia do banco real** (a suíte automatizada não substitui).
- APK de release sem `INTERNET` (verificar com `aapt dump permissions`), e se o plugin de área de transferência entrar, conferir permissões.

---

## 5. Ordem e dependências

```
18 Editor/seleção ─┐
19 Home bar/Config ─┼─► 20 Lista + v7 ─► 21 Modos ─► 22 Pop-up ─► 23 → 24 → 25 Folha ─► 26
                    └─ (configs de visualização gravadas aqui, aplicadas na 21)
```

- 18 e 19 não dependem do schema e podem ser feitas em qualquer ordem entre si.
- 20 concentra a migração v7 (inclusive colunas usadas só na 21).
- 22 antecede a Folha para que o pop-up já nasça extensível; a Sprint 25 só acrescenta o caso `folha`.

---

## 6. Invariantes novos (proposta, a partir do 62)

62. Fixar, ordenar e trocar o modo de exibição da lista **não alteram** dados de conversa nem `atualizadoEm`.
63. A prévia de conversa protegida na lista **nunca decifra** conteúdo.
64. Conversa com título automático, sem mensagens e sem rascunho é descartada; **qualquer rascunho, mensagem ou renomeação impede o descarte**.
65. A home bar existe **apenas nas telas raiz** das abas; telas empilhadas a cobrem.
66. Modo de visualização e ocultar nome de mídia **não alteram** dados de mensagem; só afetam a renderização.
67. Em conversa protegida, rascunhos de editores (mensagem e folha) **não são gravados em disco**.
68. O arquivo da folha usa caminho relativo, passa por `MediaStorage` e `appendMessages`, e é substituído de forma atômica.
69. Preferências (tema, fonte, ordenação, modos) são locais; nenhuma abre conexão de rede.

---

## 7. Riscos

| Risco | Mitigação |
|---|---|
| `ChatScreen` é o maior arquivo e recebe três modos de renderização | Refatoração prévia na Sprint 21, sem mudança de comportamento |
| Fonte grande + `TagRibbon` de altura fixa | Escalar altura pelo `textScaler` ou limitar o fator no ribbon |
| `popUntil(isFirst)` com o shell | Revisão explícita na Sprint 19 e testes de bloqueio/retorno |
| Canvas infinito com muitos traços | Simplificação de pontos, culling, `RepaintBoundary`, teste com milhares de traços |
| `.folha` crescendo com imagens | Redimensionar ao inserir; ZIP com compressão para o manifest |
| Corrida entre salvar rascunho e descartar conversa vazia | Aguardar `saveDraft` antes do descarte; varredura na abertura |
| Plugin de área de transferência | Aprovação prévia; fallback sem colar imagem |

---

## 8. Backlog (fora deste ciclo)

- Inverter eixo (descartado por ora).
- Ordem manual de conversas por arrasto.
- Renderização Markdown das listas.
- Backup de todas as conversas; restauração de biometria; encaminhar subárvore de envelope.
- Observação: `Conversations.rascunho` é gravado **em claro** mesmo em conversa protegida (comportamento atual). Avaliar cifrar o rascunho em uma sprint futura.

---

## 9. Pendências em aberto

1. **Aprovar o plugin de área de transferência** para colar imagem (decide o escopo da Sprint 24).
2. Confirmar as **premissas** da seção 1 (descarte só para título automático; ocultar nome global + por conversa).
3. Confirmar o texto do título padrão ("Sem título") e do aviso.
