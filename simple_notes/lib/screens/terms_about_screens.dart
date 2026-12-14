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
      appBar: AppBar(title: Text(tr('Termos de Uso'))),
      body: _TextPage(sections: AppStrings.currentEnglish ? _termsSectionsEn : _termsSections),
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
      appBar: AppBar(title: Text(tr('Sobre'))),
      body: _TextPage(sections: AppStrings.currentEnglish ? _aboutSectionsEn : _aboutSections),
    );
  }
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
        'Atenção ao limite desta versão: os arquivos anexados '
        '(fotos, vídeos, áudios, documentos e folhas) e '
        'informações como título, tags e marcações não são '
        'criptografados. A senha impede abrir a nota pela '
        'aplicação, mas não substitui o bloqueio e a '
        'criptografia do próprio aparelho.',
  ),
  _Section(
    '3. Backup, exportação e compartilhamento',
    'Ao exportar um backup ou compartilhar um arquivo, o '
        'conteúdo sai da aplicação por iniciativa sua e passa '
        'a ser responsabilidade sua: guarde os backups em '
        'local seguro e compartilhe apenas com quem você '
        'confia.\n\n'
        'No backup de uma nota protegida, os textos '
        'continuam criptografados e a nota restaurada '
        'continua protegida por senha. Porém, os arquivos '
        'anexados vão dentro do arquivo de backup sem '
        'criptografia e podem ser abertos por quem tiver esse '
        'arquivo. Trate todo backup como arquivo sensível.',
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
        'Note this version\'s limit: attached files (photos, '
        'videos, audios, documents and sheets) and information '
        'such as title, tags and marks are not encrypted. The '
        'password prevents opening the note through the app, '
        'but does not replace the device\'s own lock and '
        'encryption.',
  ),
  _Section(
    '3. Backup, export and sharing',
    'When you export a backup or share a file, the content '
        'leaves the app at your initiative and becomes your '
        'responsibility: keep backups in a safe place and share '
        'only with people you trust.\n\n'
        'In a protected note\'s backup, texts remain encrypted '
        'and the restored note stays password-protected. '
        'However, attached files travel inside the backup file '
        'unencrypted and can be opened by whoever has that '
        'file. Treat every backup as a sensitive file.',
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
