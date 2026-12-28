import 'package:flutter/material.dart';
import '../l10n/app_strings.dart';
import '../l10n/translations.dart';

/// Tela "Termos de Uso": compromissos de uso e privacidade (LGPD).
///
/// O app é offline por desenho — sem conta, sem nuvem e sem
/// permissão de internet —, então o texto descreve exatamente
/// isso: nenhum dado sai do aparelho por iniciativa do app, e os
/// direitos da LGPD são exercidos pelo próprio usuário, no app.
class TermsOfUseScreen extends StatelessWidget {
  const TermsOfUseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _textPageAppBar(context, tr('Termos de Uso')),
      body: _TextPage(
        sections: switch (AppStrings.currentCode) {
          'en' => _termsSectionsEn,
          'es' => _termsSectionsEs,
          'fr' => _termsSectionsFr,
          _ => _termsSections,
        },
      ),
    );
  }
}

/// Tela "Sobre": o que é a aplicação, versão e autoria.
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  /// Versão exibida; acompanhar o `version:` do pubspec.yaml.
  static const version = '1.0.0';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _textPageAppBar(context, tr('Sobre')),
      body: _TextPage(
        sections: switch (AppStrings.currentCode) {
          'en' => _aboutSectionsEn,
          'es' => _aboutSectionsEs,
          'fr' => _aboutSectionsFr,
          _ => _aboutSections,
        },
      ),
    );
  }
}

