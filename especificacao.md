# Especificação da Aplicação — Envelo Notes

**Versão:** 7.0
**Plataforma:** Mobile (Flutter)

> **Nota de versão (5.0 → 5.1) — decisões confirmadas:** (1) cada Mensagem
> possui **no máximo uma Tag** (não múltiplas); (2) a criptografia protege
> apenas o **acesso à Nota** (tela de bloqueio/desbloqueio), sem
> distinção de cifragem por tipo de conteúdo; (3) a busca é **restrita ao
> interior de uma Nota** — a única busca que atravessa Notas é por
> **nome/título da Nota**, na tela inicial; (4) todo o conteúdo herdado
> da v4.0 é **confirmado como requisito definitivo**. As seções abaixo já
> refletem essas decisões.
>
> **Nota de versão (5.1 → 5.2) — Sprint 7 entregue:** (1) anexação de
> arquivos passa a aceitar **vários arquivos por ação** (galeria e seletor
> de arquivos; câmera e gravador continuam unitários) — RF02.3 alterado;
> (2) **seleção múltipla de mensagens na própria Nota** com ações em
> lote — RF09 novo; (3) **importação em lote** — RF10 novo; (4) **encaminhar
> para outra Nota** e **compartilhar para outros aplicativos** — RF11
> novo; (5) **receber compartilhamento** de outros apps via share sheet do
> Android — RF12 novo; (6) RF08 acrescenta que **encaminhar/compartilhar a
> partir de nota protegida expõe o conteúdo em claro no destino**
> (com aviso prévio); (7) RNF01 acrescenta que **o app de release não declara
> INTERNET**. O modelo de dados **não muda**: schema continua v4; nenhuma
> coluna/tabela nova. Foram acrescentados invariantes 15–28 (ver seção
> "Modelo de dados"). Toda a infraestrutura de segurança da v5.1 é mantida
> (cifra por Nota, PBKDF2 em isolate, cache LRU de plaintext, re-bloqueio
> em background). É introduzido o **AppLockShield** — um escudo com janela de
> graça que impede o re-bloqueio automático de disparar no meio de um picker
> de mídia ou de uma share sheet, mantendo o re-bloqueio normal quando o app
> fica em segundo plano "parado".


> **Nota de versão (5.2 → 5.3) — Sprint 8 entregue:** a proteção por senha
> de uma Nota (RF08) ganha uma **segunda porta**: biometria do
> aparelho. A Nota passa a poder ser protegida por senha **e/ou**
> biometria, bastando **uma** correta para liberar o acesso. Ativar a
> biometria exige a senha (a chave derivada é guardada em
> `flutter_secure_storage`, protegida pelo Keystore). A senha continua
> funcionando em qualquer cenário. **Nenhuma alteração de schema**
> (continua v4); a chave enrolada é guardada fora do banco. Foram
> acrescentados os invariantes 29–31 (ver "Modelo de dados"). O app de
> release continua **sem** `INTERNET` (RNF01 / invariante 27), agora com
> `USE_BIOMETRIC` no manifest.


> **Nota de versão (5.3 → 5.4) — Visualizador interno de anexos:** tocar
> em um anexo agora o **abre dentro do aplicativo** (RF13), em vez de
> delegar a um app externo. Suporta imagem (incluindo GIF animado), SVG,
> vídeo, áudio, PDF, Markdown renderizado, CSV/TSV em tabela, texto puro e
> arquivos de código com destaque de sintaxe (somente leitura). Há **swipe
> entre mídias** da nota. PPT/PPTX/ODP e formatos sem suporte interno
> (HEIC, TIFF etc.) caem em "Abrir em outro app". **Nenhuma alteração de
> schema** (continua v4) e nenhuma permissão nova; `INTERNET` continua
> ausente no release. Foram acrescentados os invariantes 32–37.


> **Nota de versão (5.4 → 5.5) — "Abrir com" e recebimento nativo:** o
> Arquivo passa a aparecer na lista **"Abrir com"** do Android para
> qualquer arquivo (RF14): o conteúdo é aberto direto no visualizador
> interno, **sem salvar**, com opção de salvar em uma Nota. O
> **recebimento de compartilhamento** (RF12) deixa de usar o plugin
> `receive_sharing_intent` e passa a ser feito pelo `MainActivity`, que
> copia cada `content://` via `ContentResolver`. Isso corrige o erro de
> permissão em arquivos do WhatsApp e arquivos de código/Markdown que
> chegavam como texto. Compartilhamentos que chegam enquanto outro está em
> andamento entram numa **fila**. Uma legenda que seja só o nome do arquivo
> é descartada. **Nenhuma alteração de schema** (continua v4) e nenhuma
> permissão nova; `INTERNET` continua ausente no release. Foram
> acrescentados os invariantes 38–43 e alterado o 32.

> **Nota de versão (5.5 → 6.0) — Sprints 11–16 entregues:** RF15 a RF18
> cobrem edição de arquivos de texto, backup/restauração, envelopes e
> calendário com lembretes locais. O schema evoluiu de v4 para v6: v5
> adiciona `Messages.envelopeId`; v6 cria `CalendarMarks` e
> `MarkReminders`. Notas podem conter envelopes aninhados e marcações
> recorrentes. Backups de nota estão no formato 3; incluem marcações e
> lembretes vinculados, mas não marcações avulsas nem o vínculo biométrico
> do aparelho. Foram acrescentados os invariantes 44–61.

> **Nota de versão (6.0 → 7.0) — Sprints 18–26 entregues:** RF20 a RF28
> cobrem a barra inferior de navegação (Calendário · Notas · Eu) e a tela
> de Configurações (RF21, RF22), a lista de notas com fixar, ordenação,
> lista/grade/detalhes e prévia, e a nota sem título (RF23, RF24), os
> modos de visualização Padrão/Caderno e ocultar nome de mídia (RF25), o
> pop-up universal de mensagem no calendário (RF26), a Folha — desenho,
> texto e imagens num arquivo `.folha` (RF27) — e os estilos de tema com
> as cores CARVOAK e a roda de cores (RF28). O schema evolui de v6 para
> v7: `Conversations` ganha `fixadaEm`, `modoVisualizacao`,
> `ocultarNomesMidia` e `tituloAutomatico`. `MessageType` ganha `folha`
> (índice 6). Backups de nota passam ao formato 4 (modo de
> visualização e ocultar nome de mídia, opcionais; restauração aceita
> v1–v3; `fixadaEm` não entra no backup). A edição de mensagem de texto
> passa a ser **inline, no próprio balão/linha**, e a tela cheia de
> edição (`MessageEditorScreen`) foi removida. Foram acrescentados os
> invariantes 62–77. Não entregues: colar imagem da área de transferência
> na Folha (depende de aprovar o plugin `super_clipboard`) e exportação
> de Folha em PDF (a Folha é compartilhada como PNG).
---

## Visão geral

Aplicativo mobile para arquivar texto e mídia de forma organizada, com a
interface de uma nota de chat. O usuário digita texto ou anexa um
arquivo (foto, vídeo, áudio ou documento) e ele aparece na nota como uma
mensagem/bloco de mídia, com data de inclusão ao lado. Cada mensagem ou
arquivo pode receber uma **tag** (etiqueta colorida) por meio de um gesto de
arrastar, usada para agrupar e localizar conteúdo depois. O aplicativo
organiza o conteúdo em **Notas** (equivalente à antiga Página), permite
o CRUD completo de cada componente do sistema (Nota, Mensagem, Tag) e
funciona inteiramente offline.

A partir da v5.2, o app também permite: **selecionar várias mensagens** na
própria nota (ou na tela de resultados de busca) e agir em lote (copiar,
excluir, definir tag, editar data, encaminhar, compartilhar); **importar
múltiplos arquivos de uma vez** (galeria com fotos+vídeos, documentos,
áudio); **encaminhar** mensagens para outra Nota (com opção de manter
data original e/ou levar a tag, e com aviso de rebaixamento de segurança se
a origem for protegida e o destino não); **compartilhar para outros apps**
via share sheet do Android; e **receber compartilhamento** de outros apps,
escolhendo a Nota de destino.

Nas versões 6.0, o usuário também pode editar arquivos de texto compatíveis,
criar e restaurar backups ZIP de notas, organizar mensagens em envelopes
aninhados e marcar mensagens ou datas no calendário com recorrência e
lembretes locais. O aplicativo continua funcionando offline.

Na versão 7.0, o usuário também pode fixar notas no topo da lista,
ordená-las e vê-las em lista, grade ou detalhes com prévia da última
mensagem; criar notas sem título pelo "+" e nomeá-las tocando no título;
ver a nota como caderno de texto corrido ou esconder o nome de
foto/vídeo/folha; abrir qualquer mensagem num pop-up a partir do calendário;
criar Folhas — páginas de desenho, texto e imagens — dentro da nota; e
escolher o estilo visual do app (Padrão, CARVOAK ou Personalizado, com roda
de cores).

---

## Requisitos funcionais

### RF01 — CRUD de Nota
O usuário pode criar, listar, renomear e excluir uma **Nota** — um
espaço de conteúdo estruturado como uma sequência de **Mensagens** (texto
ou arquivo), exibidas como uma linha do tempo de balões, como em um app de
mensagens.

### RF02 — CRUD de Mensagem
Cada Mensagem pertence a exatamente uma Nota e é de um dos tipos:
`texto`, `imagem`, `vídeo`, `áudio`, `documento`, `envelope` ou `folha`.

**RF02.1 — Rascunho persistente** *(herdado da v4.0)*: o texto ainda em
composição no campo de digitação é salvo automaticamente, em um campo de
rascunho próprio da Nota, para não se perder ao fechar o app ou sair da
tela antes do envio.

**RF02.2 — Envio de mensagem de texto:** ao confirmar o envio, o conteúdo do
rascunho vira **uma única Mensagem** do tipo `texto` (podendo conter várias
linhas internas), que recebe a data do momento do envio; o rascunho é
esvaziado. A data nunca é atribuída durante a digitação — apenas na
confirmação do envio.

**RF02.3 — Anexação de arquivo/mídia** *(alterado em 5.2)*: o usuário
seleciona um tipo de arquivo e o anexo é adicionado à nota como uma nova
Mensagem, recebendo a data do momento da inclusão.

- **Anexos unitários**: câmera (tirar foto / gravar vídeo) e gravador de
  áudio geram **um** anexo por ação.
- **Anexos múltiplos**: o seletor de **galeria** (fotos e vídeos juntos), o
  seletor de **áudio do dispositivo** e o seletor de **documentos** aceitam
  **vários arquivos de uma vez**. Cada arquivo vira uma Mensagem própria
  (ver RF10).
