import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/tag.dart';
import '../providers/tag_providers.dart';
import '../repositories/tag_repository.dart';
import '../utils/tag_colors.dart';
import 'color_wheel.dart';
import 'landscape_form_dialog.dart';
import '../l10n/translations.dart';

/// Cria uma Tag (nome + cor da paleta). Se o nome normalizado já existir,
/// devolve a Tag existente. Retorna null se o usuário cancelar.
Future<Tag?> showCreateTagDialog(
  BuildContext context,
  WidgetRef ref,
  String conversationId,
) async {
  final repo = ref.read(tagRepositoryProvider);
  Tag? created;

  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _TagEditorDialog(
      title: tr('Nova tag'),
      onSave: (nome, cor) async {
        try {
          created = await repo.createOrGet(
            conversationId: conversationId,
            nome: nome,
            cor: cor,
          );
          return null;
        } on ArgumentError catch (e) {
          return '${e.message}';
        } on StateError catch (e) {
          return e.message;
        }
      },
    ),
  );

  return saved == true ? created : null;
}
/// Edita nome e/ou cor de uma Tag, valendo para TODAS as anotações que a
/// usam. Retorna true se salvou.
Future<bool> showEditTagDialog(
  BuildContext context,
  WidgetRef ref,
  Tag tag,
) async {
  final repo = ref.read(tagRepositoryProvider);

  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => _TagEditorDialog(
      title: tr('Configurar tag'),
      initial: tag,
      helper: tr('A alteração vale para todas as anotações desta nota com esta tag.'),
      onSave: (nome, cor) async {
        try {
          await repo.update(tag.id, nome: nome, cor: cor);
          return null;
        } on DuplicateTagNameException catch (e) {
          return e.toString();
        } on ArgumentError catch (e) {
          return '${e.message}';
        } on StateError catch (e) {
          return e.message;
        }
      },
    ),
  );

  return saved == true;
}

class _TagEditorDialog extends StatefulWidget {
  final String title;
  final Tag? initial;
  final String? helper;

  /// Devolve o texto do erro (o diálogo continua aberto) ou null se salvou.
  final Future<String?> Function(String nome, String cor) onSave;

  const _TagEditorDialog({
    required this.title,
    required this.onSave,
    this.initial,
    this.helper,
  });

  @override
  State<_TagEditorDialog> createState() => _TagEditorDialogState();
}

class _TagEditorDialogState extends State<_TagEditorDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial?.nome ?? '');
  late String _cor = widget.initial?.cor ?? kTagPalette.first;
  String? _error;
  bool _saving = false;

  /// True quando a cor atual não é uma das 10 fixas: foi escolhida na
  /// roda de cores e gravada como hex, no mesmo formato de sempre.
  bool get _isCustomColor => !kTagPalette.contains(_cor);

  Future<void> _pickCustomColor() async {
    final picked = await showColorWheelDialog(
      context,
      initialColor: tagColorFromHex(_cor),
    );
    if (picked == null || !mounted) return;
    setState(() => _cor = colorToHex(picked));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final nome = TagRepository.normalizeName(_controller.text);
    if (nome.isEmpty) {
      setState(() => _error = tr('Informe um nome.'));
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    String? error;
    try {
      error = await widget.onSave(nome, _cor);
    } catch (e) {
      debugPrint('Erro ao salvar tag: $e');
      error = tr('Não foi possível salvar a tag.');
    }
    if (!mounted) return;

    if (error != null) {
      setState(() {
        _saving = false;
        _error = error;
      });
      return;
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return LandscapeFormDialog(
      icon: Icons.label_outline,
      title: Text(widget.title),
      content: LandscapeFieldPair(
        firstFlex: 2,
        secondFlex: 3,
        first: TextField(
          controller: _controller,
          autofocus: true,
          enabled: !_saving,
          maxLength: 30,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: tr('Nome'),
            helperText: widget.helper ?? tr('Salvo em maiúsculas'),
            // Sem teto de linhas: com a fonte grande a instrução
            // passava de 2 linhas e era cortada com reticências.
            errorText: _error,
            counterText: '',
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
          onSubmitted: (_) => _save(),
        ),
        // Na horizontal Nome e Cor ficam lado a lado; na vertical
        // a cor volta pra baixo do nome, como sempre.
        second: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('Cor'), style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              // Alvo de toque de 48 em volta do círculo de 36;
              // o espaçamento menor compensa o passo.
              spacing: 2,
              runSpacing: 2,
              children: [
                for (final hex in kTagPalette)
                  _ColorDot(
                    hex: hex,
                    selected: hex == _cor,
                    onTap: _saving ? null : () => setState(() => _cor = hex),
                  ),
                // Cor personalizada: abre a roda de cores. Quando a cor
                // atual é personalizada, o ponto mostra essa cor (com o
                // check); senão, mostra o arco-íris da roda.
                _CustomColorDot(
                  hex: _isCustomColor ? _cor : null,
                  selected: _isCustomColor,
                  onTap: _saving ? null : _pickCustomColor,
                ),
              ],
            ),
            if (_isCustomColor) ...[
              const SizedBox(height: 8),
              Text(
                'Personalizada: $_cor',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(tr('Salvar')),
        ),
      ],
    );
  }
}

class _ColorDot extends StatelessWidget {
  final String hex;
  final bool selected;
  final VoidCallback? onTap;

  const _ColorDot({required this.hex, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = tagColorFromHex(hex);
    final onColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
            ? Colors.white
            : Colors.black87;

    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 48,
        height: 48,
        child: Center(
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: selected
                  ? Border.all(
                      width: 3,
                      color: Theme.of(context).colorScheme.onSurface,
                    )
                  : null,
            ),
            child: selected
                ? Icon(Icons.check, size: 20, color: onColor)
                : null,
          ),
        ),
      ),
    );
  }
}

/// Ponto da cor personalizada: abre a roda de cores. [hex] null =
/// nenhuma cor personalizada escolhida ainda (mostra o arco-íris);
/// informado = mostra essa cor.
class _CustomColorDot extends StatelessWidget {
  final String? hex;
  final bool selected;
  final VoidCallback? onTap;

  const _CustomColorDot({this.hex, required this.selected, this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = hex == null ? null : tagColorFromHex(hex!);
    final onColor = color == null
        ? Colors.white
        : ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black87;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: color == null
                      ? const SweepGradient(
                          colors: [
                            Color(0xFFFF0000),
                            Color(0xFFFFFF00),
                            Color(0xFF00FF00),
                            Color(0xFF00FFFF),
                            Color(0xFF0000FF),
                            Color(0xFFFF00FF),
                            Color(0xFFFF0000),
                          ],
                        )
                      : null,
                  color: color,
                  border: selected
                      ? Border.all(
                          width: 3,
                          color: Theme.of(context).colorScheme.onSurface,
                        )
                      : null,
                ),
                child: Icon(
                  selected ? Icons.check : Icons.palette_outlined,
                  size: 20,
                  color: onColor,
                ),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            tr('Personalizada'),
            style: const TextStyle(fontSize: 10),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
