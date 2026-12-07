# Simple Notes

**Simple Notes** é um aplicativo Flutter para guardar textos, arquivos e lembretes
em conversas organizadas. O conteúdo é armazenado localmente e o aplicativo
foi pensado para funcionar offline, sem depender de uma conta ou de serviços
em nuvem.

O nome do pacote Flutter e do diretório do aplicativo é `simple_notes`.

## Funcionalidades

- Crie conversas com mensagens de texto, fotos, vídeos, áudios e documentos.
- Organize mensagens com tags, envelopes aninhados e datas editáveis.
- Pesquise dentro de uma conversa por texto, data, tipo de arquivo e tag.
- Selecione várias mensagens para aplicar ações em lote, encaminhar ou
  compartilhar.
- Importe vários arquivos, visualize anexos no aplicativo e edite arquivos de
  texto compatíveis.
- Crie documentos de texto dentro da conversa com nome, extensão livre e
  conteúdo inicial opcional.
- Proteja conversas com senha e, em dispositivos compatíveis, configure
  desbloqueio biométrico.
- Crie backups ZIP de conversas e restaure-os como novas conversas.
- Marque mensagens ou datas no calendário e configure lembretes locais.

## Requisitos

- Flutter SDK com Dart **3.11.1 ou superior**.
- Android Studio ou ferramentas Android configuradas para compilar e executar
  o aplicativo no Android.

O projeto também contém diretórios de outras plataformas Flutter. Recursos
como recebimento/compartilhamento de arquivos e notificações usam integração
nativa Android; a compatibilidade dessas funções deve ser validada para cada
plataforma.

## Executar

No terminal, a partir da raiz deste repositório:

```shell
cd simple_notes
flutter pub get
flutter run
```

Para executar em um dispositivo Android, conecte-o por USB ou inicie um
emulador e confirme que aparece em `flutter devices`.

## Verificações e build

Execute os testes e a análise estática a partir de `simple_notes/`:

```shell
flutter test
flutter analyze
```

Para gerar um APK de release:

```shell
flutter build apk --release
```

O artefato é criado em
`simple_notes/build/app/outputs/flutter-apk/app-release.apk`.

## Armazenamento e segurança

- Metadados e mensagens são mantidos em um banco SQLite local; os arquivos
  anexados ficam no armazenamento privado do dispositivo.
- Conversas podem ser protegidas por senha. A biometria é uma opção adicional
  para desbloqueio e não substitui a senha. Essa proteção controla o acesso
  pelo aplicativo; os arquivos binários anexados não são criptografados no
  sistema de arquivos do dispositivo.
- O aplicativo não precisa de conexão com a internet para suas funções
  essenciais. Compartilhar conteúdo com outros aplicativos é uma ação iniciada
  pelo usuário no próprio dispositivo.
- Arquivos de mídia incluídos em um backup ZIP ficam em claro dentro do
  arquivo. O aplicativo informa isso antes da exportação; guarde o backup em
  um local seguro.

## Estrutura do repositório

```text
.
├── especificacao.md       # Requisitos e comportamento detalhados
└── simple_notes/          # Aplicativo Flutter
    ├── lib/
    │   ├── database/      # Banco local e tabelas
    │   ├── models/        # Modelos de domínio
    │   ├── providers/     # Estado e acesso aos dados
    │   ├── repositories/  # Operações de persistência
    │   ├── screens/       # Telas do aplicativo
    │   ├── security/      # Senha e biometria
    │   └── widgets/       # Componentes de interface
    ├── test/              # Testes automatizados
    ├── android/           # Integrações e configuração Android
    └── pubspec.yaml       # Dependências e configuração Flutter
```

Consulte [especificacao.md](especificacao.md) para os requisitos funcionais,
regras de armazenamento, segurança e limitações conhecidas.
