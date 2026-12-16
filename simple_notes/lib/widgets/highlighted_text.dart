import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/translations.dart';
import '../utils/text_normalize.dart';

/// Resultado de busca aplicado a UM balão.
class SearchHighlight {
  final List<MatchRange> matches;

  /// Consulta que gerou [matches]. Permite recalcular o destaque
  /// quando a tela mostra um texto diferente do nome real (ex.:
  /// rótulo genérico `foto.png` no Caderno com nomes ocultos), sem
  /// reaproveitar intervalos que apontam para outro texto.
  final String query;

  /// Índice, em [matches], da ocorrência atual (-1 = nenhuma neste balão).
  final int currentMatch;

  /// Casou só pelo nome ORIGINAL do arquivo (nada a destacar no balão).
  final bool originalNameOnly;

  const SearchHighlight({
    required this.matches,
    this.query = '',
    this.currentMatch = -1,
    this.originalNameOnly = false,
  });
}

/// Um link externo reconhecido dentro de um texto comum.
class TextLinkRange {
  final int start;
  final int end;
  final Uri uri;

  const TextLinkRange({
    required this.start,
    required this.end,
    required this.uri,
  });
}

final _linkPattern = RegExp(
  r'''((?:https?://|www\.)[^\s<>"']+)|(?:^|[^\w@.-])((?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:com\.br|org\.br|net\.br|gov\.br|edu\.br|com|org|net|io|dev|app|br|me|info|site|online|tech|ai|co|gg|tv|fm|cloud|digital|store|blog|news|xyz|us|uk|pt|es|fr|de|it|nl|ca|au|jp|cn|in)(?![a-z0-9])(?::\d{1,5})?(?:/[^\s<>"']*)?)(?!\.[a-z0-9])''',
  caseSensitive: false,
);

/// Reconhece endereços escritos como texto: `https://...`,
/// `http://...`, `www.exemplo.com` e domínios comuns como
/// `exemplo.com.br/caminho`. Pontuação de fim de frase e parênteses
/// que só envolvem o link ficam fora do endereço.
List<TextLinkRange> findTextLinks(String text) {
  final links = <TextLinkRange>[];
  for (final match in _linkPattern.allMatches(text)) {
    var raw = match.group(1) ?? match.group(2) ?? '';
    final start = match.end - raw.length;
    var end = match.end;

    while (raw.isNotEmpty && '.,;:!?'.contains(raw[raw.length - 1])) {
      raw = raw.substring(0, raw.length - 1);
      end--;
    }
    while (raw.isNotEmpty &&
        ((raw.endsWith(')') && !raw.contains('(')) ||
            (raw.endsWith(']') && !raw.contains('[')) ||
            (raw.endsWith('}') && !raw.contains('{')))) {
      raw = raw.substring(0, raw.length - 1);
      end--;
    }
    if (raw.isEmpty) continue;

    final lower = raw.toLowerCase();
    final normalized =
        lower.startsWith('http://') || lower.startsWith('https://')
            ? raw
            : 'https://$raw';
    final uri = Uri.tryParse(normalized);
    if (uri == null || uri.host.isEmpty || !uri.host.contains('.')) {
      continue;
    }
    links.add(TextLinkRange(start: start, end: end, uri: uri));
  }
  return links;
}

/// Converte um `href` de Markdown/HTML em endereço externo, quando
/// ele aponta para um site. Âncoras e caminhos relativos devolvem
/// `null`, porque não há site externo para abrir.
Uri? externalUriForHref(String? href) {
  final value = href?.trim() ?? '';
  if (value.isEmpty) return null;
  final links = findTextLinks(value);
  if (links.length == 1 && links.first.start == 0 && links.first.end == value.length) {
    return links.first.uri;
  }
  return null;
}

/// Abre um endereço no navegador/aplicativo externo. O Envelo Notes
/// continua sem permissão de INTERNET: quem acessa o site é o outro
/// aplicativo, escolhido pelo Android.
Future<void> openExternalLink(BuildContext context, Uri uri) async {
  final messenger = ScaffoldMessenger.of(context);
  var opened = false;
  try {
    opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    opened = false;
  }
  if (!opened) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(tr('Não foi possível abrir o link.'))),
      );
  }
}

/// Texto com as ocorrências destacadas; a atual em laranja, as demais
/// em amarelo. Com [linkify], endereços de site viram links clicáveis
/// que abrem fora do app, sem perder o destaque da busca.
Widget highlightedText(
  String text,
  TextStyle style,
  SearchHighlight? h, {
  int? maxLines,
  TextOverflow? overflow,
  TextAlign? textAlign,
  bool linkify = false,
  bool selectable = false,
}) {
  return _HighlightedText(
    text: text,
    style: style,
    highlight: h,
    maxLines: maxLines,
    overflow: overflow,
    textAlign: textAlign,
    linkify: linkify,
    selectable: selectable,
  );
}