/// Barra do topo das páginas de texto: em fonte grande o título
/// quebra em 2 linhas e a barra cresce, em vez de cortar o título
/// numa linha de 56 px. O corpo já rola e quebra normalmente.
AppBar _textPageAppBar(BuildContext context, String title) {
  final scale = MediaQuery.textScalerOf(context).scale(1);
  return AppBar(
    toolbarHeight: (28 * scale + (scale > 1.4 ? 28 * scale : 0) + 10)
        .clamp(56.0, 180.0),
    title: Text(
      title,
      maxLines: scale > 1.4 ? 2 : 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class _Section {
  final String title;
  final String body;
  const _Section(this.title, this.body);
}

class _TextPage extends StatelessWidget {
  final List<_Section> sections;
  const _TextPage({required this.sections});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        for (final section in sections) ...[
          Text(
            section.title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(section.body, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 20),
        ],
      ],
    );
  }
}

const _termsSections = <_Section>[
  _Section(
    'Termos de Uso e Privacidade',
    'Última atualização: dezembro de 2026.\n\n'
        'Ao usar esta aplicação, você concorda com estes termos. '
        'Ela é um arquivo pessoal offline: suas notas, '
        'arquivos, folhas, marcações e lembretes ficam guardados '
        'somente no seu aparelho.',
  ),
  _Section(
    '1. Seus dados ficam com você (LGPD)',
    'A aplicação não coleta, não transmite e não compartilha '
        'dados pessoais. Não há conta, cadastro, nuvem, '
        'publicidade nem rastreamento, e a aplicação não possui '
        'permissão de acesso à internet.\n\n'
        'Nos termos da Lei Geral de Proteção de Dados (Lei '
        'nº 13.709/2018), como nenhum dado é tratado pelo '
        'desenvolvedor, você é a única pessoa com acesso ao '
        'conteúdo que cria. Os direitos previstos na LGPD — '
        'acesso, correção, portabilidade e exclusão — são '
        'exercidos por você, diretamente na aplicação: editar, '
        'exportar (backup) e excluir notas e arquivos '
        'quando quiser. Excluir a aplicação do aparelho apaga '
        'também os dados guardados por ela.',
  ),
  _Section(
    '2. Notas protegidas por senha',
    'Você pode proteger notas com senha. Os textos da '
        'nota protegida são criptografados no próprio '
        'aparelho e a senha não é enviada nem guardada em '
        'nenhum servidor — ela não existe fora da sua memória. '
        'Por isso, se você esquecer a senha, não há como '
        'recuperar esses textos: nem o desenvolvedor consegue '
        'acessá-los.\n\n'
        'Na nota protegida, só os textos são criptografados '
        'no aparelho. Arquivos anexados (fotos, vídeos, '
        'áudios, documentos e folhas), tags, marcações '
        'ligadas à nota e o título permanecem sem '
        'criptografia: quem tiver acesso aos arquivos do '
        'aparelho pode abri-los. A senha não substitui o '
        'bloqueio e a criptografia do próprio aparelho.',
  ),
  _Section(
    '3. Backup, exportação e compartilhamento',
    'Ao exportar um backup ou compartilhar um arquivo, o '
        'conteúdo sai da aplicação por iniciativa sua e passa '
        'a ser responsabilidade sua: guarde os backups em '
        'local seguro e compartilhe apenas com quem você '
        'confia.\n\n'
        'O backup não é criptografado: mídia, tags, '
        'marcações e título vão em claro dentro do arquivo '
        'ZIP, inclusive de nota protegida — só os textos '
        'dela continuam criptografados dentro do backup. '
        'Backup protegido antigo, gerado pela versão de '
        'criptografia de mídia, continua restaurando e pede '
        'a senha da nota. Trate todo backup como arquivo '
        'sensível.',
  ),
  _Section(
    '4. Permissões do aparelho',
    'A aplicação pede permissões apenas quando você usa o '
        'recurso correspondente — por exemplo, câmera e '
        'microfone para registrar foto, vídeo e áudio; acesso '
        'a arquivos para anexar documentos; e notificações '
        'para os lembretes do calendário. Negar uma permissão '
        'apenas desativa o recurso relacionado.',
  ),
  _Section(
    '5. Compromissos de uso',
    'Você se compromete a usar a aplicação de forma lícita, '
        'apenas com conteúdo que você tem o direito de guardar '
        'e compartilhar, e a não utilizá-la para violar '
        'direitos de terceiros ou a legislação vigente. O '
        'conteúdo que você cria é seu; o desenvolvedor não '
        'reivindica nenhum direito sobre ele.',
  ),
  _Section(
    '6. Limitação de responsabilidade',
    'A aplicação é fornecida "como está", sem garantia de '
        'que estará livre de erros. Como os dados ficam '
        'somente no seu aparelho, a perda, o dano ou a troca '
        'do aparelho sem backup podem significar a perda do '
        'conteúdo; manter backups atualizados é '
        'responsabilidade sua. Na máxima extensão permitida '
        'pela lei, o desenvolvedor não responde por perdas '
        'decorrentes do uso ou da impossibilidade de uso da '
        'aplicação.',
  ),
  _Section(
    '7. Alterações destes termos',
    'Estes termos podem ser atualizados em novas versões da '
        'aplicação. A versão vigente é sempre a exibida nesta '
        'tela; continuar usando a aplicação após uma '
        'atualização significa concordar com os novos termos.',
  ),
];

const _aboutSections = <_Section>[
  _Section(
    'Envelo Notes',
    'Versão ${AboutScreen.version}\n\n'
        'Suas notas e arquivos, em envelopes. Em vez de '
        'pastas e arquivos soltos, você guarda textos, fotos, '
        'vídeos, áudios, documentos e folhas desenhadas em '
        'notas — como anotações para você mesmo —, '
        'organiza com envelopes e tags, marca datas no '
        'calendário e recebe lembretes.',
  ),
  _Section(
    'Offline por desenho',
    'Tudo fica no seu aparelho: sem conta, sem nuvem e sem '
        'internet. Notas podem ser protegidas por senha '
        'com criptografia local, e o backup é um arquivo seu, '
        'para guardar onde quiser.',
  ),
  _Section(
    'Feito para durar',
    'Dois modos de leitura (Padrão e Caderno), busca dentro '
        'das notas e dos envelopes, folha de desenho com '
        'texto e imagens, e temas que se adaptam ao seu '
        'gosto — incluindo o estilo CARVOAK.',
  ),
  _Section(
    'Autoria',
    'Desenvolvido por Felipe Carvalho · CARVOAK — tecnologia '
        'para impulsionar pequenos negócios e pessoas, com '
        'soluções simples e consistentes: todo pequeno '
        'negócio é uma brasa; soprada, vira chama.',
  ),
];

const _termsSectionsEn = <_Section>[
  _Section(
    'Terms of Use and Privacy',
    'Last updated: December 2026.\n\n'
        'By using this app, you agree to these terms. It is a '
        'personal offline archive: your notes, files, sheets, '
        'marks and reminders are stored only on your device.',
  ),
  _Section(
    '1. Your data stays with you (LGPD)',
    'The app does not collect, transmit or share personal '
        'data. There is no account, sign-up, cloud, advertising '
        'or tracking, and the app has no internet permission.\n\n'
        'Under Brazil\'s General Data Protection Law (Law '
        '13,709/2018), since no data is processed by the '
        'developer, you are the only person with access to the '
        'content you create. LGPD rights — access, correction, '
        'portability and deletion — are exercised by you, '
        'directly in the app: edit, export (backup) and delete '
        'notes and files whenever you want. Deleting the app '
        'from the device also deletes the data it stored.',
  ),
  _Section(
    '2. Password-protected notes',
    'You can protect notes with a password. The texts of a '
        'protected note are encrypted on the device itself and '
        'the password is never sent or stored on any server — '
        'it exists only in your memory. So if you forget the '
        'password, those texts cannot be recovered: not even '
        'the developer can access them.\n\n'
        'In a protected note, only the texts are encrypted '
        'on the device. Attached files (photos, videos, '
        'audios, documents and sheets), tags, marks linked '
        'to the note and the title stay unencrypted: anyone '
        'with access to the device files can open them. The '
        'password does not replace the device\'s own lock '
        'and encryption.',
  ),
  _Section(
    '3. Backup, export and sharing',
    'When you export a backup or share a file, the content '
        'leaves the app at your initiative and becomes your '
        'responsibility: keep backups in a safe place and share '
        'only with people you trust.\n\n'
        'Backups are not encrypted: media, tags, marks and '
        'title go unencrypted inside the ZIP file, including '
        'from a protected note — only its texts stay '
        'encrypted inside the backup. An old protected '
        'backup made by the media-encryption version still '
        'restores and asks for the note password. Treat '
        'every backup as a sensitive file.',
  ),
  _Section(
    '4. Device permissions',
    'The app asks for permissions only when you use the '
        'corresponding feature — for example, camera and '
        'microphone to record photo, video and audio; file '
        'access to attach documents; and notifications for '
        'calendar reminders. Denying a permission only disables '
        'the related feature.',
  ),
  _Section(
    '5. Use commitments',
    'You agree to use the app lawfully, only with content '
        'you have the right to store and share, and not to use '
        'it to violate third-party rights or current law. The '
        'content you create is yours; the developer claims no '
        'rights over it.',
  ),
  _Section(
    '6. Limitation of liability',
    'The app is provided "as is", with no guarantee that it '
        'will be error-free. Since data stays only on your '
        'device, losing, damaging or replacing the device '
        'without a backup may mean losing the content; keeping '
        'backups up to date is your responsibility. To the '
        'maximum extent permitted by law, the developer is not '
        'liable for losses arising from use or inability to use '
        'the app.',
  ),
  _Section(
    '7. Changes to these terms',
    'These terms may be updated in new versions of the app. '
        'The current version is always the one shown on this '
        'screen; continuing to use the app after an update '
        'means agreeing to the new terms.',
  ),
];

const _aboutSectionsEn = <_Section>[
  _Section(
    'Envelo Notes',
    'Version ${AboutScreen.version}\n\n'
        'Your notes and files, in envelopes. Instead of loose '
        'folders and files, you keep texts, photos, videos, '
        'audios, documents and drawn sheets in notes — as '
        'entries to yourself —, organize with envelopes and '
        'tags, mark dates on the calendar and get reminders.',
  ),
  _Section(
    'Offline by design',
    'Everything stays on your device: no account, no cloud, '
        'no internet. Notes can be password-protected with '
        'local encryption, and the backup is your own file, to '
        'keep wherever you want.',
  ),
  _Section(
    'Built to last',
    'Two reading modes (Standard and Notebook), search '
        'inside notes and envelopes, a drawing sheet with text '
        'and images, and themes that adapt to your taste — '
        'including the CARVOAK style.',
  ),
  _Section(
    'Authorship',
    'Developed by Felipe Carvalho · CARVOAK — technology to '
        'boost small businesses and people, with simple and '
        'consistent solutions: every small business is an '
        'ember; blown on, it becomes a flame.',
  ),
];

const _termsSectionsEs = <_Section>[
  _Section(
    'Términos de uso y privacidad',
    'Última actualización: diciembre de 2026.\n\n'
        'Al usar esta aplicación, aceptas estos términos. '
        'Es un archivo personal sin conexión: tus notas, '
        'archivos, hojas, marcas y recordatorios se guardan '
        'solo en tu dispositivo.',
  ),
  _Section(
    '1. Tus datos se quedan contigo (LGPD)',
    'La aplicación no recopila, no transmite ni comparte '
        'datos personales. No hay cuenta, registro, nube, '
        'publicidad ni rastreo, y la aplicación no tiene '
        'permiso de acceso a internet.\n\n'
        'Según la Ley General de Protección de Datos de '
        'Brasil (Ley n.º 13.709/2018), como el desarrollador '
        'no trata ningún dato, eres la única persona con '
        'acceso al contenido que creas. Los derechos '
        'previstos en la LGPD — acceso, corrección, '
        'portabilidad y eliminación — los ejerces tú, '
        'directamente en la aplicación: editar, exportar '
        '(copia de seguridad) y eliminar notas y archivos '
        'cuando quieras. Eliminar la aplicación del '
        'dispositivo también borra los datos guardados por '
        'ella.',
  ),
  _Section(
    '2. Notas protegidas con contraseña',
    'Puedes proteger notas con contraseña. Los textos de '
        'la nota protegida se cifran en el propio '
        'dispositivo y la contraseña no se envía ni se '
        'guarda en ningún servidor: no existe fuera de tu '
        'memoria. Por eso, si olvidas la contraseña, no hay '
        'forma de recuperar esos textos: ni siquiera el '
        'desarrollador puede acceder a ellos.\n\n'
        'En la nota protegida solo se cifran los textos en '
        'el dispositivo. Archivos adjuntos, etiquetas, '
        'marcas vinculadas y el título permanecen sin '
        'cifrar: quien tenga acceso a los archivos del '
        'dispositivo puede abrirlos. La contraseña no '
        'sustituye el bloqueo ni el cifrado del '
        'dispositivo.',
  ),
  _Section(
    '3. Copia de seguridad, exportación y uso compartido',
    'Al exportar una copia de seguridad o compartir un '
        'archivo, el contenido sale de la aplicación por '
        'iniciativa tuya y pasa a ser responsabilidad tuya: '
        'guarda las copias en un lugar seguro y compártelas '
        'solo con personas de tu confianza.\n\n'
        'La copia de seguridad no está cifrada: medios, '
        'etiquetas, marcas y título van sin cifrar dentro '
        'del archivo ZIP, incluso de una nota protegida; '
        'solo sus textos siguen cifrados dentro de la '
        'copia. Una copia protegida antigua, generada por '
        'la versión de cifrado de medios, sigue '
        'restaurándose y pide la contraseña de la nota. '
        'Trata toda copia como archivo sensible.',
  ),
  _Section(
    '4. Permisos del dispositivo',
    'La aplicación pide permisos solo cuando usas la '
        'función correspondiente; por ejemplo, cámara y '
        'micrófono para registrar foto, vídeo y audio; '
        'acceso a archivos para adjuntar documentos; y '
        'notificaciones para los recordatorios del '
        'calendario. Denegar un permiso solo desactiva la '
        'función relacionada.',
  ),
  _Section(
    '5. Compromisos de uso',
    'Te comprometes a usar la aplicación de forma lícita, '
        'solo con contenido que tengas derecho a guardar y '
        'compartir, y a no utilizarla para vulnerar derechos '
        'de terceros ni la legislación vigente. El contenido '
        'que creas es tuyo; el desarrollador no reivindica '
        'ningún derecho sobre él.',
  ),
  _Section(
    '6. Limitación de responsabilidad',
    'La aplicación se ofrece «tal cual», sin garantía de '
        'que esté libre de errores. Como los datos se quedan '
        'solo en tu dispositivo, perderlo, dañarlo o '
        'cambiarlo sin copia de seguridad puede significar '
        'perder el contenido; mantener las copias '
        'actualizadas es responsabilidad tuya. En la máxima '
        'medida permitida por la ley, el desarrollador no '
        'responde por pérdidas derivadas del uso o de la '
        'imposibilidad de usar la aplicación.',
  ),
  _Section(
    '7. Cambios en estos términos',
    'Estos términos pueden actualizarse en nuevas '
        'versiones de la aplicación. La versión vigente es '
        'siempre la mostrada en esta pantalla; seguir usando '
        'la aplicación después de una actualización '
        'significa aceptar los nuevos términos.',
  ),
];

const _aboutSectionsEs = <_Section>[
  _Section(
    'Envelo Notes',
    'Versión ${AboutScreen.version}\n\n'
        'Tus notas y archivos, en sobres. En lugar de '
        'carpetas y archivos sueltos, guardas textos, '
        'fotos, vídeos, audios, documentos y hojas '
        'dibujadas en notas — como anotaciones para ti '
        'mismo —, organizas con sobres y etiquetas, marcas '
        'fechas en el calendario y recibes recordatorios.',
  ),
  _Section(
    'Sin conexión por diseño',
    'Todo se queda en tu dispositivo: sin cuenta, sin '
        'nube y sin internet. Las notas pueden protegerse '
        'con contraseña mediante cifrado local, y la copia '
        'de seguridad es un archivo tuyo, para guardar '
        'donde quieras.',
  ),
  _Section(
    'Hecho para durar',
    'Dos modos de lectura (Estándar y Cuaderno), '
        'búsqueda dentro de las notas y de los sobres, hoja '
        'de dibujo con texto e imágenes, y temas que se '
        'adaptan a tu gusto, incluido el estilo CARVOAK.',
  ),
  _Section(
    'Autoría',
    'Desarrollado por Felipe Carvalho · CARVOAK: '
        'tecnología para impulsar pequeños negocios y '
        'personas, con soluciones simples y consistentes: '
        'todo pequeño negocio es una brasa; al soplarla, se '
        'convierte en llama.',
  ),
];

const _termsSectionsFr = <_Section>[
  _Section(
    'Conditions d’utilisation et confidentialité',
    'Dernière mise à jour : décembre 2026.\n\n'
        'En utilisant cette application, vous acceptez ces '
        'conditions. C’est une archive personnelle hors '
        'ligne : vos notes, fichiers, feuilles, marqueurs '
        'et rappels sont conservés uniquement sur votre '
        'appareil.',
  ),
  _Section(
    '1. Vos données restent avec vous (LGPD)',
    'L’application ne collecte, ne transmet ni ne '
        'partage de données personnelles. Il n’y a ni '
        'compte, ni inscription, ni cloud, ni publicité, ni '
        'suivi, et l’application n’a pas l’autorisation '
        'd’accéder à internet.\n\n'
        'Au regard de la loi générale brésilienne sur la '
        'protection des données (loi n° 13.709/2018), comme '
        'aucune donnée n’est traitée par le développeur, '
        'vous êtes la seule personne à avoir accès au '
        'contenu que vous créez. Les droits prévus par la '
        'LGPD — accès, correction, portabilité et '
        'suppression — sont exercés par vous, directement '
        'dans l’application : modifier, exporter '
        '(sauvegarde) et supprimer notes et fichiers quand '
        'vous le souhaitez. Supprimer l’application de '
        'l’appareil efface aussi les données qu’elle a '
        'conservées.',
  ),
  _Section(
    '2. Notes protégées par mot de passe',
    'Vous pouvez protéger des notes par mot de passe. '
        'Les textes de la note protégée sont chiffrés sur '
        'l’appareil lui-même et le mot de passe n’est ni '
        'envoyé ni conservé sur aucun serveur : il '
        'n’existe que dans votre mémoire. Si vous oubliez '
        'le mot de passe, ces textes sont donc '
        'irrécupérables : même le développeur ne peut pas y '
        'accéder.\n\n'
        'Dans la note protégée, seuls les textes sont '
        'chiffrés sur l’appareil. Fichiers joints, '
        'étiquettes, marqueurs liés et titre restent non '
        'chiffrés : toute personne ayant accès aux fichiers '
        'de l’appareil peut les ouvrir. Le mot de passe ne '
        'remplace ni le verrouillage ni le chiffrement de '
        'l’appareil.',
  ),
  _Section(
    '3. Sauvegarde, exportation et partage',
    'Lorsque vous exportez une sauvegarde ou partagez un '
        'fichier, le contenu quitte l’application à votre '
        'initiative et devient votre responsabilité : '
        'conservez les sauvegardes en lieu sûr et ne les '
        'partagez qu’avec des personnes de confiance.\n\n'
        'La sauvegarde n’est pas chiffrée : médias, '
        'étiquettes, marqueurs et titre vont en clair dans '
        'le fichier ZIP, y compris depuis une note '
        'protégée ; seuls ses textes restent chiffrés dans '
        'la sauvegarde. Une ancienne sauvegarde protégée, '
        'générée par la version de chiffrement des médias, '
        'se restaure toujours et demande le mot de passe de '
        'la note. Traitez toute sauvegarde comme un '
        'fichier sensible.',
  ),
  _Section(
    '4. Autorisations de l’appareil',
    'L’application ne demande des autorisations que '
        'lorsque vous utilisez la fonction correspondante ; '
        'par exemple, l’appareil photo et le microphone '
        'pour enregistrer photo, vidéo et audio ; l’accès '
        'aux fichiers pour joindre des documents ; et les '
        'notifications pour les rappels du calendrier. '
        'Refuser une autorisation désactive seulement la '
        'fonction concernée.',
  ),
  _Section(
    '5. Engagements d’utilisation',
    'Vous vous engagez à utiliser l’application de '
        'manière licite, uniquement avec un contenu que '
        'vous avez le droit de conserver et de partager, et '
        'à ne pas l’utiliser pour violer les droits de '
        'tiers ou la législation en vigueur. Le contenu que '
        'vous créez vous appartient ; le développeur ne '
        'revendique aucun droit sur lui.',
  ),
  _Section(
    '6. Limitation de responsabilité',
    'L’application est fournie « en l’état », sans '
        'garantie qu’elle sera exempte d’erreurs. Comme les '
        'données restent uniquement sur votre appareil, sa '
        'perte, son endommagement ou son remplacement sans '
        'sauvegarde peuvent entraîner la perte du contenu ; '
        'maintenir des sauvegardes à jour relève de votre '
        'responsabilité. Dans toute la mesure permise par '
        'la loi, le développeur n’est pas responsable des '
        'pertes résultant de l’utilisation ou de '
        'l’impossibilité d’utiliser l’application.',
  ),
  _Section(
    '7. Modification de ces conditions',
    'Ces conditions peuvent être mises à jour dans de '
        'nouvelles versions de l’application. La version en '
        'vigueur est toujours celle affichée sur cet écran ; '
        'continuer à utiliser l’application après une mise '
        'à jour vaut acceptation des nouvelles conditions.',
  ),
];

const _aboutSectionsFr = <_Section>[
  _Section(
    'Envelo Notes',
    'Version ${AboutScreen.version}\n\n'
        'Vos notes et fichiers, dans des enveloppes. Au '
        'lieu de dossiers et de fichiers épars, vous '
        'conservez textes, photos, vidéos, audios, '
        'documents et feuilles dessinées dans des notes — '
        'comme des entrées pour vous-même —, vous organisez '
        'avec des enveloppes et des étiquettes, vous '
        'marquez des dates dans le calendrier et vous '
        'recevez des rappels.',
  ),
  _Section(
    'Hors ligne par conception',
    'Tout reste sur votre appareil : sans compte, sans '
        'cloud et sans internet. Les notes peuvent être '
        'protégées par mot de passe avec un chiffrement '
        'local, et la sauvegarde est votre propre fichier, '
        'à conserver où vous voulez.',
  ),
  _Section(
    'Conçu pour durer',
    'Deux modes de lecture (Standard et Cahier), '
        'recherche dans les notes et les enveloppes, '
        'feuille de dessin avec texte et images, et thèmes '
        'qui s’adaptent à vos goûts — y compris le style '
        'CARVOAK.',
  ),
  _Section(
    'Auteur',
    'Développé par Felipe Carvalho · CARVOAK : la '
        'technologie pour faire grandir les petites '
        'entreprises et les personnes, avec des solutions '
        'simples et cohérentes : toute petite entreprise '
        'est une braise ; soufflée, elle devient flamme.',
  ),
];
