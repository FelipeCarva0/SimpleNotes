# Análise — sugestões de implementação para avaliar depois

Registrado em 2026-12-28, a partir da discussão sobre backup/restauração
de nota gigante (~23 GB) batendo na cota do Android por aplicativo
(~6,2 GB liberados no moto g53, mesmo com 51 GB livres no aparelho).
Decisões do Felipe em 2026-12-28: sugestões 3, 4 e 5 descartadas;
sugestão 2 hibernada; sugestão 6 só para nota protegida; sugestão 1
implementada em 2026-12-28.

## Contexto resumido

- Backup hoje: preflight instantâneo decide temporário / escrita direta /
  lote em partes retomável. Restauração em fluxo com preflight, sem
  cópia integral no cache.
- A cota do Android por aplicativo é o teto real, inclusive na escrita
  via SAF no volume interno. Nota maior que a cota só sai/entra em
  partes, movendo cada parte para fora do aparelho entre elas.

## 1. Leitura única no backup (data descriptor) — IMPLEMENTADA (2026-12-28)

Aprovada pelo Felipe em 2026-12-28 e implementada no escritor ZIP
(`zip_writer.dart`): cabeçalho local zerado com bit 3, CRC durante
a cópia, descritor com assinatura após os dados. Falta a prova no
aparelho: restaurar no app e abrir o backup gerado em gerenciador
de arquivos/Explorer.

Hoje cada arquivo de mídia é lido do disco duas vezes: uma passada para
o CRC32 que o cabeçalho da entrada ZIP exige, outra para copiar os
bytes. Memória constante, mas backup de 23 GB lê ~46 GB.

Sugestão: cabeçalho com CRC/tamanhos zerados e flag de data descriptor;
dados copiados uma vez só calculando o CRC durante a cópia; registro
pequeno no fim da entrada com CRC e tamanhos reais. Diretório central
já carrega os valores certos.

- Ganho: leitura cai pela metade.
- Risco: descompactador antigo/simplório que lê em fluxo sequencial
  pode tropeçar. Nosso leitor lê pelo diretório central, sem problema.
- Testar antes de adotar: restaurar no app e abrir o ZIP em
  gerenciador de arquivos/Explorer.
- Alternativa descartada: voltar e remendar o cabeçalho (seek) não
  funciona no destino direto via SAF, o fluxo não volta.
- Zip64 continua valendo, com o descritor nos tamanhos certos.

## 2. Backup incremental — HIBERNADA (2026-12-28)

Decisão do Felipe: hibernada, não vê sentido para aplicativo
somente offline. Não implementar sem ele reabrir.

Depois do primeiro backup completo, os seguintes levam só anotações
novas/alteradas desde o último. Nota de 23 GB passaria a gerar backups
de MB no dia a dia.

- É a solução definitiva para uso contínuo.
- O primeiro completo continua precisando do lote em partes.
- Exige registrar o que já foi backupado (ids/versões) e um formato de
  manifesto que declare a base sobre a qual o incremental se aplica.
- Restauração precisa aplicar completo + incrementais em ordem, ou o
  incremental ser autossuficiente para o que mudou.

## 3. Deduplicação por hash no backup — DESCARTADA (2026-12-28)

Se a nota tem arquivos repetidos, guardar uma vez só no ZIP e
referenciar nas anotações que usam o mesmo conteúdo.

- Ajuda se houver repetição; não resolve nota grande de conteúdo único.
- Exige hash do conteúdo (leitura extra ou hash guardado ao anexar).

## 4. Reaproveitar mídia já existente na restauração — DESCARTADA (2026-12-28)

Se o arquivo restaurado já existe no app (mesmo hash), não gravar de
novo, só referenciar. Restaurar a mesma nota no mesmo aparelho
custaria quase zero de espaço, em vez do dobro.

- Solução estrutural; muda como a mídia é guardada/referenciada.
- Combinável com deduplicação (item 3): mídia endereçada por conteúdo.

## 5. Backup completo/automático — DESCARTADA (2026-12-28)

Hoje é nota a nota, manual, sempre inteiro. Avaliar depois:

- Backup de todas as notas de uma vez (respeitando a cota, em partes).
- Backup automático agendado para pasta escolhida.
- Quadro de horários, marcações avulsas e `fixadaEm` não entram no
  backup de nota hoje; decidir se entram num backup completo.

