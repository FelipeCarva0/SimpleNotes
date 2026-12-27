import 'dart:async';
import 'package:flutter/material.dart';

import '../l10n/translations.dart';
import 'highlighted_text.dart';
import 'landscape_form_dialog.dart';

/// Linhas de um nome/legenda acompanhando a fonte: o teto de
/// linhas de sempre vale em fonte normal e cresce com a escala,
/// para o nome não ser cortado só porque cada linha passou a
/// caber menos caracteres. Reticências continuam depois do teto.
int scaledMaxLines(BuildContext context, int base) {
  final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5);
  return (base * scale).ceil();
}

/// Texto estruturado dentro da anotação: lista de tarefas
/// (checklist) e tabela, guardados como texto comum na própria
/// anotação — sem arquivo, sem tipo novo no banco.
///
/// Formatos (markdown simples, legível fora do app também):
/// - Checklist: linhas `- [ ] item` / `- [x] item`.
/// - Tabela: linhas `| a | b |` com linha separadora `| --- | --- |`
///   logo após o cabeçalho.
///
/// Na tela, a checklist mostra caixinhas marcáveis e a tabela
/// aparece desenhada; tocar numa caixinha ou editar a tabela
/// reescreve o texto da anotação via [onChanged].

final _checkLine = RegExp(r'^\s*[-*]\s+\[( |x|X)\]\s+(.*)$');
final _tableSep = RegExp(r'^\s*\|?[\s:|-]+\|?\s*$');

bool _isTableRow(String line) =>
    line.trim().startsWith('|') && line.trim().endsWith('|');

List<String> _tableCells(String line) {
  final trimmed = line.trim();
  final inner = trimmed.substring(1, trimmed.length - 1);
  // Divide só nos '|' não escapados: '\|' dentro da célula é um
  // '|' literal do conteúdo, e '<br>' é a quebra de linha da célula
  // (ver tableToMarkdown).
  final cells = <String>[];
  final current = StringBuffer();
  for (var i = 0; i < inner.length; i++) {
    final ch = inner[i];
    if (ch == r'\' && i + 1 < inner.length && inner[i + 1] == '|') {
      current.write('|');
      i++;
    } else if (ch == '|') {
      cells.add(current.toString());
      current.clear();
    } else {
      current.write(ch);
    }
  }
  cells.add(current.toString());
  return cells.map((c) => c.trim().replaceAll('<br>', '\n')).toList();
}

bool hasStructuredContent(String text) {
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    if (_checkLine.hasMatch(lines[i])) return true;
    if (_isTableRow(lines[i]) &&
        i + 1 < lines.length &&
        _tableSep.hasMatch(lines[i + 1]) &&
        lines[i + 1].contains('-')) {
      return true;
    }
  }
  return false;
}

bool isChecklistText(String text) =>
    text.split('\n').any((l) => _checkLine.hasMatch(l));

bool isTableText(String text) {
  final lines = text.split('\n');
  for (var i = 0; i + 1 < lines.length; i++) {
    if (_isTableRow(lines[i]) &&
        _tableSep.hasMatch(lines[i + 1]) &&
        lines[i + 1].contains('-')) {
      return true;
    }
  }
  return false;
}

/// Itens da checklist como (rótulo, feito).
List<(String, bool)> checklistItems(String text) => [
  for (final line in text.split('\n'))
    if (_checkLine.firstMatch(line) case final m?)
      (m.group(2)!, m.group(1)!.toLowerCase() == 'x'),
];

/// Substitui as linhas da checklist pelos itens novos, mantendo o
/// resto do texto.
String replaceChecklist(String text, List<(String, bool)> items) {
  final lines = text.split('\n');
  final first = lines.indexWhere((l) => _checkLine.hasMatch(l));
  final newLines = [
    for (final (label, done) in items) '- [${done ? 'x' : ' '}] $label',
  ];
  if (first < 0) return newLines.join('\n');
  // Remove TODAS as linhas de checklist (mesmo separadas por texto
  // ou linha em branco) e insere a lista nova onde a primeira
  // estava — senão os itens fora do primeiro bloco duplicavam.
  final rest = [
    for (final line in lines)
      if (!_checkLine.hasMatch(line)) line,
  ];
  return [
    ...rest.sublist(0, first),
    ...newLines,
    ...rest.sublist(first),
  ].join('\n');
}