- São armazenados metadados do arquivo: nome original, nome de exibição
  (editável), tipo/MIME, tamanho e caminho local do arquivo físico.

**RF02.4 — Edição de mensagem** *(alterado em 7.0 — edição inline)*: o
conteúdo textual de uma Mensagem de texto já enviada pode ser reescrito
**sem alterar sua data original**, **dentro do próprio balão/linha**
(`InlineTextEditor`): ao editar, o balão vira um campo editável no lugar,
com autofocus e teclado, e ações Salvar/Cancelar ali mesmo. Não há mais
tela cheia de edição de mensagem (`MessageEditorScreen` removida) e a
edição inline **não tem** formatação de lista, desfazer/refazer nem
rascunho automático com diálogo de alterações não salvas — tocar noutra
mensagem enquanto se edita **descarta a edição sem perguntar**. O botão
Salvar só fica ativo quando o texto mudou. Para Mensagens de arquivo, é
possível editar o nome de exibição sem alterar a data; a substituição do
próprio arquivo (nova versão do anexo) também não altera a data — apenas
exclusão seguida de novo envio gera uma data nova (mesma regra de
imutabilidade de data da v4.0, generalizada de Linha para Mensagem).
Desfazer/refazer continua existindo no **compositor** (campo de digitação),
via `UndoHistoryController`, com o histórico limpo ao enviar e ao carregar
o rascunho.

**RF02.5 — Exclusão de mensagem:** remove o registro da Mensagem e, quando
aplicável, o arquivo físico correspondente do armazenamento local.

**RF02.6 — Edição manual de data** *(herdado da v4.0)*: o usuário pode
sobrescrever manualmente a data de qualquer Mensagem, a qualquer momento,
independente do fluxo automático.

### RF03 — Datação automática por Mensagem
Cada Mensagem recebe uma **data de criação automática** (apenas o dia, sem
horário), atribuída no momento em que é enviada/anexada. Regras:
- Editar o conteúdo (texto ou metadado de arquivo) de uma Mensagem já
  enviada não altera sua data.
- A data só muda quando a Mensagem é excluída e uma nova é enviada em seu
  lugar, ou quando a data é sobrescrita manualmente (RF02.6) ou, no
  encaminhamento, quando o usuário opta por **não** manter a data original
  (RF11).
- Cada Mensagem é uma entidade própria com `id` estável desde o envio.

### RF04 — Sistema de Tags (etiquetas)
Ao arrastar uma Mensagem (texto ou arquivo) para o lado, o usuário aciona a
ação de **definir a tag** dessa mensagem.

- Uma **Tag** é composta por uma cor e um texto/rótulo curto, exibida como
  uma seta colorida junto à mensagem marcada.
- Serve exclusivamente para **identificação e busca** — não altera o
  conteúdo da mensagem.
- **Cada Mensagem possui no máximo uma Tag por vez.** Arrastar novamente uma
  mensagem que já tem tag **substitui** a tag anterior pela nova selecionada
  (ou remove a tag, caso o usuário escolha "sem tag").
- CRUD completo de Tag: criar, renomear, alterar cor e excluir (excluir uma
  Tag remove a tag das mensagens que a usavam, mas não as mensagens em si).
  **Novo em 7.0:** a cor pode ser escolhida numa **roda de cores**
  (`ColorWheel`, construída só com Flutter, sem dependência nova), que
  grava a cor como hex `#RRGGBB` em maiúsculas, o mesmo formato de
  `Tags.cor`.
- **Escopo por Nota:** cada Tag pertence a **uma Nota** e só é
  visível e selecionável para as Mensagens dessa Nota. O nome é único
  dentro da Nota (normalizado em maiúsculas); o mesmo nome pode existir
  em Notas diferentes como Tags independentes. Excluir uma Nota
  exclui suas Tags.
- **Aplicação em lote (v5.2)**: o usuário pode definir (ou remover) a tag de
  várias Mensagens selecionadas de uma vez, via RF09.

### RF05 — Busca e filtragem dentro da Nota
Dentro de uma Nota aberta, o usuário pode localizar Mensagens por:
- **Texto**: palavra ou frase no conteúdo da mensagem de texto, ou no nome
  do arquivo (original ou de exibição).
- **Data**: data exata ou intervalo de datas.
- **Tipo de arquivo**: texto, imagem, vídeo, áudio ou documento.
- **Tag**: mensagens associadas à etiqueta selecionada.

