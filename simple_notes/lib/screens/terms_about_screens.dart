import 'package:flutter/material.dart';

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
      appBar: AppBar(title: const Text('Termos de Uso')),
      body: const _TextPage(sections: _termsSections),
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
      appBar: AppBar(title: const Text('Sobre')),
      body: const _TextPage(sections: _aboutSections),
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
        'Ela é um arquivo pessoal offline: suas conversas, '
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
        'exportar (backup) e excluir conversas e arquivos '
        'quando quiser. Excluir a aplicação do aparelho apaga '
        'também os dados guardados por ela.',
  ),
  _Section(
    '2. Conversas protegidas por senha',
    'Você pode proteger conversas com senha. Os textos da '
        'conversa protegida são criptografados no próprio '
        'aparelho e a senha não é enviada nem guardada em '
        'nenhum servidor — ela não existe fora da sua memória. '
        'Por isso, se você esquecer a senha, não há como '
        'recuperar esses textos: nem o desenvolvedor consegue '
        'acessá-los.\n\n'
        'Atenção ao limite desta versão: os arquivos anexados '
        '(fotos, vídeos, áudios, documentos e folhas) e '
        'informações como título, tags e marcações não são '
        'criptografados. A senha impede abrir a conversa pela '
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
        'No backup de uma conversa protegida, os textos '
        'continuam criptografados e a conversa restaurada '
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
    'Arquivo — Simple Notes',
    'Versão ${AboutScreen.version}\n\n'
        'Um arquivo pessoal em forma de conversa. Em vez de '
        'pastas e arquivos soltos, você guarda textos, fotos, '
        'vídeos, áudios, documentos e folhas desenhadas em '
        'conversas — como mensagens para você mesmo —, '
        'organiza com envelopes e tags, marca datas no '
        'calendário e recebe lembretes.',
  ),
  _Section(
    'Offline por desenho',
    'Tudo fica no seu aparelho: sem conta, sem nuvem e sem '
        'internet. Conversas podem ser protegidas por senha '
        'com criptografia local, e o backup é um arquivo seu, '
        'para guardar onde quiser.',
  ),
  _Section(
    'Feito para durar',
    'Dois modos de leitura (Padrão e Caderno), busca dentro '
        'das conversas e dos envelopes, folha de desenho com '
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
