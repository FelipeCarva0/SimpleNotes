import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

/// Quadro de horários: rotina semanal fixa (segunda a domingo),
/// independente das marcações do calendário. Item criado aqui NÃO
/// vira marcação e não aparece no calendário; marcação do
/// calendário só é exibida no quadro como lembrete, em leitura.
///
/// Persistência própria em SharedPreferences (JSON): o quadro é
/// global, não pertence a uma nota, por isso não entra no banco
/// das notas nem no backup de nota. Sem migração de banco.

/// Item da rotina semanal. [weekday] segue o padrão do Dart:
/// 1 = segunda ... 7 = domingo. Horários em minutos desde a
/// meia-noite; [endMinutes] pode ser 1440 (24:00).
class TimetableItem {
  final String id;
  final String title;

  /// Texto livre opcional do item (multilinha). Item salvo antes
  /// deste campo não tem a chave no JSON e abre com ''.
  final String details;
  final int weekday;
  final int startMinutes;
  final int endMinutes;

  /// Índice na paleta de cores (a mesma das tags); a tela faz o
  /// módulo pelo tamanho da paleta.
  final int colorIndex;

  const TimetableItem({
    required this.id,
    required this.title,
    this.details = '',
    required this.weekday,
    required this.startMinutes,
    required this.endMinutes,
    required this.colorIndex,
  });

  TimetableItem copyWith({
    String? title,
    String? details,
    int? weekday,
    int? startMinutes,
    int? endMinutes,
    int? colorIndex,
  }) => TimetableItem(
    id: id,
    title: title ?? this.title,
    details: details ?? this.details,
    weekday: weekday ?? this.weekday,
    startMinutes: startMinutes ?? this.startMinutes,
    endMinutes: endMinutes ?? this.endMinutes,
    colorIndex: colorIndex ?? this.colorIndex,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    if (details.isNotEmpty) 'details': details,
    'weekday': weekday,
    'startMinutes': startMinutes,
    'endMinutes': endMinutes,
    'colorIndex': colorIndex,
  };

  /// Item inválido (tipo errado, dia fora de 1..7, fim antes do
  /// início, título vazio) devolve null em vez de lançar: um JSON
  /// estragado não pode derrubar o quadro inteiro.
  static TimetableItem? tryFromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final title = value['title'];
    final details = value['details'];
    final weekday = value['weekday'];
    final start = value['startMinutes'];
    final end = value['endMinutes'];
    final colorIndex = value['colorIndex'];
    if (id is! String || id.isEmpty) return null;
    if (title is! String || title.trim().isEmpty) return null;
    if (weekday is! int || weekday < 1 || weekday > 7) return null;
    if (start is! int || start < 0 || start > 1439) return null;
    if (end is! int || end < 1 || end > 1440 || end <= start) return null;
    return TimetableItem(
      id: id,
      title: title.trim(),
      details: details is String ? details.trim() : '',
      weekday: weekday,
      startMinutes: start,
      endMinutes: end,
      colorIndex: colorIndex is int && colorIndex >= 0 ? colorIndex : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TimetableItem &&
      other.id == id &&
      other.title == title &&
      other.details == details &&
      other.weekday == weekday &&
      other.startMinutes == startMinutes &&
      other.endMinutes == endMinutes &&
      other.colorIndex == colorIndex;

  @override
  int get hashCode =>
      Object.hash(
        id, title, details, weekday, startMinutes, endMinutes, colorIndex);
}

/// Linhas do quadro. Cada linha tem o horário que o usuário
/// quiser ([customRows], lista ordenada de inícios); sem lista
/// própria, as linhas saem da faixa e do passo
/// ([startMinutes]–[endMinutes] de [stepMinutes] em
/// [stepMinutes]), que é o formato salvo antes das linhas
/// individuais existirem — configuração antiga abre igual e só
/// vira lista quando o usuário salva o ajuste de horários.
/// Padrão: 06:00–22:00, de 2 em 2 horas. [endMinutes] é o fim da
/// última linha e a fronteira da faixa "Fora da faixa".
class TimetableConfig {
  final int startMinutes;
  final int endMinutes;
  final int stepMinutes;

  /// Inícios das linhas definidos um a um (minutos desde a
  /// meia-noite, 0–1439). Null = gerar da faixa/passo acima.
  final List<int>? customRows;

  const TimetableConfig({
    this.startMinutes = 360,
    this.endMinutes = 1320,
    this.stepMinutes = 120,
    this.customRows,
  });

  /// Linhas próprias saneadas: dentro do dia, sem duplicata,
  /// ordenadas. Lista vazia/ausente devolve null (gera da faixa).
  List<int>? get _sanitizedRows {
    final rows = customRows;
    if (rows == null) return null;
    final clean = <int>{
      for (final row in rows)
        if (row >= 0 && row <= 1439) row,
    }.toList()
      ..sort();
    return clean.isEmpty ? null : clean;
  }

  /// Valores fora do intervalo possível voltam a um quadro
  /// utilizável (JSON antigo ou editado à mão não trava a grade).
  TimetableConfig get normalized {
    final step = stepMinutes < 5 || stepMinutes > 1440 ? 120 : stepMinutes;
    final rows = _sanitizedRows;
    if (rows != null) {
      var end = endMinutes.clamp(1, 1440);
      if (end <= rows.last) end = math.min(1440, rows.last + 60);
      return TimetableConfig(
        startMinutes: rows.first,
        endMinutes: end,
        stepMinutes: step,
        customRows: rows,
      );
    }
    final start = startMinutes.clamp(0, 1439);
    var end = endMinutes.clamp(1, 1440);
    if (end <= start) end = math.min(1440, start + 60);
    return TimetableConfig(
      startMinutes: start,
      endMinutes: end,
      stepMinutes: step,
    );
  }

