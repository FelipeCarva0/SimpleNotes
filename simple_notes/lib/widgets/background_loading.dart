import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/translations.dart';

/// Aviso global de carregamento em segundo plano.
///
/// Nasce quando uma operação pesada começa (compartilhar volume grande,
/// enviar lote de anexos, mover/copiar/excluir em lote etc.) e morre
/// assim que a última operação termina. Não bloqueia a tela: o usuário
/// continua mexendo no app normalmente.
///
/// Uso preferido (contador nunca vaza, mesmo em erro/cancelamento):
///
/// ```dart
/// await BackgroundLoading.run(tr('Importando arquivos...'), (task) async {
///   task.update(current: 120, total: 600);
///   ...
/// });
/// ```
///
/// Operações instantâneas não piscam: o aviso só aparece se a operação
/// passar de [showAfter]; ao terminar, some imediatamente.
class BackgroundLoading {
  BackgroundLoading._();

  /// Limiar para não piscar em operação rápida.
  static const Duration showAfter = Duration(milliseconds: 300);

  static final ValueNotifier<List<BackgroundLoadingTask>> tasks =
      ValueNotifier(const []);

  static int _nextId = 0;

  /// Executa [action] com o aviso ativo. O token é encerrado no
  /// `finally`, então erro ou cancelamento nunca vazam o contador.
  static Future<T> run<T>(
    String label,
    Future<T> Function(BackgroundLoadingTask task) action, {
    int? total,
    bool nested = false,
  }) async {
    final task = begin(label, total: total, nested: nested);
    try {
      return await action(task);
    } finally {
      task.end();
    }
  }

  /// Começa uma operação e devolve o token. Quem chama deve garantir
  /// [BackgroundLoadingTask.end] (preferir [run] quando possível).
  ///
  /// [nested]: a operação faz parte de outra que já abriu o aviso
  /// (ex.: lote interno de 10 dentro do envio de 600). A tarefa
  /// aninhada NÃO entra na lista visível — quem manda no rótulo e no
  /// total é a externa, que recebe o progresso via callback do
  /// chamador. Sem isso, a pílula mostrava a interna e a barra
  /// reiniciava a cada lote.
  static BackgroundLoadingTask begin(
    String label, {
    int? total,
    bool nested = false,
  }) {
    final task = BackgroundLoadingTask._(_nextId++, label, total, nested);
    if (!nested) tasks.value = [...tasks.value, task];
    return task;
  }

  static void _remove(BackgroundLoadingTask task) {
    tasks.value = tasks.value.where((t) => t != task).toList();
  }

  /// Só para testes: limpa qualquer operação pendente.
  @visibleForTesting
  static void resetForTest() {
    tasks.value = const [];
  }
}

class BackgroundLoadingTask {
  BackgroundLoadingTask._(this._id, this.label, this.total, this.nested)
    : startedAt = DateTime.now();

  final int _id;
  final bool nested;
  final DateTime startedAt;
  String label;
  int current = 0;
  int? total;
  bool _ended = false;

  bool get ended => _ended;

  /// Atualiza o progresso exibido (ex.: 120 de 600).
  ///
  /// Monotônico: [current] nunca volta (lote novo não reinicia a
  /// barra) e nunca passa do total.
  void update({int? current, int? total, String? label}) {
    if (_ended) return;
    if (total != null) this.total = total;
    if (current != null && current > this.current) {
      this.current = this.total != null && current > this.total!
          ? this.total!
          : current;
    }
    if (label != null) this.label = label;
    if (nested) return;
    // Notifica com uma nova lista (mesmas tarefas) para o overlay reler.
    BackgroundLoading.tasks.value = [...BackgroundLoading.tasks.value];
  }

  /// Encerra a operação. Idempotente.
  void end() {
    if (_ended) return;
    _ended = true;
    if (!nested) BackgroundLoading._remove(this);
  }

  @override
  bool operator ==(Object other) =>
      other is BackgroundLoadingTask && other._id == _id;

  @override
  int get hashCode => _id.hashCode;
}

/// Overlay não-bloqueante montado no `builder` do MaterialApp.
///
/// Pílula discreta na parte inferior (acima da navegação/composer,
/// respeitando teclado e SafeArea), com spinner, rótulo e barra de
/// progresso fina quando há total. [IgnorePointer]: nunca rouba toque.
class BackgroundLoadingOverlay extends StatefulWidget {
  final Widget child;
  const BackgroundLoadingOverlay({super.key, required this.child});

  @override
  State<BackgroundLoadingOverlay> createState() =>
      _BackgroundLoadingOverlayState();
}

class _BackgroundLoadingOverlayState extends State<BackgroundLoadingOverlay> {
  Timer? _wakeTimer;

  @override
  void initState() {
    super.initState();
    BackgroundLoading.tasks.addListener(_onTasksChanged);
  }

  @override
  void dispose() {
    BackgroundLoading.tasks.removeListener(_onTasksChanged);
    _wakeTimer?.cancel();
    super.dispose();
  }

  void _onTasksChanged() {
    if (!mounted) return;
    setState(() {});
    _scheduleWake();
  }

  /// Se há operação ativa ainda abaixo do limiar, acorda quando ele
  /// vencer para o aviso nascer sem precisar de outro evento.
  void _scheduleWake() {
    _wakeTimer?.cancel();
    final tasks = BackgroundLoading.tasks.value;
    if (tasks.isEmpty) return;
    final oldest = tasks
        .map((t) => t.startedAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final remaining =
        BackgroundLoading.showAfter - DateTime.now().difference(oldest);
    if (remaining > Duration.zero) {
      _wakeTimer = Timer(remaining, () {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tasks = BackgroundLoading.tasks.value;
    final now = DateTime.now();
    final visible = tasks
        .where((t) => now.difference(t.startedAt) >= BackgroundLoading.showAfter)
        .toList();
    if (visible.isEmpty) return widget.child;

    // Mostra a operação mais recente; as demais só contam.
    final task = visible.last;
    final theme = Theme.of(context);
    final total = task.total;
    final hasProgress = total != null && total > 1;
    final label = hasProgress
        ? '${task.label} ${task.current} ${tr('de')} $total'
        : task.label;
    final media = MediaQuery.of(context);

    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 16,
          right: 16,
          // Acima da navegação inferior/composer e do teclado.
          bottom: media.viewInsets.bottom + media.padding.bottom + 88,
          child: IgnorePointer(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Material(
                  elevation: 6,
                  color: theme.colorScheme.inverseSurface,
                  borderRadius: BorderRadius.circular(28),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: theme.colorScheme.onInverseSurface,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onInverseSurface,
                                ),
                              ),
                            ),
                            if (visible.length > 1) ...[
                              const SizedBox(width: 8),
                              Text(
                                '+${visible.length - 1}',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onInverseSurface,
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (hasProgress) ...[
                          const SizedBox(height: 8),
                          LinearProgressIndicator(
                            value: (task.current / total).clamp(0.0, 1.0),
                            minHeight: 3,
                            backgroundColor: theme
                                .colorScheme
                                .onInverseSurface
                                .withValues(alpha: 0.25),
                            color: theme.colorScheme.onInverseSurface,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
