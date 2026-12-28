/// Trava do fluxo de backup da Home, com recuperação de fluxo
/// pendurado.
///
/// O defeito relatado: depois de finalizar um backup, clicar de
/// novo dizia "já há um backup em andamento" para sempre. A trava
/// antiga era um bool que só liberava no `finally` do fluxo
/// inteiro — qualquer `await` invisível que não completasse depois
/// do fim visível (folha de compartilhamento que não devolve
/// resultado, canal nativo best-effort que não responde, diálogo
/// aguardando fora da tela) prendia a trava sem operação nenhuma
/// rodando.
///
/// Esta trava separa três coisas:
/// - fluxo aberto (diálogos do backup na tela ou exportando);
/// - exportação ativa de verdade (gerando/gravando bytes);
/// - última atividade (progresso, diálogo, transição de fase).
///
/// Clicar backup de novo só é recusado enquanto há diálogo do
/// fluxo na tela ou atividade recente. Exportação de verdade tem
/// o diálogo de progresso na tela; `exportActive` sem diálogo é
/// espera que não exporta (folha de compartilhar aguardando o
/// resultado do sistema, cancelamento encerrando, limpeza final)
/// — se essa espera pendurar sem atividade por mais de
/// [staleAfter], o fluxo é tratado como pendurado invisível: a
/// trava é tomada pela nova tentativa (geração nova) e o fluxo
/// antigo, se um dia retomar, não libera a trava do novo nem
/// mostra resultado por cima dele. Exigir também
/// `!exportActive` aqui prendia a trava para sempre quando a
/// espera pendurava com a exportação ainda marcada ativa
/// (reincidência relatada em 2026-12-28).
class BackupFlowGuard {
  BackupFlowGuard({this.staleAfter = const Duration(seconds: 20)});

  /// Sem diálogo e sem atividade por este tempo, o fluxo é
  /// considerado pendurado invisível.
  final Duration staleAfter;

  int _generation = 0;
  bool _flowOpen = false;
  bool _exportActive = false;
  bool _dialogShown = false;
  DateTime _lastActivity = DateTime.fromMillisecondsSinceEpoch(0);

  bool get flowOpen => _flowOpen;
  bool get exportActive => _exportActive;
  int get generation => _generation;

  /// Tenta abrir um fluxo novo. Devolve a geração do fluxo, ou
  /// null se há backup de verdade em andamento (diálogo do fluxo
  /// na tela ou atividade recente).
  int? tryAcquire({DateTime? now}) {
    final at = now ?? DateTime.now();
    if (_flowOpen) {
      final stale =
          !_dialogShown &&
          at.difference(_lastActivity) > staleAfter;
      if (!stale) return null;
      // Fluxo pendurado invisível: a nova tentativa toma a trava.
      // A geração muda para o fluxo antigo não interferir.
    }
    _generation++;
    _flowOpen = true;
    _exportActive = false;
    _dialogShown = false;
    _lastActivity = at;
    return _generation;
  }

  bool isCurrent(int generation) => _flowOpen && generation == _generation;

  void touch({DateTime? now}) {
    _lastActivity = now ?? DateTime.now();
  }

  void setDialogShown(bool shown, {DateTime? now}) {
    _dialogShown = shown;
    touch(now: now);
  }

  void setExportActive(bool active, {DateTime? now}) {
    _exportActive = active;
    touch(now: now);
  }

  /// Libera a trava se ela ainda pertence a [generation]. Fluxo
  /// antigo retomando depois de uma tomada não libera a trava do
  /// fluxo novo.
  void release(int generation) {
    if (generation != _generation) return;
    _flowOpen = false;
    _exportActive = false;
    _dialogShown = false;
  }
}
