# Especificação da Aplicação — Envelo Notes

**Versão:** 8.0
**Plataforma:** Mobile (Flutter) — Android
**Versão do aplicativo conferida no código:** `1.0.0+1` no
`pubspec.yaml` (Sobre exibe `1.0.0`)

> **Nota de versão (5.0 → 5.1) — decisões confirmadas:** (1) cada Anotação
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
> (2) **seleção múltipla de anotações na própria Nota** com ações em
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
> pop-up universal de anotação no calendário (RF26), a Folha — desenho,
> texto e imagens num arquivo `.folha` (RF27) — e os estilos de tema com
> as cores CARVOAK e a roda de cores (RF28). O schema evolui de v6 para
> v7: `Conversations` ganha `fixadaEm`, `modoVisualizacao`,
> `ocultarNomesMidia` e `tituloAutomatico`. `MessageType` ganha `folha`
> (índice 6). Backups de nota passam ao formato 4 (modo de
> visualização e ocultar nome de mídia, opcionais; restauração aceita
> v1–v3; `fixadaEm` não entra no backup). A edição de anotação de texto
> passa a ser **inline, no próprio balão/linha**, e a tela cheia de
> edição (`MessageEditorScreen`) foi removida. Foram acrescentados os
> invariantes 62–77. Não entregues: colar imagem da área de transferência
> na Folha (depende de aprovar o plugin `super_clipboard`) e exportação
> de Folha em PDF (a Folha é compartilhada como PNG).
>
> **Nota de versão (7.0 → 8.0) — pós-Sprint 26, estado real conferido
> no código:** o nome definitivo é **Envelo Notes** e o vocabulário da
> interface é **nota/anotação** (não conversa/mensagem). RF29 a RF38
> cobrem os quatro idiomas da interface, checklist e tabela dentro da
> anotação, os visualizadores internos expandidos (XLSX/XLSM, DOCX,
> EPUB, PPTX, ZIP e HTML, com busca dentro do arquivo e links
> clicáveis), o modo horizontal completo com o padrão de
> formulários/cabeçalho/avisos, a câmera interna com prévia, o menu
> `⋮` da mídia com edição de imagem e de vídeo, o rascunho de edição
> da anotação persistido, as operações pesadas sem teto arbitrário
> com pílula de carregamento e o backup que compartilha **ou** salva
> no dispositivo, com a opção única "Restaurar backup ou criar nota
> de um ZIP". **Nenhuma alteração de schema**: continua **v7**; o
> **backup continua no formato 4** (restauração aceita 1–4). Foram
> acrescentados os invariantes 78–97 e corrigidos os que o código
> superou (swipe só de foto/vídeo, rascunho de edição persistido,
> rascunho do compositor cifrado em nota protegida, fundo claro
> CARVOAK em Creme). Decisão, estilo e comportamento moram nesta
> especificação (e no mapa); a bússola não carrega decisão/sprint.

---

## Visão geral

Aplicativo mobile para arquivar texto e mídia de forma organizada, com a
interface de uma nota. O usuário digita texto ou anexa um
arquivo (foto, vídeo, áudio ou documento) e ele aparece na nota como uma
anotação/bloco de mídia, com data de inclusão ao lado. Cada anotação ou
arquivo pode receber uma **tag** (etiqueta colorida) por meio de um gesto de
arrastar, usada para agrupar e localizar conteúdo depois. O aplicativo
organiza o conteúdo em **Notas** (equivalente à antiga Página), permite
o CRUD completo de cada componente do sistema (Nota, Anotação, Tag) e
funciona inteiramente offline.

A partir da v5.2, o app também permite: **selecionar várias anotações** na
própria nota (ou na tela de resultados de busca) e agir em lote (copiar,
excluir, definir tag, editar data, encaminhar, compartilhar); **importar
múltiplos arquivos de uma vez** (galeria com fotos+vídeos, documentos,
áudio); **encaminhar** anotações para outra Nota (com opção de manter
data original e/ou levar a tag, e com aviso de rebaixamento de segurança se
a origem for protegida e o destino não); **compartilhar para outros apps**
via share sheet do Android; e **receber compartilhamento** de outros apps,
escolhendo a Nota de destino.

Nas versões 6.0, o usuário também pode editar arquivos de texto compatíveis,
criar e restaurar backups ZIP de notas, organizar anotações em envelopes
aninhados e marcar anotações ou datas no calendário com recorrência e
lembretes locais. O aplicativo continua funcionando offline.

Na versão 7.0, o usuário também pode fixar notas no topo da lista,
ordená-las e vê-las em lista, grade ou detalhes com prévia da última
anotação; criar notas sem título pelo "+" e nomeá-las tocando no título;
ver a nota como caderno de texto corrido ou esconder o nome de
foto/vídeo/folha; abrir qualquer anotação num pop-up a partir do calendário;
criar Folhas — páginas de desenho, texto e imagens — dentro da nota; e
escolher o estilo visual do app (Padrão, CARVOAK ou Personalizado, com roda
de cores).

Na versão 8.0, a interface fala **português, inglês, espanhol e francês**
(ou segue o sistema); uma anotação de texto pode ser uma **lista de
tarefas (checklist)** ou uma **tabela** desenhada; XLSX/XLSM, DOCX, EPUB,
PPTX, ZIP e HTML abrem dentro do app, com busca dentro do arquivo, e
endereços de site nas anotações e nos visualizadores são **links
clicáveis** que abrem fora do app; o app inteiro se adapta ao **modo
horizontal**; a foto/vídeo é capturada numa **câmera interna com prévia**
antes de entrar na nota; foto e vídeo podem ser **editados** pelo menu
`⋮` do visualizador; editar uma anotação e sair no meio **não perde a
alteração** (rascunho persistido); operações pesadas **não têm teto
arbitrário** de quantidade/tamanho e mostram uma pílula de carregamento
não bloqueante; e o backup pode ser **compartilhado ou salvo no
dispositivo**, enquanto um ZIP qualquer pode virar uma nota com pastas
como envelopes aninhados e datas preservadas. Continua tudo offline e
sem permissão de `INTERNET` no release.

---

## Requisitos funcionais

### RF01 — CRUD de Nota
O usuário pode criar, listar, renomear e excluir uma **Nota** — um
espaço de conteúdo estruturado como uma sequência de **Anotações** (texto
ou arquivo), exibidas como uma linha do tempo de balões, como em um app de
anotações.

### RF02 — CRUD de Anotação
Cada Anotação pertence a exatamente uma Nota e é de um dos tipos:
`texto`, `imagem`, `vídeo`, `áudio`, `documento`, `envelope` ou `folha`.

**RF02.1 — Rascunho persistente** *(herdado da v4.0)*: o texto ainda em
composição no campo de digitação é salvo automaticamente, em um campo de
rascunho próprio da Nota, para não se perder ao fechar o app ou sair da
tela antes do envio. Em Nota protegida o rascunho do compositor é
**cifrado** com a chave da sessão, como os demais campos cifráveis
(rascunho antigo em texto puro é lido como está e cifrado no próximo
salvamento); sem chave na sessão, nada é gravado por cima dele.

**RF02.2 — Envio de anotação de texto:** ao confirmar o envio, o conteúdo do
rascunho vira **uma única Anotação** do tipo `texto` (podendo conter várias
linhas internas), que recebe a data do momento do envio; o rascunho é
esvaziado. A data nunca é atribuída durante a digitação — apenas na
confirmação do envio.

**RF02.3 — Anexação de arquivo/mídia** *(alterado em 5.2)*: o usuário
seleciona um tipo de arquivo e o anexo é adicionado à nota como uma nova
Anotação, recebendo a data do momento da inclusão.

- **Anexos unitários**: câmera (tirar foto / gravar vídeo — **câmera
  interna com prévia**, RF33; a câmera do sistema é só fallback) e
  gravador de áudio geram **um** anexo por ação.
- **Anexos múltiplos**: o seletor de **galeria** (fotos e vídeos juntos), o
  seletor de **áudio do dispositivo** e o seletor de **documentos** aceitam
  **vários arquivos de uma vez**. Cada arquivo vira uma Anotação própria
  (ver RF10).
- São armazenados metadados do arquivo: nome original, nome de exibição
  (editável), tipo/MIME, tamanho e caminho local do arquivo físico.

**RF02.4 — Edição de anotação** *(alterado em 7.0 — edição inline)*: o
conteúdo textual de uma Anotação de texto já enviada pode ser reescrito
**sem alterar sua data original**, **dentro do próprio balão/linha**
(`InlineTextEditor`): ao editar, o balão vira um campo editável no lugar,
com autofocus e teclado, e ações Salvar/Cancelar ali mesmo. Não há mais
tela cheia de edição de anotação (`MessageEditorScreen` removida) e a
edição inline **não tem** formatação de lista nem desfazer/refazer. A
alteração parcial **não se perde**: sair da edição no meio (tocar noutra
anotação, voltar, trocar de tela ou fechar o app) guarda um **rascunho
de edição persistido** (RF35), e a anotação continua em estado de
alteração até salvar ou cancelar. O botão
Salvar só fica ativo quando o texto mudou. Para Anotações de arquivo, é
possível editar o nome de exibição sem alterar a data; a substituição do
próprio arquivo (nova versão do anexo) também não altera a data — apenas
exclusão seguida de novo envio gera uma data nova (mesma regra de
imutabilidade de data da v4.0, generalizada de Linha para Anotação).
Desfazer/refazer continua existindo no **compositor** (campo de digitação),
via `UndoHistoryController`, com o histórico limpo ao enviar e ao carregar
o rascunho.

**RF02.5 — Exclusão de anotação:** remove o registro da Anotação e, quando
aplicável, o arquivo físico correspondente do armazenamento local.

**RF02.6 — Edição manual de data** *(herdado da v4.0)*: o usuário pode
sobrescrever manualmente a data de qualquer Anotação, a qualquer momento,
independente do fluxo automático.

### RF03 — Datação automática por Anotação
Cada Anotação recebe uma **data de criação automática** (apenas o dia, sem
horário), atribuída no momento em que é enviada/anexada. Regras:
- Editar o conteúdo (texto ou metadado de arquivo) de uma Anotação já
  enviada não altera sua data.
- A data só muda quando a Anotação é excluída e uma nova é enviada em seu
  lugar, ou quando a data é sobrescrita manualmente (RF02.6) ou, no
  encaminhamento, quando o usuário opta por **não** manter a data original
  (RF11).
- Cada Anotação é uma entidade própria com `id` estável desde o envio.

### RF04 — Sistema de Tags (etiquetas)
Ao arrastar uma Anotação (texto ou arquivo) para o lado, o usuário aciona a
ação de **definir a tag** dessa anotação.

- Uma **Tag** é composta por uma cor e um texto/rótulo curto, exibida como
  uma seta colorida junto à anotação marcada.
- Serve exclusivamente para **identificação e busca** — não altera o
  conteúdo da anotação.
- **Cada Anotação possui no máximo uma Tag por vez.** Arrastar novamente uma
  anotação que já tem tag **substitui** a tag anterior pela nova selecionada
  (ou remove a tag, caso o usuário escolha "sem tag").
- CRUD completo de Tag: criar, renomear, alterar cor e excluir (excluir uma
  Tag remove a tag das anotações que a usavam, mas não as anotações em si).
  **Novo em 7.0:** a cor pode ser escolhida numa **roda de cores**
  (`ColorWheel`, construída só com Flutter, sem dependência nova), que
  grava a cor como hex `#RRGGBB` em maiúsculas, o mesmo formato de
  `Tags.cor`.
- **Escopo por Nota:** cada Tag pertence a **uma Nota** e só é
  visível e selecionável para as Anotações dessa Nota. O nome é único
  dentro da Nota (normalizado em maiúsculas); o mesmo nome pode existir
  em Notas diferentes como Tags independentes. Excluir uma Nota
  exclui suas Tags.
- **Aplicação em lote (v5.2)**: o usuário pode definir (ou remover) a tag de
  várias Anotações selecionadas de uma vez, via RF09.

### RF05 — Busca e filtragem dentro da Nota
Dentro de uma Nota aberta, o usuário pode localizar Anotações por:
- **Texto**: palavra ou frase no conteúdo da anotação de texto, ou no nome
  do arquivo (original ou de exibição).
- **Data**: data exata ou intervalo de datas.
- **Tipo de arquivo**: texto, imagem, vídeo, áudio ou documento.
- **Tag**: anotações associadas à etiqueta selecionada.

Os filtros são combináveis (ex.: "arquivos do tipo imagem, com a tag
'Recibos', entre duas datas"). **Este é o único nível em que a busca por
conteúdo (texto/data/tipo/tag) existe** — não há busca de conteúdo que
atravesse várias Notas.

A busca por texto também funciona como **busca por palavra na nota
aberta**, com destaque das ocorrências (a atual em laranja, as demais em
amarelo), navegação ocorrência a ocorrência e rolagem até a anotação —
inclusive atravessando envelopes, pela sessão de busca compartilhada
(`WordSearchSession`).

Na tela de resultados (4.5/4.6), o usuário pode **selecionar múltiplas
anotações** e agir em lote (definir tag, editar data, excluir) — já
existente desde a Sprint 4. A v5.2 acrescenta a **mesma capacidade em lote
dentro da `ChatScreen`** (ver RF09).

### RF06 — Tela inicial e busca de Nota
Ao abrir o aplicativo, a primeira tela exibe a lista de todas as Notas
existentes, cada uma identificada por título.

**RF06.1 — Busca por nome da Nota:** nesta tela, o usuário pode buscar
Notas pelo título. Essa é a **única forma de busca que atravessa
Notas** — ela filtra apenas quais Notas aparecem na lista, e não dá
acesso a conteúdo (anotações/arquivos) de dentro delas sem antes abri-las.

**RF06.2 — Prévia, fixar, ordenação e modos de exibição** *(novo em 7.0,
ver RF23)*: a lista mostra a prévia da última anotação de cada Nota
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
Nota, Anotação, Tag, associações e rascunho), enquanto os **arquivos
binários** (fotos, vídeos, áudios, documentos) ficam no sistema de arquivos
do dispositivo, referenciados por caminho/URI no banco — evitando duplicar
bytes de mídia dentro do banco de dados.

Temporários de compartilhamento (saída) ficam em `share_tmp/` (subpasta do
diretório de documentos) e são **apagados ao fim de cada fluxo** e **varridos
na abertura do app** (invariante 19).

### RF08 — Criptografia de acesso à Nota *(herdado da v4.0; alterado em 5.2)*
O usuário pode ativar uma senha para uma Nota. A criptografia protege
**apenas o acesso a essa Nota como um todo** — funciona como uma tela
de bloqueio/desbloqueio: sem a senha correta, nem as Anotações de texto nem
os arquivos anexados daquela Nota ficam visíveis ou acessíveis, na
lista de Notas ou dentro dela. Não há distinção de cifragem por tipo de
conteúdo (texto vs. mídia) — a senha é um portão único para a Nota
inteira, e não um mecanismo de cifragem seletiva por Anotação.

**Novo em 5.2 — Exportação de conteúdo protegido:** encaminhar anotações de
uma Nota protegida para uma Nota **não protegida**, ou compartilhar
anotações de uma Nota protegida para **outro aplicativo** (RF11),
expõe os textos e nomes de arquivo em claro fora do controle de cifra do
Arquivo. O app **avisa explicitamente o usuário** antes de prosseguir
(rebaixamento de segurança); o aviso cobre o rebaixamento do
conteúdo que estava cifrado.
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

**Cifragem da nota protegida (revertida em 2026-12-28, declarado
nos Termos/Sobre/README):** a cifragem de mídia/tags/marcações e
do backup protegido entrou e saiu no mesmo dia, por peso
("está muito pesado criptografar mídia"). Vale só texto cifrado:
texto das anotações, metadados de arquivo (nome original, nome de
exibição e MIME), rascunho do compositor e de edição (RF35).
**Mídia anexada, tags, marcações e título ficam em claro** em
disco e no backup, com aviso antes de exportar. Legado da versão
revertida não se perde: mídia/tags/marcações cifrados decifram de
volta no desbloqueio, arquivo a arquivo com troca atômica e
pílula de progresso, idempotente e interrompível; DEK e cache
decifrado são apagados ao fim. Backup formato 5 já gerado
continua restaurando (RF16).