  /// Início de cada linha, em ordem. Na faixa/passo, do início
  /// até antes do fim, de passo em passo (a última linha pode ser
  /// parcial: faixa até 21:40 com passo de 2h gera a linha das
  /// 20:00, que termina às 21:40).
  List<int> get rowStarts {
    final config = normalized;
    final rows = config.customRows;
    if (rows != null) return List.of(rows);
    return [
      for (
        var start = config.startMinutes;
        start < config.endMinutes;
        start += config.stepMinutes
      )
        start,
    ];
  }

  /// Fim da linha que começa em [rowStart]: o início da linha
  /// seguinte, ou o fim da faixa na última linha.
  int rowEnd(int rowStart) {
    final rows = rowStarts;
    final index = rows.indexOf(rowStart);
    if (index >= 0 && index + 1 < rows.length) return rows[index + 1];
    return normalized.endMinutes;
  }

  /// Índice da linha que contém [minutes] (a última linha que
  /// começa até ele), ou null se o horário está fora da grade
  /// (antes da primeira linha ou a partir do fim). Quem chama
  /// mostra esses casos na faixa "Fora da faixa", para nada sumir
  /// da tela: remover a linha de um item/marcação não apaga o
  /// dado, ele cai na linha anterior que o contém ou nessa faixa.
  int? rowIndexFor(int minutes) {
    final config = normalized;
    final rows = config.rowStarts;
    if (minutes < rows.first || minutes >= config.endMinutes) {
      return null;
    }
    var index = 0;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i] <= minutes) index = i;
    }
    return index;
  }

  Map<String, Object?> toJson() => {
    'startMinutes': startMinutes,
    'endMinutes': endMinutes,
    'stepMinutes': stepMinutes,
    if (customRows != null) 'rows': customRows,
  };

  static TimetableConfig fromJson(Object? value) {
    if (value is! Map) return const TimetableConfig();
    final start = value['startMinutes'];
    final end = value['endMinutes'];
    final step = value['stepMinutes'];
    final rows = value['rows'];
    return TimetableConfig(
      startMinutes: start is int ? start : 360,
      endMinutes: end is int ? end : 1320,
      stepMinutes: step is int ? step : 120,
      customRows: rows is List
          ? [for (final row in rows) if (row is int) row]
          : null,
    ).normalized;
  }

  @override
  bool operator ==(Object other) {
    if (other is! TimetableConfig) return false;
    if (other.startMinutes != startMinutes ||
        other.endMinutes != endMinutes ||
        other.stepMinutes != stepMinutes) {
      return false;
    }
    final rows = customRows;
    final otherRows = other.customRows;
    if (rows == null || otherRows == null) return rows == otherRows;
    if (rows.length != otherRows.length) return false;
    for (var i = 0; i < rows.length; i++) {
      if (rows[i] != otherRows[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    startMinutes,
    endMinutes,
    stepMinutes,
    customRows == null ? null : Object.hashAll(customRows!),
  );
}

/// Segunda-feira da semana de [day] (só a data, sem horário).
DateTime timetableWeekStart(DateTime day) =>
    // Aritmética de calendário (não Duration) para a virada de
    // horário de verão não deslocar a data.
    DateTime(day.year, day.month, day.day - (day.weekday - 1));

/// "HH:mm" a partir de minutos desde a meia-noite (1440 vira
/// "24:00").
String formatTimetableMinutes(int minutes) {
  final clamped = minutes.clamp(0, 1440);
  final hour = (clamped ~/ 60).toString().padLeft(2, '0');
  final minute = (clamped % 60).toString().padLeft(2, '0');
  return '$hour:$minute';
}

/// Leitura/escrita do quadro em SharedPreferences. JSON inválido
/// volta ao padrão/vazio, sem crash; entradas inválidas da lista
/// são descartadas e as válidas ficam.
class TimetableStore {
  static const String itemsKey = 'timetable_items_v1';
  static const String configKey = 'timetable_config_v1';

  const TimetableStore();

  Future<({List<TimetableItem> items, TimetableConfig config})> load() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      items: decodeItems(prefs.getString(itemsKey)),
      config: decodeConfig(prefs.getString(configKey)),
    );
  }

  Future<void> saveItems(List<TimetableItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(itemsKey, encodeItems(items));
  }

  Future<void> saveConfig(TimetableConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(configKey, jsonEncode(config.normalized.toJson()));
  }

  static String encodeItems(List<TimetableItem> items) =>
      jsonEncode([for (final item in items) item.toJson()]);

  static List<TimetableItem> decodeItems(String? encoded) {
    if (encoded == null || encoded.isEmpty) return const [];
    final Object? decoded;
    try {
      decoded = jsonDecode(encoded);
    } on FormatException {
      return const [];
    }
    if (decoded is! List) return const [];
    return [
      for (final entry in decoded)
        if (TimetableItem.tryFromJson(entry) case final item?) item,
    ];
  }

  static TimetableConfig decodeConfig(String? encoded) {
    if (encoded == null || encoded.isEmpty) return const TimetableConfig();
    final Object? decoded;
    try {
      decoded = jsonDecode(encoded);
    } on FormatException {
      return const TimetableConfig();
    }
    return TimetableConfig.fromJson(decoded);
  }
}