## 6. Cifrar mídia do backup — SÓ NOTA PROTEGIDA (2026-12-28)

Decisão do Felipe: a cifra só será aplicada para nota protegida.
Nota comum continua com mídia em claro no ZIP, com o aviso atual.

Hoje a mídia vai em claro dentro do ZIP, inclusive de nota protegida
(avisado antes de exportar); título, tags e marcações também.
Decisão em aberto desde 2026-12-12: cifrar os bytes dos anexos
(e metadados) ou manter só o aviso honesto nos Termos.

## Estado das sugestões (2026-12-28)

1. Leitura única (data descriptor) — implementada em 2026-12-28.
2. Backup incremental — hibernada, sem sentido só offline.
3. Deduplicação por hash — descartada.
4. Reaproveitar mídia na restauração — descartada.
5. Backup completo/automático — descartada.
6. Cifrar mídia — implementada e revertida em 2026-12-28, por peso; só texto cifrado, legado decifra sem perda.

### Teste de compatibilidade (2026-12-28, antes de adotar)

Amostras pequenas dos dois formatos geradas com o mesmo layout do
escritor (manifesto com cabeçalho completo; entrada vazia, arquivo
comum de 100000 bytes com nome UTF-8 acentuado e entrada Zip64
forçada): `teste-formato-atual.zip` (duas passadas, sem descritor) e
`teste-formato-descritor.zip` (leitura única, data descriptor).

Leitores independentes exercitados na VM, resultado nos DOIS formatos:

- Python 3.12 `zipfile`: listou as 4 entradas, leu o conteúdo de
  todas conferindo byte a byte, `testzip()` sem erro (CRC íntegro).
- Info-ZIP UnZip 6.00 `unzip -t`: todas as entradas OK, sem erro;
  extração via `unzip -p` com hash idêntico entre os dois formatos.
- Info-ZIP `zip -T`: teste OK nos dois.
- Leitor próprio do projeto: coberto por teste novo
  (`zip_writer_test.dart`, estrutura crua do descritor + releitura),
  que só roda na máquina do Felipe — não executado na VM.

Não testado aqui (não há na VM): Explorer do Windows, 7-Zip e
gerenciador de arquivos do Android. As amostras foram entregues
soltas para o Felipe abrir nesses três antes de confiar backup
grande ao formato novo. Com os leitores independentes aprovando,
leitura única foi adotada; se algum dos três reprovar, a alternativa
é manter duas passadas ou descritor só onde o destino é o próprio
app.

## Decisão registrada — prioridade direta (2026-12-28)

Felipe decidiu: abordagem direta primeiro tanto para escrever o
backup quanto para recuperar. Implementado na rodada seguinte à
leitura única:

- Salvar no dispositivo grava direto no destino de primeira,
  sem gerar temporário e copiar depois (processo dobrado) e sem
  exigir o dobro da cota. Temporário vira reserva só se o
  provedor recusar abrir o destino antes de qualquer byte útil,
  com aviso da troca.
- Consequências de falha aceitas: falha depois de aberto apaga o
  parcial, não há ZIP reaproveitável e tentar de novo gera de
  novo; sobrescrever arquivo existente trunca no início (avisado
  no diálogo de destino). Em troca, o caminho comum lê uma vez e
  escreve uma vez, e mais notas cabem direto sem lote.
- Compartilhar continua temporário (folha do sistema exige
  arquivo pronto).
- Recuperar já era direto (leitura em fluxo pelo descritor SAF,
  cópia no cache só reserva se o descritor falhar, depois do
  preflight); confirmado como prioridade declarada.

## 6. Cifrar mídia — IMPLEMENTADA E REVERTIDA (2026-12-28)

Aprovada e ampliada pelo Felipe em 2026-12-28 (mídia de nota
protegida cifrada em disco, tags e marcações cifradas, backup
protegido formato 5) e revertida no mesmo dia, por peso:
"Vamos voltar, a criptografia apenas para texto puro, está muito
pesado criptografar mídia". Mídia nova entra em claro, tags e
marcações em claro, backup novo formato 4 com aviso honesto.
Sem perda do que já foi cifrado: mídia/tags/marcações em disco
decifram de volta no desbloqueio (arquivo a arquivo, troca
atômica, pílula, idempotente; DEK e cache apagados ao fim) e
backup formato 5 já gerado continua restaurando com a senha,
nascendo protegido com mídia em claro. Só o código de decifrar
o legado fica.
