# Sprint 14 — Envelopes II

## Implementado

- Movimentação de itens entre envelopes com validação contra ciclos, lotes de
  500 IDs, preservação de metadados/posição e resolução de colisões ao voltar
  para a raiz.
- Seletor de destino em árvore pesquisável e criação de envelope raiz; ao
  mover, destinos que causariam ciclos são excluídos.
- Arrastar e soltar itens ou uma seleção dentro de envelopes; as bordas do
  cartão continuam funcionando como pontos de reordenação.
- Ações de retirar itens, transferir conteúdo direto e esvaziar envelope, com
  opções de destino e suporte a desfazer em memória.
- Adicionar mensagens como cópia e duplicar texto/anexos, mantendo data e tag;
  os anexos recebem arquivo físico independente.
- A exclusão de envelopes mantém a contagem recursiva de mensagens e
  subenvelopes introduzida na Sprint 13.

## Limitações conhecidas

- Envelopes selecionados não são copiados nem duplicados; mensagens de texto e
  anexos são aceitos, e envelopes na seleção são informados como ignorados.
- Encaminhar ou compartilhar envelopes permanece bloqueado. Encaminhamento de
  subárvores fica para uma evolução futura, conforme a Sprint 14.7.

## Validação

- `flutter test`: 34 testes passaram.
- `flutter analyze --no-fatal-infos`: passou; reporta 2 infos preexistentes em
  arquivos fora desta alteração.
- `flutter build apk --debug`: passou.
- `git diff --check`: passou.