List<List<String>>? tableRows(String text) {
  final lines = text.split('\n');
  for (var i = 0; i + 1 < lines.length; i++) {
    if (_isTableRow(lines[i]) &&
        _tableSep.hasMatch(lines[i + 1]) &&
        lines[i + 1].contains('-')) {
      final rows = <List<String>>[_tableCells(lines[i])];
      var j = i + 2;
      while (j < lines.length && _isTableRow(lines[j])) {
        rows.add(_tableCells(lines[j]));
        j++;
      }
      return rows;
    }
  }
  return null;
}

String replaceTable(String text, List<List<String>> rows) {
  final lines = text.split('\n');
  for (var i = 0; i + 1 < lines.length; i++) {
    if (_isTableRow(lines[i]) &&
        _tableSep.hasMatch(lines[i + 1]) &&
        lines[i + 1].contains('-')) {
      var j = i + 2;
      while (j < lines.length && _isTableRow(lines[j])) {
        j++;
      }
      return [
        ...lines.sublist(0, i),
        ...tableToMarkdown(rows).split('\n'),
        ...lines.sublist(j),
      ].join('\n');
    }
  }
  return tableToMarkdown(rows);
}

class StructuredTextView extends StatelessWidget {
  final String text;
  final TextStyle style;
  final SearchHighlight? highlight;

  /// Chamado com o texto reescrito ao marcar/desmarcar um item ou
  /// ao salvar a edição da tabela. `null` = só leitura.
  final ValueChanged<String>? onChanged;

  /// Edição da lista/tabela tratada por fora (a tela da nota, que
  /// guarda o rascunho da alteração parcial e salva pelo caminho de
  /// sempre). Quando presente, tocar no item/tabela chama isto em
  /// vez de abrir o editor aqui dentro — o salvamento NÃO passa por
  /// [onChanged] nesse caso. `null` (calendário, prévia) mantém o
  /// editor interno, sem rascunho.
  final Future<void> Function()? onEditChecklist;
  final Future<void> Function()? onEditTable;

  const StructuredTextView({
    super.key,
    required this.text,
    required this.style,
    this.highlight,
    this.onChanged,
    this.onEditChecklist,
    this.onEditTable,
  });