Os filtros são combináveis (ex.: "arquivos do tipo imagem, com a tag
'Recibos', entre duas datas"). **Este é o único nível em que a busca por
conteúdo (texto/data/tipo/tag) existe** — não há busca de conteúdo que
atravesse várias Notas.

Na tela de resultados (4.5/4.6), o usuário pode **selecionar múltiplas
mensagens** e agir em lote (definir tag, editar data, excluir) — já
existente desde a Sprint 4. A v5.2 acrescenta a **mesma capacidade em lote
dentro da `ChatScreen`** (ver RF09).

### RF06 — Tela inicial e busca de Nota
Ao abrir o aplicativo, a primeira tela exibe a lista de todas as Notas
existentes, cada uma identificada por título.

**RF06.1 — Busca por nome da Nota:** nesta tela, o usuário pode buscar
Notas pelo título. Essa é a **única forma de busca que atravessa
Notas** — ela filtra apenas quais Notas aparecem na lista, e não dá
acesso a conteúdo (mensagens/arquivos) de dentro delas sem antes abri-las.

**RF06.2 — Prévia, fixar, ordenação e modos de exibição** *(novo em 7.0,
ver RF23)*: a lista mostra a prévia da última mensagem de cada Nota
(nota protegida mostra "Conteúdo protegido" e nunca decifra para montar
a prévia), permite fixar notas no topo, ordenar por atividade, título
ou criação, e exibir a lista como lista, grade ou detalhes. Isso fecha a
pendência de prévia da v6.0.

**RF06.3 — Menu `⋮` em dois níveis** *(novo em 7.0)*: o menu da tela
inicial é um bottom sheet com dois níveis — o primeiro só tem **Ordenar**
e **Exibir**; tocar numa delas mostra as opções daquele grupo, cada uma
com seu ícone e um check na opção atual. Voltar no segundo nível retorna
ao primeiro.

### RF07 — Armazenamento interno
O conteúdo é armazenado em um **banco de dados local próprio** (metadados de
Nota, Mensagem, Tag, associações e rascunho), enquanto os **arquivos
binários** (fotos, vídeos, áudios, documentos) ficam no sistema de arquivos
do dispositivo, referenciados por caminho/URI no banco — evitando duplicar
bytes de mídia dentro do banco de dados.

Temporários de compartilhamento (saída) ficam em `share_tmp/` (subpasta do
diretório de documentos) e são **apagados ao fim de cada fluxo** e **varridos
na abertura do app** (invariante 19).

### RF08 — Criptografia de acesso à Nota *(herdado da v4.0; alterado em 5.2)*
O usuário pode ativar uma senha para uma Nota. A criptografia protege
**apenas o acesso a essa Nota como um todo** — funciona como uma tela
de bloqueio/desbloqueio: sem a senha correta, nem as Mensagens de texto nem
os arquivos anexados daquela Nota ficam visíveis ou acessíveis, na
lista de Notas ou dentro dela. Não há distinção de cifragem por tipo de
conteúdo (texto vs. mídia) — a senha é um portão único para a Nota
inteira, e não um mecanismo de cifragem seletiva por Mensagem.

**Novo em 5.2 — Exportação de conteúdo protegido:** encaminhar mensagens de
uma Nota protegida para uma Nota **não protegida**, ou compartilhar
mensagens de uma Nota protegida para **outro aplicativo** (RF11),
expõe os textos e nomes de arquivo em claro fora do controle de cifra do
Arquivo. O app **avisa explicitamente o usuário** antes de prosseguir
(rebaixamento de segurança). As mídias continuam em claro no filesystem
(D7); o aviso cobre o rebaixamento de metadados que estavam cifrados.
**Novo em 5.3 — Biometria:** além da senha, a Nota pode ser liberada
pela biometria do aparelho. Ativar a biometria exige a senha na sessão
(prova de posse) e grava a chave derivada em armazenamento seguro do
sistema, protegido pelo Keystore. A biometria **não substitui** a senha:
é uma porta **adicional**. Abrir a Nota protegida com biometria ativa
dispara o sensor nativo **automaticamente** (sem tela intermediária de
escolha); o usuário pode optar por "Usar senha" a qualquer momento.
Desativar a biometria só remove o cofre paralelo; não toca em
`senhaHash`/`salt`/`protegidoPorSenha`. Remover a senha remove **também**
o enrolamento biométrico (a chave perde sentido).

### RF09 (novo em 5.2) — Seleção de mensagens
O usuário pode entrar em **modo de seleção** dentro de uma Nota:

- **Entrada pelo gesto**: pressionar e segurar uma mensagem (long-press
  **sem arrastar**) entra em seleção com aquela mensagem marcada. Se o
  usuário **arrastar** durante o long-press (>12 px), a ação continua sendo
  **reordenar** (não é seleção) — os dois gestos convivem.
- **Em seleção**: toque numa mensagem alterna a marcação; desmarcar a
  última mensagem selecionada sai do modo.
- **Ações disponíveis** ficam no **botão `⋮` do AppBar da Nota**, que
  muda de ícone (`more_vert` → `checklist`, com pulso visual) e de menu
  durante a seleção:
  - **Copiar** — copia o **texto** das mensagens de texto selecionadas para
    a área de transferência, em ordem de `position`, separadas por linha em
    branco. Mídia é ignorada com aviso.
  - **Compartilhar** — RF11.
  - **Encaminhar** — RF11.
  - **Definir tag** — aplica em lote via `TagRepository` (RF04).
  - **Editar data** — aplica em lote via `setMessageDateMany`.
  - **Excluir** — exclui em lote via `deleteMessagesMany`.
  - **Enviar para envelope…** — entrada única para mover ou copiar: a
    folha de seleção de envelope pergunta **Mover/Copiar** no topo
    (segmentado com ícones, padrão **Mover**). Mover exclui o envelope
    atual e os envelopes selecionados (com as subárvores); Copiar aceita
    qualquer envelope, inclusive o atual. Não há mais os itens separados
    "Adicionar como cópia…" nem "Substituir arquivo" (removidos na v7.0).
  - Com **exatamente 1** mensagem selecionada: **Editar texto** (se tipo
    texto), **Renomear arquivo** (se anexo), e para envelope **Editar
    informações**, **Transferir conteúdo…** (sem pergunta Mover/Copiar) e
    **Esvaziar envelope…**.
  - **Selecionar até aqui** — marca o intervalo entre a mensagem "âncora"
    (a primeira que entrou em seleção) e a última marcada na janela visível.
    Se a âncora não está na janela carregada, o app avisa e sugere "Selecionar
    tudo".
  - **Selecionar tudo** — marca **todas** as mensagens reais da Nota,
    inclusive fora da janela paginada.
- **Em seleção**, gestos conflitantes são desativados: swipe (tag/detalhes),
  reordenar, tap em mídia (não abre) e tap em texto (não edita).
- **Sair da seleção**: botão voltar do Android, ação de conteúdo (copiar,
  compartilhar, encaminhar, tag, data, excluir), ou desmarcar tudo. A
  seleção **também é descartada automaticamente** quando a Nota é
  bloqueada (re-bloqueio em background — invariante 17).

### RF10 (novo em 5.2) — Importação em lote
A importação de múltiplos arquivos (RF02.3) gera **uma Mensagem por
arquivo**, todas com a data do momento da inclusão, na **ordem de seleção**
do picker.

- A importação processa em **lotes de 10 arquivos**, com **progresso
  visível** ("N de M") e **botão Cancelar**.
- Cancelar interrompe no próximo lote: os lotes já enviados **permanecem**;
  o restante é descartado com aviso.
- Falha em um lote: os lotes anteriores **permanecem**; o lote com falha
  não entra (atomicidade interna do `appendMessages`); o restante não é
  tentado, com aviso.

### RF11 (novo em 5.2) — Encaminhar e compartilhar
**11a — Encaminhar para outra Nota do próprio app:**
- O usuário escolhe o destino numa tela de seleção com busca por título
  (mesmo padrão da Home); a Nota de origem aparece desabilitada; pode
  criar uma Nota nova na hora.
- Se o destino for protegido e ainda não desbloqueado, o app pede a senha
  antes de prosseguir.
- Opções por encaminhamento:
  - **Manter data original** (desligado por padrão → data de hoje).
  - **Levar tag** (desligado por padrão; recria a tag no destino por nome
    normalizado + cor).
- Cada mensagem encaminhada recebe **novo `id`** e **novo arquivo físico**
  no destino — excluir a Nota de origem depois **não afeta** as cópias
  encaminhadas (invariante 15).
- Mensagens cujo arquivo físico esteja ausente são **puladas** e contadas
  separadamente ("N ignoradas: arquivo indisponível"). O restante é
  encaminhado.
- Ao final, o app mostra um resumo e oferece **"Abrir"** para a Nota de
  destino.

**11b — Compartilhar para outros aplicativos:**
- O usuário compartilha as mensagens selecionadas via **share sheet do
  Android** (WhatsApp, Telegram, Instagram etc.). Os arquivos vão com o
  **nome de exibição** (não o `<uuid>.ext` do disco). Os textos das
  mensagens de texto são concatenados em ordem de `position` e enviados no
  parâmetro de texto do share sheet.
- Aviso de rebaixamento de segurança quando a origem é protegida (ver
  RF08).
- Nada fica para trás: os temporários de saída são apagados no fim do fluxo
  e varridos na abertura do app (invariante 19).
- Nenhuma conexão de rede é aberta pelo app: o share é uma comunicação
  entre apps no mesmo aparelho, via `Intent` do Android.

### RF12 (novo em 5.2) — Receber compartilhamento
O Arquivo aparece na **share sheet do Android** de outros apps
(`ACTION_SEND` e `ACTION_SEND_MULTIPLE`, cobrindo texto, imagem, vídeo,
áudio, documentos e `*/*`).

- O recebimento é feito pelo **`MainActivity`** (canal `arquivo/share_in`),
  que copia cada arquivo de `EXTRA_STREAM`/`clipData` para
  `cache/share_in/<uuid>/<nome>` via `ContentResolver`, em segundo plano.
  O tipo do anexo é inferido pela **extensão do arquivo copiado**, não pelo
  MIME declarado pelo app de origem.
- Ao receber um payload:
  - Texto (se houver) vira uma **mensagem de texto primeiro**; os arquivos
    viram anexos **depois**. **Exceção:** se houver arquivos e o texto for
    apenas o nome de um deles (legenda automática, como no WhatsApp), o
    texto é descartado. Qualquer outro texto é mantido.
  - O app pede a **Nota de destino** (mesmo picker do RF11a, com busca
    e "Nova nota"). Se o destino for protegido e não desbloqueado, pede
    a senha.
  - As mensagens entram pela mesma primitiva de inserção em lote
    (`appendMessages`), com progresso e cancelamento análogos ao RF10.
  - Ao final, o app **abre a Nota de destino**.
- **Morte do processo** com payload pendente: aceita-se a perda; o usuário
  refaz o compartilhamento.
- Nenhuma permissão nova de runtime é exigida. O app de release **não**
  declara `INTERNET` (RNF01).
- **Fila:** um compartilhamento que chega enquanto outro está sendo tratado
  é enfileirado e processado em seguida (nunca descartado). A `ChatScreen`
  de destino é aberta **sem** segurar o gate, então um novo compartilhamento
  é aceito mesmo com a nota anterior ainda aberta.
- **Segundo plano com o seletor aberto:** o payload **não** é mais
  descartado (revisão da regra anterior). As cópias ficam no cache privado
  do app e são apagadas ao fim do fluxo (salvar ou cancelar) e varridas na
  abertura.

### RF13 (novo em 5.4) — Visualização interna de anexos
Tocar em um anexo (balão de mídia/arquivo ou botão "Abrir arquivo" dos
detalhes) abre o **visualizador interno**:

- **Imagem**: zoom por pinça, pan e duplo toque; GIF e WebP animados rodam
  sozinhos.
- **SVG**: mesmo comportamento de zoom; também é exibido no balão do chat.
- **Vídeo e áudio**: play/pause, barra de progresso, ±10 s. Começam a
  tocar ao abrir. A reprodução **pausa** quando o app vai para segundo
  plano.
- **Swipe entre mídias**: imagem, SVG, vídeo e áudio formam uma "playlist"
  com todas as mídias da nota, em ordem de `position`; o título mostra
  "N de M". O swipe é desativado enquanto a imagem está ampliada. PDF,
  texto, código, Markdown e CSV abrem sozinhos (têm rolagem própria).
- **PDF**: páginas roláveis, com zoom.
- **Markdown** (`.md`, `.markdown`): renderizado, com alternância para
  texto bruto. Links não abrem (sem `INTERNET`): tocar mostra o endereço.
  Imagens aparecem como marcador de texto.
- **CSV/TSV**: tabela com cabeçalho fixo, números de linha, colunas
  alinhadas e rolagem nos dois eixos. Delimitador automático (`,` `;` tab)
  com opção de forçar; `.tsv` usa tab. Primeira linha como cabeçalho
  (alternável). Toque numa célula longa mostra o conteúdo completo.
  Alternância para texto bruto. Máximo de 200 colunas exibidas.
- **Texto puro** (`.txt`, `.tex`, `.log`, `.rtf`): fonte monoespaçada,
  texto selecionável.
- **Código** (`.c`, `.cpp`, `.java`, `.py` e afins): somente leitura, com
  números de linha e **destaque de sintaxe** (tema claro/escuro conforme o
  aparelho). Acima de 150 KB, exibido sem destaque, com aviso.
- Texto/código/Markdown/CSV acima de **1 MB**: mostra só o início, com
  aviso. Arquivo que parece binário (byte nulo no início): fallback.
- **Fallback "Abrir em outro app"** para PPT/PPTX/PPS/ODP, HEIC/HEIF, TIFF,
  codecs não suportados e demais formatos. Roda dentro do `AppLockShield`.
- O tipo de visualizador é decidido pela **extensão do arquivo físico**
  (`arquivoPath`), não pelo nome de exibição (editável) nem pelo MIME
  (cifrado em nota protegida).


### RF14 (novo em 5.5) — "Abrir com"
O Arquivo declara filtros `ACTION_VIEW` (`content://` e `file://`, com
`*/*`; e `content://` sem tipo), aparecendo como opção de visualização em
outros apps (gerenciador de arquivos, e-mail, mensageiros).

- O `MainActivity` copia o conteúdo para `cache/open_with/<uuid>/<nome>`
  em segundo plano e entrega o caminho ao Dart (canal `arquivo/open_with`).
  Se o app de origem não informar extensão, ela é deduzida do MIME.
- O arquivo abre no **visualizador interno** (`ExternalViewerScreen`),
  reaproveitando os mesmos viewers do RF13, **sem ser gravado**. Não há
  swipe entre mídias (não pertence a nenhuma Nota).
- Ações: **Salvar em uma Nota** (escolhe o destino com
  `DestinationPickerScreen`, grava via `appendMessages` e abre a Nota)
  e **Abrir em outro app**.
- A cópia temporária é apagada ao fechar o visualizador e varrida na
  abertura do app.
- Funciona com o app frio e aberto (`onNewIntent`).

### RF15 (novo em 6.0) — Edição de arquivos de texto
O usuário pode editar anexos textuais compatíveis dentro do aplicativo,
separadamente do visualizador, com desfazer/refazer e confirmação ao sair
com alterações não salvas. Markdown oferece alternância entre edição e
visualização; arquivos de código são editados em texto monoespaçado.

- A edição preserva BOM UTF-8, CRLF/LF e a quebra de linha final.
- Arquivos acima de 1 MB, com UTF-8 inválido ou identificados como binários
  não são editados; o usuário recebe um aviso e pode abrir o arquivo em outro
  aplicativo.
- Rascunhos são salvos automaticamente e recuperáveis; bloquear uma nota
  protegida salva o rascunho e fecha o editor sem alterar o arquivo original.
- Salvar substitui atomicamente os bytes do anexo e atualiza seu tamanho,
  sem alterar data, posição, tag ou atividade da nota.
- Edição de RTF, CSV/TSV, PDF e mídia não faz parte deste requisito.

### RF16 (novo em 6.0) — Backup e restauração de notas
O usuário pode exportar uma nota para ZIP e restaurá-la como uma nova
nota. O backup preserva mensagens, anexos, tags, envelopes e marcações
ligadas, com ids remapeados na restauração.

- Notas protegidas precisam ser desbloqueadas para exportação. Os campos
  cifrados são preservados como estão no banco; a mídia incluída no ZIP fica
  em claro e isso é avisado antes da exportação. A biometria do aparelho não
  é restaurada.
- O formato 3 registra o schema de origem, marcações e lembretes vinculados.
  Marcações avulsas não pertencem ao backup de uma nota.
- A restauração valida formato e schema, rejeita entradas inseguras (zip-slip)
  e backups de schema mais novo, verifica espaço disponível e grava os dados
  atomicamente. Arquivos ausentes são restaurados como indisponíveis.
- Exportação/restauração mostram progresso e permitem cancelar quando
  aplicável; temporários são removidos ao final e limpos na inicialização.

### RF17 (novo em 6.0) — Envelopes
O usuário pode organizar mensagens e anexos dentro de envelopes aninhados,
navegar pela árvore, pesquisar na nota inteira e mover itens entre
contêineres.

- Envelopes são mensagens do tipo `envelope`; `envelopeId` identifica o
  envelope pai. Envelopes não são anexos e não podem conter a si mesmos ou
  seus descendentes.
- Mover, retirar, transferir, esvaziar, copiar/duplicar e excluir seguem as
  opções de origem e posição da Sprint 14. Exclusões removem a subárvore e
  seus arquivos físicos.
- Na seleção, mover/copiar é a entrada única **"Enviar para envelope…"**,
  com a pergunta Mover/Copiar dentro da folha (padrão Mover; ver RF09).
  **"Transferir conteúdo…"** (1 envelope selecionado) não faz essa pergunta.
- Backup e restauração preservam a árvore e remapeiam os vínculos.
- Encaminhar ou compartilhar uma subárvore de envelope ainda não é suportado.

### RF18 (novo em 6.0) — Calendário e lembretes
O usuário pode criar marcações avulsas ou vinculadas a mensagens, escolher
data/hora e navegar do calendário até a mensagem original. Marcações podem
ser diárias, semanais, mensais ou anuais, com término e exceções.

- A lista e os detalhes usam a prévia da mensagem ou o nome do arquivo. O
  conteúdo de notas protegidas só aparece após desbloqueio.
- Lembretes são locais; marcações sem horário usam o horário padrão
  configurável. O aplicativo solicita as permissões necessárias e usa
  agendamento inexato quando alarmes exatos não estão disponíveis.
- Notificações de notas protegidas são genéricas e privadas. Alterações
  e exclusões de marcações atualizam ou cancelam os lembretes.
- Backup de nota inclui as marcações e lembretes vinculados.

### RF19 — Criação de documentos na nota
Na folha de anexos, o usuário pode criar um documento sem sair da nota,
informando nome, extensão livre e conteúdo inicial opcional.

- O documento é criado como arquivo de texto UTF-8 no armazenamento local e
  anexado como uma mensagem do tipo `documento`, inclusive dentro de
  envelopes.
- Documentos criados pelo app podem ser abertos e editados no editor interno,
  mesmo quando usam uma extensão personalizada.
- A extensão define o nome e a forma de visualização reconhecida pelo app; a
  criação não converte texto em formatos binários (por exemplo, PDF ou
  imagem).

### RF20 (Sprint 18, substituído em 7.0) — Editor de mensagem e contagem de seleção
A Sprint 18 entregou um editor de mensagem de texto em **tela cheia**
(`MessageEditorScreen`), com desfazer/refazer (`UndoHistoryController`),
formatação de **listas em texto puro** (`- `, `• `, `1. `, em
`lib/utils/text_lists.dart`, com continuação automática ao pressionar Enter
e ação "Renumerar") e rascunho automático com confirmação ao sair com
alterações não salvas, além de uma AppBar própria no modo seleção com **X**
e **"N selecionada(s)"**.

Na v7.0 esse editor foi **substituído pela edição inline no balão/linha**
(ver RF02.4): a tela cheia foi removida e, com ela, a formatação de lista,
o desfazer/refazer e o rascunho automático do editor. `text_lists.dart`
permanece no código e nos testes, mas **nenhuma tela o usa**. O
desfazer/refazer do **compositor** (campo de digitação) continua existindo.
A contagem de seleção ("N selecionada(s)") continua na AppBar de seleção.

Em nota protegida, o editor antigo não gravava rascunho em disco
(`EditDraftStore` guarda texto puro) e, ao bloquear em segundo plano,
fechava sem gravar; a edição inline atual também não persiste rascunho —
sair da edição descarta o texto digitado.

### RF21 (novo em 7.0) — Barra inferior de navegação
A navegação principal é um `MainShell` com `NavigationBar` de três abas —
**Calendário · Notas · Eu** — com **Notas como aba inicial** e
`IndexedStack` (a aba preservada ao trocar). A barra aparece **só nas
telas raiz** das abas; as demais telas são empilhadas com `Navigator.push`
por cima do shell e a cobrem. `CalendarScreen` vira aba (sem botão voltar);
o ícone do calendário sai da AppBar da Home e **Restaurar backup** continua
na AppBar de Notas. `popUntil((r) => r.isFirst)` passa a voltar ao shell
(aba atual preservada). O bloqueio em segundo plano não expõe conteúdo de
nota protegida na aba Calendário.

### RF22 (novo em 7.0) — Configurações (tela Eu)
A aba **Eu** é a tela de Configurações (`SettingsScreen`), com
`SettingsRepository` + `settingsProvider` em `shared_preferences`:

- **Tema:** claro · escuro · sistema; **paleta** (seed de cor, 5 paletas
  fixas); **preto AMOLED** (surface preta, só no escuro);
- **Estilo:** Padrão · CARVOAK · Personalizado (ver RF28);
- **Tamanho da fonte:** controle deslizante (0,85×–1,5×), aplicado via
  `textScaler` no `MaterialApp.builder`;
- **Visualização padrão das notas:** Padrão (default) ou Caderno;
- **Ocultar nome de foto, vídeo e folha** (global);
- acesso a **Lembretes do calendário** (tela existente).

As preferências são locais; nenhuma abre conexão de rede (invariante 69).

### RF23 (novo em 7.0) — Lista de notas: fixar, ordenação, lista/grade/detalhes, prévia
- **Fixar:** "Fixar/Desafixar" no menu da nota (e no menu de contexto);
  fixadas sempre no topo, **em qualquer ordenação**, com ícone de pin;
  entre si, as fixadas ordenam pela data de fixação (mais recente primeiro).
  Fixar, ordenar e trocar o modo de exibição **não alteram** dados de
  nota nem `atualizadoEm` (invariante 62).
- **Ordenar:** atividade (padrão), título A–Z, criação. Preferência global
  (`ConversationSort`, em `AppSettings`). Ordem manual por arrasto fica no
  backlog.
- **Modos:** lista, grade e detalhes (preferência global,
  `ConversationListMode`).
  - Detalhes: prévia da última mensagem, quantidade de mensagens, ícones
    de pin/cadeado.
  - Nota protegida mostra **"Conteúdo protegido"** e **nunca decifra**
    para montar a prévia (invariante 63).
  - Consulta única de resumo (contagem + última mensagem do nível raiz),
    em stream, sem N+1.
- **Prévia:** a última mensagem do nível raiz (fora de envelopes) aparece
  na lista; para folha, a prévia é "Folha: \<nome\>". A busca por nome de
  nota (RF06.1) continua sendo a única busca que atravessa Notas.

### RF24 (novo em 7.0) — Nota sem título
- "+" cria a nota com título padrão (**"Sem título"**) e
  `tituloAutomatico = true`, e abre o chat direto.
- Ao abrir, um **`MaterialBanner`** informa que a nota está sem título,
  com ação **"Nomear"**. O banner fica visível enquanto o título for
  automático (não tem botão de dispensar); tocar no título da AppBar
  também abre o diálogo de renomear.
  - Dentro de um envelope, o primeiro item do breadcrumb navega para a
    raiz; por isso o menu `⋮` ganha **"Renomear nota"** em qualquer
    nível.
  - Ao renomear, `tituloAutomatico = false`. Confirmar o diálogo **sem
    mudar o título não limpa a flag** nem toca em `atualizadoEm`.
- **Descarte:** nota com `tituloAutomatico = true`, **0 mensagens e
  rascunho vazio** é excluída (`discardIfEmptyAutoTitled`, chamado pela
  Home após o `await Navigator.push`). O descarte vale **só** para
  notas criadas por "+" que continuam com o título automático; se o
  usuário renomear, a nota nunca é descartada automaticamente.
  "Totalmente vazia" = zero mensagens (em qualquer envelope) **e**
  `rascunho` vazio. Com rascunho, a nota persiste (mesmo sem
  mensagens). Qualquer rascunho, mensagem ou renomeação impede o descarte
  (invariante 64).
  - Corrida evitada: o `ChatScreen` **aguarda `saveDraft` ao sair**
    (`PopScope`) antes de a Home avaliar o descarte.
  - **Varredura na abertura** do app (`discardAllEmptyAutoTitled`, junto
    de `LostCaptureGate`) cobre a morte do processo com uma "Sem título"
    aberta.

### RF25 (novo em 7.0) — Modos de visualização da nota e ocultar nome de mídia
- **Refatoração preparatória:** o item da lista do `ChatScreen` foi
  extraído para widgets próprios (`ChatMessageRow`, `NotebookEntry`), sem
  mudança de comportamento.
- **Modo Caderno:** texto corrido ocupando a tela toda, alinhado à
  esquerda, **sem balão, sem data e sem tag**. Mídia, documento, envelope
  e folha aparecem como linhas compactas alinhadas à esquerda. Seleção,
  mover, reordenar, detalhes, busca/destaque e calendário (pin) continuam
  funcionando. O swipe de tag/detalhes fica **só no modo Padrão**; no
  Caderno, tag e detalhes pelo menu de seleção (`⋮`).
- **Escolha do modo:** `⋮` da nota → "Modo de visualização" (Seguir
  global · Padrão · Caderno). Resolução: nota > global > Padrão.
  O modo é renderização apenas: **não altera** dados de mensagem
  (invariante 66).
- **Ocultar nome de foto, vídeo e folha** (global e por nota; a
  nota pode herdar, forçar ocultar ou forçar mostrar): oculta a
  legenda no balão; a **busca continua achando pelo nome** e os
  **detalhes continuam mostrando o nome**. No Caderno, a linha mostra o
  rótulo genérico ("Foto", "Vídeo", "Folha") + tamanho quando ocultar está
  ativo. A Folha segue o mesmo padrão de foto/vídeo (invariante 73):
  balão com padding de mídia (4 px) e legenda só com o nome.
- Backup **formato 4** (ver "Modelo de dados").

### RF26 (novo em 7.0) — Pop-up universal de mensagem no calendário
O diálogo de detalhes da marcação usa o `MessageContentView` reutilizável
(extraído de `file_viewers.dart`):

- **Texto:** completo e rolável;
- **Imagem/SVG:** com zoom;
- **Vídeo:** miniatura + play que abre o `FileViewerScreen`;
- **Áudio:** player compacto (pausa em segundo plano);
- **Documento:** ícone, nome, tamanho e abrir;
- **Envelope:** nome e contagem de itens;
- **Folha:** miniatura + "Abrir no editor".
- "Ir para a mensagem" continua disponível.

O desbloqueio antes de exibir e a guarda `_protectedDetailsConversationId`
são preservados (invariantes 56–59).

### RF27 (novo em 7.0) — Folha (desenho, texto, imagens, canvas infinito)
A Folha é uma **Mensagem dentro da nota** (`MessageType.folha`,
índice 6), com canvas infinito.

**Modelo**
- Arquivo `.folha` = **ZIP** (pacote `archive`, já presente) com
  `manifest.json` (traços, caixas de texto, imagens) e `images/`
  (arquivos embutidos, copiados — nunca referenciados). Caminho relativo,
  salvo via `MediaStorage`; sobrescrita atômica com `overwrite`.
- Miniatura em `media_thumbs`, reaproveitando `thumbnailFileFor`;
  `overwrite` já invalida a miniatura. A miniatura, a moldura de papel e o
  PNG compartilhado respeitam a **cor de fundo do papel** (abaixo).
- **Cor de fundo do papel**: botão **Fundo** (com amostra da cor atual) na
  linha das cores abre a roda de cores; gravada no `manifest.json` como
  campo opcional `backgroundColor`, **só quando não é branco** — formato
  continua v1, folha antiga sem o campo (ou com campo malformado) abre com
  fundo branco e leitores antigos ignoram o campo. Desfazer/refazer cobre
  a troca de cor.
- Mensagem criada via `appendMessages` (cifra metadados em nota
  protegida; bytes em claro, como no D7).

**Editor (`FolhaEditorScreen`)**
- Canvas infinito com pan e zoom (`InteractiveViewer`); caneta, borracha,
  cor e espessura; **desfazer/refazer** (pilha limitada). Guarda só pontos
  simplificados por traço, `RepaintBoundary` e culling do que está fora da
  área visível.
- **Espessura analógica**: linha **Espessura** com slider contínuo de
  **1 a 24**, círculo de prévia no tamanho e cor atuais e valor numérico.
  A borracha usa o mesmo tamanho: em "Só a parte" o raio é exatamente
  metade da espessura; em "Tudo" vale o mínimo de toque.
- **Locomoção com dois dedos em qualquer ferramenta**: dois dedos
  deslizando movem a vista (pinch dá zoom); o traço em curso é descartado
  quando o segundo dedo pousa e o dedo restante não retoma o traço.
- Com item(ns) selecionado(s), a barra de seleção mostra **OK** (✓), que
  libera a seleção sem apagar nem mover nada. Adicionar texto/imagem troca
  para a ferramenta de seleção já com o item selecionado.
- Em nota protegida não há faixa de aviso no editor; o rascunho
  continua só em memória (invariante 67).
- **Caixas de texto** posicionáveis (mover, redimensionar, editar,
  remover), com tamanho de fonte e cor; **imagens** da galeria (mover,
  redimensionar, girar, remover), com o lado maior reduzido ao inserir
  para não inflar o `.folha`. Seleção de elementos, z-order básico e
  desfazer/refazer cobrindo todas as operações.
- **Borracha com dois modos** (segmented control, só com a borracha
  ativa): **"Só a parte"** (padrão — corta só o pedaço do traço por onde
  a borracha passa, dividindo o traço) e **"Tudo"** (apaga o traço
  inteiro). A borracha só apaga traços de caneta; texto e imagens são
  excluídos via seleção.
- Entrada: **"Criar folha"** na folha de anexos.
- Rascunho recuperável (`FolhaDraftStore`); em nota protegida o
  rascunho fica **só em memória** e se perde com a morte do processo
  (invariante 67). O bloqueio em segundo plano **fecha o editor**.
- **Colar imagem da área de transferência NÃO está implementado**: o
  `Clipboard` do Flutter só trata texto e o plugin `super_clipboard` não
  foi aprovado (ver "Pendências").

**Integração**
- **Balão** com miniatura em moldura de papel (`FolhaPaperFrame`: fundo na
  cor do papel, borda fina, sombra suave, canto superior direito dobrado e
  selo "Folha" com ícone de desenho nos tamanhos grandes), em retrato
  200×240 com o desenho inteiro (contain), para não ser confundido com
  foto. Toque abre o editor (a folha é editável, diferente do visualizador
  somente leitura — invariante 47). No Caderno com mídia em miniatura a
  moldura é grande (200×240) no fluxo do texto; compacta, 36×36; o pop-up
  do calendário também usa a moldura.
- A **miniatura atualiza após edição e salvamento**: `evictFolhaThumbnail`
  + `FileImage.evict` após gravar a miniatura (salvamento no editor e
  `ensureFolhaThumbnail`), o widget re-executa quando
  `arquivoTamanhoBytes` muda e a imagem é chaveada pelo mtime do arquivo
  da miniatura; o balão e o pop-up do calendário recriam a miniatura
  quando o editor retorna salvo (`openFolhaEditor` devolve
  `Future<bool?>`) (invariante 72).
- `file_kind`, detalhes (tipo "Folha", tamanho), busca (por nome),
  `MessageContentView` com miniatura. Envelopes, mover, copiar, duplicar
  e excluir funcionam para folha.
- **Encaminhar** gera cópia física independente (invariante 15);
  **compartilhar** exporta **PNG** da área com conteúdo, com teto de
  2048 px (`folhaExportMaxDimension`); se a exportação falhar, compartilha
  o próprio `.folha`. **Não há exportação em PDF** (ver "Pendências").
- **Backup/restauração:** o `.folha` viaja como mídia; restaurar e validar.
- **Nota protegida:** bloqueio em segundo plano fecha o editor
  (rascunho só em memória), `shield.run` em exportação.

### RF28 (novo em 7.0) — Estilos de tema, cores CARVOAK e roda de cores
- **Estilos** (`AppStyle {padrao, carvoak, personalizado}`, em
  `AppSettings`, com seletor na tela Eu): **Padrão** é o tema atual, sem
  nenhuma mudança visual; **CARVOAK** usa as cores medidas da identidade
  CARVOAK; **Personalizado** usa a cor da roda
  (`AppSettings.customPaletteColor`, ARGB) como seed do tema — sem cor
  definida, cai para o seed das paletas fixas. O estilo padrão inicial é
  **Padrão** (CARVOAK é opt-in). Escolher uma cor personalizada **não**
  muda o estilo automaticamente para Personalizado.
- **Cores CARVOAK exatas** (`AppTheme`, esquemas explícitos, não gerados
  por seed; os demais tons — containers, contornos, variantes — são
  derivados destes quatro valores de cada modo):
  - escuro — Carvão `#272425` (fundo), Creme `#F8F2ED` (texto),
    Âmbar `#F89300`, Brasa `#F56900`;
  - claro — Branco `#FFFFFF` (fundo), Marrom `#432212` (texto/contorno),
    Âmbar `#E99806`, Brasa `#F16400`.
  - Âmbar/Brasa **não foram padronizados** num único código entre os
    modos — cada modo mantém seus valores medidos (decisão em aberto).
- **Temas escuros montados do zero a partir do esquema escuro**
  (`_build(scheme)`): montar por `copyWith` a partir do tema claro
  herdava o `textTheme` claro (texto escuro) e todo texto sem cor
  explícita — seções das Configurações, datas do calendário — sumia no
  fundo escuro (invariante 74). Com AMOLED, o fundo vai para preto; no
  claro o AMOLED não tem efeito.
- **Roda de cores** (`ColorWheel`, só Flutter — `CustomPainter` +
  `HSVColor`, sem dependência nova): disco matiz/saturação + slider de
  brilho, amostra e hex da cor selecionada. Usada na cor personalizada de
  **tag**, na **paleta do tema** (Personalizado) e na **caneta da Folha**.
- **Galeria pelo Android Photo Picker**: `useAndroidPhotoPicker = true` em
  `main.dart` (desligado por padrão no `image_picker`), para a folha de
  galeria ser a mesma ao anexar foto/vídeo e ao inserir imagem na Folha,
  com **seleção múltipla**; `image_picker_android` e
  `image_picker_platform_interface` são dependências diretas no
  `pubspec.yaml` (exige `flutter pub get`).
- **Mídia em miniatura** (`AppSettings.mediaThumbnail`, global, padrão
  **ligado**): ligado, foto/vídeo/folha têm prévia na nota (no Caderno,
  prévia grande no fluxo do texto); desligado, foto/vídeo viram cartão de
  ícone e a folha fica na miniatura pequena (36×36, nunca só ícone).
- **Ocultar nomes de mídia** (`hideMediaNames`, padrão **ligado** em
  instalação nova; valor salvo é mantido): oculta nome de foto, vídeo,
  folha e áudio — no Caderno compacto (miniatura desligada) restam só
  rótulos genéricos (`foto.png`, `video.mp4`, `audio.mp3`,
  `documento.pdf`, `folha.folha`); áudio toca inline com faixa de
  barrinhas desenhada + duração no lugar do nome.
- **Padrões de instalação nova**: tema do sistema, estilo Padrão, paleta 0
  (roxo `#6750A4`), AMOLED desligado, fonte 100%, visualização Padrão,
  mídia em miniatura ligada, ocultar nomes ligado, lista da Home por
  atividade, lembrete padrão às 09:00.
- **Ícone em todo item de escolha/opção** (ícone + opção sempre): menu
  ⋮ da Home em dois níveis, menu da nota, diálogos de
  `RadioListTile`, Configurações, folhas de tag, filtro de busca, editor
  de marcação do calendário e outros. Exceções deliberadas: botões de ação
  de diálogos de confirmação e chips de dia da semana.
---

## Requisitos não funcionais

### RNF01 — Offline-first *(alterado em 5.2)*
O aplicativo funciona totalmente e prioritariamente offline, sem depender de
conexão com internet para nenhuma funcionalidade essencial, incluindo
captura/seleção de mídia e leitura de arquivos já anexados.

**Novo em 5.2 — compartilhamento:** a recepção e o envio de
compartilhamento entre apps no mesmo aparelho ocorrem via `Intent` do
Android; o Arquivo **nunca abre conexão**. O **manifest de release** não
declara `INTERNET` (o template Flutter inclui `INTERNET` em debug/profile
para hot reload — aceitável, mas o release não). Verificar com
`aapt dump permissions` no APK de release.

### RNF02 — Simplicidade e performance de interface
Interface no padrão de um app de mensagens (lista de balões + campo de
composição fixo com atalho para anexar arquivo).

**Novo em 5.2:** o menu `⋮` do AppBar **muda de ícone e de menu durante a
seleção** (de `more_vert` para `checklist`, com uma breve animação de pulso)
para sinalizar a sobrecarga de função, sem adicionar um botão extra por
balão.

### RNF03 — Performance com mídia
Atenção especial ao volume e peso de arquivos de mídia:
- Carregamento assíncrono e lazy de miniaturas (thumbnails) de imagem/vídeo.
- Scroll da nota não deve travar durante carregamento de mídia nem
  durante digitação no campo de composição.
- Arquivos grandes nunca trafegam pelo banco de dados relacional — apenas
  seus metadados e caminho local.

**Novo em 5.2:** operações em lote sobre ids (busca por id,
tag/data/exclusão em lote) consultam o banco em **blocos de 500**, para
respeitar o limite de variáveis do SQLite (invariante 20). A seleção
guarda **ids** (não objetos), e o `ChatScreen` usa **um único** stream de
janela (Sprint 6), então seleções grandes independem da janela carregada.

---

## Modelo de dados

```
Nota (antiga Página)
- id
- titulo
- criado_em
- atualizado_em
- protegido_por_senha (bool)
- senha_hash / salt
- rascunho (texto ainda não enviado, sem data associada)
- fixada_em (nullable — não nulo = fixada; v7)
- modo_visualizacao (nullable — null = seguir global; 0 = Padrão; 1 = Caderno; v7)
- ocultar_nomes_midia (nullable — null = seguir global; 0 = mostrar; 1 = ocultar; v7)
- titulo_automatico (bool, default false — true enquanto o título é o padrão gerado pelo "+"; v7)

Mensagem (antiga Linha, generalizada)
- id
- conversa_id
- envelope_id (nullable — FK para a Mensagem que representa o envelope pai)
- tag_id (nullable — no máximo uma Tag por Mensagem)
- position (posição de envio dentro da nota; ESPARSA — gaps de 1000)
- tipo (enum: texto | imagem | video | audio | documento | envelope | folha — `folha` é o índice 6, adicionado ao final do enum na v7; persistido por índice)
- conteudo_texto (nullable — usado quando tipo = texto)
- arquivo_path (nullable — caminho local RELATIVO do arquivo físico)
- arquivo_nome_original (nullable)
- arquivo_nome_exibicao (nullable, editável)
- arquivo_mime_type (nullable)
- arquivo_tamanho_bytes (nullable)
- data (apenas dia, sem hora — atribuída no momento do envio)
- data_editada_manualmente (bool)

Tag
- id
- conversa_id (FK — a Tag pertence a uma Nota)
- nome
- cor (hex)

CalendarMark
- id
- titulo / descricao (nullable — não persistidos em marcações ligadas a
  notas protegidas)
- data / hora_minutos?
- conversation_id? / message_id? (nulos em marcações avulsas)
- recurrencia_tipo / recurrencia_intervalo / recurrencia_dias
- recurrencia_ate? / recurrencia_count? / excecoes (JSON)
- criado_em

MarkReminder
- id
- mark_id (FK para CalendarMark)
- offset_minutos
```

`Mensagem.tag_id` é uma FK simples (1:N — uma Tag pode estar em várias
Mensagens, mas cada Mensagem aponta para no máximo uma Tag), o que dispensa
tabela associativa.

O conteúdo de uma Nota é reconstruído ordenando as Mensagens por
`position`. Cada Mensagem é criada, editada ou excluída por operação direta
sobre seu `id`. O rascunho continua persistido separadamente, sem afetar as
Mensagens já enviadas.

O schema Drift atual é **v7**. A migração v4→v5 adiciona
`Messages.envelope_id`; a migração v5→v6 cria `CalendarMarks` e
`MarkReminders`; a migração v6→v7 (bloco `if (from < 7)`) adiciona quatro
colunas a `Conversations` (`fixada_em`, `modo_visualizacao`,
`ocultar_nomes_midia`, `titulo_automatico` com default 0). Migrações usam
blocos `if (from < N)` e preservam os dados anteriores; a restauração
continua aceitando backups de formatos anteriores.

**Backup formato 4** (novo em 7.0, Sprint 21): o manifest v4 acrescenta
`modoVisualizacao` e `ocultarNomesMidia` (opcionais) à nota. A
restauração continua aceitando formatos 1–3 (os campos ausentes caem em
`null` = seguir global) e grava `tituloAutomatico = false` na nota
restaurada. `fixadaEm` **não** entra no backup (organização do aparelho).

### Invariantes (v7.0)

Os invariantes 1–46 das versões anteriores continuam válidos. A lista abaixo
consolida os itens 15–77; os itens 47–61 foram acrescentados na versão 6.0
e os itens 62–77 na versão 7.0.

15. Encaminhar gera **novo `id`** e **novo arquivo físico** por mensagem;
    nenhum arquivo é referenciado por mais de uma Mensagem.
16. Ações em lote seguem a ordem de `position`, nunca a ordem de seleção
    (exceção: importação em lote, que segue a ordem de seleção do picker).
17. A seleção é descartada quando a Nota bloqueia.
18. `appendMessages` é atômico por chamada: ou todas as mensagens entram, ou
    nenhuma e nenhum arquivo órfão fica em disco.
19. Nenhum temporário de compartilhamento (saída ou entrada) sobrevive ao
    fluxo: apagado no `finally` e varrido na abertura do app.
20. Operações `*Many` com `IN (...)` processam em **blocos de 500** (limite
    de variáveis do SQLite).
21. O `AppLockShield` (escudo de auto-bloqueio, novo em 5.2) **não
    substitui** o re-bloqueio em background; apenas o **adia** enquanto há
    ação legítima em andamento. Se o app ficar em `paused` com o escudo
    armado além da **janela de graça (2 min)**, o escudo dispara o bloqueio.
22. Pickers de mídia, câmera, gravador e share sheet rodam **dentro do
    escudo**; consumidores do escudo (`LockOnBackground`, `ChatScreen`)
    consultam **`isProtecting`** (não `armed`) antes de bloquear —
    `isProtecting` cobre a corrida "Future retorna antes do `paused`".
23. Toda mensagem (de texto ou anexo) criada por `appendMessages` (seja por
    importação em lote, encaminhamento ou recepção de compartilhamento)
    passa pelo **mesmo caminho de cifragem** de uma mensagem enviada
    individualmente: em Nota protegida, os metadados cifráveis são
    cifrados via `_encodeForStorage`; bytes de mídia continuam em claro
    (D7).
24. O **`⋮` do AppBar** é o ponto único de ações em lote na Nota: em
    seleção, ele sobrepõe o menu normal (Pesquisar/Gerenciar tags). Fora da
    seleção, o menu normal é restaurado.
25. Receber compartilhamento de outro app **não** cria registro
    intermediário: o payload (texto + arquivos) é materializado direto em
    Mensagens do destino. Se o usuário cancelar, nada é gravado.
26. Encaminhar e receber compartilhamento **não abrem conexão de rede**.
    Todos os bytes (entrada e saída) circulam apenas no filesystem local.
27. O **manifest de release** não declara `INTERNET`. Compartilhar com
    outros apps é comunicação entre apps do aparelho via `Intent`.
28. Excluir uma Nota **não afeta** mensagens encaminhadas para outras
    Notas (cópia física independente, invariante 15).

29. Ativar biometria exige a chave na sessão (`unlockedKeyOrNull`);
    nunca guarda a chave sem que o usuário tenha provado a senha nesta
    execução.
30. Senha e biometria são portas **independentes**; remover uma não
    invalida a outra. `unprotectConversation` remove **também** o
    enrolamento biométrico (a chave perde sentido).
31. Desativar biometria = `BiometricUnlock.disable` (só apaga o cofre
    paralelo); não toca em `senhaHash`/`salt`/`protegidoPorSenha` nem
    recifra nada.
32. O visualizador de anexos resolve o arquivo via `MediaStorage.resolve`.
    A única exceção é o `ExternalViewerScreen` (RF14), que usa uma cópia em
    `cache/open_with`; esse arquivo nunca é referenciado pelo banco.
33. O `FileViewerScreen` observa o ciclo de vida: ao `resumed`, se a
    Nota é protegida e não está mais desbloqueada, fecha até a Home
    (`popUntil(isFirst)`).
34. Reprodução de vídeo/áudio **nunca continua em segundo plano**
    (`paused` → `pause()`).
35. O visualizador é somente leitura: não altera mensagem, arquivo, `data`,
    `position` nem `atualizadoEm`. Abrir app externo usa `shield.run`.
36. A "playlist" do swipe contém apenas mensagens de anexo da própria
    Nota, decifradas via `getAttachmentMessages`, em ordem de
    `position`. Se a montagem falhar, abre só a mensagem tocada.
37. O visualizador não abre conexão de rede: links de Markdown não são
    abertos e imagens remotas não são baixadas.
38. `cache/open_with/<uuid>` é apagada ao fechar o `ExternalViewerScreen`
    (apenas se o pai da pasta for `open_with`) e toda a pasta é varrida na
    abertura do app.
39. `cache/share_in/<uuid>` é apagada no `finally` de cada fluxo de
    recebimento (salvar, cancelar ou falhar) e toda a pasta é varrida na
    abertura do app, **antes** de ler o payload inicial.
40. O `ShareReceiverGate` nunca fica preso: o `finally` roda antes de abrir
    a `ChatScreen` (aberta sem `await`). Payloads simultâneos entram numa
    fila e são processados em ordem.
41. O gate **não** apaga o payload por causa de `paused`; a limpeza é só a
    do invariante 39.
42. Uma legenda de compartilhamento só é descartada se, normalizada
    (sem maiúsculas, com ou sem extensão), for igual ao nome de um dos
    arquivos recebidos.
43. `dispose()` de qualquer `State` não usa `ref` (Riverpod 2.x lança
    exceção); dependências necessárias são guardadas no `initState`.
44. `MainActivity` estende `FlutterFragmentActivity`; o `local_auth` depende
    desse tipo de Activity.
45. A cópia de `content://` no `MainActivity` ocorre em thread de fundo.
46. `ExternalViewerScreen` não persiste a mensagem sintética; apenas a ação
    explícita de salvar cria uma mensagem.
47. O visualizador é somente leitura; a edição ocorre em tela separada.
48. Salvar edição de arquivo altera apenas os bytes e `arquivoTamanhoBytes`;
    não altera `data`, `position`, `tagId` ou `atualizadoEm`.
49. Rascunho de edição nunca substitui o arquivo sem ação explícita de salvar.
50. Restauração gera ids novos, é atômica e não deixa arquivos órfãos.
51. Temporários de backup/restauração são apagados ao final e varridos na
    inicialização.
52. Backup e restauração não abrem conexão de rede.
53. Um envelope nunca é descendente de si mesmo.
54. Excluir envelope, mensagem ou nota exclui toda a subárvore e seus
    arquivos físicos.
55. Mover item para envelope não altera `position`, `data`, `tagId` nem
    `atualizadoEm`.
56. Conteúdo de nota protegida nunca é persistido em `CalendarMarks`.
57. Excluir mensagem, envelope ou nota exclui marcações vinculadas na
    mesma transação.
58. Prévia de marcação vinculada a nota protegida só é revelada após
    desbloqueio.
59. Notificação de nota protegida nunca contém título ou prévia sensível.
60. Alterações e exclusões de marcações reagendam ou cancelam lembretes.
61. O APK de release não declara a permissão `INTERNET`.
62. Fixar, ordenar e trocar o modo de exibição da lista **não alteram**
    dados de nota nem `atualizadoEm`.
63. A prévia de nota protegida na lista **nunca decifra** conteúdo.
64. Nota com título automático, sem mensagens e sem rascunho é
    descartada; **qualquer rascunho, mensagem ou renomeação impede o
    descarte**. O descarte vale só para notas criadas por "+" que
    continuam com o título automático.
65. A home bar existe **apenas nas telas raiz** das abas; telas empilhadas
    a cobrem.
66. Modo de visualização e ocultar nome de mídia **não alteram** dados de
    mensagem; só afetam a renderização.
67. Em nota protegida, rascunhos de editores (mensagem e folha)
    **não são gravados em disco** (o rascunho da Folha fica só em memória).
68. O arquivo da folha usa caminho relativo, passa por `MediaStorage` e
    `appendMessages`, e é substituído de forma atômica.
69. Preferências (tema, fonte, ordenação, modos) são locais; nenhuma abre
    conexão de rede.
70. A edição inline descarta o texto digitado ao sair da edição **sem
    perguntar**; não há rascunho automático de edição de mensagem.
71. O banner "Sem título" fica visível enquanto o título for automático
    (não tem botão de dispensar); renomear para o mesmo título não limpa
    a flag nem toca em `atualizadoEm`.
72. A miniatura da folha **atualiza após edição e salvamento**: a
    miniatura é regravada e o cache de imagem é invalidado (`evict`), o
    widget re-executa quando `arquivoTamanhoBytes` muda e o balão/pop-up
    recriam a miniatura quando o editor retorna salvo.
73. A Folha segue o padrão de ocultar nome de foto/vídeo: balão com
    padding de mídia, legenda só com o nome, oculta quando
    `ocultarNomesMidia` está ativo (global ou por nota); a busca
    continua achando pelo nome e os detalhes continuam mostrando o nome.
74. Os temas escuros são montados **do zero a partir do esquema escuro**
    (`_build(scheme)`): nenhum texto padrão herda cor do tema claro.
    Com AMOLED, só o fundo vai para preto; no claro o AMOLED não tem
    efeito.
75. O estilo padrão inicial é **Padrão**; CARVOAK é opt-in. Escolher uma
    cor personalizada na roda não muda o estilo para Personalizado.
76. Compartilhar uma Folha exporta PNG (teto de 2048 px); se a exportação
    falhar, compartilha o próprio `.folha`. Não há exportação em PDF.
77. Colar imagem da área de transferência na Folha **não está
    implementado** (depende do plugin `super_clipboard`, não aprovado);
    o `Clipboard` do Flutter só trata texto.

---

## Metodologia de desenvolvimento

| Sprint | Entrega |
|---|---|
| 0 — Fundação | Migração de schema (Linha → Mensagem), tela inicial de Notas, CRUD de Nota |
| 1 — Chat de texto | Editor estilo mensageria, rascunho persistente, envio de mensagem de texto como unidade única, datação automática, edição de conteúdo sem alterar data, edição manual de data |
| 2 — Anexos de mídia | Seleção/captura de imagem, vídeo, áudio e documento; armazenamento de arquivo no filesystem + metadados no banco; renderização de miniaturas |
| 3 — Tags | Gesto de arrastar (swipe) para definir/substituir a tag da mensagem; CRUD de Tag; exibição da seta colorida na mensagem |
| 4 — Busca e filtros | Busca de Nota por nome (tela inicial); busca por texto, data, tipo de arquivo e tag dentro da Nota, combináveis |
| 5 — Criptografia | Senha de acesso por Nota (bloqueio/desbloqueio da Nota inteira) |
| 6 — Polimento | Performance com mídia pesada, robustez offline, paginação, `position` esparsa, cache de plaintext, re-bloqueio em background (Z1) |
| 7 — Seleção, múltiplas mídias e compartilhamento | Seleção de mensagens na Nota com ações em lote; importação de múltiplas mídias; encaminhar; compartilhar para outros apps; receber compartilhamento; `AppLockShield` |
| 8 — Biometria | Segunda porta de desbloqueio: biometria do aparelho
  como alternativa à senha, com `runUnlockFlow` unificando os fluxos
  (biometria primeiro quando há enrolamento); diálogos devolvem
  `PasswordUnlockResult`, e `runUnlockFlow` retorna `UnlockOutcome`;
  bugfix do `switch` no menu ⋮ da Home que disparava
  `onChangePassword` + `onBiometric` juntos. |
| 9 — Visualizador de anexos | Visualização interna de imagens, mídia, PDF, texto, Markdown, CSV e código, com fallback externo e navegação entre mídias |
| 10 — Integração Android | Recebimento de compartilhamento e "Abrir com" por canais nativos; cópia de `content://` em segundo plano |
| 11 — Edição de arquivos | Editor textual com preservação de encoding/line endings, rascunhos recuperáveis e gravação atômica |
| 12 — Backup e restauração | Backup ZIP por nota, validação segura, progresso e restauração atômica com ids remapeados |
| 13 — Envelopes I | Envelopes aninhados, navegação, filtros por contêiner e exclusão da subárvore |
| 14 — Envelopes II | Mover, retirar, transferir, esvaziar, copiar/duplicar e desfazer operações de envelope |
| 15 — Calendário I | Marcações ligadas a mensagens e marcações avulsas, editor e abertura da mensagem marcada |
| 16 — Calendário II | Recorrência, lembretes locais, permissões Android e notificações protegidas genéricas |
| 17 — Consolidação | Especificação v6.0, mapa e bússola atualizados, revisão Android e validação da suíte |
| 18 — Editor de mensagem e seleção | Editor de texto em tela cheia com desfazer/refazer e listas em texto puro; contagem de seleção na AppBar *(editor substituído pela edição inline na v7.0 — ver RF20)* |
| 19 — Home bar e Configurações | `MainShell` (Calendário · Notas · Eu), tela Eu com tema, paleta, AMOLED, fonte e padrões de visualização |
| 20 — Lista de notas e nota sem título | Schema v7 (4 colunas em `Conversations`); fixar, ordenação, lista/grade/detalhes, prévia; título automático, banner e descarte de vazia |
| 21 — Visualização da nota | Modo Caderno, ocultar nome de foto/vídeo/folha, backup formato 4 |
| 22 — Pop-up universal no calendário | `MessageContentView` reutilizável por tipo de mensagem |
| 23 — Folha I | Modelo `.folha` (ZIP), editor com desenho e canvas infinito |
| 24 — Folha II | Caixas de texto e imagens; colar da área de transferência **não** implementado (plugin não aprovado) |
| 25 — Folha III | Balão com miniatura, encaminhar/compartilhar PNG, backup, nota protegida |
| 26 — Consolidação | Especificação v7.0, mapa e bússola atualizados; suíte completa verde; smoke test de upgrade v6→v7; APK de release sem `INTERNET` |

---

## Stack técnica sugerida

- **State management:** Riverpod *(mantido)*
- **Banco de dados local:** SQLite via `drift` *(mantido)*
- **Armazenamento de arquivos:** sistema de arquivos local via
  `path_provider`, referenciado por caminho no banco; temporários de
  compartilhamento em `share_tmp/` (novo em 5.2)
- **Seleção/captura de mídia:** `image_picker` (foto/vídeo/câmera; múltipla
  seleção na galeria a partir de 5.2), `file_picker` (documentos e áudio,
  múltiplos a partir de 5.2), `record`/similar (áudio)
- **Gesto de arrastar para tag:** `flutter_slidable` (ou `Dismissible`
  customizado) sobre cada balão de mensagem *(mantido)*
- **Gesto de reordenar:** long-press + arrasto (implementação própria, O(1)
  com `position` esparsa — Sprint 6)
- **Seleção múltipla + ações em lote:** `⋮` do AppBar com sobrecarga
  (novo em 5.2); barra de seleção do `SearchResultsScreen` continua
  funcionando
- **Compartilhar para fora:** `share_plus` (novo em 5.2)
- **Backup ZIP:** `archive` (formatos 1–4; Sprint 12; formato 4 na Sprint 21).
- **Calendário:** `table_calendar` (Sprint 15); `flutter_local_notifications`,
  `timezone`, `flutter_timezone` e `shared_preferences` (Sprint 16).
- **Formatação de datas e textos:** `intl` (adicionado na v7.0).
- **Configurações e navegação (novo em 7.0):** `MainShell` com
  `NavigationBar` (Sprint 19); `SettingsRepository` em
  `shared_preferences`; `AppTheme` com estilos Padrão/CARVOAK/Personalizado
  e temas escuros montados do zero a partir do esquema escuro.
- **Roda de cores (novo em 7.0):** construída só com Flutter
  (`CustomPainter` + `HSVColor`); nenhuma dependência nova. O plugin
  `super_clipboard` (colar imagem na Folha) **não** foi adicionado.
- **Folha (novo em 7.0):** pacote `archive` (já presente) para o ZIP
  `.folha`; `InteractiveViewer` para pan/zoom do canvas infinito;
  `FolhaDraftStore` para rascunhos (só em memória em nota protegida).
- **Recebimento de compartilhamento e "Abrir com" (5.5):** código nativo
  próprio no `MainActivity` (Kotlin), com dois `MethodChannel`
  (`arquivo/share_in`, `arquivo/open_with`); `ContentResolver` para copiar
  `content://` em thread de fundo. O plugin `receive_sharing_intent` foi
  removido.
- **Escudo de auto-bloqueio:** `AppLockShield` (novo em 5.2) — timer de
  graça de 2 min, `WidgetsBindingObserver`
- **Criptografia:** `cryptography`/`encrypt` (AES-256-GCM) + derivação de
  chave via PBKDF2 (155k iterações, em isolate) + salt via
  `flutter_secure_storage` *(mantido)*
- **Biometria (novo em 5.3):** `local_auth` (autenticação nativa) +
  `flutter_secure_storage` (guarda a chave derivada, cifrada pelo
  Keystore do sistema). Ativação exige a senha na sessão; senha e
  biometria são portas independentes.
- **Edição de arquivos:** `EditDraftStore` persiste rascunhos fora do banco;
  `text_encoding.dart` preserva BOM, quebras de linha e newline final.
- **Backup e notificações:** serviços locais `BackupService` e
  `NotificationScheduler`; não dependem de rede.
- **Visualizador de anexos (novo em 5.4):** `video_player` (vídeo e áudio,
  ExoPlayer no Android), `pdfrx` (PDF, PDFium),
  `flutter_markdown_plus` (Markdown), `flutter_highlight` (destaque de
  sintaxe) e `flutter_svg` (SVG). Imagem/GIF via `Image.file` nativo; CSV
  com parser próprio.
  
---

## Estrutura de diretórios

```text
lib/
├── main.dart
├── app.dart                      # MaterialApp, theme, routes;
│                                 # home: LockOnBackground >
│                                 #   LostCaptureGate > ShareReceiverGate >
│                                 #   OpenWithGate > MainShell (novo em 7.0;
│                                 #   antes: HomeScreen)
│
├── theme/
│   └── app_theme.dart            # novo em 7.0 — AppTheme (light/dark,
│                                 # paletas, AMOLED, estilos Padrão/CARVOAK/
│                                 # Personalizado, cores CARVOAK)
│
├── database/
│   ├── app_database.dart         # drift instance, migrations,
│   │                             # AppDatabase.forTesting (novo em 5.2)
│   └── tables.dart               # Conversations, Messages, Tags,
│                                 # CalendarMarks, MarkReminders
│                                 # (v7: fixadaEm, modoVisualizacao,
│                                 # ocultarNomesMidia, tituloAutomatico;
│                                 # MessageType.folha, índice 6)
│
├── backup/
│   └── backup_manifest.dart      # versões, validação e remapeamento
│                                 # (formato 4 em 7.0)
│
├── folha/                         # novo em 7.0 — RF27
│   ├── folha_document.dart       # modelo, manifest.json, ZIP, undo/redo
│   ├── folha_thumbnail.dart      # miniatura, FolhaPaperFrame, exportação PNG
│   └── folha_draft_store.dart    # rascunhos (só em memória se protegida)
│
├── calendar/
│   ├── calendar_mark.dart
│   ├── mark_preview.dart
│   └── recurrence.dart
│
├── models/
│   ├── conversation.dart
│   ├── message.dart
│   └── tag.dart
│
├── repositories/
│   ├── conversation_repository.dart   # Nota + Mensagem + appendMessages +
│   │                                  # forwardMessages + getMessagesByIds +
│   │                                  # getMessageIds + *Many com blocagem
│   ├── calendar_repository.dart       # marcações, recorrência e lembretes
│   ├── settings_repository.dart       # novo em 7.0 — AppSettings
│   │                                  # (tema, paleta, AMOLED, fonte, estilo,
│   │                                  # ordenação, modos, ocultar nomes)
│   ├── new_message.dart               # novo em 5.2 — formato de entrada do
│   │                                  # appendMessages
│   └── tag_repository.dart
│
├── storage/
│   └── media_storage.dart        # salvar/ler/excluir arquivos no filesystem
│
├── security/
│   ├── password_crypto.dart      # AES-256-GCM, PBKDF2
│   └── app_lock_shield.dart      # novo em 5.2
│
├── services/
│   ├── attachment_service.dart   # pickers (unitários e múltiplos)
│   ├── share_service.dart        # novo em 5.2 — share sheet + share_tmp
│   ├── backup_service.dart       # exportação/restauração ZIP
│   ├── edit_draft_store.dart     # rascunhos do editor
│   ├── notification_scheduler.dart # agendamento local de lembretes
│   ├── open_with_receiver.dart   # novo em 5.5 — canal arquivo/open_with
│   └── share_receiver.dart       # reescrito em 5.5 — canal arquivo/share_in
│
├── search/
│   ├── message_filter.dart
│   └── message_search.dart
│
├── providers/
│   ├── conversation_providers.dart
│   ├── security_providers.dart   # novo em 5.2 — appLockShieldProvider
│   ├── notification_providers.dart
│   └── tag_providers.dart
│
├── screens/
│   ├── main_shell.dart           # novo em 7.0 — NavigationBar
│   │                             # (Calendário · Notas · Eu)
│   ├── home_screen.dart          # lista de Notas (aba Notas)
│   ├── chat_screen.dart          # nota (antiga editor_screen)
│   ├── tags_screen.dart
│   ├── settings_screen.dart      # novo em 7.0 — tela Eu (Configurações)
│   ├── search_results_screen.dart
│   ├── destination_picker_screen.dart  # novo em 5.2 — escolha de destino
│   ├── file_viewer_screen.dart   # + ExternalViewerScreen (5.5)
│   ├── file_editor_screen.dart   # editor textual e rascunhos
│   ├── folha_editor_screen.dart  # novo em 7.0 — editor da Folha
│   ├── calendar_screen.dart
│   ├── calendar_mark_editor.dart
│   └── calendar_settings_screen.dart
│
│   # (removido em 7.0: message_editor_screen.dart — a edição de mensagem
│   # de texto passou a ser inline no balão/linha; ver RF02.4/RF20.)
│
├── widgets/
│   ├── message_bubble.dart       # balão (com selectionMode a partir de 5.2)
│   ├── chat_message_row.dart     # novo em 7.0 — linha da nota
│   │                             # (balão + gestos, modo Padrão)
│   ├── notebook_entry.dart       # novo em 7.0 — linha do modo Caderno
│   ├── inline_text_editor.dart   # novo em 7.0 — edição inline no balão/linha
│   ├── color_wheel.dart          # novo em 7.0 — roda de cores (só Flutter)
│   ├── message_content_view.dart # novo em 7.0 — prévia reutilizável
│   │                             # por tipo (pop-up do calendário)
│   ├── message_details_sheet.dart
│   ├── tag_chip.dart
│   ├── tag_ribbon.dart
│   ├── tag_picker_sheet.dart
│   ├── tag_picker_many_sheet.dart
│   ├── tag_editor_dialog.dart
│   ├── attachment_picker_sheet.dart
│   ├── audio_recorder_dialog.dart
│   ├── search_options_sheet.dart
│   ├── highlighted_text.dart
│   ├── unlock_dialog.dart
│   ├── password_setup_dialog.dart
│   ├── password_change_dialog.dart
│   ├── lock_on_background.dart   # Z1 (Sprint 6), consulta AppLockShield
│   ├── lost_capture_gate.dart    # recuperação de captura; + cleanupOrphans
│   ├──share_receiver_gate.dart  # novo em 5.2 — recebe SEND
│   ├── open_with_gate.dart       # novo em 5.5 — abre ExternalViewerScreen
│   ├── calendar_notification_gate.dart
│   ├── envelope_picker_sheet.dart
│   ├── biometric_unlock_dialog.dart
│   └── file_viewers.dart         # novo em 5.4 — Image/Svg/Media/Pdf/Text/
│                                 #   Markdown/Csv/Unsupported
│
├── utils/
│   ├── conversation_view.dart    # novo em 7.0 — resolução do modo
│   │                             # (nota > global > Padrão) e de
│   │                             # ocultar nomes
│   ├── file_kind.dart            # novo em 5.4 — FileKind, fileKindOf(),
│   │                             # codeLanguageOf(), isTsv()
│   ├── text_encoding.dart        # BOM, line endings e UTF-8 (Sprint 11)
│   └── text_lists.dart           # listas em texto puro (Sprint 18);
│                                 # nenhuma tela o usa desde a remoção da
│                                 # MessageEditorScreen (ver RF20)
│
└── test/
    ├── backup/
    ├── calendar/
    ├── conversation/             # Sprints 20–25, home, estilos, roda de cores
    ├── envelope/
    ├── search/
    ├── settings/
    ├── theme/
    ├── utils/
    └── widgets/

android/app/src/main/kotlin/com/example/simple_notes/
│   └── MainActivity.kt           # canais, onNewIntent, copyOne()
```

---

## Compatibilidade de build (Android)

- `MainActivity` **deve estender `FlutterFragmentActivity`** (não
  `FlutterActivity`): o `local_auth` (biometria) exige isso. Trocar a
  classe desativa o desbloqueio biométrico.
- `AndroidManifest.xml`: `launchMode="singleTask"`; `intent-filter` de
  `SEND`/`SEND_MULTIPLE` e, novos em 5.5, dois de `VIEW` (um com
  `scheme content|file` + `mimeType */*`, outro só com `scheme content`).
- `android:enableOnBackInvokedCallback="true"` habilita o callback preditivo;
  os fluxos protegidos por `PopScope` devem ser preservados.
- Java e Kotlin compilam para JVM 17. A exceção da dependência removida
  `receive_sharing_intent` e o override permissivo
  `kotlin.jvm.target.validation.mode=warning` foram removidos; a validação
  padrão de compatibilidade JVM permanece ativa.
---

## Pendências e limitações conhecidas (v7.0)

- **Folha — colar imagem da área de transferência: não implementado.**
  Exige o plugin `super_clipboard` (o `Clipboard` do Flutter só trata
  texto) e Felipe **não aprovou** o plugin. A Folha recebe imagens só da
  galeria.
- **Folha — exportação em PDF: não implementado.** Não há dependência de
  geração de PDF no projeto; a Folha é compartilhada como PNG exportado
  (teto de 2048 px) e, se a exportação falhar, como o próprio `.folha`.
- **Verificações que só podem ser confirmadas na máquina do Felipe:**
  - suíte completa de testes verde (`flutter test`, após
    `flutter pub get`, a partir de `simple_notes`);
  - smoke test de upgrade **v6→v7 com cópia do banco real** (a suíte
    automatizada não substitui);
  - APK de release sem `INTERNET` (verificar com
    `aapt dump permissions`).
- **"Abrir com"**: a cópia usa espaço temporário igual ao arquivo e não há
  indicador de progresso; `file://` é restrito pelo Android 7+; o Arquivo
  aparece na própria lista "Abrir em outro app".
- **Recebimento**: arquivo que falhar na cópia é ignorado e só aparece no
  log; legenda com vários nomes concatenados não é reconhecida como nome de
  arquivo.
- Backup de todas as notas, restauração da biometria, encaminhamento de
  subárvores de envelope e edição de RTF/CSV/PDF/mídia não fazem parte do
  escopo atual.
- Lembretes além da janela móvel de 90 dias só são agendados novamente
  quando o aplicativo é aberto.
- O upgrade de banco com dados reais deve ser validado após gerar uma cópia
  de segurança do arquivo local. A validação desta entrega cobre a suíte
  automatizada e o APK, não substitui esse smoke test de dados do usuário.
- Decisões em aberto: padronizar Âmbar/Brasa num único código entre os
  modos claro e escuro do CARVOAK (hoje cada modo tem seus valores
  medidos); ordem manual de notas por arrasto (backlog); inverter o
  eixo da nota (descartado por ora); renderização Markdown das listas.
- `Conversations.rascunho` é gravado **em claro** mesmo em nota
  protegida (comportamento atual). Avaliar cifrar o rascunho numa sprint
  futura.
