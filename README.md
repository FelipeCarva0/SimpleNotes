# Envelo Notes

**Envelo Notes** é um aplicativo Flutter para guardar textos, arquivos e
lembretes em notas organizadas. O conteúdo é armazenado localmente e o
aplicativo foi pensado para funcionar offline, sem depender de uma conta
ou de serviços em nuvem.

O nome do pacote Flutter e do diretório do aplicativo é `simple_notes`
(o `applicationId` Android também continua `com.example.simple_notes`).

## Funcionalidades

- Crie notas com anotações de texto, fotos, vídeos, áudios, documentos e
  folhas de desenho; organize com tags, envelopes aninhados e datas
  editáveis.
- Dentro de uma anotação de texto, use listas de tarefas (checklist, com
  caixinhas marcáveis) e tabelas editáveis. Editar uma anotação e sair no
  meio não perde a alteração: o rascunho de edição fica guardado e a
  anotação continua em estado de alteração ao voltar (cancelar volta ao
  original).
- Pesquise dentro de uma nota por texto, data, tipo de arquivo e tag;
  selecione várias anotações para ações em lote, encaminhar ou
  compartilhar. Endereços de site no texto viram links clicáveis, abertos
  no aplicativo externo.
- Importe vários arquivos de uma vez, sem teto arbitrário de quantidade ou
  tamanho (o limite é o espaço livre do aparelho); operações pesadas
  mostram um aviso de carregamento não bloqueante, com progresso.
- Visualize anexos no próprio aplicativo: imagem, SVG, vídeo, áudio, PDF
  (com marcador por arquivo, busca e modo de leitura), Markdown, CSV/TSV,
  texto e código, planilha XLSX/XLSM, DOCX, EPUB (capítulos, busca no
  livro todo e posição de leitura guardada), PPTX, ZIP (explorador das
  entradas) e HTML offline, com busca interna onde aplicável. Formatos
  legados como DOC e PPT abrem em outro aplicativo.
- No visualizador de mídia, deslize entre fotos e vídeos da nota, toque
  para foco em tela cheia e use o menu ⋮: editar imagem (girar, inverter,
  cortar e desenhar; salva em PNG), editar vídeo (recorte de início/fim;
  salva em MP4, começando no quadro-chave anterior), mostrar na nota,
  compartilhar e excluir.
- Fotografe e grave vídeo com a câmera interna do aplicativo (a câmera do
  sistema é só reserva, se a interna não abrir no aparelho), com prévia e
  confirmação antes de a captura entrar na nota.
- Crie documentos de texto dentro da nota com nome, extensão livre e
  conteúdo inicial opcional, e edite arquivos de texto compatíveis.
- Proteja notas com senha e, em dispositivos compatíveis, configure
  desbloqueio biométrico.
- Faça backup ZIP de uma nota e escolha compartilhar ou salvar no
  dispositivo. A opção única "Restaurar backup ou criar nota de um ZIP"
  restaura um backup válido direto; um ZIP qualquer vira uma nota nova,
  com as pastas como envelopes aninhados e as datas dos arquivos
  preservadas (entradas inseguras pedem confirmação antes).
- Marque anotações ou datas no calendário e configure lembretes locais.
- Interface em português, inglês, espanhol e francês (ou seguindo o
  sistema), com estilos Padrão (paletas de cor), CARVOAK e Personalizado
  (cores por elemento, escolhidas na roda de cores e salvas com nome),
  tema claro/escuro/sistema, preto AMOLED e tamanho de fonte ajustável.
  A tela se adapta ao aparelho na horizontal.

Limites técnicos declarados (o aplicativo avisa nomeando o limite, e o
arquivo continua guardado e compartilhável): o manifesto de um backup tem
teto de 128 MB; a análise interna de XLSX/DOCX/EPUB/PPTX e a edição de
imagem e de folha têm teto de 64 MB; a exibição de SVG, de 8 MB. A
extração de ZIP aceita os métodos store e deflate.