  @override
  Widget build(BuildContext context) {
    if (!hasStructuredContent(text)) {
      return highlightedText(text, style, highlight, linkify: true);
    }
    final lines = text.split('\n');
    final children = <Widget>[];
    var i = 0;
    while (i < lines.length) {
      final check = _checkLine.firstMatch(lines[i]);
      if (check != null) {
        final index = i;
        final done = check.group(1)!.toLowerCase() == 'x';
        final label = check.group(2)!;
        children.add(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // A caixinha cresce com a fonte: 28 px em fonte
              // normal, alvo tocável maior e alinhado à primeira
              // linha do item em fonte grande.
              SizedBox(
                width: 28 *
                    MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6),
                height: 28 *
                    MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6),
                child: Checkbox(
                  value: done,
                  visualDensity: VisualDensity.compact,
                  onChanged: onChanged == null
                      ? null
                      : (value) {
                          final updated = [...lines];
                          updated[index] =
                              '- [${value == true ? 'x' : ' '}] $label';
                          onChanged!(updated.join('\n'));
                        },
                ),
              ),
              Flexible(
                child: GestureDetector(
                  // Tocar no item (não na caixinha) abre o editor da
                  // lista — é o caminho de edição também no pop-up
                  // do calendário, onde não há o toque externo da
                  // nota. Em modo seleção o onChanged é null (e a
                  // camada externa ignora os toques internos).
                  behavior: HitTestBehavior.opaque,
                  onTap: onChanged == null
                      ? null
                      : () async {
                          if (onEditChecklist != null) {
                            await onEditChecklist!();
                            return;
                          }
                          final items = await showChecklistEditorDialog(
                            context,
                            initial: checklistItems(text),
                          );
                          if (items == null) return;
                          onChanged!(replaceChecklist(text, items));
                        },
                  child: Padding(
                    padding: EdgeInsets.only(
                      top: 4 *
                          MediaQuery.textScalerOf(context)
                              .scale(1)
                              .clamp(1.0, 2.0),
                    ),
                    child: highlightedText(
                      label,
                      style.copyWith(
                        decoration: done
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                      null,
                      linkify: true,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
        i++;
        continue;
      }
      if (_isTableRow(lines[i]) &&
          i + 1 < lines.length &&
          _tableSep.hasMatch(lines[i + 1]) &&
          lines[i + 1].contains('-')) {
        final start = i;
        final rows = <List<String>>[_tableCells(lines[i])];
        i += 2;
        while (i < lines.length && _isTableRow(lines[i])) {
          rows.add(_tableCells(lines[i]));
          i++;
        }
        final end = i;
        children.add(
          _TableBlock(
            rows: rows,
            style: style,
            // Sem botões abaixo da tabela: tocar nela abre a tela
            // única (Visualizar/Editar). Vale na nota e no pop-up
            // do calendário; em seleção o onChanged é null.
            onEdit: onChanged == null
                ? null
                : () async {
                    if (onEditTable != null) {
                      await onEditTable!();
                      return;
                    }
                    final edited = await showTableEditorDialog(
                      context,
                      initial: rows,
                    );
                    if (edited == null) return;
                    final updated = [
                      ...lines.sublist(0, start),
                      ...tableToMarkdown(edited).split('\n'),
                      ...lines.sublist(end),
                    ];
                    onChanged!(updated.join('\n'));
                  },
          ),
        );
        continue;
      }
      if (lines[i].trim().isNotEmpty) {
        children.add(
          highlightedText(lines[i], style, highlight, linkify: true),
        );
      }
      i++;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}

class _TableBlock extends StatelessWidget {
  final List<List<String>> rows;
  final TextStyle style;
  final VoidCallback? onEdit;

  const _TableBlock({required this.rows, required this.style, this.onEdit});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cols = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    final table = Table(
      border: TableBorder.all(
        color: scheme.onPrimaryContainer.withValues(alpha: 0.35),
      ),
      // Teto por coluna: célula com texto longo quebra de linha
      // dentro do teto em vez de virar uma coluna gigante que só
      // se lê rolando (a tabela inteira continua rolando na
      // horizontal quando há colunas demais).
      defaultColumnWidth: MaxColumnWidth(
        const IntrinsicColumnWidth(),
        FixedColumnWidth(
          (MediaQuery.sizeOf(context).width * 0.55).clamp(140.0, 320.0),
        ),
      ),
      children: [
        for (var r = 0; r < rows.length; r++)
          TableRow(
            decoration: r == 0
                ? BoxDecoration(
                    color: scheme.onPrimaryContainer.withValues(alpha: 0.08),
                  )
                : null,
            children: [
              for (var c = 0; c < cols; c++)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  child: highlightedText(
                    c < rows[r].length ? rows[r][c] : '',
                    r == 0
                        ? style.copyWith(fontWeight: FontWeight.w700)
                        : style,
                    null,
                    linkify: true,
                  ),
                ),
            ],
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: GestureDetector(
        onTap: onEdit,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: table,
        ),
      ),
    );
  }
}

String tableToMarkdown(List<List<String>> rows) {
  if (rows.isEmpty) return '';
  final cols = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
  // '|' da célula vira '\|' e quebra de linha vira '<br>', pra
  // célula com esses caracteres sobreviver ao ida-e-volta do texto
  // (antes '|' virava '/' e a quebra partia a linha da tabela).
  String encode(String cell) => cell
      .replaceAll('|', r'\|')
      .replaceAll('\r\n', '<br>')
      .replaceAll('\n', '<br>');
  String rowLine(List<String> row) =>
      '| ${[for (var c = 0; c < cols; c++) c < row.length ? encode(row[c]) : ''].join(' | ')} |';
  return [
    rowLine(rows.first),
    '| ${List.filled(cols, '---').join(' | ')} |',
    for (final row in rows.skip(1)) rowLine(row),
  ].join('\n');
}

/// Editor de tabela: grade de campos, adicionar/remover linhas e
/// colunas. Devolve as linhas editadas ou `null` se sair sem salvar.
///
/// [onChanged] recebe as linhas a cada alteração parcial (digitar,
/// mexer na estrutura, desfazer/refazer): é o que alimenta o
/// rascunho de edição da anotação, para sair e voltar sem perder o
/// que já foi mexido. [onDiscardDraft] é o Cancelar explícito:
/// descarta o rascunho e volta ao original — sair pelo voltar, ao
/// contrário, mantém o rascunho. Na criação de uma tabela nova os
/// dois são `null` e nada muda.
Future<List<List<String>>?> showTableEditorDialog(
  BuildContext context, {
  List<List<String>>? initial,
  ValueChanged<List<List<String>>>? onChanged,
  VoidCallback? onDiscardDraft,
}) {
  return Navigator.push<List<List<String>>>(
    context,
    MaterialPageRoute(
      builder: (_) => _TableScreen(
        initial:
            initial ??
            [
              [tr('Coluna 1'), tr('Coluna 2')],
              ['', ''],
            ],
        onChanged: onChanged,
        onDiscardDraft: onDiscardDraft,
      ),
    ),
  );
}

/// Tela única da tabela: alterna entre visualizar (tela cheia,
/// com zoom) e editar (grade quadrada estilo planilha).
class _TableScreen extends StatefulWidget {
  final List<List<String>> initial;
  final ValueChanged<List<List<String>>>? onChanged;
  final VoidCallback? onDiscardDraft;

  const _TableScreen({
    required this.initial,
    this.onChanged,
    this.onDiscardDraft,
  });

  @override
  State<_TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends State<_TableScreen> {
  bool _viewing = false;
  int? _selRow;
  int? _selCol;
  late List<List<TextEditingController>> _cells;

  // Desfazer/refazer: pilhas de retratos da tabela inteira.
  final _undoStack = <List<List<String>>>[];
  final _redoStack = <List<List<String>>>[];
  Timer? _snapshotTimer;
  bool _applyingSnapshot = false;

  @override
  void initState() {
    super.initState();
    // Normaliza linhas irregulares (tabela digitada à mão pode ter
    // linha com menos células): a grade acessa _cells[r][c] pra
    // toda coluna, então toda linha precisa ter o mesmo tamanho.
    final cols = widget.initial.fold<int>(
      1,
      (m, r) => r.length > m ? r.length : m,
    );
    _cells = [
      for (final row in widget.initial)
        [
          for (var c = 0; c < cols; c++)
            TextEditingController(text: c < row.length ? row[c] : ''),
        ],
    ];
    for (final row in _cells) {
      for (final c in row) {
        c.addListener(_onCellChanged);
      }
    }
    _lastSnapshot = _rows;
  }

  /// Edição parcial já aparece na visualização: qualquer mudança
  /// numa célula reconstrói a tela, então alternar pra Visualizar
  /// mostra a tabela como está ficando, sem precisar salvar.
  void _notifyChanged() => widget.onChanged?.call(_rows);

  void _onCellChanged() {
    if (_applyingSnapshot) return;
    if (mounted) setState(() {});
    _notifyChanged();
    // Agrupa a digitação: um retrato por pausa, não por tecla.
    _snapshotTimer?.cancel();
    _snapshotTimer = Timer(const Duration(milliseconds: 700), () {
      _pushUndo(_lastSnapshot);
      _lastSnapshot = _rows;
    });
  }

  late List<List<String>> _lastSnapshot;

  void _pushUndo(List<List<String>> snapshot) {
    if (_undoStack.isNotEmpty &&
        _undoStack.last.toString() == snapshot.toString()) {
      return;
    }
    _undoStack.add(snapshot);
    if (_undoStack.length > 100) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _applySnapshot(List<List<String>> rows) {
    _applyingSnapshot = true;
    for (final row in _cells) {
      for (final c in row) {
        c.dispose();
      }
    }
    _cells = [
      for (final row in rows)
        [
          for (final cell in row)
            TextEditingController(text: cell)..addListener(_onCellChanged),
        ],
    ];
    _lastSnapshot = rows;
    _applyingSnapshot = false;
    _notifyChanged();
    // A seleção pode apontar pra linha/coluna que o retrato não
    // tem mais (desfazer uma inserção, por exemplo).
    if (_selRow != null && _selRow! >= _cells.length) _selRow = null;
    if (_selCol != null && _selCol! >= _cols) _selCol = null;
    setState(() {});
  }

  /// Digitação ainda dentro da pausa de agrupamento: fecha o
  /// retrato dela antes de desfazer/refazer, senão o desfazer
  /// pulava esse trecho e o refazer reaplicava por cima de texto
  /// novo.
  void _flushPendingSnapshot() {
    if (_snapshotTimer?.isActive != true) return;
    _snapshotTimer?.cancel();
    _pushUndo(_lastSnapshot);
    _lastSnapshot = _rows;
  }

  /// Antes de mexer na estrutura (linha/coluna): fecha o retrato
  /// da digitação pendente e só então guarda o estado atual —
  /// senão o timer da digitação disparava depois e empilhava um
  /// retrato antigo por cima do da estrutura.
  void _beforeStructuralChange() {
    _flushPendingSnapshot();
    _pushUndo(_rows);
  }

  void _undo() {
    _flushPendingSnapshot();
    if (_undoStack.isEmpty) return;
    _redoStack.add(_rows);
    _applySnapshot(_undoStack.removeLast());
  }

  void _redo() {
    _flushPendingSnapshot();
    if (_redoStack.isEmpty) return;
    _undoStack.add(_rows);
    _applySnapshot(_redoStack.removeLast());
  }

  TextEditingController _newCell() =>
      TextEditingController()..addListener(_onCellChanged);

  @override
  void dispose() {
    _snapshotTimer?.cancel();
    for (final row in _cells) {
      for (final c in row) {
        c.dispose();
      }
    }
    super.dispose();
  }

  int get _cols => _cells.isEmpty ? 0 : _cells.first.length;

  void _addRow() {
    _beforeStructuralChange();
    setState(
      () => _cells.add([for (var i = 0; i < _cols; i++) _newCell()]),
    );
    _lastSnapshot = _rows;
    _notifyChanged();
  }

  void _addCol() {
    _beforeStructuralChange();
    setState(() {
      for (final row in _cells) {
        row.add(_newCell());
      }
    });
    _lastSnapshot = _rows;
    _notifyChanged();
  }

  void _removeRow() {
    if (_cells.length <= 1) return;
    _beforeStructuralChange();
    setState(() {
      for (final c in _cells.removeLast()) {
        c.dispose();
      }
      // Sem isto, selecionar a última linha e remover pelo botão
      // geral deixava a barra de seleção apontando pra fora da
      // grade, e excluir/inserir por ela quebrava.
      if (_selRow != null && _selRow! >= _cells.length) _selRow = null;
    });
    _lastSnapshot = _rows;
    _notifyChanged();
  }

  void _removeCol() {
    if (_cols <= 1) return;
    _beforeStructuralChange();
    setState(() {
      for (final row in _cells) {
        row.removeLast().dispose();
      }
      if (_selCol != null && _selCol! >= _cols) _selCol = null;
    });
    _lastSnapshot = _rows;
    _notifyChanged();
  }

  void _insertRowAt(int index) {
    _beforeStructuralChange();
    setState(
      () => _cells.insert(index, [
        for (var i = 0; i < _cols; i++) _newCell(),
      ]),
    );
    _lastSnapshot = _rows;
    _notifyChanged();
  }

  void _insertColAt(int index) {
    _beforeStructuralChange();
    setState(() {
      for (final row in _cells) {
        row.insert(index, _newCell());
      }
    });
    _lastSnapshot = _rows;
    _notifyChanged();
  }

  void _deleteRowAt(int index) {
    if (_cells.length <= 1) return;
    _beforeStructuralChange();
    setState(() {
      for (final c in _cells.removeAt(index)) {
        c.dispose();
      }
      _selRow = null;
    });
    _lastSnapshot = _rows;
    _notifyChanged();
  }

  void _deleteColAt(int index) {
    if (_cols <= 1) return;
    _beforeStructuralChange();
    setState(() {
      for (final row in _cells) {
        row.removeAt(index).dispose();
      }
      _selCol = null;
    });
    _lastSnapshot = _rows;
    _notifyChanged();
  }

  Widget _selectionBar() {
    final buttons = <Widget>[];
    if (_selRow != null) {
      final r = _selRow!;
      buttons.addAll([
        TextButton.icon(
          onPressed: () => _insertRowAt(r),
          icon: const Icon(Icons.arrow_upward, size: 16),
          label: Text(tr('Linha acima')),
        ),
        TextButton.icon(
          onPressed: () => _insertRowAt(r + 1),
          icon: const Icon(Icons.arrow_downward, size: 16),
          label: Text(tr('Linha abaixo')),
        ),
        TextButton.icon(
          onPressed: () => _deleteRowAt(r),
          icon: const Icon(Icons.delete_outline, size: 16),
          label: Text(tr('Excluir linha')),
        ),
      ]);
    }
    if (_selCol != null) {
      final c = _selCol!;
      buttons.addAll([
        TextButton.icon(
          onPressed: () => _insertColAt(c),
          icon: const Icon(Icons.arrow_back, size: 16),
          label: Text(tr('Coluna à esquerda')),
        ),
        TextButton.icon(
          onPressed: () => _insertColAt(c + 1),
          icon: const Icon(Icons.arrow_forward, size: 16),
          label: Text(tr('Coluna à direita')),
        ),
        TextButton.icon(
          onPressed: () => _deleteColAt(c),
          icon: const Icon(Icons.delete_outline, size: 16),
          label: Text(tr('Excluir coluna')),
        ),
      ]);
    }
    if (buttons.isEmpty) return const SizedBox.shrink();
    // Em fonte grande os botões quebram em linhas visíveis em vez
    // de sumirem na rolagem horizontal.
    if (MediaQuery.textScalerOf(context).scale(1) > 1.3) {
      return Wrap(children: buttons);
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: buttons),
    );
  }

  String _colLetter(int c) {
    var n = c + 1;
    var letters = '';
    while (n > 0) {
      final rem = (n - 1) % 26;
      letters = String.fromCharCode(65 + rem) + letters;
      n = (n - 1) ~/ 26;
    }
    return letters;
  }

  /// Grade quadrada estilo planilha: células quadradas de tamanho
  /// fixo, letras de coluna (A, B, C…) no topo e números de linha
  /// à esquerda, com linhas de grade compartilhadas.
  Widget _excelGrid(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Célula e calha crescem com a fonte (76/34 em fonte normal):
    // com célula fixa, em fonte máxima cabiam ~2 caracteres por
    // linha e o cabeçalho da grade era cortado. A grade rola nos
    // dois sentidos, então crescer não esconde nada.
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final cell = 76.0 * scale.clamp(1.0, 1.8);
    final gutter = 34.0 * scale.clamp(1.0, 1.6);
    final headerHeight = (16 * scale + 12).clamp(28.0, 64.0);
    final borderColor = scheme.outlineVariant;
    Widget headerCell(String label, double width, {VoidCallback? onTap, bool selected = false}) =>
        GestureDetector(
          onTap: onTap,
          child: Container(
            width: width,
            height: headerHeight,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHighest,
              border: Border(
                right: BorderSide(color: borderColor),
                bottom: BorderSide(color: borderColor),
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        );
    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: borderColor),
          left: BorderSide(color: borderColor),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              headerCell('', gutter),
              for (var c = 0; c < _cols; c++)
                headerCell(
                  _colLetter(c),
                  cell,
                  selected: _selCol == c,
                  onTap: () => setState(() {
                    _selCol = _selCol == c ? null : c;
                    _selRow = null;
                  }),
                ),
            ],
          ),
          for (var r = 0; r < _cells.length; r++)
            Row(
              children: [
                GestureDetector(
                  onTap: () => setState(() {
                    _selRow = _selRow == r ? null : r;
                    _selCol = null;
                  }),
                  child: Container(
                    width: gutter,
                    height: cell,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _selRow == r
                          ? scheme.primaryContainer
                          : scheme.surfaceContainerHighest,
                      border: Border(
                        right: BorderSide(color: borderColor),
                        bottom: BorderSide(color: borderColor),
                      ),
                    ),
                    child: Text(
                      '${r + 1}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                for (var c = 0; c < _cols; c++)
                  Container(
                    width: cell,
                    height: cell,
                    decoration: BoxDecoration(
                      color: _selRow == r || _selCol == c
                          ? scheme.primaryContainer.withValues(alpha: 0.45)
                          : r == 0
                          ? scheme.primaryContainer.withValues(alpha: 0.35)
                          : null,
                      border: Border(
                        right: BorderSide(color: borderColor),
                        bottom: BorderSide(color: borderColor),
                      ),
                    ),
                    child: TextField(
                      controller: _cells[r][c],
                      maxLines: null,
                      expands: true,
                      textAlignVertical: TextAlignVertical.top,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: r == 0 ? FontWeight.w700 : null,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: const EdgeInsets.all(6),
                        hintText: r == 0 ? tr('Cabeçalho') : null,
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  List<List<String>> get _rows => [
    for (final row in _cells) [for (final c in row) c.text.trim()],
  ];

  void _save() => Navigator.pop(context, _rows);

  Widget _viewTable(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final rows = _rows;
    final cols = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    return InteractiveViewer(
      constrained: false,
      minScale: 0.5,
      maxScale: 4,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Table(
          border: TableBorder.all(color: scheme.outlineVariant),
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: [
            for (var r = 0; r < rows.length; r++)
              TableRow(
                decoration: r == 0
                    ? BoxDecoration(color: scheme.surfaceContainerHighest)
                    : null,
                children: [
                  for (var c = 0; c < cols; c++)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Text(
                        c < rows[r].length ? rows[r][c] : '',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: r == 0 ? FontWeight.w700 : null,
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _addRemoveButtons() {
    return [
      TextButton.icon(
        onPressed: _addRow,
        icon: const Icon(Icons.add),
        label: Text(tr('Linha')),
      ),
      TextButton.icon(
        onPressed: _removeRow,
        icon: const Icon(Icons.remove),
        label: Text(tr('Linha')),
      ),
      TextButton.icon(
        onPressed: _addCol,
        icon: const Icon(Icons.add),
        label: Text(tr('Coluna')),
      ),
      TextButton.icon(
        onPressed: _removeCol,
        icon: const Icon(Icons.remove),
        label: Text(tr('Coluna')),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height && size.width >= 560;
    final actions = <Widget>[
          // Cancelar explícito (só editando uma anotação existente):
          // descarta o rascunho da alteração parcial e volta ao
          // original. Sair pelo voltar mantém o rascunho.
          if (widget.onDiscardDraft != null)
            TextButton.icon(
              onPressed: () {
                widget.onDiscardDraft!();
                Navigator.pop(context);
              },
              icon: const Icon(Icons.close, size: 18),
              label: Text(tr('Cancelar')),
            ),
          IconButton(
            tooltip: tr('Desfazer'),
            icon: const Icon(Icons.undo),
            // Digitação ainda na pausa de agrupamento também é
            // desfazível, mesmo com a pilha ainda vazia.
            onPressed:
                _undoStack.isEmpty && _snapshotTimer?.isActive != true
                ? null
                : _undo,
          ),
          IconButton(
            tooltip: tr('Refazer'),
            icon: const Icon(Icons.redo),
            onPressed: _redoStack.isEmpty ? null : _redo,
          ),
          // Salvar sempre visível: alternar pra Visualizar pra ver
          // como está ficando não pode esconder o caminho de salvar
          // (na criação, voltar sem salvar perdia a tabela).
          FilledButton(
            onPressed: _save,
            child: Text(tr('Salvar')),
          ),
    ];
    return Scaffold(
      appBar: standardFormAppBar(
        context,
        icon: Icons.table_chart_outlined,
        title: Text(tr('Tabela')),
        actions: actions,
      ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, isLandscape ? 4 : 8, 16, isLandscape ? 4 : 8),
            child: SegmentedButton<bool>(
              // Em fonte grande os ícones saem para os rótulos
              // caberem nos dois segmentos.
              segments: [
                ButtonSegment(
                  value: true,
                  icon: MediaQuery.textScalerOf(context).scale(1) > 1.6
                      ? null
                      : const Icon(Icons.visibility_outlined),
                  label: Text(tr('Visualizar')),
                ),
                ButtonSegment(
                  value: false,
                  icon: MediaQuery.textScalerOf(context).scale(1) > 1.6
                      ? null
                      : const Icon(Icons.edit_outlined),
                  label: Text(tr('Editar')),
                ),
              ],
              selected: {_viewing},
              onSelectionChanged: (selection) =>
                  setState(() => _viewing = selection.first),
            ),
          ),
          Expanded(
            child: _viewing
                ? _viewTable(context)
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: _excelGrid(context),
                        ),
                        const SizedBox(height: 8),
                        _selectionBar(),
                        // Em fonte grande os botões quebram em
                        // linhas visíveis (Wrap) em vez de sumirem
                        // na rolagem horizontal.
                        if (MediaQuery.textScalerOf(context).scale(1) > 1.3)
                          Wrap(
                            children: _addRemoveButtons(),
                          )
                        else
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: _addRemoveButtons(),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Editor de lista de tarefas: itens um por linha, com adicionar e
/// remover. Devolve os itens editados ou `null` se sair sem salvar.
///
/// [onChanged] recebe os itens a cada alteração parcial (digitar,
/// marcar, adicionar, remover): é o que alimenta o rascunho de
/// edição da anotação. O botão Cancelar chama [onDiscardDraft]
/// (descarta o rascunho, volta ao original); fechar pelo voltar ou
/// tocando fora mantém o rascunho. Na criação de uma lista nova os
/// dois são `null` e nada muda.
Future<List<(String, bool)>?> showChecklistEditorDialog(
  BuildContext context, {
  List<(String, bool)>? initial,
  ValueChanged<List<(String, bool)>>? onChanged,
  VoidCallback? onDiscardDraft,
}) {
  return showDialog<List<(String, bool)>>(
    context: context,
    builder: (_) => _ChecklistEditorDialog(
      initial: initial,
      onChanged: onChanged,
      onDiscardDraft: onDiscardDraft,
    ),
  );
}

class _ChecklistEditorDialog extends StatefulWidget {
  final List<(String, bool)>? initial;
  final ValueChanged<List<(String, bool)>>? onChanged;
  final VoidCallback? onDiscardDraft;
  const _ChecklistEditorDialog({
    this.initial,
    this.onChanged,
    this.onDiscardDraft,
  });

  @override
  State<_ChecklistEditorDialog> createState() =>
      _ChecklistEditorDialogState();
}

class _ChecklistEditorDialogState extends State<_ChecklistEditorDialog> {
  late final List<TextEditingController> _items;
  late final List<bool> _done;
  final _focusNodes = <FocusNode>[];
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial == null || initial.isEmpty) {
      _items = [TextEditingController(), TextEditingController()];
      _done = [false, false];
    } else {
      _items = [
        for (final (label, _) in initial) TextEditingController(text: label),
      ];
      _done = [for (final (_, done) in initial) done];
    }
    _focusNodes.addAll([for (var i = 0; i < _items.length; i++) FocusNode()]);
    for (final controller in _items) {
      controller.addListener(_notifyChanged);
    }
  }

  /// Itens como estão agora, inclusive os vazios em edição: o
  /// rascunho guarda a alteração parcial do jeito que ela está, sem
  /// a limpeza que o Salvar faz.
  List<(String, bool)> get _currentItems => [
    for (var i = 0; i < _items.length; i++) (_items[i].text, _done[i]),
  ];

  void _notifyChanged() => widget.onChanged?.call(_currentItems);

  @override
  void dispose() {
    for (final c in _items) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isLandscape = size.width > size.height && size.width >= 560;
    final visibleHeight = size.height - MediaQuery.viewInsetsOf(context).bottom;
    return LandscapeFormDialog(
      icon: Icons.checklist_outlined,
      title: Text(tr('Lista de tarefas')),
      content: SizedBox(
        width: double.maxFinite,
        // Na horizontal o formulário é tela cheia: a lista usa a
        // altura visível menos o cabeçalho padrão e o respiro do
        // corpo (28). A conta antiga, feita pro diálogo, reservava
        // 150 e deixava a lista com só 80px com o teclado aberto.
        // Em fonte grande o cabeçalho cresce (ações embaixo do
        // título) e a reserva acompanha, senão a lista empurrava o
        // formulário para fora da área visível. Em fonte normal as
        // contas são as mesmas de sempre (81 e 150).
        height: isLandscape
            ? (visibleHeight -
                    28 -
                    standardFormHeaderHeight(
                      context,
                      hasActions: true,
                      titleText: tr('Lista de tarefas'),
                    ))
                .clamp(80.0, size.height)
            : (visibleHeight -
                    97 -
                    standardFormHeaderHeight(
                      context,
                      hasActions: true,
                      titleText: tr('Lista de tarefas'),
                    ))
                .clamp(80.0, size.height * 0.65),
        child: SingleChildScrollView(
          controller: _scrollController,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < _items.length; i++)
                // Margem mínima embaixo de cada campo: sem ela os
                // itens ficavam colados um no outro.
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                  children: [
                    Checkbox(
                      value: _done[i],
                      visualDensity: VisualDensity.compact,
                      onChanged: (v) {
                        setState(() => _done[i] = v ?? false);
                        _notifyChanged();
                      },
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _items[i],
                        autofocus: i == 0,
                        focusNode: _focusNodes[i],
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: tr('Item da lista'),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: _items.length <= 1
                          ? null
                          : () {
                              late final TextEditingController removedItem;
                              late final FocusNode removedFocus;
                              setState(() {
                                removedItem = _items.removeAt(i);
                                _done.removeAt(i);
                                removedFocus = _focusNodes.removeAt(i);
                              });
                              // Descartar só depois do frame: o campo
                              // ainda está na árvore neste rebuild.
                              WidgetsBinding.instance.addPostFrameCallback(
                                (_) {
                                  removedItem.dispose();
                                  removedFocus.dispose();
                                },
                              );
                              _notifyChanged();
                            },
                    ),
                  ],
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _items.add(
                        TextEditingController()..addListener(_notifyChanged),
                      );
                      _done.add(false);
                      _focusNodes.add(FocusNode());
                    });
                    _notifyChanged();
                    // A edição vai direto pro item novo — e a lista
                    // rola até ele, senão com muitos itens o foco
                    // caía num campo fora da tela.
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      if (_scrollController.hasClients) {
                        _scrollController.animateTo(
                          _scrollController.position.maxScrollExtent,
                          duration: const Duration(milliseconds: 200),
                          curve: Curves.easeOut,
                        );
                      }
                      _focusNodes.last.requestFocus();
                    });
                  },
                  icon: const Icon(Icons.add),
                  label: Text(tr('Adicionar item')),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            // Cancelar descarta o rascunho da alteração parcial e
            // volta ao original; sair pelo voltar/fora o mantém.
            widget.onDiscardDraft?.call();
            Navigator.pop(context);
          },
          child: Text(tr('Cancelar')),
        ),
        FilledButton(
          onPressed: () {
            final items = <(String, bool)>[
              for (var i = 0; i < _items.length; i++)
                if (_items[i].text.trim().isNotEmpty)
                  (_items[i].text.trim(), _done[i]),
            ];
            Navigator.pop(context, items.isEmpty ? null : items);
          },
          child: Text(tr('Salvar')),
        ),
      ],
    );
  }
}
