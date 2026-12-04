# Sprint 17 — Consolidação

## Entregas

- Consolidada a especificação v6.0 com RF15–RF18, schema v6, migrações,
  invariantes 47–61, tabela completa de sprints e pendências.
- Atualizados `mapa.txt` e `bussola.txt` com os caminhos atuais de editor,
  backup, envelopes, calendário e notificações; removidas instruções obsoletas.
- Habilitado o callback preditivo de retorno do Android.
- Unificado o target Kotlin em JVM 17 e removido o override permissivo de
  validação de compatibilidade.
- Movidos os testes de codificação textual de `lib/` para `test/`, para que
  façam parte da suíte; cobrem BOM, CRLF/LF, newline final, limite de tamanho,
  binário e UTF-8 inválido.

## Validação automatizada

- `flutter test`: passou, 54 testes.
- `flutter build apk --release --no-pub`: passou.
- `aapt dump permissions app-release.apk`: confirmou ausência de
  `android.permission.INTERNET`.
- `git diff --check`: passou.
- `flutter analyze`: encontrou dois avisos informativos preexistentes:
  dependência `intl` não declarada diretamente em `lib/main.dart:4` e
  sugestão de sintaxe null-aware em `lib/widgets/file_viewers.dart:919`.

## Smoke manual pendente

- Upgrade v4→v6 e backup/restauração com dados reais, incluindo conversa
  protegida: não executados para evitar alterar os dados pessoais do Android
  conectado sem uma cópia de segurança e autorização específica.
- Gesto preditivo de retorno em `PopScope`: não exercitado em dispositivo.
  O APK compila com a configuração habilitada; validar o gesto em aparelho ou
  emulador de teste antes de certificar esse fluxo manualmente.