## Requisitos

- Flutter SDK com Dart **3.11.1 ou superior**.
- Android Studio ou ferramentas Android configuradas para compilar e
  executar o aplicativo no Android.

O projeto também contém diretórios de outras plataformas Flutter. Recursos
como recebimento/compartilhamento de arquivos, câmera interna e
notificações usam integração nativa Android; a compatibilidade dessas
funções deve ser validada para cada plataforma.

## Executar

No terminal, a partir da raiz deste repositório:

```shell
cd simple_notes
flutter pub get
flutter run
```

O `flutter pub get` é necessário na primeira vez e sempre que as
dependências do `pubspec.yaml` mudarem (por exemplo, ao atualizar o
código para uma versão que acrescenta um pacote). Para executar em um
dispositivo Android, conecte-o por USB ou inicie um emulador e confirme
que aparece em `flutter devices`.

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
`simple_notes/build/app/outputs/flutter-apk/app-release.apk`. Nesta
versão o build de release ainda usa a assinatura de debug e o
`applicationId` `com.example.simple_notes`; o APK não declara a permissão
`INTERNET`.

## Armazenamento e segurança

- Metadados e anotações são mantidos em um banco SQLite local (schema
  Drift v7); os arquivos anexados ficam no armazenamento privado do
  dispositivo.
- Notas podem ser protegidas por senha. A biometria é uma opção adicional
  para desbloqueio e não substitui a senha. Essa proteção controla o
  acesso pelo aplicativo e cifra só os textos (e metadados de
  arquivo). Mídia anexada, tags, marcações e título ficam em
  claro, por decisão registrada — a cifragem de mídia foi
  revertida por peso. O rascunho de edição de uma anotação de
  nota protegida é guardado cifrado.
- O aplicativo não precisa de conexão com a internet para suas funções
  essenciais. Compartilhar conteúdo e abrir links são ações iniciadas
  pelo usuário, executadas por outros aplicativos no próprio dispositivo.
- Backup (formato 4, nota comum ou protegida) leva mídia, tags,
  marcações e título em claro dentro do ZIP — só os textos da nota
  protegida continuam cifrados — e o aplicativo informa isso antes
  da exportação. Backup protegido antigo (formato 5, da versão de
  cifragem de mídia revertida) continua restaurando e pede a senha
  da nota. Guarde todo backup em local seguro.

## Estrutura do repositório

```text
.
├── especificacao.md       # Requisitos e comportamento detalhados
├── mapa.txt               # Mapa do projeto: onde alterar cada coisa
├── bussola.txt            # Bússola do projeto
└── simple_notes/          # Aplicativo Flutter
    ├── lib/
    │   ├── backup/        # Manifesto e ZIP em fluxo (backup e ZIP→nota)
    │   ├── database/      # Banco local e tabelas
    │   ├── folha/         # Folha de desenho (.folha)
    │   ├── l10n/          # Idiomas da interface (PT/EN/ES/FR)
    │   ├── media/         # Edição de mídia e miniaturas
    │   ├── models/        # Modelos de domínio
    │   ├── providers/     # Estado e acesso aos dados
    │   ├── repositories/  # Operações de persistência
    │   ├── screens/       # Telas do aplicativo
    │   ├── security/      # Senha e biometria
    │   ├── services/      # Anexos, backup, compartilhamento, lembretes
    │   ├── storage/       # Arquivos de mídia no dispositivo
    │   ├── theme/         # Temas e estilos
    │   ├── utils/         # Utilidades (tipos de arquivo, listas etc.)
    │   └── widgets/       # Componentes de interface e visualizadores
    ├── test/              # Testes automatizados
    ├── android/           # Integrações e configuração Android
    └── pubspec.yaml       # Dependências e configuração Flutter
```

Consulte [especificacao.md](especificacao.md) para os requisitos
funcionais, regras de armazenamento, segurança e limitações conhecidas, e
[mapa.txt](mapa.txt) para localizar onde cada parte vive no código.
