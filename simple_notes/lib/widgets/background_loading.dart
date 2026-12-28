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
/// passar de [showAfter]; ao terminar, some imediatamente. A exceção é
/// `showImmediately` em `begin`/`run`, para operações em que o usuário
/// já fez a escolha e a espera sem aviso é o próprio problema (ex.: o
/// seletor de arquivos fechou e o sistema ainda está copiando um ZIP
/// gigante para o cache antes de devolver o caminho — sem o aviso
/// imediato, a tela volta "morta" e parece que nada acontece).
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
    bool showImmediately = false,
  }) async {
    final task = begin(
      label,
      total: total,
      nested: nested,
      showImmediately: showImmediately,
    );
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
  ///
  /// [showImmediately]: pula o anti-flicker de [showAfter]. Só para
  /// quando a espera já é visível para o usuário (ele acabou de
  /// selecionar o arquivo e a tela voltou sem resposta); nas demais
  /// operações o limiar continua evitando o piscar em trabalho rápido.
  static BackgroundLoadingTask begin(
    String label, {
    int? total,
    bool nested = false,
    bool showImmediately = false,
    void Function()? onCancel,
  }) {
    final task = BackgroundLoadingTask._(
      _nextId++,
      label,
      total,
      nested,
      showImmediately,
      onCancel,
    );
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
  BackgroundLoadingTask._(
    this._id,
    this.label,
    this.total,
    this.nested,
    this.showImmediately,
    this.onCancel,
  ) : startedAt = DateTime.now();

  /// Cancelamento da operação (ex.: restauração em fluxo): quando
  /// presente, a pílula mostra o botão de cancelar.
  final void Function()? onCancel;

  final int _id;
  final bool nested;

  /// Sem anti-flicker: visível desde o nascimento (ver
  /// [BackgroundLoading.begin]).
  final bool showImmediately;
  final DateTime startedAt;
  String label;
  int current = 0;
  int? total;

  /// Progresso fracionário 0..1 (ex.: bytes copiados de um arquivo
  /// único gigante, onde "1 de 1" não diz nada). Monotônico como
  /// [current]. Quando presente, manda na barra.
  double? fraction;

  /// Texto de progresso no lugar de "N de total" (ex.: "1.2 GB de
  /// 2.0 GB" na cópia de um arquivo único).
  String? progressText;
  bool _ended = false;
  DateTime? _lastNotify;
  Timer? _pendingNotify;

  /// Intervalo mínimo entre notificações do overlay: progresso por
  /// bytes chega várias vezes por segundo e cada notificação reconstrói
  /// a pílula; coalescer mantém a barra suave sem enxurrada de rebuilds
  /// competindo com a interface durante uma cópia gigante.
  static const Duration notifyInterval = Duration(milliseconds: 100);

  bool get ended => _ended;

  /// Atualiza o progresso exibido (ex.: 120 de 600).
  ///
  /// Monotônico: [current] nunca volta (lote novo não reinicia a
  /// barra) e nunca passa do total.
  void update({
    int? current,
    int? total,
    String? label,
    double? fraction,
    String? progressText,
  }) {
    if (_ended) return;
    if (total != null) {
      this.total = total;
      // Fase nova com total menor não pode deixar "120 de 50" na
      // pílula: o atual é limitado ao novo total (a barra fica
      // cheia, nunca passa do fim).
      if (this.current > total) this.current = total;
    }
    if (current != null && current > this.current) {
      this.current = this.total != null && current > this.total!
          ? this.total!
          : current;
    }
    if (fraction != null) {
      final clamped = fraction.clamp(0.0, 1.0);
      if (this.fraction == null || clamped > this.fraction!) {
        this.fraction = clamped;
      }
    }
    if (progressText != null) this.progressText = progressText;
    if (label != null) this.label = label;
    if (nested) return;
    _notifyCoalesced();
  }

  void _notifyCoalesced() {
    final now = DateTime.now();
    final last = _lastNotify;
    final complete =
        (fraction != null && fraction! >= 1) ||
        (total != null && total! > 0 && current >= total!);
    if (last == null ||
        complete ||
        now.difference(last) >= notifyInterval) {
      _pendingNotify?.cancel();
      _pendingNotify = null;
      _lastNotify = now;
      // Notifica com uma nova lista (mesmas tarefas) para o overlay reler.
      BackgroundLoading.tasks.value = [...BackgroundLoading.tasks.value];
      return;
    }
    // Dentro do intervalo: agenda uma única notificação ao fim dele
    // para o valor mais recente aparecer sem esperar o próximo evento.
    _pendingNotify ??= Timer(notifyInterval - now.difference(last), () {
      _pendingNotify = null;
      if (_ended) return;
      _lastNotify = DateTime.now();
      BackgroundLoading.tasks.value = [...BackgroundLoading.tasks.value];
    });
  }

  /// Encerra a operação. Idempotente.
  void end() {
    if (_ended) return;
    _ended = true;
    _pendingNotify?.cancel();
    _pendingNotify = null;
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
/// progresso fina quando há total. Sem botão de cancelar, é
/// [IgnorePointer] e nunca rouba toque; com cancelar, só a área da
/// pílula recebe toque (o resto da tela continua livre).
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
    // Imediatas já estão visíveis; o despertar é só para as que
    // ainda esperam o limiar anti-flicker vencer.
    final tasks = BackgroundLoading.tasks.value
        .where((t) => !t.showImmediately)
        .toList();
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
        .where(
          (t) =>
              t.showImmediately ||
              now.difference(t.startedAt) >= BackgroundLoading.showAfter,
        )
        .toList();
    if (visible.isEmpty) return widget.child;

    // Mostra a operação mais recente; as demais só contam.
    final task = visible.last;
    final theme = Theme.of(context);
    final total = task.total;
    final fraction = task.fraction;
    // Barra quando há fração (bytes de arquivo único/lote) ou contagem
    // de vários itens; arquivo único sem tamanho conhecido fica só no
    // spinner honesto.
    final hasProgress = fraction != null || (total != null && total > 1);
    final label = task.progressText != null
        ? '${task.label} ${task.progressText}'
        : hasProgress && total != null && total > 1
        ? '${task.label} ${task.current} ${tr('de')} $total'
        : task.label;
    final media = MediaQuery.of(context);

    // Em fonte grande o composer cresce e a pílula sobe junto;
    // com teclado aberto na horizontal, o teto impede a pílula de
    // sair pelo topo da tela (ela sobrepõe o teclado, mas aparece).
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final desiredBottom = media.viewInsets.bottom +
        media.padding.bottom +
        88 +
        (scale > 1 ? (scale - 1) * 32 : 0);
    // Altura estimada da pílula (rótulo em até 3 linhas) para o
    // teto garantir o cartão inteiro dentro da tela.
    final pillWidth =
        (media.size.width - 32).clamp(0.0, 420.0) - 32 - 30;
    final charsPerLine =
        (pillWidth > 60 ? pillWidth : 60) / (7 * scale.clamp(1.0, 2.5));
    final labelLines =
        (label.length / charsPerLine).ceil().clamp(1, 3);
    final pillHeight = labelLines * 20 * scale + 20 + (hasProgress ? 11 : 0);
    final maxBottom = (media.size.height -
            media.padding.top -
            pillHeight -
            8)
        .clamp(16.0, media.size.height);
    return Stack(
      children: [
        widget.child,
        Positioned(
          left: 16,
          right: 16,
          // Acima da navegação inferior/composer e do teclado.
          bottom: desiredBottom > maxBottom ? maxBottom : desiredBottom,
          // IgnorePointer ancestral bloqueia a subárvore inteira:
          // um IgnorePointer(ignoring: false) interno NÃO reativa o
          // botão. Com cancelar, a pílula recebe toque; sem, ignora.
          child: IgnorePointer(
            ignoring: task.onCancel == null,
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
                                // O rótulo carrega a contagem do
                                // progresso: quebra em até 3 linhas
                                // em vez de cortar numa só.
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onInverseSurface,
                                ),
                              ),
                            ),
                            if (task.onCancel != null) ...[
                              const SizedBox(width: 4),
                              // Sem tooltip: a pílula vive fora do
                              // Navigator (builder do MaterialApp) e
                              // Tooltip exige um Overlay ancestral —
                              // com tooltip a pílula quebrava ao
                              // nascer. O rótulo vai em Semantics.
                              Semantics(
                                button: true,
                                label: tr('Cancelar'),
                                child: IconButton(
                                  icon: const Icon(Icons.close),
                                  visualDensity: VisualDensity.compact,
                                  color: theme.colorScheme.onInverseSurface,
                                  onPressed: task.onCancel,
                                ),
                              ),
                            ],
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
                            value: (fraction ?? task.current / total!)
                                .clamp(0.0, 1.0),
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