### RF09 (novo em 5.2) — Seleção de anotações
O usuário pode entrar em **modo de seleção** dentro de uma Nota:

- **Entrada pelo gesto**: pressionar e segurar uma anotação (long-press
  **sem arrastar**) entra em seleção com aquela anotação marcada. Se o
  usuário **arrastar** durante o long-press (>12 px), a ação continua sendo
  **reordenar** (não é seleção) — os dois gestos convivem.
- **Em seleção**: toque numa anotação alterna a marcação; desmarcar a
  última anotação selecionada sai do modo.
- **Ações disponíveis** ficam no **botão `⋮` do AppBar da Nota**, que
  muda de ícone (`more_vert` → `checklist`, com pulso visual) e de menu
  durante a seleção:
  - **Copiar** — copia o **texto** das anotações de texto selecionadas para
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
  - Com **exatamente 1** anotação selecionada: **Editar texto** (se tipo
    texto), **Renomear arquivo** (se anexo), e para envelope **Editar
    informações**, **Transferir conteúdo…** (sem pergunta Mover/Copiar) e
    **Esvaziar envelope…**.
  - **Selecionar até aqui** — marca o intervalo entre a anotação "âncora"
    (a primeira que entrou em seleção) e a última marcada na janela visível.
    Se a âncora não está na janela carregada, o app avisa e sugere "Selecionar
    tudo".
  - **Selecionar tudo** — marca **todas** as anotações reais da Nota,
    inclusive fora da janela paginada.
- **Em seleção**, gestos conflitantes são desativados: swipe (tag/detalhes),
  reordenar, tap em mídia (não abre) e tap em texto (não edita).
- **Sair da seleção**: botão voltar do Android, ação de conteúdo (copiar,
  compartilhar, encaminhar, tag, data, excluir), ou desmarcar tudo. A
  seleção **também é descartada automaticamente** quando a Nota é
  bloqueada (re-bloqueio em background — invariante 17).

### RF10 (novo em 5.2) — Importação em lote
A importação de múltiplos arquivos (RF02.3) gera **uma Anotação por
arquivo**, todas com a data do momento da inclusão, na **ordem de seleção**
do picker.

- A importação processa em **lotes de 10 arquivos**, com **progresso
  visível** ("N de M") e **botão Cancelar**.
- Cancelar interrompe no próximo lote: os lotes já enviados **permanecem**;
  o restante é descartado com aviso.
- Os lotes de 10 são detalhe interno de atomicidade/progresso, **não**
  teto de quantidade: vale a regra das operações pesadas (RF36), com
  pílula de carregamento e aviso imediato ao selecionar.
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
- Cada anotação encaminhada recebe **novo `id`** e **novo arquivo físico**
  no destino — excluir a Nota de origem depois **não afeta** as cópias
  encaminhadas (invariante 15).
- Anotações cujo arquivo físico esteja ausente são **puladas** e contadas
  separadamente ("N ignoradas: arquivo indisponível"). O restante é
  encaminhado.
- Ao final, o app mostra um resumo e oferece **"Abrir"** para a Nota de
  destino.

**11b — Compartilhar para outros aplicativos:**
- O usuário compartilha as anotações selecionadas via **share sheet do
  Android** (WhatsApp, Telegram, Instagram etc.). Os arquivos vão com o
  **nome de exibição** (não o `<uuid>.ext` do disco). Os textos das
  anotações de texto são concatenados em ordem de `position` e enviados no
  parâmetro de texto do share sheet.
- Aviso de rebaixamento de segurança quando a origem é protegida (ver
  RF08).
- Nada fica para trás: os temporários de saída são apagados no fim do fluxo
  e varridos na abertura do app (invariante 19).
- Nenhuma conexão de rede é aberta pelo app: o share é uma comunicação
  entre apps no mesmo aparelho, via `Intent` do Android.

### RF12 (novo em 5.2) — Receber compartilhamento
O Envelo Notes aparece na **share sheet do Android** de outros apps
(`ACTION_SEND` e `ACTION_SEND_MULTIPLE`, cobrindo texto, imagem, vídeo,
áudio, documentos e `*/*`).

- O recebimento é feito pelo **`MainActivity`** (canal `arquivo/share_in`),
  que copia cada arquivo de `EXTRA_STREAM`/`clipData` para
  `cache/share_in/<uuid>/<nome>` via `ContentResolver`, em segundo plano.
  O tipo do anexo é inferido pela **extensão do arquivo copiado**, não pelo
  MIME declarado pelo app de origem.
- Ao receber um payload:
  - Texto (se houver) vira uma **anotação de texto primeiro**; os arquivos
    viram anexos **depois**. **Exceção:** se houver arquivos e o texto for
    apenas o nome de um deles (legenda automática, como no WhatsApp), o
    texto é descartado. Qualquer outro texto é mantido.
  - O app pede a **Nota de destino** (mesmo picker do RF11a, com busca
    e "Nova nota"). Se o destino for protegido e não desbloqueado, pede
    a senha.
  - As anotações entram pela mesma primitiva de inserção em lote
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

### RF13 (novo em 5.4; expandido na 8.0) — Visualização interna de anexos
Tocar em um anexo (balão de mídia/arquivo ou botão "Abrir arquivo" dos
detalhes) abre o **visualizador interno**. O menu `⋮` do visualizador
reúne, conforme o tipo: editar imagem/vídeo (RF34), mostrar na nota,
compartilhar, excluir, pesquisar dentro do arquivo, modo leitura do PDF
e abrir em outro app (RF34).

- **Imagem**: zoom por pinça, pan e duplo toque; GIF e WebP animados rodam
  sozinhos. Tocar na foto/vídeo entra em **foco** (tela cheia, sem barras
  do app nem do sistema); tocar de novo sai, e o foco **se conserva ao
  deslizar** para a próxima mídia.
- **SVG**: mesmo comportamento de zoom; também é exibido no balão da nota.
  Acima do limite técnico declarado de **8 MB** (`maxSvgBytes`), a prévia
  vira ícone e o visualizador recusa nomeando o limite, oferecendo abrir
  em outro app — o arquivo continua guardado e compartilhável.
- **Vídeo e áudio**: play/pause, barra de progresso, ±10 s. Começam a
  tocar ao abrir. A reprodução **pausa** quando o app vai para segundo
  plano.
- **Swipe entre mídias**: só **foto (imagem/SVG) e vídeo** deslizam entre
  si, na ordem de `position` dentro do mesmo contêiner (raiz ou envelope),
  com título "N de M". **Áudio abre sozinho** e não entra no deslize;
  PDF, texto, código, Markdown, CSV, XLSX, DOCX, EPUB, PPTX, ZIP e HTML
  também abrem sozinhos (têm rolagem/zoom próprios). O swipe é desativado
  enquanto a imagem está ampliada.
- **PDF**: páginas roláveis com zoom; **marcador por arquivo** (página
  marcada guardada por caminho em `shared_preferences`, com abrir na
  página marcada), **busca no PDF** pelo `⋮` ("Pesquisar no PDF", com
  ocorrências e navegação sem mexer no zoom), **barra de páginas**
  (anterior/próxima, "página / total", ir para a página) e **modo
  leitura** persistente na sessão (página inteira cabendo na tela,
  deslize troca de página; o `⋮` alterna para "Modo rolagem").
- **Markdown** (`.md`, `.markdown`): renderizado, com alternância para
  texto bruto. Endereços de site são **links clicáveis** que abrem fora
  do app (RF31); imagens remotas não são baixadas (sem `INTERNET`) e
  aparecem como marcador de texto.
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
- **XLSX/XLSM, DOCX, EPUB, PPTX, ZIP e HTML**: visualizadores internos
  próprios, com **busca dentro do arquivo** pelo `⋮` — ver RF31.
- Texto/código/Markdown/CSV acima de **1 MB**: mostra só o início, com
  aviso. Arquivo que parece binário (byte nulo no início): fallback.
- **Fallback "Abrir em outro app"** para apresentações legadas
  (PPT/PPS/PPSX/ODP — PPTX abre dentro, RF31), HEIC/HEIF, TIFF, codecs não
  suportados e demais formatos. Roda dentro do `AppLockShield`.
- O tipo de visualizador é decidido pela **extensão do arquivo físico**
  (`arquivoPath`), não pelo nome de exibição (editável) nem pelo MIME
  (cifrado em nota protegida).
- O visualizador é somente leitura quanto à anotação (invariante 35);
  editar imagem/vídeo, excluir e compartilhar são ações explícitas do
  `⋮` (RF34), não efeito de abrir.

