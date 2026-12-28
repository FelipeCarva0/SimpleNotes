import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/backup_service.dart';

/// Estado persistido de um backup em lote/partes em andamento:
/// nota, lote, plano de partes, quais partes já foram geradas e
/// conferidas e o último destino usado. Vive em
/// SharedPreferences (JSON), fora do banco e fora do backup —
/// é estado do aparelho, como o quadro de horários.
///
/// É o que torna o lote retomável: fechar o aplicativo ou
/// interromper entre partes não perde o plano nem refaz parte
/// pronta; ao voltar ao backup da mesma nota, a tela oferece
/// continuar de onde parou ou começar outro lote. Parte
/// interrompida no meio não entra em [completedIndexes]: o
/// parcial dela é apagado na geração e a retomada refaz só ela.
class BackupBatchState {
  final String conversationId;
  final String batchId;
  final String restoreConversationId;
  final int budgetBytes;
  final int allocatableBytes;
  final List<BackupBatchPart> parts;

  /// Índices (1-based) das partes geradas e conferidas.
  final Set<int> completedIndexes;

  /// Último destino usado ('saveToDevice') e o Uri dele, para a
  /// tela mostrar onde o lote estava sendo gravado. Cada parte
  /// nova ainda escolhe o próprio documento no seletor do
  /// sistema — o nome do arquivo muda por parte e a permissão
  /// do Uri anterior pode não valer para o próximo.
  final String? destinationKind;
  final String? lastDestinationUri;

  const BackupBatchState({
    required this.conversationId,
    required this.batchId,
    required this.restoreConversationId,
    required this.budgetBytes,
    required this.allocatableBytes,
    required this.parts,
    required this.completedIndexes,
    this.destinationKind,
    this.lastDestinationUri,
  });

  factory BackupBatchState.fromPlan({
    required String conversationId,
    required BackupBatchPlan plan,
  }) {
    return BackupBatchState(
      conversationId: conversationId,
      batchId: plan.batchId,
      restoreConversationId: plan.restoreConversationId,
      budgetBytes: plan.budgetBytes,
      allocatableBytes: plan.allocatableBytes,
      parts: plan.parts,
      completedIndexes: const {},
    );
  }

  BackupBatchPlan toPlan() {
    return BackupBatchPlan(
      batchId: batchId,
      restoreConversationId: restoreConversationId,
      budgetBytes: budgetBytes,
      allocatableBytes: allocatableBytes,
      parts: parts,
    );
  }

  bool get isComplete =>
      parts.every((part) => completedIndexes.contains(part.index));

  /// Próxima parte a gerar, ou nula se o lote terminou.
  BackupBatchPart? get nextPart {
    for (final part in parts) {
      if (!completedIndexes.contains(part.index)) return part;
    }
    return null;
  }

  BackupBatchState copyWith({
    Set<int>? completedIndexes,
    String? destinationKind,
    String? lastDestinationUri,
  }) {
    return BackupBatchState(
      conversationId: conversationId,
      batchId: batchId,
      restoreConversationId: restoreConversationId,
      budgetBytes: budgetBytes,
      allocatableBytes: allocatableBytes,
      parts: parts,
      completedIndexes: completedIndexes ?? this.completedIndexes,
      destinationKind: destinationKind ?? this.destinationKind,
      lastDestinationUri: lastDestinationUri ?? this.lastDestinationUri,
    );
  }

  Map<String, Object?> toJson() {
    return {
      'conversationId': conversationId,
      'batchId': batchId,
      'restoreConversationId': restoreConversationId,
      'budgetBytes': budgetBytes,
      'allocatableBytes': allocatableBytes,
      'completedIndexes': completedIndexes.toList()..sort(),
      'destinationKind': destinationKind,
      'lastDestinationUri': lastDestinationUri,
      'parts': [
        for (final part in parts)
          {
            'index': part.index,
            'total': part.total,
            'messageIds': part.messageIds.toList(),
            'estimatedBytes': part.estimatedBytes,
            'oversizedNames': part.oversizedNames,
          },
      ],
    };
  }

  /// JSON inválido ou de versão desconhecida devolve nulo: lote
  /// ilegível não trava o backup, ele simplesmente não é
  /// oferecido para retomar.
  static BackupBatchState? fromJson(Map<String, dynamic> json) {
    try {
      final parts = <BackupBatchPart>[];
      for (final raw in json['parts'] as List) {
        final part = Map<String, dynamic>.from(raw as Map);
        parts.add(
          BackupBatchPart(
            index: part['index'] as int,
            total: part['total'] as int,
            messageIds: {
              for (final id in part['messageIds'] as List) id as String,
            },
            estimatedBytes: part['estimatedBytes'] as int,
            oversizedNames: [
              for (final name in part['oversizedNames'] as List)
                name as String,
            ],
          ),
        );
      }
      if (parts.isEmpty) return null;
      return BackupBatchState(
        conversationId: json['conversationId'] as String,
        batchId: json['batchId'] as String,
        restoreConversationId: json['restoreConversationId'] as String,
        budgetBytes: json['budgetBytes'] as int,
        allocatableBytes: json['allocatableBytes'] as int,
        parts: parts,
        completedIndexes: {
          for (final index in json['completedIndexes'] as List)
            index as int,
        },
        destinationKind: json['destinationKind'] as String?,
        lastDestinationUri: json['lastDestinationUri'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Leitura/escrita do estado do lote em SharedPreferences, uma
/// chave por nota: só um lote em andamento por nota, e começar
/// outro substitui o anterior explicitamente.
class BackupBatchStateStore {
  const BackupBatchStateStore();

  String _key(String conversationId) => 'backup_batch_state_$conversationId';

  Future<BackupBatchState?> load(String conversationId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(conversationId));
    if (raw == null) return null;
    try {
      final state = BackupBatchState.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
      if (state == null || state.conversationId != conversationId) {
        return null;
      }
      return state;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(BackupBatchState state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key(state.conversationId),
      jsonEncode(state.toJson()),
    );
  }

  Future<void> clear(String conversationId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key(conversationId));
  }
}