class _HighlightedText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final SearchHighlight? highlight;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final bool linkify;
  final bool selectable;

  const _HighlightedText({
    required this.text,
    required this.style,
    required this.highlight,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.linkify = false,
    this.selectable = false,
  });

  @override
  State<_HighlightedText> createState() => _HighlightedTextState();
}

class _HighlightedTextState extends State<_HighlightedText> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();

    final text = widget.text;
    final highlight = widget.highlight;
    final links =
        widget.linkify ? findTextLinks(text) : const <TextLinkRange>[];
    final matches = highlight?.matches ?? const <MatchRange>[];

    if (links.isEmpty && matches.isEmpty) {
      return widget.selectable
          ? SelectableText(
              text,
              style: widget.style,
              maxLines: widget.maxLines,
              textAlign: widget.textAlign,
            )
          : Text(
              text,
              style: widget.style,
              maxLines: widget.maxLines,
              overflow: widget.overflow,
              textAlign: widget.textAlign,
            );
    }

    final boundaries = <int>{0, text.length};
    for (final link in links) {
      boundaries
        ..add(link.start)
        ..add(link.end);
    }
    for (final match in matches) {
      if (match.start >= 0 && match.end <= text.length) {
        boundaries
          ..add(match.start)
          ..add(match.end);
      }
    }
    final points = boundaries.toList()..sort();
    final scheme = Theme.of(context).colorScheme;
    final spans = <InlineSpan>[];

    for (var i = 0; i + 1 < points.length; i++) {
      final start = points[i];
      final end = points[i + 1];
      if (start >= end) continue;

      TextLinkRange? link;
      for (final candidate in links) {
        if (start >= candidate.start && end <= candidate.end) {
          link = candidate;
          break;
        }
      }

      var matchIndex = -1;
      for (var j = 0; j < matches.length; j++) {
        final match = matches[j];
        if (start >= match.start && end <= match.end) {
          matchIndex = j;
          break;
        }
      }
      final isCurrent =
          matchIndex >= 0 && matchIndex == highlight?.currentMatch;

      var style = widget.style;
      if (link != null) {
        style = style.copyWith(
          color: scheme.primary,
          decoration: TextDecoration.combine([
            if (style.decoration != null) style.decoration!,
            TextDecoration.underline,
          ]),
          decorationColor: scheme.primary,
        );
      }
      if (matchIndex >= 0) {
        style = style.copyWith(
          backgroundColor:
              isCurrent ? const Color(0xFFFF9800) : const Color(0x66FFEB3B),
          color: Colors.black,
          fontWeight: isCurrent ? FontWeight.w700 : style.fontWeight,
        );
      }

      TapGestureRecognizer? recognizer;
      if (link != null) {
        final uri = link.uri;
        recognizer = TapGestureRecognizer()
          ..onTap = () => openExternalLink(context, uri);
        _recognizers.add(recognizer);
      }

      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: style,
          recognizer: recognizer,
          mouseCursor: link == null ? null : SystemMouseCursors.click,
          semanticsLabel: link?.uri.toString(),
        ),
      );
    }

    final span = TextSpan(style: widget.style, children: spans);
    return widget.selectable
        ? SelectableText.rich(
            span,
            maxLines: widget.maxLines,
            textAlign: widget.textAlign,
          )
        : Text.rich(
            span,
            maxLines: widget.maxLines,
            overflow: widget.overflow,
            textAlign: widget.textAlign,
          );
  }
}


/// Trecho já formatado para [LinkifiedRichText].
class LinkTextSegment {
  final String text;
  final TextStyle style;
  final Uri? uri;

  const LinkTextSegment(this.text, this.style, {this.uri});
}

/// Texto rico com trechos clicáveis, cuidando do ciclo de vida dos
/// reconhecedores de toque. Usado pelos visualizadores de documento,
/// onde negrito/itálico/código precisam conviver com o link.
class LinkifiedRichText extends StatefulWidget {
  final List<LinkTextSegment> segments;

  const LinkifiedRichText({super.key, required this.segments});

  @override
  State<LinkifiedRichText> createState() => _LinkifiedRichTextState();
}

class _LinkifiedRichTextState extends State<LinkifiedRichText> {
  final _recognizers = <TapGestureRecognizer>[];

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _disposeRecognizers();
    final spans = <InlineSpan>[];
    for (final segment in widget.segments) {
      TapGestureRecognizer? recognizer;
      final uri = segment.uri;
      if (uri != null) {
        recognizer = TapGestureRecognizer()
          ..onTap = () => openExternalLink(context, uri);
        _recognizers.add(recognizer);
      }
      spans.add(
        TextSpan(
          text: segment.text,
          style: segment.style,
          recognizer: recognizer,
          mouseCursor: uri == null ? null : SystemMouseCursors.click,
          semanticsLabel: uri?.toString(),
        ),
      );
    }
    return Text.rich(TextSpan(children: spans));
  }
}