### RF14 (novo em 5.5) — "Abrir com"
O Envelo Notes declara filtros `ACTION_VIEW` (`content://` e `file://`, com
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
visualização; arquivos de código e **HTML** são editados em texto
monoespaçado (HTML é editável, `isEditable`).

- A edição preserva BOM UTF-8, CRLF/LF e a quebra de linha final.
- Arquivos acima de 1 MB, com UTF-8 inválido ou identificados como binários
  não são editados; o usuário recebe um aviso e pode abrir o arquivo em outro
  aplicativo.
- Rascunhos são salvos automaticamente e recuperáveis; bloquear uma nota
  protegida salva o rascunho e fecha o editor sem alterar o arquivo original.
- Salvar substitui atomicamente os bytes do anexo e atualiza seu tamanho,
  sem alterar data, posição, tag ou atividade da nota.
- Edição de RTF, CSV/TSV e PDF não faz parte deste requisito; foto e
  vídeo são editados pelo menu da mídia (RF34), não por este editor.

### RF16 (novo em 6.0; expandido na 8.0) — Backup e restauração de notas
O usuário pode exportar uma nota para ZIP e restaurá-la como uma nova
nota. O backup preserva anotações, anexos, tags, envelopes e marcações
ligadas, com ids remapeados na restauração.

- **Destino do backup**: ao fazer backup, o usuário escolhe
  **Compartilhar** (folha de compartilhamento do sistema) ou **Salvar no
  dispositivo** (gerenciador de arquivos padrão do Android,
  `ACTION_CREATE_DOCUMENT` via canal `simple_notes/save_document` —
  pasta e nome escolhidos pelo usuário; a gravação é em fluxo, com
  progresso por bytes, sem carregar o ZIP em memória). O destino é
  escolhido **antes** de gerar o ZIP: cancelar o seletor não gera
  arquivo à toa. Cancelar no meio apaga o parcial (inclusive o documento
  vazio criado pelo seletor, se ainda estiver vazio) e o aviso final diz
  a verdade do que aconteceu (salvo, compartilhado ou compartilhamento
  cancelado sem envio).
- **Preflight instantâneo decide o caminho** (2026-12-27): antes de
  gravar qualquer byte de mídia, o app estima o tamanho do ZIP somando
  os tamanhos já registrados no banco (sem stat em cada arquivo; anexo
  sem tamanho registrado entra como zero, declarado, sem varredura
  lenta silenciosa), consulta a cota restante e o alocável ao Android
  e decide de primeira: **prioridade à abordagem direta**
  (2026-12-28) — salvando, o destino já é conhecido, então grava
  direto nele sempre que uma cópia cabe no espaço liberado, sem o
  processo dobrado gerar o ZIP dentro do app e copiar depois e sem
  exigir o dobro da cota; não cabe inteiro → plano em partes já
  aberto, sem tentativa condenada gravando gigabytes para só então
  adaptar. O temporário ao salvar é só reserva se o provedor
  recusar abrir o destino antes de qualquer byte útil (fora falta
  de espaço), com aviso da troca no diálogo; falha depois de aberto
  apaga o parcial, avisa com a causa e tentar de novo gera de novo
  (não há ZIP reaproveitável; sobrescrita trunca no início, avisado
  no diálogo de destino). Compartilhar continua temporário, pois a
  folha do sistema exige arquivo pronto; acima da cota avisa de
  imediato, sem gerar nada, oferecendo salvar direto (quando cabe no
  alocável) ou fazer em partes. Erro no meio continua tratado como
  rede de segurança, não como caminho normal de adaptação. A escrita
  direta grava o ZIP em fluxo, em blocos confirmados, direto no
  documento escolhido (SAF), sem cópia temporária dentro do app, mesmo
  formato e progresso contador+bytes monotônico; o diálogo mostra a
  fase ("Gravando direto no destino..."), nunca troca em silêncio.
  Se a escrita direta falhar (destino sem espaço, provedor recusou),
  aviso com a causa e o parcial no destino é apagado (best-effort).
  Erro de backup não carrega jargão ("Bad state:" aninhado saiu).
- **Pedido de alocação ao Android** (2026-12-27): a cota por
  aplicativo também morde a escrita via SAF no volume interno — a
  escrita direta abria e morria gravando com ENOSPC mesmo com dezenas
  de GB livres no aparelho. Antes de abrir o destino direto (e uma
  vez ao compartilhar, com nova tentativa do temporário se concedido),
  o app pede alocação pelo tamanho do backup:
  `StorageManager.getAllocatableBytes` do volume do armazenamento do
  app, `allocateBytes` quando cabe e, não cabendo, a tela do sistema
  de liberar espaço (`ACTION_MANAGE_STORAGE` com
  `EXTRA_UUID`/`EXTRA_REQUESTED_BYTES`) uma única vez, relendo o
  valor ao voltar. Destino em outro volume (cartão SD) não passa pela
  cota interna. Recusado, nem abre o destino: aviso em português
  claro com o tamanho do backup, quanto o Android libera para o
  aplicativo e o caminho prático (outro volume, liberar espaço, nota
  menor ou backup em partes) — nunca o "write failed: ENOSPC" cru,
  que o canal nativo mapeia para o código nomeado `no_space`.
- **Backup em lote/partes direto e retomável** (2026-12-27): caminho
  principal da nota grande, aberto pelo preflight. A nota é dividida
  em partes numeradas (`nota-parte-i-de-N.zip`), cada uma um ZIP de
  backup válido e restaurável com manifesto indicando parte i de N,
  lote e nota de origem/destino; o tamanho de cada parte deriva do
  espaço liberado no preflight (menor entre cota restante e alocável,
  margem de 20%), nunca teto fixo. Partes são gravadas direto no
  destino escolhido, sem temporário, uma por vez com pausa entre
  elas para mover/compartilhar a parte e liberar a cota. O estado do
  lote (nota, lote, plano, partes concluídas e conferidas, último
  destino) é persistido no aparelho antes da primeira parte e a cada
  parte conferida — conferência sem reler gigabytes: blocos
  confirmados pelo lado nativo, fechamento sem erro e CRC de cada
  entrada calculado pelo escritor. Fechar o aplicativo ou parar entre
  partes retoma de onde parou ao voltar ao backup da mesma nota
  (continuar ou começar outro), sem refazer parte pronta; parte
  interrompida no meio tem o parcial apagado e a retomada refaz só
  ela. Anotação única maior que o orçamento forma uma parte sozinha e
  é nomeada como limite, sem travar o resto. Restaurar aceita as
  partes em qualquer ordem, uma por vez: ids estáveis derivados de
  lote + id original e mesma nota de destino recompõem a nota sem
  duplicar — repetir uma parte não duplica nada.
- Notas protegidas precisam ser desbloqueadas para exportação: a tela
  pede senha/biometria sempre que a chave não está válida na sessão,
  conferindo no banco e reconferindo depois do seletor de destino e
  de cada parte do lote; seletor SAF e tela de alocação rodam dentro
  do `AppLockShield` para o re-bloqueio em background não limpar a
  chave no meio do backup (2026-12-28). Cancelar o desbloqueio
  cancela o backup com aviso, sem gerar arquivo. A biometria do
  aparelho não é restaurada.
- **Backup protegido legado (formato 5, gerado e revertido em
  2026-12-28 por peso):** não é mais gerado — backup novo,
  protegido ou comum, é formato 4 com mídia/tags/marcações/título
  em claro e só o texto cifrado, com aviso antes da exportação.
  Formato 5 já gerado (`backup-protegido.json` +
  `manifest.enc` + mídia cifrada, inclusive parte de lote)
  continua restaurando: reconhece o cabeçalho, pede a senha da
  nota de origem antes de extrair mídia, senha errada não extrai
  nada, decifra tags/marcações/mídia e a nota nasce protegida
  com a mesma senha e mídia em claro, sem DEK. Varredura e
  decifragem do legado (em disco, no formato 5 e no cache de
  exibição) rodam em isolate: o AES-GCM em Dart puro na thread
  principal causou ANR no backup de nota média protegida
  (2026-12-28); progresso e Cancelar respondem durante.
- O **formato 4** (nota comum; restauração aceita 1–5) registra o schema de
  origem (`appSchema`, hoje 7), marcações e lembretes vinculados, e o
  modo de visualização/ocultar nome de mídia da nota (opcionais).
  Marcações avulsas não pertencem ao backup de uma nota; `fixadaEm` não
  entra no backup.
- **Opção única de entrada**: o ícone de restauração oferece só
  **"Restaurar backup ou criar nota de um ZIP"**. Backup válido restaura
  direto, sem pergunta; ZIP que não é backup válido, ou com entradas
  inseguras, pergunta antes de **criar uma nota com os arquivos dele**
  (pastas viram envelopes aninhados, datas preservadas — RF37).
  Cancelar a pergunta não cria nada.
- **Restauração direta primeiro, em fluxo com preflight**
  (2026-12-28): o ZIP é
  escolhido pelo gerenciador padrão (`ACTION_OPEN_DOCUMENT`) e lido
  em fluxo pelo documento aberto (descritor SAF), mídia por mídia,
  **sem copiar o ZIP inteiro para o cache do aplicativo** — era
  essa cópia do file_picker que batia na cota com ENOSPC ao
  escolher um backup gigante. A cópia em fluxo para o cache é só
  reserva se ler pelo descritor não funcionar no aparelho, depois
  do preflight e com progresso — nunca a primeira tentativa. Antes de extrair qualquer byte
  de mídia, o preflight lê só estrutura/manifesto, soma os
  tamanhos declarados, consulta cota/alocável e pede alocação ao
  Android uma vez: cabe, restaura; não cabe, aviso imediato com
  tamanhos e caminho (partes do lote uma por vez, liberar espaço,
  outro volume), sem extrair gigabytes para falhar no meio. Vale
  para backup válido, parte de lote e ZIP qualquer virando nota.
  Progresso contador+bytes na pílula, com cancelar e rollback
  (parcial limpo, nota pela metade apagada). Erro nomeado em
  português, nunca PlatformException/ENOSPC cru.
- **Trava do fluxo de backup** (2026-12-28): finalizar um backup
  (sucesso, erro, cancelamento ou lote pausado para retomar
  depois) sempre libera o próximo na hora; cancelar libera no
  toque, sem esperar a exportação encerrar. A trava só recusa com
  diálogo do fluxo na tela ou atividade recente; espera sem
  diálogo depois do fim visível (resultado da folha de
  compartilhar, limpeza do temporário — que roda fora do caminho
  do retorno) pendurada sem atividade é recuperada pela próxima
  tentativa (`BackupFlowGuard`).
- **Backup legítimo recompactado continua reconhecido**: entradas de
  pasta vazia segura (ex.: `media/` acrescentada pelo gerenciador de
  arquivos/Explorer), prefixo `./` nos nomes e lixo de compactador
  (`.DS_Store`, `__MACOSX/...`) são ignorados, sem invalidar o backup;
  arquivo de verdade fora de `manifest.json`/`media/<arquivo>` continua
  fazendo o ZIP cair na pergunta de criar nota.
- A restauração valida formato e schema, rejeita entradas inseguras (zip-slip)
  e backups de schema mais novo, verifica espaço disponível e grava os dados
  atomicamente. Arquivos ausentes são restaurados como indisponíveis.
- Exportação/restauração mostram progresso (contagem **e bytes**, para
  arquivo único gigante não parecer travado) e permitem cancelar quando
  aplicável; temporários são removidos ao final e limpos na inicialização.
- Escritor e leitor de ZIP **próprios, em fluxo** (memória constante,
  Zip64), arquivo gigante internamente e limites técnicos declarados:
  ver RF37.

### RF17 (novo em 6.0) — Envelopes
O usuário pode organizar anotações e anexos dentro de envelopes aninhados,
navegar pela árvore, pesquisar na nota inteira e mover itens entre
contêineres.

- Envelopes são anotações do tipo `envelope`; `envelopeId` identifica o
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
O usuário pode criar marcações avulsas ou vinculadas a anotações, escolher
data/hora e navegar do calendário até a anotação original. Marcações podem
ser diárias, semanais, mensais ou anuais, com término e exceções.

- A lista e os detalhes usam a prévia da anotação ou o nome do arquivo. O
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
  anexado como uma anotação do tipo `documento`, inclusive dentro de
  envelopes.
- Documentos criados pelo app podem ser abertos e editados no editor interno,
  mesmo quando usam uma extensão personalizada.
- A extensão define o nome e a forma de visualização reconhecida pelo app; a
  criação não converte texto em formatos binários (por exemplo, PDF ou
  imagem).

### RF20 (Sprint 18, substituído em 7.0) — Editor de anotação e contagem de seleção
A Sprint 18 entregou um editor de anotação de texto em **tela cheia**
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

Em nota protegida, o editor antigo não gravava rascunho em disco e, ao
bloquear em segundo plano, fechava sem gravar. Isso foi superado: a
edição inline atual **persiste o rascunho da alteração parcial**
(texto, lista e tabela), cifrado em nota protegida — ver RF35. Sair da
edição não descarta mais o texto digitado.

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

### RF22 (novo em 7.0; expandido na 8.0) — Configurações (tela Eu)
A aba **Eu** é a tela de Configurações (`SettingsScreen`), com
`SettingsRepository` + `settingsProvider` em `shared_preferences`:

- **Tema:** claro · escuro · sistema;
- **Idioma:** Sistema · Português · Español · Français · English
  (RF29);
- **Estilo:** Padrão · CARVOAK · Personalizado (ver RF28). As **paletas
  fixas (5 seeds) só aparecem sob o estilo Padrão**, logo abaixo dele;
  no Personalizado aparecem os estilos salvos e a cor de cada elemento;
- **Preto AMOLED** (surface preta, só no escuro);
- **Tamanho da fonte:** controle deslizante (0,85×–1,5×), aplicado via
  `textScaler` no `MaterialApp.builder`. No máximo (e com margem até
  ~2,5×) nenhuma tela corta item nem estoura: alturas fixas crescem ou
  viram mínimas, texto importante quebra linha ou rola, ações de
  cabeçalho descem para uma segunda faixa quando não cabem, e a fonte
  do usuário nunca é encolhida para caber (sem `FittedBox` em texto).
  Reticências só onde já eram o desenho (títulos de uma linha, nomes
  após o teto de linhas, que também acompanha a fonte). Geometria da
  fonte normal preservada; varredura de 2026-12-27 cobriu home,
  nota, calendário/quadro, busca, editores, configurações/permissões,
  diálogos/folhas e visualizadores, com testes de widget em escala
  máxima (`test/widgets/font_max_*_test.dart`).
- **Visualização padrão das notas:** Padrão (default) ou Caderno;
- **Mostrar/Ocultar nome da mídia** (global; o rótulo e o ícone dizem a
  ação pelo estado atual — nomes ocultos, a opção diz "Mostrar nome da
  mídia"; o interruptor ligado continua significando nomes ocultos);
- **Mídia em miniatura** (global, padrão ligado — RF28);
- acesso a **Lembretes do calendário** (tela existente);
- **Voltar configuração padrão**: com confirmação, volta tema, cores,
  fonte, visualização e demais opções da tela ao padrão de instalação
  nova, **preservando o idioma escolhido e os estilos personalizados
  salvos**, sem apagar notas, arquivos nem lembretes;
- **Termos de Uso** e **Sobre** (o que é a aplicação e sua versão),
  nos quatro idiomas, declarando honestamente o limite da cifragem dos
  anexos protegidos (RF08).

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
  `ConversationListMode`). O padrão é **grade** (instalação nova e
  quem nunca escolheu); escolha já salva é mantida.
  - Detalhes: prévia da última anotação, quantidade de anotações, ícones
    de pin/cadeado.
  - Nota protegida mostra **"Conteúdo protegido"** e **nunca decifra**
    para montar a prévia (invariante 63).
  - Consulta única de resumo (contagem + última anotação do nível raiz),
    em stream, sem N+1.
- **Prévia:** a última anotação do nível raiz (fora de envelopes) aparece
  na lista; para folha, a prévia é "Folha: \<nome\>". A busca por nome de
  nota (RF06.1) continua sendo a única busca que atravessa Notas.

### RF24 (novo em 7.0) — Nota sem título
- "+" cria a nota com título padrão (**"Sem título"**) e
  `tituloAutomatico = true`, e abre a nota direto.
- Ao abrir, um **`MaterialBanner`** informa que a nota está sem título,
  com ação **"Nomear"**. O banner fica visível enquanto o título for
  automático (não tem botão de dispensar); tocar no título da AppBar
  também abre o diálogo de renomear.
  - Dentro de um envelope, o primeiro item do breadcrumb navega para a
    raiz; por isso o menu `⋮` ganha **"Renomear nota"** em qualquer
    nível.
  - Ao renomear, `tituloAutomatico = false`. Confirmar o diálogo **sem
    mudar o título não limpa a flag** nem toca em `atualizadoEm`.
- **Descarte:** nota com `tituloAutomatico = true`, **0 anotações e
  rascunho vazio** é excluída (`discardIfEmptyAutoTitled`, chamado pela
  Home após o `await Navigator.push`). O descarte vale **só** para
  notas criadas por "+" que continuam com o título automático; se o
  usuário renomear, a nota nunca é descartada automaticamente.
  "Totalmente vazia" = zero anotações (em qualquer envelope) **e**
  `rascunho` vazio. Com rascunho, a nota persiste (mesmo sem
  anotações). Qualquer rascunho, anotação ou renomeação impede o descarte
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
  funcionando. O pin de marcação fica sobreposto no canto superior
  esquerdo, inteiro dentro do balão a 1px das bordas e por cima do
  conteúdo, sem reservar calha nem deslocar o conteúdo — balão marcado
  e sem marcação têm a mesma geometria, em todos os tipos de anotação;
  no Caderno, sobreposto no canto da linha, também sem reservar espaço. O swipe de tag/detalhes fica **só no modo Padrão**; no
  Caderno, tag e detalhes pelo menu de seleção (`⋮`).
- **Escolha do modo:** `⋮` da nota → "Modo de visualização" (Seguir
  global · Padrão · Caderno). Resolução: nota > global > Padrão.
  O modo é renderização apenas: **não altera** dados de anotação
  (invariante 66).
- **Mostrar/Ocultar nome da mídia** (global e por nota; a
  nota pode herdar, forçar ocultar ou forçar mostrar): o item do menu
  `⋮` da nota e o interruptor das Configurações dizem **"Mostrar nome
  da mídia"** com os nomes ocultos e **"Ocultar nome da mídia"** com
  eles visíveis, com o ícone do estado; tocar no item da nota abre a
  escolha Seguir global · Mostrar · Ocultar. Ocultar esconde a
  legenda no balão; a **busca continua achando pelo nome** e os
  **detalhes continuam mostrando o nome**. No Caderno, a linha mostra o
  rótulo genérico ("Foto", "Vídeo", "Folha") + tamanho quando ocultar está
  ativo. A Folha segue o mesmo padrão de foto/vídeo (invariante 73):
  balão com padding de mídia (4 px) e legenda só com o nome.
- Backup **formato 4** (ver "Modelo de dados").

### RF26 (novo em 7.0) — Pop-up universal de anotação no calendário
O diálogo de detalhes da marcação usa o `MessageContentView` reutilizável
(extraído de `file_viewers.dart`):

- **Texto:** completo e rolável;
- **Imagem/SVG:** com zoom;
- **Vídeo:** miniatura + play que abre o `FileViewerScreen`;
- **Áudio:** player compacto (pausa em segundo plano);
- **Documento:** ícone, nome, tamanho e abrir;
- **Envelope:** nome e contagem de itens;
- **Folha:** miniatura + "Abrir no editor".
- "Ir para a anotação" continua disponível.

O desbloqueio antes de exibir e a guarda `_protectedDetailsConversationId`
são preservados (invariantes 56–59).

### RF27 (novo em 7.0) — Folha (desenho, texto, imagens, canvas infinito)
A Folha é uma **Anotação dentro da nota** (`MessageType.folha`,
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
- Anotação criada via `appendMessages` (cifra metadados em nota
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
  remover), com tamanho de fonte e cor. No formulário, o campo
  ocupa toda a largura útil, com o mesmo respiro dos dois lados, e
  a altura acompanha as linhas (rola a partir de 5); na folha, a caixa ocupa só
  o conteúdo e quebra linha em 480 unidades quando não há largura
  definida pela alça (largura definida continua valendo). Paleta
  predefinida do lápis: preto, vermelho, azul, verde, âmbar e
  branco (com contorno), também no editor de imagem; **imagens** da galeria (mover,
  redimensionar, girar, remover), com o lado maior reduzido ao inserir
  para não inflar o `.folha`. Seleção de elementos, z-order básico e
  desfazer/refazer cobrindo todas as operações.
- **Borracha com dois modos num botão só**: o botão mostra o modo
  atual (ícone e rótulo) — **"Só a parte"** (padrão — corta só o
  pedaço do traço por onde a borracha passa, dividindo o traço) ou
  **"Tudo"** (apaga o traço inteiro); tocar de novo com a borracha
  ativa alterna o modo, sem botões filhos. A borracha só apaga
  traços de caneta; texto e imagens são excluídos via seleção.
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
  nenhuma mudança visual, e é **só sob ele** que aparecem as **5 paletas
  fixas** (seeds `#6750A4`, `#2563EB`, `#00897B`, `#B45309`, `#BE123C`);
  **CARVOAK** usa as cores medidas da identidade CARVOAK;
  **Personalizado** colore **elemento a elemento** — fundo, texto,
  botão, balão da nota e destaque — só pela roda de cores, com
  **estilos salvos nomeados** (vários podem existir, um ativo por vez;
  editar um elemento altera o estilo ativo na hora; "Salvar como novo
  estilo" guarda cópia com outro nome e a deixa ativa; excluir um
  estilo não apaga os demais). Elemento sem cor usa a cor derivada da
  base do tema; a antiga cor personalizada única
  (`customPaletteColor`) migra para o botão do primeiro estilo salvo,
  para ninguém perder a cor escolhida. O estilo padrão inicial é
  **Padrão** (CARVOAK é opt-in). Escolher uma cor personalizada **não**
  muda o estilo automaticamente para Personalizado.
- **Cores CARVOAK exatas** (`AppTheme`, esquemas explícitos, não gerados
  por seed; os demais tons — containers, contornos, variantes — são
  derivados destes quatro valores de cada modo):
  - escuro — Carvão `#272425` (fundo), Creme `#F8F2ED` (texto),
    Âmbar `#F89300`, Brasa `#F56900`;
  - claro — Creme `#F8F2ED` (fundo; branco `#FFFFFF` só nas superfícies
    mais claras do esquema), Marrom `#432212` (texto/contorno),
    Âmbar `#E99806`, Brasa `#F16400`. Brasa é a cor primária e Âmbar a
    secundária nos dois modos.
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
  **tag**, em **cada elemento do estilo Personalizado**, na **caneta e
  no fundo da Folha** e no **desenho sobre imagem** (RF34).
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
  atividade e exibida em grade, lembrete padrão às 09:00.
- **Ícone em todo item de escolha/opção** (ícone + opção sempre): menu
  ⋮ da Home em dois níveis, menu da nota, diálogos de
  `RadioListTile`, Configurações, folhas de tag, filtro de busca, editor
  de marcação do calendário e outros. Exceções deliberadas: botões de ação
  de diálogos de confirmação e chips de dia da semana.
### RF29 (novo em 8.0) — Nome, vocabulário e idiomas
- O nome definitivo do aplicativo é **Envelo Notes** — nome completo,
  no título do app, na tela inicial, em Sobre/Termos e no rótulo do
  Android (`android:label`). "Envelo" sozinho não é o nome (já é outro
  produto). O `applicationId` continua `com.example.simple_notes` e o
  pacote Dart continua `simple_notes` (ver "Pendências") — identidade
  de loja não é o nome de exibição.
- O vocabulário da interface é **nota** e **anotação**: não se diz
  conversa nem mensagem para o conteúdo do usuário, mesmo a estrutura
  parecendo um chat. Identificadores internos (`Conversation`,
  `Message`, `ChatScreen`, tabelas `Conversations`/`Messages`) são
  nomes de código e não aparecem para o usuário.
- **Quatro idiomas de interface**: português, inglês, espanhol e
  francês, com a opção **Sistema** (segue o idioma do aparelho; idioma
  fora dos quatro cai para português). A escolha vale para o app
  inteiro — telas, diálogos, avisos, calendário (locale do
  `TableCalendar`), Termos e Sobre — e fica em
  `AppSettings.language` (`AppLanguage {system, portugues, english,
  espanhol, frances}`), aplicada no `MaterialApp` (`locale` +
  `supportedLocales` pt-BR/en-US/es/fr) e nos textos próprios
  (`lib/l10n/`: `app_strings.dart`, `translations.dart`,
  `translations_es.dart`, `translations_fr.dart`, via `tr()`).
  Análises fora da thread principal (visualizadores de contêiner)
  recebem o idioma ativo para os textos gerados nelas saírem no idioma
  certo.
- Trocar o idioma não altera dados de nota nem abre conexão de rede.
- **Configuração aplica na hora, no app inteiro** (2026-12-27): mudar
  idioma, tema, estilo/paleta, AMOLED ou tamanho da fonte reconstrói
  todas as telas já construídas — barra inferior/trilho, abas mantidas
  vivas, tela aberta atrás das Configurações, diálogos — sem sair e
  voltar e sem tela meio traduzida, preservando estado, rolagem e
  edição em andamento (`SettingsRebuilder` em `lib/app.dart`).
- **Nota sem título acompanha o idioma**: o título automático é
  marcador gravado, não nome do usuário; a exibição
  (`Conversation.tituloExibido`) mostra "Sem título"/"Untitled"/
  "Sin título"/"Sans titre" conforme o idioma atual e muda junto ao
  trocar de idioma. Título escrito pelo usuário nunca é traduzido.
  A flag `tituloAutomatico` viaja no backup; backup antigo sem ela
  restaura o título gravado como antes, e a nota restaurada nasce
  com o "Sem título" do idioma atual quando a flag vem ligada.

### RF30 (novo em 8.0) — Checklist e tabela dentro da anotação
Uma anotação de texto pode ser uma **lista de tarefas (checklist)** ou
uma **tabela**, guardadas como **texto comum na própria anotação** —
sem arquivo, sem tipo novo no banco, sem coluna nova (schema continua
v7). Por isso funcionam em nota protegida (texto cifrado como sempre),
no backup, na busca e na prévia, e o conteúdo continua legível fora do
app.

- **Formatos** (markdown simples): checklist em linhas
  `- [ ] item` / `- [x] item`; tabela em linhas `| a | b |` com linha
  separadora `| --- | --- |` logo após o cabeçalho. Dentro da célula,
  `\|` é um `|` literal e `<br>` é a quebra de linha da célula.
- **Criação**: pela folha de anexos ("Lista de tarefas" / "Tabela"), que abre o editor próprio e grava o resultado como uma
  anotação de texto; cancelar não cria nada.
- **Na nota**: a checklist mostra caixinhas marcáveis (marcar/desmarcar
  reescreve a linha na hora, pelo caminho de salvamento de sempre) e a
  tabela aparece desenhada. Tocar num item da lista ou na tabela abre
  o **editor da lista/tabela** — nunca o texto cru. O editor de tabela
  é tela única que alterna visualizar/editar, com grade de campos,
  adicionar/remover linhas e colunas e desfazer/refazer; o de lista
  edita itens e estados. Sair no meio guarda o rascunho de edição
  (RF35).
- **Prévia**: lista/tabela aparecem desenhadas em miniatura onde há
  prévia de anotação (ex.: grade da tela inicial, pop-up do
  calendário); onde só cabe texto, vale o comportamento de prévia de
  texto de sempre. A busca continua achando pelo texto dos itens e das
  células.
- Editar lista/tabela não altera `data`, `position` nem tag da
  anotação.

### RF31 (novo em 8.0) — Visualizadores expandidos, busca no arquivo e links clicáveis
Além dos formatos do RF13, abrem **dentro do app**:

- **XLSX/XLSM**: planilha em tabela (abas, linhas/colunas, strings
  compartilhadas e estilos básicos), somente leitura.
- **DOCX**: parágrafos com negrito/itálico, títulos, itens de lista,
  tabelas e imagens embutidas, somente leitura.
- **EPUB**: capítulos na ordem do livro, com navegação por capítulo
  (chips e anterior/próxima), **posição de leitura automática**
  guardada por arquivo (capítulo + bloco, em `shared_preferences`) e
  **busca no livro inteiro**. O sumário é texto simples, sem links
  clicáveis de sumário (decisão mantida).
- **PPTX**: slides com título, texto e imagens embutidas, somente
  leitura. PPT/PPS/PPSX/ODP legados continuam externos, por escolha.
- **ZIP**: explorador do conteúdo — pastas e arquivos com contagem e
  tamanho, navegação por pasta e busca por nome/caminho; tocar num
  item com visualização interna extrai **só ele**, em fluxo, para um
  temporário e abre no visualizador correspondente (ZIP dentro de ZIP
  abre no mesmo explorador). Item grande demais para o espaço livre é
  recusado antes, nomeando os tamanhos.
- **HTML/HTM**: renderizado **offline** por parser próprio (títulos,
  parágrafos, listas, tabelas, citações, imagens embutidas em
  `data:`/locais quando resolvíveis e links) — nenhum recurso de rede
  é baixado. HTML também é editável como texto (RF15).

**Busca dentro do arquivo** (item "Pesquisar" do `⋮`, "Pesquisar no
PDF" no PDF): barra de busca com ocorrências destacadas (atual em
laranja, demais em amarelo), contagem e navegação anterior/próxima,
em PDF, texto, código, Markdown, CSV/TSV, XLSX/XLSM, DOCX, EPUB
(livro inteiro), PPTX, ZIP (nome/caminho) e HTML. Fechar a busca
limpa o destaque; a busca não altera o arquivo.

**Links clicáveis**: endereços de site escritos como texto
(`https://...`, `http://...`, `www.exemplo.com` e domínios comuns
como `exemplo.com.br/caminho`, com pontuação de fim de frase e
parênteses que só envolvem o link fora do endereço) aparecem
sublinhados e abrem no **navegador/aplicativo externo** via
`url_launcher` — nas anotações de texto (inclusive lista/tabela) e
nos visualizadores de texto/código/Markdown/HTML/DOCX/EPUB/PPTX.
Quem acessa o site é o outro aplicativo: o Envelo Notes continua
**sem permissão de `INTERNET`** no release (o manifest só declara
consultas `<queries>` para enxergar o navegador no Android 11+).
Âncoras e caminhos relativos não viram link externo. Prévias (lista
de notas, resultados) não são clicáveis. Se nenhum app abrir o link,
um aviso diz isso.

**Arquivo gigante nos visualizadores de contêiner** (ZIP e os formatos
que são ZIP por dentro — XLSX/DOCX/EPUB/PPTX): qualquer tamanho de
arquivo abre sem carregar o arquivo inteiro na memória — a estrutura
vem do diretório central (leitor ZIP próprio em fluxo, RF37) e só as
entradas que o visualizador analisa são extraídas, em fluxo, com
análise em isolate. Entrada não usada (ex.: um vídeo de 2 GB embutido
num DOCX) nem é extraída. O conteúdo **analisado** em memória tem o
limite técnico declarado de **64 MB** (`maxContainerParsedBytes`,
soma das entradas usadas): passar dele recusa nomeando o limite e
oferecendo abrir em outro app, nunca morte silenciosa. Imagem
embutida acima de **16 MB** não é carregada na tela: vira aviso no
lugar dela e o resto abre normal.

### RF32 (novo em 8.0) — Modo horizontal completo e padrões de interface
O app inteiro se adapta à **horizontal** (largura > altura e largura
≥ 560 px é o critério usado no código), sem mudar comportamento nem
dados — é renderização e geometria:

- **Navegação**: a barra inferior vira **trilho lateral**
  (`NavigationRail`, Calendário · Notas · Eu), devolvendo a altura à
  tela; com o teclado aberto e pouca altura visível, o trilho achata
  (sem rótulos) e rola, sem estourar.
- **Área segura lateral**: na horizontal os botões de navegação do
  Android (e o recorte da câmera) ocupam uma borda lateral, direita
  ou esquerda conforme o lado do giro. O inset é reservado uma vez
  na raiz do app (`SafeArea` lateral envolvendo o Navigator em
  `lib/app.dart`): telas, diálogos e folhas nascem dentro da área
  segura, nenhum controle ou texto fica atrás dos botões do
  sistema, e o fundo pinta até a borda. Mídia em foco imersivo
  esconde as barras, o inset zera e a tela cheia continua inteira.
- **Calendário**: marcações da data selecionada à **esquerda** e o mês
  à **direita**, os dois lados na altura toda; a lista rola sozinha, o
  mês inteiro cabe sem rolagem (altura de linha calculada) e o botão
  "Nova marcação" mora no painel esquerdo, não flutuando sobre o
  conteúdo.
- **Lista de notas**: lista/detalhes em **duas colunas** e grade com
  **3 a 5 colunas** conforme a largura; título em uma linha na célula
  de altura fixa.
- **Nota aberta**: anotações e campo de escrita numa **coluna centrada
  de no máximo 820 px**, alinhados; campo de escrita cresce menos
  (3 linhas) para o teclado não cobrir a nota; editar anotação mostra
  "Editando anotação" e Cancelar/Salvar na barra da tela.
- **Formulários**: padrão único nas duas orientações —
  `LandscapeFormDialog`/`StandardDialog` com **cabeçalho padrão**
  (`StandardFormHeader`: ícone da função no quadradinho, título e
  Cancelar/confirmar sempre no mesmo lugar, faixa fixa de 53 px; nunca
  `AppBar` como título de diálogo, que recebe altura ilimitada e quebra
  o layout). Na horizontal, formulário vira **tela cheia** com
  conteúdo rolável centrado (máx. 640 px), para o teclado não esconder
  o campo; na vertical é o `AlertDialog` de sempre com o mesmo
  cabeçalho. Campos pareados (`LandscapeFieldPair`, ex.: Senha |
  Confirmar) ficam lado a lado na horizontal e empilham na vertical.
  Diálogo de confirmação/escolha mantém botões embaixo, à direita, nas
  duas orientações.
- **Avisos**: `SnackBar` sempre no **topo**, no estilo de sempre, com
  teto de **4 segundos**, e **morre ao trocar de tela ou de aba**
  (diálogo/folha/menu sobre a mesma tela não matam o aviso). Na
  horizontal, o cartão entra da direita e fica centrado na metade
  direita, ocupando **27,5% da largura segura** (a largura já sem o
  inset lateral dos botões de navegação do Android).
- **Editores na horizontal** (imagem, recorte de vídeo e Folha): as
  ferramentas alinham num **trilho na borda direita** (76 px, ícone +
  rótulo, rolagem própria, item fixo no rodapé), o cabeçalho continua
  no topo e o conteúdo editável ocupa o resto à esquerda, nunca
  coberto. Opções secundárias (paleta/espessura/corte na imagem;
  slider duplo e tempos no vídeo, faixa de 240 px; paleta/fundo/
  espessura e modos da borracha na Folha) abrem numa **faixa junto ao
  trilho**, fechável. Na vertical, ordem, posição e comportamento são
  os de sempre.
- Ícone em todo item de escolha/opção continua valendo (RF28);
  exceções deliberadas: botões de ação de diálogos de confirmação e
  chips de dia da semana.

### RF33 (novo em 8.0) — Câmera interna com prévia
Foto e vídeo são capturados numa **câmera dentro do próprio app**
(pacote `camera`), por uma entrada única **"Abrir câmera"** na folha
de anexos (foto/vídeo alternam na própria tela; pode abrir já em
vídeo).

- Motivo: abrir o app de câmera do Android deixava o Envelo Notes em
  segundo plano e, com pouca memória, o sistema o encerrava — ele
  "reiniciava" ao voltar e a captura se perdia. Com a câmera interna o
  processo nunca sai de cena e o arquivo volta direto para a nota.
- **Prévia antes de entrar na nota**: capturou, mostra a prévia (foto
  ou vídeo reproduzível); **confirmar** manda para a nota, **refazer**
  descarta o arquivo. Nada entra na nota sem confirmação.
- Flash (foto: desligado/automático/ligado; vídeo: lanterna contínua,
  inclusive durante a gravação), trocar de câmera (frontal/traseira,
  traseira primeiro), tocar para focar, cronômetro de gravação e
  liberação da câmera ao sair de cena (sem interromper gravação em
  curso). Aparelho sem flash não derruba a tela.
- Se a câmera interna não abrir neste aparelho, a tela mostra o erro
  com a saída para a **câmera do sistema** (fallback) — e a recuperação
  de captura perdida (`LostCaptureGate`/`retrieveLostData`) continua
  existindo como rede de segurança desse caminho.
- A captura roda dentro do `AppLockShield`; a permissão de câmera é a
  do manifest (`CAMERA`, recurso não obrigatório).

### RF34 (novo em 8.0) — Menu `⋮` da mídia e edição de imagem/vídeo
No visualizador, o `⋮` reúne as ações da anotação aberta, nesta ordem
conforme o tipo: **Editar imagem** (só imagem) ou **Editar vídeo**
(só vídeo), **Mostrar na nota**, **Compartilhar**, **Excluir**,
**Pesquisar** onde aplicável, **Modo leitura/Modo rolagem** (só PDF)
e **Abrir em outro app**. Arquivo sem anotação ("Abrir com", prévia de
ZIP) esconde mostrar/compartilhar/excluir, que dependem da anotação.

- **Mostrar na nota**: fecha o visualizador e a nota rola até a
  anotação e a destaca (mesmo mecanismo da busca), no contêiner certo
  (raiz ou envelope).
- **Compartilhar**: só esta mídia, com o mesmo aviso de nota protegida
  e a mesma pílula de preparação do compartilhamento da nota; a pílula
  morre antes de a folha do sistema abrir.
- **Excluir**: com confirmação; exclui anotação e arquivo e ajusta o
  swipe (a próxima mídia ocupa o lugar; excluir a última sai da tela;
  o foco em tela cheia se conserva nas demais).
- **Editar imagem**: girar 90° para os dois lados, **inverter**
  horizontal/vertical, **cortar** com retângulo ajustável (cantos,
  bordas e miolo) e **desenhar por cima** (cores/espessura da Folha),
  com desfazer das transformações. Salvar exporta **PNG no mesmo
  arquivo** (mesmo caminho/nome — um `.jpg` passa a conter PNG e um GIF
  animado vira o primeiro quadro; a tela avisa isso); falha ao salvar
  não toca no original. Limite técnico declarado: imagem acima de
  **64 MB** é recusada para edição nomeando o limite (a decodificação
  é em memória); o arquivo continua abrindo e compartilhando.
- **Editar vídeo**: recorte só de **início/fim**, com prévia do trecho
  que para no fim escolhido. O corte é **nativo** (Android
  `MediaExtractor`/`MediaMuxer` no `MainActivity`, canal
  `simple_notes/video_trim`), **sem re-encodar**: as amostras são
  copiadas como estão e o corte começa no **quadro-chave anterior** ao
  início pedido (pode incluir um trecho um pouco antes) — a tela sonda
  esse início efetivo no nativo e mostra a duração real do arquivo
  salvo. A saída é **MP4 no mesmo arquivo** (mesmo caminho/nome).
  Formatos/codecs que o `MediaMuxer` não aceita viram erro claro, sem
  tocar no original. Progresso por percentual na pílula e cancelamento
  best-effort.
- Nos dois editores, a mídia fica com **borda mínima de 12** em volta
  da área dela (vertical e horizontal, sem invadir trilho/faixa nem
  controles) e **dois dedos ampliam** (pinça 1–6×, mesma faixa do
  visualizador, com pan sem perder a mídia de vista), só de
  visualização: não altera arquivo, corte nem traços. Na foto, um
  dedo continua desenhando/arrastando o corte — inclusive ampliado,
  acertando o mesmo ponto da imagem — e o segundo dedo descarta o
  traço/arrasto em curso; a ampliação fica ao trocar de ferramenta e
  volta ao enquadramento ao girar/inverter/cortar/desfazer. No vídeo,
  ampliado arrastar um dedo navega e o toque curto continua
  pausando/retomando, sem mudar slider, tempos nem prévia.
- Salvar edição de imagem/vídeo troca os bytes no mesmo caminho de
  forma atômica e atualiza só `arquivoTamanhoBytes`: `data`,
  `position`, tag, nome e `atualizadoEm` ficam intactos, e as prévias
  (balão, miniatura, página do swipe) são invalidadas explicitamente
  para nenhuma tela mostrar o conteúdo antigo.

### RF35 (novo em 8.0) — Rascunho de edição da anotação persistido
Editar uma anotação (texto inline, lista de tarefas ou tabela) e sair
no meio **não perde a alteração parcial**: voltar, trocar de anotação,
de nota ou de tela, bloquear a nota ou fechar o app guarda um
**rascunho de edição persistido** por anotação
(`AnnotationEditDraft` em `EditDraftStore`, arquivo
`<conversationId>__<messageId>.annotation` fora do banco).

- Ao voltar à nota, a anotação continua **em estado de alteração**:
  texto reabre em edição a partir da alteração parcial; lista/tabela
  mostram o indicador de alteração pendente com continuar/cancelar,
  sem reabrir o editor sozinhas. **Salvar** grava pelo caminho de
  sempre e apaga o rascunho; **cancelar** volta ao original e apaga o
  rascunho. Excluir a anotação/nota apaga o rascunho junto; rascunhos
  de anotações que não existem mais são varridos na abertura.
- Em **nota protegida**, o rascunho é gravado **cifrado** com a chave
  da sessão (AES-256-GCM, como o texto da anotação) — nunca texto puro
  em disco. Sem chave na sessão, fica só em memória e nada é gravado
  (nem apagado: o arquivo cifrado existente pode ser a última cópia).
  Ao bloquear a nota, a cópia decifrada em memória é limpa e sobra só
  o arquivo cifrado. Ativar a senha apaga os rascunhos existentes.
- O rascunho de edição **nunca substitui** a anotação sem ação
  explícita de salvar, e não altera `data`/`position`/tag.
- Não confundir com o rascunho do compositor (RF02.1, texto ainda não
  enviado), com o rascunho de edição de arquivo (RF15, em nota
  protegida só em memória) e com o rascunho da Folha (RF27, idem).

### RF36 (novo em 8.0) — Operações pesadas sem teto, pílula de carregamento e ANR
Regra geral: o app suporta **qualquer quantidade e qualquer tamanho**
de arquivos/anotações — **sem teto arbitrário** (valores como 5 GB,
600 arquivos ou 10 GB de backup são ilustrativos, não limites). Os
únicos limites são os reais: **espaço livre do aparelho** e
**integridade** (tamanho real conferido contra o declarado, CRC,
parcial apagado em falha/cancelamento), mais os **limites técnicos
declarados** de análise em memória (RF31/RF34/RF37), sempre nomeados
na recusa.

- **Pílula de carregamento** (`BackgroundLoading`, overlay no
  `MaterialApp`): aviso **não bloqueante** na parte inferior que nasce
  quando uma operação pesada começa e morre quando a última termina —
  compartilhar volume grande, enviar/importar lote, mover/copiar/
  excluir em lote, encaminhar, receber compartilhamento, abrir arquivo
  grande, restaurar/criar nota de ZIP, salvar imagem/vídeo editado
  etc. Mostra rótulo e progresso **"N de M" monotônico** (nunca volta,
  nunca passa do total; fases em sequência somam na mesma barra) e,
  para arquivo único gigante, **progresso por bytes** ("1,2 GB de
  2,0 GB"). Operação aninhada (lote interno) não entra na lista
  visível: quem manda no rótulo/total é a externa. Não rouba toque
  (`IgnorePointer`), respeita teclado e área segura, e o token é
  encerrado em `finally` — erro/cancelamento nunca vazam o contador.
- **Anti-flicker de 300 ms**: operação instantânea não pisca a pílula;
  ao terminar, some imediatamente.
- **Aviso imediato ao selecionar**: quando o usuário já fez a escolha
  e a espera sem aviso é o próprio problema (o seletor fechou e o
  sistema ainda copia um arquivo gigante para o cache antes de
  devolver o caminho), a pílula nasce **antes de abrir o seletor**,
  imediata (`showImmediately`), para já estar na tela quando ele
  fecha — importar anexos, restaurar/criar nota de ZIP, inserir
  imagem na Folha e abrir item grande de ZIP seguem essa regra.
  Esperar o usuário (diálogo de confirmação, folha do sistema,
  seletor de destino) **não é carregamento**: a pílula morre antes e
  renasce na confirmação.
- **Concorrência**: texto digitado durante uma cópia em lote entra
  imediatamente; os arquivos do lote pousam depois dele, na ordem de
  seleção, quando a cópia termina. Temporários do próprio app
  (compartilhamento recebido, "Abrir com", restauração, ZIP) são
  **movidos**, não recopilados, quando já estão no armazenamento do
  app.
- **ANR ("aplicação não está respondendo") corrigido**: copiar vários
  GB em prioridade normal saturava CPU/flash competindo com a thread
  principal e gerava avisos repetidos de ANR mesmo com o app usável.
  As cópias nativas (compartilhamento/"Abrir com", gravação do backup
  no destino, recorte de vídeo e consulta de espaço livre) rodam em
  executores próprios de **prioridade de fundo**
  (`THREAD_PRIORITY_BACKGROUND`, seriais — duas cópias gigantes em
  paralelo só saturariam mais), fora da thread principal; o trabalho
  pesado em Dart (backup, restauração, análise de contêiner) roda em
  **isolate**, com progresso por bytes coalescido (rebuild da pílula/
  diálogo no máximo a cada ~100 ms, nunca um por item) e miniaturas
  de vídeo fora do caminho da rolagem. A interface continua
  respondendo ao toque durante a cópia inteira.

### RF37 (novo em 8.0) — ZIP qualquer vira nota; ZIP em fluxo; arquivo gigante e limites declarados
- **ZIP qualquer → nota**: na opção única do RF16, confirmado pelo
  usuário, qualquer ZIP vira uma **nota nova** (título = nome do ZIP
  sem `.zip`): arquivos viram anotações **na ordem das entradas**,
  **pastas viram envelopes aninhados** (inclusive pasta vazia, que
  vira envelope vazio; pasta implícita nasce na primeira aparição de
  algo dentro dela) e as **datas das entradas são preservadas** (a do
  envelope é a da pasta, ou a mais antiga entre os filhos; sem data
  válida, hoje). Nome duplicado em pastas diferentes (ou na mesma):
  todos entram, cada um com arquivo físico próprio. Caminho perigoso
  nunca escapa: segmentos `..`/`.`/vazios, barra inicial, letra de
  unidade e barras invertidas são sanitizados (`../fora.txt` entra
  como `fora.txt` na raiz) e **link simbólico nunca entra** nem é
  seguido. Entradas inseguras pedem confirmação com esse aviso antes.
- **Escritor/leitor ZIP próprios, em fluxo** (`lib/backup/zip_writer.dart`
  e `zip_reader.dart`): memória constante qualquer que seja o tamanho,
  **Zip64** quando tamanho/offset/quantidade passam do limite clássico
  — sem teto de tamanho nem de entradas. O escritor grava método
  *store* (sem compressão) em **leitura única** (2026-12-28): cada
  arquivo é lido uma vez só, com cabeçalho local de CRC/tamanhos
  zerados e bit 3 (data descriptor), CRC32 calculado durante a
  cópia e descritor com assinatura + CRC + tamanhos reais após os
  dados (tamanhos em 8 bytes na entrada zip64 pelo tamanho, 4 nos
  demais casos); o diretório central carrega os valores reais. O
  manifesto, já em memória, vai com cabeçalho completo, sem
  descritor. Backup antigo de duas passadas continua restaurando.
  Risco declarado: descompactador antigo que lê em fluxo sequencial
  pode tropeçar no descritor — conferir abrindo o backup gerado em
  gerenciador de arquivos/Explorer. O leitor lê a estrutura do diretório
  central (só metadados) e extrai cada entrada em fluxo, com progresso
  por bytes, teto de saída conferido **durante** a extração (zip-bomb
  que mente no tamanho declarado é abortado no meio, parcial apagado)
  e CRC32/tamanho real conferidos ao fim. Métodos de extração:
  *store* e *deflate*; outro método (bzip2, lzma...) ou ZIP com senha
  vira erro claro nomeando o arquivo. Existem porque o `archive`
  4.1.0 fixado segurava a entrada inteira em memória no caminho de
  backup/restauração — mídia gigante estourava a RAM e o Android
  matava o processo sem exceção. O pacote `archive` continua usado na
  Folha (`.folha`) e na leitura de contêineres pequenos já extraídos.
- **Arquivo gigante internamente**: uma anotação pode guardar um
  arquivo de vários GB e uma nota pode ter milhares de anotações:
  anexar, compartilhar, encaminhar, fazer backup, restaurar, criar
  nota de ZIP e abrir no explorador de ZIP funcionam em fluxo, com
  conferência de espaço livre **antes** de escrever (handshake: quem
  chama responde se cabe), progresso por bytes e cancelamento que
  apaga parciais. Nada disso carrega o arquivo inteiro em memória.
- **Limites técnicos declarados** (os únicos tetos, sempre nomeados na
  recusa, com saída para outro app quando aplicável):
  - manifesto do backup: **128 MB** (`maxManifestBytes`) — ele é
    analisado em memória; mídia e quantidade de arquivos não têm teto;
  - conteúdo analisado dos visualizadores XLSX/DOCX/EPUB/PPTX:
    **64 MB** (soma das entradas usadas; imagem embutida acima de
    16 MB vira aviso no lugar) — RF31;
  - SVG exibido internamente: **8 MB** — RF13;
  - imagem para editar: **64 MB** — RF34;
  - arquivo `.folha` para abrir/editar/miniatura: **64 MB** (manifesto
    da folha 16 MB, imagem embutida 32 MB, total descomprimido
    128 MB, 512 entradas) — RF27;
  - texto/código/Markdown/CSV exibido: início até **1 MB**, com aviso;
    destaque de sintaxe até 150 KB — RF13;
  - extração de ZIP: só *store*/*deflate*, sem senha (acima).

### RF38 (novo em 8.0) — Busca avançada por tamanho/miniatura; extrair ZIP na nota
- **Ordenar por tamanho**: resultados da busca avançada ordenam por
  envio/posição, alfabética ou **tamanho (espaço ocupado)**,
  crescente/decrescente pelo mesmo gesto (toque no ativo inverte).
  Tamanho: arquivo/Folha = tamanho real gravado no banco; texto
  (checklist/tabela inclusos) = bytes UTF-8 do conteúdo; envelope =
  nome + soma recursiva do conteúdo. Desconhecido (arquivo antigo sem
  tamanho no banco) vai sempre para o fim, nas duas direções.
- **Tamanho ao lado da data** de cada resultado, formatado
  (B/KB/MB/GB); desconhecido mostra só a data.
- **Miniatura no resultado** (64×64): foto e vídeo com prévia real,
  Folha com sua miniatura, documento/áudio com ícone+formato,
  texto/envelope com ícone do tipo, todos no mesmo espaço. A busca é
  dentro da nota aberta (desbloqueada se protegida); nada é revelado
  fora desse perímetro. Na seleção múltipla a miniatura continua
  visível e a marcação de selecionado fica na lateral direita do
  item, em espaço fixo que não desloca o conteúdo.
- **Pré-visualização pela miniatura**: tocar na miniatura mostra a
  informação/conteúdo da anotação sem levar para a posição dela na
  nota — arquivo no visualizador interno de sempre, Folha na própria
  Folha, texto (checklist/tabela inclusos) e envelope em folha
  inferior só de leitura; voltar retorna à lista no mesmo ponto,
  ordenação e seleção. Vale também no modo seleção (selecionar é
  pelo item e pela marcação à direita); tocar no resto do item
  continua levando à posição na nota. Dentro da pré-visualização,
  **Mostrar na nota** (menu ⋮ da mídia) fecha a pré-visualização e a
  lista e leva para a nota rolando até a anotação destacada, no
  contêiner certo — o pedido atravessa a lista de resultados.
- **Extrair na nota**: dentro de um ZIP aberto a partir de uma nota, o
  menu ⋮ oferece **"Extrair na nota"** — extrai o conteúdo da pasta
  atual navegada (raiz = ZIP inteiro) para a mesma nota e nível de
  envelope do ZIP, pastas virando envelopes aninhados, datas e ordem
  preservadas, com confirmação (contagens/tamanho), pílula por bytes,
  cancelamento pelo próprio ⋮ e rollback se falhar/cancelar. ZIP sem
  nota de origem ("Abrir com") não oferece a opção.

### RF39 (novo em 8.0) — Quadro de horários e gerenciar permissões
- **Quadro de horários**: ícone no cabeçalho do calendário alterna
  calendário ↔ quadro. Tabela de rotina semanal fixa, segunda a
  domingo, cada linha de horário ajustável uma a uma em
  "Ajustar horários" (adicionar, remover — mínimo uma — e pôr o
  horário que quiser, duplicata recusada; sem horário de fim —
  a última linha dura até as 24:00 e "Fora da faixa" é só antes
  da primeira linha; padrão linhas 06:00–20:00 de 2 em 2 horas,
  e a grade gerada
  pelo ajuste antigo de início/fim/intervalo vira a lista
  inicial sem perder nada). Remover a linha de um item/marcação
  não apaga o dado: cai na linha anterior que o contém ou na
  faixa "Fora da faixa". Sem dica no topo, a grade usa a tela.
  Tocar numa
  célula vazia cria item; tocar no item edita/exclui, em
  formulário padrão só com título, detalhes (texto livre opcional)
  e cor — dia e horário vêm da célula tocada e ficam fixos ao
  editar; mover é segurar e arrastar o item para outro dia e/ou
  linha (duração mantida, destino destacado, soltar fora volta
  sem mudar; toque curto continua editando e arrastar sem segurar
  continua rolando a grade; sem rolagem automática na borda).
  Bloco na
  célula não mostra horário (a posição na grade já diz): título
  principal e detalhes discretos numa linha, se houver; lembrete
  do calendário idem, sem hora no bloco. Item do quadro **não**
  aparece no calendário e não gera notificação. Marcações do
  calendário **aparecem** no quadro como lembrete no dia
  correspondente da semana exibida (navegável anterior/hoje/
  próxima; recorrência expandida; sem horário e fora da faixa em
  faixas próprias no topo da coluna); tocar abre os detalhes da
  marcação como no calendário, sem revelar nota protegida.
  Marcação pode ser arrastada (segurar e arrastar) em qualquer
  estado — com horário, sem horário ou fora da faixa — para
  mudar de horário como quiser, mas só dentro da **mesma data**:
  linha atribui o horário dela e a faixa "Sem horário" (sempre
  visível, mesmo vazia) tira o horário. É a mesma marcação, o
  calendário reflete e os lembretes acompanham; recorrente muda
  só aquela ocorrência. Soltar em outra data ou na faixa "Fora
  da faixa" volta sem mudar nada, com aviso. Quadro é
  global do aparelho (JSON em preferências, sem migração de banco) e
  **não** entra no backup de nota, que é por nota.
- **Gerenciar permissões** (Configurações): lista todas as
  permissões declaradas no manifesto (câmera, microfone,
  notificações, alarmes exatos, biometria, arquivos no Android 12
  ou anterior, iniciar com o aparelho, vibrar) com para que serve e
  estado real (ativa/negada/não se aplica). Ativar pede pelo fluxo
  do sistema; desativar é nas configurações do sistema (o Android
  não deixa a aplicação revogar a própria permissão), com atalho
  direto e estado atualizado ao voltar. Permissões normais são
  sempre ativas; alarmes exatos têm tela própria do sistema. Abrir
  a tela não pede permissão nenhuma. Canal nativo próprio, sem
  dependência nova.

---

## Requisitos não funcionais

### RNF01 — Offline-first *(alterado em 5.2)*
O aplicativo funciona totalmente e prioritariamente offline, sem depender de
conexão com internet para nenhuma funcionalidade essencial, incluindo
captura/seleção de mídia e leitura de arquivos já anexados.

**Novo em 5.2 — compartilhamento:** a recepção e o envio de
compartilhamento entre apps no mesmo aparelho ocorrem via `Intent` do
Android; o Envelo Notes **nunca abre conexão**. O **manifest de release** não
declara `INTERNET` (o template Flutter inclui `INTERNET` em debug/profile
para hot reload — aceitável, mas o release não). Verificar com
`aapt dump permissions` no APK de release.

### RNF02 — Simplicidade e performance de interface
Interface no padrão de um app de anotações (lista de balões + campo de
composição fixo com atalho para anexar arquivo).

**Novo em 8.0:** padrões de interface únicos nas duas orientações —
cabeçalho padrão de formulário/diálogo, avisos no topo com teto de
4 s que morrem ao trocar de tela/aba, pílula de carregamento não
bloqueante para operação pesada e aviso imediato ao selecionar arquivo
grande (RF32/RF36). Ícone em todo item de escolha/opção (RF28).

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

**Novo em 8.0:** nenhuma operação pesada tem teto arbitrário de
quantidade/tamanho; o limite é espaço livre + integridade, com
trabalho em fluxo/isolate, prioridade de fundo nas cópias nativas e
progresso por bytes — sem ANR durante cópia de vários GB (RF36/RF37).
Limites técnicos de análise em memória são declarados e nomeados na
recusa.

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

Anotação (antiga Linha, generalizada)
- id
- conversa_id
- envelope_id (nullable — FK para a Anotação que representa o envelope pai)
- tag_id (nullable — no máximo uma Tag por Anotação)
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

`Anotação.tag_id` é uma FK simples (1:N — uma Tag pode estar em várias
Anotações, mas cada Anotação aponta para no máximo uma Tag), o que dispensa
tabela associativa.

O conteúdo de uma Nota é reconstruído ordenando as Anotações por
`position`. Cada Anotação é criada, editada ou excluída por operação direta
sobre seu `id`. O rascunho continua persistido separadamente, sem afetar as
Anotações já enviadas.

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
Na v8.0 o formato **continua 4** e o schema **continua v7**: checklist/
tabela são texto na própria anotação (RF30), idioma/estilos são
preferência local e rascunho de edição é arquivo fora do banco — nada
disso pede coluna/tabela nova.

Fora do banco (não são modelo de nota e não vão no backup de nota):

- **Preferências** (`AppSettings` em `shared_preferences`): tema,
  paleta, AMOLED, fonte, visualização padrão, ocultar nome de mídia,
  mídia em miniatura, ordenação/modo da lista, estilo, cor
  personalizada legada, **idioma**, **estilos personalizados salvos**
  (nome + cor ARGB por elemento: fundo, texto, botão, balão, destaque)
  e estilo ativo.
- **Rascunhos de edição** em `edit_drafts/` (suporte do app): arquivo
  de texto (`<messageId>.draft`, RF15) e de anotação
  (`<conversationId>__<messageId>.annotation`, RF35 — JSON puro em nota
  comum, JSON cifrado em nota protegida); rascunho da Folha em
  `FolhaDraftStore` (RF27).
- **Posições de leitura** em `shared_preferences`: marcador de PDF por
  caminho do arquivo (`pdf_bookmark_...`) e posição do EPUB por
  caminho (`epub_pos_...`, capítulo:bloco).
- **Checklist/tabela**: nenhum registro próprio — são o
  `conteudo_texto` da anotação em markdown simples (RF30).

### Invariantes (v8.0)

Os invariantes 1–46 das versões anteriores continuam válidos, com as
correções da v8.0 nos itens 36, 37, 67 e 70. A lista abaixo consolida
os itens 15–97; os itens 47–61 foram acrescentados na versão 6.0, os
62–77 na versão 7.0 e os 78–97 na versão 8.0.

15. Encaminhar gera **novo `id`** e **novo arquivo físico** por anotação;
    nenhum arquivo é referenciado por mais de uma Anotação.
16. Ações em lote seguem a ordem de `position`, nunca a ordem de seleção
    (exceção: importação em lote, que segue a ordem de seleção do picker).
17. A seleção é descartada quando a Nota bloqueia.
18. `appendMessages` é atômico por chamada: ou todas as anotações entram, ou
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
23. Toda anotação (de texto ou anexo) criada por `appendMessages` (seja por
    importação em lote, encaminhamento ou recepção de compartilhamento)
    passa pelo **mesmo caminho de cifragem** de uma anotação enviada
    individualmente: em Nota protegida, os metadados cifráveis são
    cifrados via `_encodeForStorage`; bytes de mídia continuam em claro
    (D7).
24. O **`⋮` do AppBar** é o ponto único de ações em lote na Nota: em
    seleção, ele sobrepõe o menu normal (Pesquisar/Gerenciar tags). Fora da
    seleção, o menu normal é restaurado.
25. Receber compartilhamento de outro app **não** cria registro
    intermediário: o payload (texto + arquivos) é materializado direto em
    Anotações do destino. Se o usuário cancelar, nada é gravado.
26. Encaminhar e receber compartilhamento **não abrem conexão de rede**.
    Todos os bytes (entrada e saída) circulam apenas no filesystem local.
27. O **manifest de release** não declara `INTERNET`. Compartilhar com
    outros apps é comunicação entre apps do aparelho via `Intent`.
28. Excluir uma Nota **não afeta** anotações encaminhadas para outras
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
35. O visualizador é somente leitura: não altera anotação, arquivo, `data`,
    `position` nem `atualizadoEm`. Abrir app externo usa `shield.run`.
36. A "playlist" do swipe contém apenas **foto (imagem/SVG) e vídeo**
    do mesmo contêiner da própria Nota (raiz ou envelope), decifradas
    via `getAttachmentMessages`, em ordem de `position`; áudio abre
    sozinho. Se a montagem falhar, abre só a anotação tocada. O foco
    (tela cheia) se conserva ao deslizar e sair da tela restaura as
    barras do sistema.
37. O visualizador não abre conexão de rede: imagem remota não é
    baixada e link de site abre no **aplicativo externo** via
    `url_launcher` (quem acessa é o outro app; o release continua sem
    `INTERNET`).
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
46. `ExternalViewerScreen` não persiste a anotação sintética; apenas a ação
    explícita de salvar cria uma anotação.
47. O visualizador é somente leitura; a edição ocorre em tela separada.
48. Salvar edição de arquivo altera apenas os bytes e `arquivoTamanhoBytes`;
    não altera `data`, `position`, `tagId` ou `atualizadoEm`.
49. Rascunho de edição nunca substitui o arquivo sem ação explícita de salvar.
50. Restauração gera ids novos, é atômica e não deixa arquivos órfãos.
51. Temporários de backup/restauração são apagados ao final e varridos na
    inicialização.
52. Backup e restauração não abrem conexão de rede.
53. Um envelope nunca é descendente de si mesmo.
54. Excluir envelope, anotação ou nota exclui toda a subárvore e seus
    arquivos físicos.
55. Mover item para envelope não altera `position`, `data`, `tagId` nem
    `atualizadoEm`.
56. Conteúdo de nota protegida nunca é persistido em `CalendarMarks`.
57. Excluir anotação, envelope ou nota exclui marcações vinculadas na
    mesma transação.
58. Prévia de marcação vinculada a nota protegida só é revelada após
    desbloqueio.
59. Notificação de nota protegida nunca contém título ou prévia sensível.
60. Alterações e exclusões de marcações reagendam ou cancelam lembretes.
61. O APK de release não declara a permissão `INTERNET`.
62. Fixar, ordenar e trocar o modo de exibição da lista **não alteram**
    dados de nota nem `atualizadoEm`.
63. A prévia de nota protegida na lista **nunca decifra** conteúdo.
64. Nota com título automático, sem anotações e sem rascunho é
    descartada; **qualquer rascunho, anotação ou renomeação impede o
    descarte**. O descarte vale só para notas criadas por "+" que
    continuam com o título automático.
65. A home bar existe **apenas nas telas raiz** das abas; telas empilhadas
    a cobrem.
66. Modo de visualização e ocultar nome de mídia **não alteram** dados de
    anotação; só afetam a renderização.
67. Em nota protegida, rascunho de edição de **arquivo** e rascunho da
    **Folha** não são gravados em disco em texto puro (ficam só em
    memória). O rascunho de edição da **anotação** (RF35) é a exceção
    desenhada: grava **cifrado** com a chave da sessão, nunca em claro;
    sem chave, só em memória.
68. O arquivo da folha usa caminho relativo, passa por `MediaStorage` e
    `appendMessages`, e é substituído de forma atômica.
69. Preferências (tema, fonte, ordenação, modos) são locais; nenhuma abre
    conexão de rede.
70. A edição inline **persiste a alteração parcial** ao sair da edição
    (rascunho de edição, RF35): voltar continua de onde parou, salvar
    grava e apaga o rascunho, cancelar volta ao original e apaga o
    rascunho. Nada é gravado na anotação sem salvar.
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
78. Nome de exibição é **Envelo Notes** (completo) e o vocabulário da
    interface é **nota/anotação**; idioma (Sistema/PT/EN/ES/FR) é
    preferência local e trocar de idioma não altera dados de nota.
79. Checklist e tabela são **texto na própria anotação** (markdown
    simples): sem tipo/coluna nova, valem cifra, backup, busca e
    prévia de texto; tocar edita como lista/tabela, nunca como texto
    cru.
80. Swipe do visualizador é **só foto/vídeo** do mesmo contêiner;
    áudio e documentos abrem sozinhos. Marcador de PDF e posição de
    EPUB são por caminho do arquivo, fora do banco e do backup.
81. Busca dentro do arquivo e link clicável **não alteram** o arquivo
    nem a anotação; link abre fora do app e o release continua sem
    `INTERNET`.
82. Visualizador de contêiner (XLSX/DOCX/EPUB/PPTX/ZIP) lê a estrutura
    do diretório central e só extrai, em fluxo, as entradas que
    analisa; conteúdo analisado acima de **64 MB** recusa nomeando o
    limite e imagem embutida acima de **16 MB** vira aviso no lugar.
83. Horizontal é só renderização/geometria (trilho lateral, calendário
    marcações à esquerda/mês à direita, lista em 2 colunas, grade
    3–5, nota em coluna de até 820 px); formulário usa o cabeçalho
    padrão nas duas orientações e **nunca** `AppBar` como título de
    diálogo; aviso fica no topo, teto de 4 s, morre ao trocar de
    tela/aba e na horizontal ocupa 27,5% da largura na metade direita.
84. Foto/vídeo entra na nota só após **prévia confirmada** na câmera
    interna; refazer descarta o arquivo. Câmera do sistema é fallback
    e a recuperação de captura perdida continua existindo para ela.
85. Menu `⋮` da mídia: editar (imagem/vídeo), mostrar na nota,
    compartilhar e excluir dependem da anotação; salvar edição troca
    os bytes no mesmo caminho atomicamente e muda só
    `arquivoTamanhoBytes`, com prévias invalidadas explicitamente.
86. Imagem editada salva em **PNG no mesmo arquivo** (GIF vira o
    primeiro quadro) e acima de **64 MB** não edita; vídeo recortado
    é **MP4 no mesmo arquivo**, sem re-encodar, começando no
    quadro-chave anterior ao início pedido, com a duração real
    mostrada antes de salvar. Falha não toca no original.
87. Rascunho de edição da anotação nunca substitui a anotação sem
    salvar; em nota protegida grava cifrado (sem chave, só memória),
    a cópia decifrada em memória é limpa ao bloquear e excluir
    anotação/nota apaga o rascunho.
88. Operação pesada **não tem teto arbitrário** de quantidade/tamanho:
    o limite é espaço livre + integridade, mais os limites técnicos
    declarados de análise em memória, sempre nomeados na recusa.
89. Pílula de carregamento nasce com a operação e morre com a última;
    progresso é monotônico (fases somam, nunca reiniciam), operação
    aninhada não aparece, anti-flicker de 300 ms vale para operação
    rápida e seleção de arquivo grande usa aviso **imediato** (nasce
    antes do seletor). Esperar o usuário não é carregamento.
90. Cópia nativa pesada roda em executor serial de **prioridade de
    fundo**, fora da thread principal; trabalho pesado em Dart roda
    em isolate, com progresso por bytes coalescido — sem ANR durante
    cópia de vários GB.
91. Backup: destino (compartilhar/salvar) é escolhido **antes** de
    gerar o ZIP; cancelar apaga o parcial (inclusive documento vazio
    do seletor) e o aviso final diz se salvou, compartilhou ou não
    enviou.
92. Entrada de ZIP é **opção única**: backup válido restaura direto;
    ZIP qualquer ou inseguro só cria nota após confirmação; cancelar
    não cria nada.
93. Backup legítimo **recompactado** continua reconhecido: pasta vazia
    segura, prefixo `./` e lixo de compactador (`.DS_Store`,
    `__MACOSX/...`) são ignorados; arquivo de verdade fora da
    estrutura do backup cai na pergunta de criar nota.
94. ZIP qualquer vira nota na **ordem das entradas**, pastas como
    **envelopes aninhados** (vazia inclusive) e **datas preservadas**;
    caminho perigoso é sanitizado para dentro da nota e link
    simbólico nunca entra nem é seguido.
95. Escritor/leitor ZIP próprios são **em fluxo**, memória constante e
    Zip64; extração aceita *store*/*deflate*, recusa senha e outro
    método nomeando o arquivo, confere tamanho real durante a
    extração e CRC ao fim, e apaga parcial em qualquer falha.
96. Arquivo gigante dentro da nota funciona em fluxo de ponta a ponta
    (anexar, compartilhar, backup, restaurar, ZIP→nota, explorador),
    com espaço livre conferido antes de escrever e progresso por
    bytes; temporário do app é **movido**, não recopilado.
97. Limites técnicos declarados: manifesto de backup **128 MB**;
    análise de contêiner **64 MB** (imagem embutida 16 MB); SVG
    **8 MB**; edição de imagem **64 MB**; `.folha` **64 MB**
    (manifesto 16 MB, imagem 32 MB, total 128 MB, 512 entradas);
    texto exibido 1 MB e destaque de sintaxe 150 KB.


---

## Metodologia de desenvolvimento

| Sprint | Entrega |
|---|---|
| 0 — Fundação | Migração de schema (Linha → Anotação), tela inicial de Notas, CRUD de Nota |
| 1 — Nota de texto | Editor estilo mensageria, rascunho persistente, envio de anotação de texto como unidade única, datação automática, edição de conteúdo sem alterar data, edição manual de data |
| 2 — Anexos de mídia | Seleção/captura de imagem, vídeo, áudio e documento; armazenamento de arquivo no filesystem + metadados no banco; renderização de miniaturas |
| 3 — Tags | Gesto de arrastar (swipe) para definir/substituir a tag da anotação; CRUD de Tag; exibição da seta colorida na anotação |
| 4 — Busca e filtros | Busca de Nota por nome (tela inicial); busca por texto, data, tipo de arquivo e tag dentro da Nota, combináveis |
| 5 — Criptografia | Senha de acesso por Nota (bloqueio/desbloqueio da Nota inteira) |
| 6 — Polimento | Performance com mídia pesada, robustez offline, paginação, `position` esparsa, cache de plaintext, re-bloqueio em background (Z1) |
| 7 — Seleção, múltiplas mídias e compartilhamento | Seleção de anotações na Nota com ações em lote; importação de múltiplas mídias; encaminhar; compartilhar para outros apps; receber compartilhamento; `AppLockShield` |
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
| 15 — Calendário I | Marcações ligadas a anotações e marcações avulsas, editor e abertura da anotação marcada |
| 16 — Calendário II | Recorrência, lembretes locais, permissões Android e notificações protegidas genéricas |
| 17 — Consolidação | Especificação v6.0, mapa e bússola atualizados, revisão Android e validação da suíte |
| 18 — Editor de anotação e seleção | Editor de texto em tela cheia com desfazer/refazer e listas em texto puro; contagem de seleção na AppBar *(editor substituído pela edição inline na v7.0 — ver RF20)* |
| 19 — Home bar e Configurações | `MainShell` (Calendário · Notas · Eu), tela Eu com tema, paleta, AMOLED, fonte e padrões de visualização |
| 20 — Lista de notas e nota sem título | Schema v7 (4 colunas em `Conversations`); fixar, ordenação, lista/grade/detalhes, prévia; título automático, banner e descarte de vazia |
| 21 — Visualização da nota | Modo Caderno, ocultar nome de foto/vídeo/folha, backup formato 4 |
| 22 — Pop-up universal no calendário | `MessageContentView` reutilizável por tipo de anotação |
| 23 — Folha I | Modelo `.folha` (ZIP), editor com desenho e canvas infinito |
| 24 — Folha II | Caixas de texto e imagens; colar da área de transferência **não** implementado (plugin não aprovado) |
| 25 — Folha III | Balão com miniatura, encaminhar/compartilhar PNG, backup, nota protegida |
| 26 — Consolidação | Especificação v7.0, mapa e bússola atualizados; suíte completa verde; smoke test de upgrade v6→v7; APK de release sem `INTERNET` |
| Pós-26 — Nome, vocabulário e idiomas | Envelo Notes como nome definitivo; nota/anotação na interface; Sistema/PT/EN/ES/FR no app inteiro, Termos e Sobre; estilos Personalizado por elemento com estilos salvos, paletas só sob o Padrão (RF28–RF29) |
| Pós-26 — Checklist, tabela e visualizadores | Lista de tarefas e tabela dentro da anotação; XLSX/XLSM, DOCX, EPUB, PPTX, ZIP e HTML internos; busca dentro do arquivo; links clicáveis; PDF com marcador, busca, barra de páginas e modo leitura; swipe só foto/vídeo com foco persistente (RF30–RF31) |
| Pós-26 — Horizontal e padrões | Trilho lateral, calendário lado a lado, lista/grade e coluna da nota adaptados; cabeçalho padrão de formulário/diálogo; avisos no topo com teto de 4 s (RF32) |
| Pós-26 — Câmera e edição de mídia | Câmera interna com prévia/confirmar; menu `⋮` da mídia; editar imagem (girar/inverter/cortar/desenhar, PNG) e vídeo (recorte nativo por quadro-chave, MP4); mostrar na nota/compartilhar/excluir (RF33–RF34) |
| Pós-26 — Rascunho de edição | Alteração parcial de texto/lista/tabela persistida, cifrada em nota protegida; rascunho do compositor cifrado em nota protegida (RF35) |
| Pós-26 — Pesado, backup e ZIP | Sem teto arbitrário, pílula de carregamento com aviso imediato, ANR corrigido (prioridade de fundo/progresso por bytes); backup compartilhar ou salvar no dispositivo; opção única de ZIP, ZIP qualquer→nota com envelopes e datas, recompactado reconhecido, escritor/leitor ZIP em fluxo e limites declarados (RF36–RF37) |
| 8.0 — Consolidação | Especificação v8.0 atualizada para o estado real conferido no código; schema continua v7 e backup continua formato 4 |

---

## Stack técnica sugerida

- **State management:** Riverpod *(mantido)*
- **Banco de dados local:** SQLite via `drift` *(mantido)*
- **Armazenamento de arquivos:** sistema de arquivos local via
  `path_provider`, referenciado por caminho no banco; temporários de
  compartilhamento em `share_tmp/` (novo em 5.2)
- **Seleção/captura de mídia:** `image_picker` (galeria múltipla;
  câmera do sistema só como fallback), **`camera`** (câmera interna
  com prévia, RF33), `file_picker` (documentos e áudio, múltiplos),
  `record` (áudio)
- **Gesto de arrastar para tag:** `flutter_slidable` (ou `Dismissible`
  customizado) sobre cada balão de anotação *(mantido)*
- **Gesto de reordenar:** long-press + arrasto (implementação própria, O(1)
  com `position` esparsa — Sprint 6)
- **Seleção múltipla + ações em lote:** `⋮` do AppBar com sobrecarga
  (novo em 5.2); barra de seleção do `SearchResultsScreen` continua
  funcionando
- **Compartilhar para fora:** `share_plus` (novo em 5.2)
- **Backup ZIP:** escritor/leitor ZIP **próprios em fluxo**
  (`lib/backup/zip_writer.dart`, `zip_reader.dart`; memória constante,
  Zip64, *store*/*deflate* na leitura) para backup/restauração/
  ZIP→nota/contêineres (formatos 1–4, atual 4); `archive` continua na
  Folha (`.folha`) e em contêiner já extraído. Plano ZIP→nota puro em
  `lib/backup/zip_note_plan.dart`.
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
- **Código nativo próprio (`MainActivity`, Kotlin):** canais
  `arquivo/share_in` e `arquivo/open_with` (receber compartilhamento e
  "Abrir com", cópia de `content://` via `ContentResolver`),
  `simple_notes/storage` (espaço livre via `StatFs` fora da thread
  principal), `simple_notes/video_trim` (recorte de vídeo
  `MediaExtractor`/`MediaMuxer`, sem re-encodar) e
  `simple_notes/save_document` (salvar backup via
  `ACTION_CREATE_DOCUMENT`/SAF pela Activity Result API, gravação em
  fluxo). Executores seriais de **prioridade de fundo**
  (`THREAD_PRIORITY_BACKGROUND`) para cópia, gravação, recorte e
  espaço livre (RF36). O plugin `receive_sharing_intent` foi removido.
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
- **Visualizador de anexos (5.4, expandido na 8.0):** `video_player`
  (vídeo e áudio, ExoPlayer no Android), `pdfrx` (PDF, PDFium, com
  marcador/busca/modo leitura próprios), `flutter_markdown_plus`
  (Markdown), `flutter_highlight` (destaque de sintaxe) e `flutter_svg`
  (SVG). Imagem/GIF via `Image.file` nativo; CSV, XLSX/XLSM, DOCX,
  EPUB, PPTX, HTML e explorador de ZIP com **parsers próprios** sobre
  o leitor ZIP em fluxo, análise em isolate e busca dentro do arquivo
  (`FileSearchBar`/`FileSearchState`); links clicáveis via
  **`url_launcher`** (abre fora do app, sem `INTERNET`).
- **Idiomas (novo em 8.0):** textos próprios em `lib/l10n/`
  (`tr()` + `AppStrings`), `flutter_localizations` para os widgets do
  Material e locale do calendário conforme o idioma; sem pacote de
  tradução novo.
- **Texto estruturado e rascunho de edição (novo em 8.0):**
  `structured_text.dart` (checklist/tabela em markdown simples, sem
  dependência nova) e `AnnotationEditDraft` no `EditDraftStore`
  (cifrado em nota protegida).
- **Horizontal, avisos e carregamento (novo em 8.0):**
  `landscape_form_dialog.dart` (cabeçalho padrão, formulário em tela
  cheia na horizontal), `top_notices.dart` (avisos no topo, teto de
  4 s) e `background_loading.dart` (pílula não bloqueante com
  progresso monotônico/por bytes e aviso imediato).
- **Edição de mídia (novo em 8.0):** imagem com `dart:ui` próprio
  (`image_editor_screen.dart`, lógica pura em
  `media/media_edit_logic.dart`, saída PNG); vídeo com recorte nativo
  no `MainActivity` (acima), saída MP4 por quadro-chave. Nenhum pacote
  de edição novo.
  
---

## Estrutura de diretórios

```text
lib/
├── main.dart                     # Photo Picker do Android ligado
├── app.dart                      # EnveloNotesApp: MaterialApp (título
│                                 # Envelo Notes, locale PT/EN/ES/FR),
│                                 # avisos no topo + pílula de
│                                 # carregamento no builder; home:
│                                 # LockOnBackground >
│                                 # CalendarNotificationGate >
│                                 # LostCaptureGate > ShareReceiverGate >
│                                 # OpenWithGate > MainShell
│
├── l10n/                         # novo em 8.0 — quatro idiomas (RF29)
│   ├── app_strings.dart          # idioma ativo, textos de Configurações
│   ├── translations.dart         # tr(): PT -> EN
│   ├── translations_es.dart      # PT -> ES
│   └── translations_fr.dart      # PT -> FR
│
├── theme/
│   └── app_theme.dart            # AppTheme (paletas só do Padrão,
│                                 # CARVOAK claro Creme/escuro Carvão,
│                                 # Personalizado por elemento, AMOLED)
│
├── database/
│   ├── app_database.dart         # drift, schema v7, migrações
│   ├── app_database.g.dart       # gerado pelo drift_dev
│   └── tables.dart               # Conversations, Messages, Tags,
│                                 # CalendarMarks, MarkReminders;
│                                 # MessageType.folha = índice 6
│
├── backup/
│   ├── backup_manifest.dart      # formato 4 (aceita 1–4), validação,
│   │                             # entrada ignorável de recompactado
│   ├── zip_writer.dart           # novo em 8.0 — escritor ZIP em fluxo
│   ├── zip_reader.dart           # novo em 8.0 — leitor ZIP em fluxo
│   └── zip_note_plan.dart        # novo em 8.0 — ZIP qualquer -> nota
│
├── folha/
│   ├── folha_document.dart       # modelo, manifest.json v1, ZIP, limites
│   ├── folha_thumbnail.dart      # miniatura, FolhaPaperFrame, PNG
│   └── folha_draft_store.dart    # rascunhos (só memória se protegida)
│
├── calendar/
│   ├── calendar_mark.dart
│   ├── mark_preview.dart
│   └── recurrence.dart
│
├── media/                        # novo em 8.0
│   ├── media_cache.dart          # versão/invalidação de prévias
│   ├── media_edit_logic.dart     # menu da mídia, corte, recorte (puro)
│   └── video_thumbnail_service.dart
│
├── models/
│   ├── conversation.dart
│   ├── message.dart
│   └── tag.dart
│
├── repositories/
│   ├── conversation_repository.dart  # nota + anotação + appendMessages
│   │                                 # + encaminhar + *Many em blocos
│   │                                 # de 500 + rascunhos cifrados
│   ├── calendar_repository.dart
│   ├── settings_repository.dart      # AppSettings (idioma, estilos
│   │                                 # salvos por elemento, paletas...)
│   ├── new_message.dart              # entrada do appendMessages
│   └── tag_repository.dart
│
├── storage/
│   └── media_storage.dart        # salvar/mover/ler/excluir, espaço livre
│
├── security/
│   ├── password_crypto.dart      # AES-256-GCM, PBKDF2
│   ├── app_lock_shield.dart      # escudo de auto-bloqueio
│   ├── biometric_storage_keys.dart
│   ├── biometric_unlock.dart
│   └── unlock_flow.dart
│
├── services/
│   ├── attachment_service.dart   # pickers + aviso imediato ao selecionar
│   ├── share_service.dart        # preparar/compartilhar + share_tmp
│   ├── backup_service.dart       # backup compartilhar/salvar, restaurar,
│   │                             # criar nota de ZIP (isolates, fluxo)
│   ├── edit_draft_store.dart     # rascunho de arquivo + de anotação
│   ├── notification_scheduler.dart
│   ├── open_with_receiver.dart   # canal arquivo/open_with
│   ├── share_receiver.dart       # canal arquivo/share_in
│   └── video_trim_service.dart   # novo em 8.0 — canal video_trim
│
├── search/
│   ├── message_filter.dart
│   ├── message_search.dart
│   └── word_search_session.dart  # busca por palavra, ocorrências
│
├── providers/
│   ├── conversation_providers.dart
│   ├── security_providers.dart
│   ├── notification_providers.dart
│   ├── settings_provider.dart
│   └── tag_providers.dart
│
├── screens/
│   ├── main_shell.dart           # barra inferior / trilho lateral
│   ├── home_screen.dart          # lista de notas, backup, ZIP único
│   ├── chat_screen.dart          # nota aberta (anotações, envelopes)
│   ├── tags_screen.dart
│   ├── settings_screen.dart      # tela Eu (idioma, estilos, Termos...)
│   ├── terms_about_screens.dart  # Termos de Uso e Sobre (4 idiomas)
│   ├── search_results_screen.dart
│   ├── destination_picker_screen.dart
│   ├── file_viewer_screen.dart   # visualizador + menu ⋮ da mídia;
│   │                             # + ExternalViewerScreen (Abrir com)
│   ├── file_editor_screen.dart   # editor textual e rascunhos
│   ├── image_editor_screen.dart  # novo em 8.0 — editar imagem
│   ├── video_trim_screen.dart    # novo em 8.0 — recortar vídeo
│   ├── camera_capture_screen.dart # novo em 8.0 — câmera interna
│   ├── folha_editor_screen.dart
│   ├── calendar_screen.dart
│   ├── calendar_mark_editor.dart
│   └── calendar_settings_screen.dart
│
├── widgets/
│   ├── message_bubble.dart
│   ├── chat_message_row.dart
│   ├── notebook_entry.dart
│   ├── inline_text_editor.dart
│   ├── structured_text.dart      # novo em 8.0 — checklist e tabela
│   ├── color_wheel.dart
│   ├── message_content_view.dart
│   ├── message_details_sheet.dart
│   ├── tag_chip.dart / tag_ribbon.dart
│   ├── tag_picker_sheet.dart / tag_picker_many_sheet.dart
│   ├── tag_editor_dialog.dart
│   ├── attachment_picker_sheet.dart
│   ├── audio_recorder_dialog.dart / audio_message_player.dart
│   ├── search_options_sheet.dart
│   ├── highlighted_text.dart     # destaque + links clicáveis
│   ├── landscape_form_dialog.dart # novo em 8.0 — cabeçalho/formulário
│   ├── editor_tool_rail.dart     # trilho lateral dos editores (horizontal)
│   ├── editor_media_zoom.dart    # borda mínima + pinça foto/vídeo
│   ├── top_notices.dart          # novo em 8.0 — avisos no topo
│   ├── background_loading.dart   # novo em 8.0 — pílula de carregamento
│   ├── app_state_view.dart
│   ├── create_document_dialog.dart
│   ├── envelope_picker_sheet.dart
│   ├── text_input_dialog.dart
│   ├── unlock_dialog.dart
│   ├── password_setup_dialog.dart / password_change_dialog.dart
│   ├── biometric_setup_dialog.dart / biometric_unlock_dialog.dart
│   ├── lock_on_background.dart
│   ├── lost_capture_gate.dart
│   ├── share_receiver_gate.dart
│   ├── open_with_gate.dart
│   ├── calendar_notification_gate.dart
│   └── file_viewers.dart         # imagem/SVG/mídia/PDF/texto/Markdown/
│                                 # CSV/XLSX/DOCX/EPUB/PPTX/ZIP/HTML +
│                                 # busca dentro do arquivo
│
├── utils/
│   ├── conversation_view.dart    # resolução modo/ocultar nome
│   ├── envelope_tree.dart
│   ├── file_kind.dart            # FileKind, limites (SVG 8 MB)
│   ├── format.dart
│   ├── tag_colors.dart
│   ├── text_encoding.dart
│   ├── text_lists.dart           # listas em texto puro; nenhuma tela usa
│   └── text_normalize.dart
│
└── test/                         # fora de lib/, em simple_notes/test/
    ├── backup/  calendar/  conversation/  envelope/  media/
    ├── search/  services/  settings/  theme/  utils/  widgets/
    └── create_document_test.dart, media_storage_test.dart,
        password_crypto_test.dart, widget_test.dart

android/app/src/main/kotlin/com/example/simple_notes/
│   └── MainActivity.kt           # canais share_in/open_with/storage/
│                                 # video_trim/save_document, executores
│                                 # de prioridade de fundo, recorte nativo
```

## Compatibilidade de build (Android)

- `MainActivity` **deve estender `FlutterFragmentActivity`** (não
  `FlutterActivity`): o `local_auth` (biometria) exige isso. Trocar a
  classe desativa o desbloqueio biométrico.
- `AndroidManifest.xml`: rótulo **"Envelo Notes"**;
  `launchMode="singleTask"`; `intent-filter` de `SEND`/`SEND_MULTIPLE`
  e dois de `VIEW` (um com `scheme content|file` + `mimeType */*`,
  outro só com `scheme content`); permissões `CAMERA`, `RECORD_AUDIO`,
  `USE_BIOMETRIC`, `POST_NOTIFICATIONS`, `RECEIVE_BOOT_COMPLETED`,
  `SCHEDULE_EXACT_ALARM`, `VIBRATE` e `READ_EXTERNAL_STORAGE` só até o
  Android 12; câmera/microfone como recurso **não obrigatório**;
  `allowBackup="false"`. **Sem `INTERNET`** no manifest principal
  (debug/profile do template Flutter declaram para hot reload — o
  release não); consultas `<queries>` para `VIEW */*`, `PROCESS_TEXT`
  e `VIEW http/https` (links clicáveis enxergarem o navegador) não são
  permissão de rede.
- Canais nativos no `MainActivity`: `arquivo/share_in`,
  `arquivo/open_with`, `simple_notes/storage`,
  `simple_notes/video_trim` e `simple_notes/save_document` (seletor de
  destino do backup pela **Activity Result API**, registrada antes de
  STARTED; permissão persistente do URI quando o provedor oferece).
  Cópia, gravação, recorte e `StatFs` rodam em executores seriais de
  prioridade de fundo, nunca na thread principal (RF36).
- `android:enableOnBackInvokedCallback="true"` habilita o callback preditivo;
  os fluxos protegidos por `PopScope` devem ser preservados.
- Java e Kotlin compilam para JVM 17, com desugaring
  (`desugar_jdk_libs`). A exceção da dependência removida
  `receive_sharing_intent` e o override permissivo
  `kotlin.jvm.target.validation.mode=warning` foram removidos; a validação
  padrão de compatibilidade JVM permanece ativa.
- **Identidade de build ainda provisória**: `namespace` e
  `applicationId` continuam `com.example.simple_notes` e o release é
  assinado com a **chave debug** (`signingConfig = debug` em
  `build.gradle.kts`). Trocar o `applicationId` muda a identidade do
  app instalado (banco/arquivos não migram sozinhos) e a chave de
  assinatura precisa existir só na máquina do Felipe — decisão em
  aberto, ver "Pendências".
- Versão do aplicativo: `1.0.0+1` no `pubspec.yaml` (Sobre exibe
  `1.0.0`, constante que acompanha o pubspec).

## Pendências e limitações conhecidas (v8.0)

- **Identidade de lançamento em aberto:** `applicationId` continua
  `com.example.simple_notes` e o release é assinado com a chave debug.
  Definir o identificador definitivo e a chave de assinatura (só na
  máquina do Felipe) é pré-requisito de publicação; trocar o
  `applicationId` exige caminho de migração para quem já tem o app
  instalado (backup, restaurar no app novo, remover o antigo). Registro
  de marca (INPI) e domínio não constam do código nem desta
  especificação como feitos — continuam decisão/pendência fora do app,
  sem nenhum domínio registrado pelo projeto até aqui.
- **Só texto cifrado:** por decisão do Felipe (2026-12-28,
  revertendo a cifragem de mídia do mesmo dia por peso), mídia,
  tags, marcações e título da nota protegida ficam em claro em
  disco e no backup; só o texto é cifrado. Termos/Sobre/README
  declaram isso honestamente.
- **Folha — colar imagem da área de transferência: não implementado.**
  Exige o plugin `super_clipboard` (o `Clipboard` do Flutter só trata
  texto) e Felipe **não aprovou** o plugin. A Folha recebe imagens só da
  galeria.
- **Folha — exportação em PDF: não implementado.** Não há dependência de
  geração de PDF no projeto; a Folha é compartilhada como PNG exportado
  (teto de 2048 px) e, se a exportação falhar, como o próprio `.folha`.
- **Limites técnicos declarados** (RF37): manifesto de backup 128 MB;
  análise de contêiner XLSX/DOCX/EPUB/PPTX 64 MB (imagem embutida
  16 MB); SVG 8 MB; edição de imagem 64 MB; `.folha` 64 MB (manifesto
  16 MB, imagem 32 MB, total 128 MB, 512 entradas); texto exibido
  1 MB, destaque de sintaxe 150 KB. São tetos de análise em memória,
  nomeados na recusa — não teto de guardar/compartilhar/backup.
- **ZIP:** extração só *store*/*deflate* e sem senha; ZIP com outro
  método ou protegido por senha é recusado nomeando o arquivo (a saída
  é recompactar com o método padrão). Link simbólico nunca entra.
- **Editar mídia:** imagem salva em PNG no mesmo arquivo (GIF vira o
  primeiro quadro); vídeo recortado é MP4 no mesmo arquivo, começa no
  quadro-chave anterior ao início pedido e codecs/contêineres que o
  `MediaMuxer` não aceita são recusados sem tocar no original.
- **Formatos legados externos por escolha:** DOC e PPT/PPS/PPSX/ODP
  abrem em outro app (DOCX/PPTX abrem dentro). Edição de RTF/CSV/PDF
  não existe; HTML edita como texto.
- **"Abrir com"**: a cópia usa espaço temporário igual ao arquivo
  (com pílula e progresso por bytes); `file://` é restrito pelo
  Android 7+; o Envelo Notes aparece na própria lista "Abrir em outro
  app".
- **Recebimento**: legenda com vários nomes concatenados não é
  reconhecida como nome de arquivo; morte do processo com payload
  pendente perde o compartilhamento (refazer).
- Backup de todas as notas de uma vez, restauração da biometria,
  encaminhamento/compartilhamento de subárvores de envelope e busca de
  conteúdo atravessando notas não fazem parte do escopo atual.
- Lembretes além da janela móvel de 90 dias só são agendados novamente
  quando o aplicativo é aberto.
- Decisões em aberto: padronizar Âmbar/Brasa num único código entre os
  modos claro e escuro do CARVOAK (hoje cada modo tem seus valores
  medidos); ordem manual de notas por arrasto (backlog); inverter o
  eixo da nota (descartado por ora); renderização Markdown das listas;
  se "Voltar configuração padrão" deve também resetar o horário padrão
  dos lembretes do calendário (hoje preserva idioma e estilos salvos e
  não toca nos lembretes); trocar o item de nome da mídia por
  alternância direta sem diálogo (hoje abre Seguir global/Mostrar/
  Ocultar); escolher cor no Personalizado não troca o estilo sozinho.
- **Verificações que só podem ser confirmadas na máquina/telefone do
  Felipe** (Flutter não roda no ambiente de escrita desta
  especificação): `flutter analyze` sem erros/warnings e suíte
  completa verde (`flutter test`, após `flutter pub get` quando
  dependência muda — ex.: `camera`, `url_launcher` exigem
  reinstalação completa no aparelho), prova em aparelho dos fluxos
  novos (câmera interna, edição de mídia, ZIP gigante/backup grande,
  horizontal) e APK de release sem `INTERNET` (verificar com
  `aapt dump permissions`). Nada disso é dado como verificado aqui.

## Rodada de correções de 2026-12-28

Série de correções em grupos, cada um mexendo só nos arquivos do
erro, entregues em zips cumulativos com carimbo de data/hora. O
último é `SimpleNotes-2026-12-28-1556.zip`. Regra da rodada, nas
palavras do Felipe: ser preciso nas alterações para uma solução não
gerar outro problema.

### Gravação e anexos
- Gravação de áudio pode pausar e retomar de onde parou (trecho
  pausado não entra no arquivo; relógio congela na pausa).
- Gravação de vídeo na câmera interna idem; parar pausado vai para
  a prévia.
- Opção de anexo "Áudio do dispositivo" removida (menu 4+4). Áudio
  existente continua entrando por Documentos.

### Avisos, pílula, envelopes
- Pílula de carregamento fica no topo, na mesma geometria dos
  avisos (vertical: margens 16, largura máxima 420; horizontal:
  27,5% centrados na metade direita).
- Aviso com ação (ex.: "Itens movidos para o envelope" + Desfazer)
  vence sozinho no timer (teto de 4s), como os demais.
- Criar envelope com nome vazio/só espaços não fecha: o campo
  mostra "Informe um nome." (diálogo compartilhado
  `create_envelope_dialog.dart`).
- Detalhes do envelope mostram o nome dele.

### Envio sem duplicar e travas certas
- Toque rápido repetido não duplica texto: trava de envio, campo
  limpo já no toque, texto restaurado se o envio falhar.
- Documento contra documento: tentar enviar outro documento
  enquanto um carrega avisa "Já há um envio de documento em
  andamento. Aguarde terminar." A trava é **só** da opção
  Documentos — câmera, galeria, áudio, folha, lista e tabela
  continuam livres (correção expressa do Felipe).
- Importar/restaurar ZIP com importação em andamento avisa
  "Importação em andamento. Aguarde terminar.", sem retorno
  silencioso.

### Documento, tag, tamanho, JSON
- Criar documento: campo de extensão nasce vazio (sem `md`).
- Faixa da tag: altura `13 + 20 × escala` (33px em 100%, 3px menor
  que o balão mínimo de uma linha), ponta direita recuada 12px
  para não vazar atrás do balão.
- Modo Detalhes da lista de notas mostra o tamanho total atual da
  nota (arquivos + texto em UTF-8, incluindo envelopes; nota
  protegida mostra só o tamanho).
- JSON válido abre formatado com quebras de linha e indentação de
  2 espaços (só visualização; arquivo intacto; inválido/escalar
  mostra o bruto).

### Calendário e traduções
- Marcar/desmarcar checkbox de lista no diálogo da marcação do
  calendário atualiza a lista na hora e grava no banco (reverte e
  avisa se salvar falhar).
- Traduções corrigidas: Ativadas/Desativadas e "alarmes agendados
  (limite N)" nas configurações do calendário; aviso de
  compartilhar de nota protegida como frase completa nos 4
  idiomas; rótulo da pílula traduzido ao exibir.

### Balões (diálogos e folhas)
- Campo rolado não vaza para fora do balão: recorte
  (`Clip.antiAlias`) no tema para diálogos, seletores de data/hora
  e folhas inferiores, em todos os estilos.
- Estilo mantido: pontas quadradas em cima, arredondado embaixo
  (`standardDialogShape`).
- Cabeçalho do balão (título, Cancelar, Salvar) é estático: só o
  conteúdo rola, inclusive na nova marcação do calendário.
  (`AlertDialog(scrollable: true)` rolava título junto; removido.)

### PPTX: pacote pronto, não motor próprio
- O leitor de slides escrito à mão (fundo, formas, herança de
  tema/layout/mestre, gráficos, geometria personalizada) nunca
  ficou igual ao original: PPTX guarda a receita do slide, e
  desenhar igual exige o motor completo (fontes, quebra de linha,
  formas predefinidas, SmartArt, gráficos) — nem LibreOffice nem
  os pacotes de Flutter prometem identidade total.
- Decisão do Felipe em 2026-12-28: usar pacote pronto. Slides são
  desenhados por **flutter_office ^0.4.0** (`OfficePreview`, Dart
  puro, offline, navegação/zoom/miniaturas próprios). Confirmado
  no aparelho: "Ficou bão".
- Consequências: `flutter pub get` + rebuild completo ao atualizar;
  fonte ausente no aparelho ainda pode mudar quebra de linha.
- Busca dentro do PPTX (2026-12-28, noite): o menu ⋮ continuava
  oferecendo pesquisar e o toque não fazia nada, porque o
  visualizador novo não escutava o sinal de busca. Recolocada por
  cima do pacote: texto de cada slide extraído só do XML (fluxo,
  limite de contêiner de 64 MB, análise em isolate), barra de
  busca padrão e lista de resultados com número do slide e trecho
  destacado. O pacote não expõe pular para um slide, então ir até
  ele continua pelas miniaturas; vale na nota, no "Abrir com" e
  na pré-visualização dentro de ZIP, que já ofereciam a busca.
- Lição registrada: para motor completo de formato de documento,
  preferir pacote dedicado cedo, em vez de aproximar peça a peça.

### Pendências da rodada
- `flutter analyze`/`flutter test` e conferência em aparelho dos
  grupos acima seguem na máquina/telefone do Felipe (PPTX já
  confirmado). Nada é dado como verificado fora disso.
- Problema do Gradle da manhã de 2026-12-28 (daemon caiu,
  `hs_err_pid4164.log`) segue sem retorno: roteiro passado foi
  `.\gradlew --stop` e tentar de novo; heap não foi mexido sem
  evidência.

### Folha: editar imagem interna (2026-12-29)
- Com uma imagem da folha selecionada, a barra de seleção mostra
  "Editar imagem", que abre o mesmo editor de imagem das
  anotações (girar, inverter, cortar, desenhar por cima), em modo
  bytes: entra os bytes embutidos, sai PNG editado, sem tocar em
  anotação nenhuma.
- O resultado entra como novo arquivo dentro da folha, mantendo
  centro e largura; a altura acompanha a nova proporção (corte e
  giro mudam o aspecto, sem deformar). Desfazer volta à imagem
  anterior, cujos bytes continuam guardados na sessão.

### Folha: formas geométricas (2026-12-29)
- Botão **Formas** (barra da vertical e trilho da horizontal):
  triângulo, quadrado, círculo e linha reta. A forma entra no
  centro da área visível, já selecionada, com cor/espessura atuais
  na borda e sem preenchimento.
- Operações tradicionais valem para formas: selecionar (toque e
  laço), mover, esticar livre pela alça (largura e altura
  independentes — círculo vira elipse, quadrado vira retângulo;
  linha só estica no comprimento), girar pela alça, excluir,
  p/ frente e p/ trás, desfazer/refazer.
- Com uma forma selecionada, **Forma** na barra de seleção abre as
  opções: cor da borda (paleta + roda de cores), preenchimento
  (paleta + roda, ou sem preenchimento; linha reta não preenche)
  e espessura da borda.
- Persistência: campo `shapes` no manifesto (só gravado quando há
  forma; folha antiga abre igual). Miniatura desenha as formas.
