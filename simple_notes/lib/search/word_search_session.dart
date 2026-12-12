import 'package:flutter/material.dart';

import '../models/message.dart';
import '../widgets/highlighted_text.dart';
import 'message_search.dart';

/// Uma tela de conversa registrada numa [WordSearchSession].
///
/// O registro permite à navegação por ocorrências reutilizar a tela
/// que já está na pilha para um envelope (voltar para ela) em vez de
/// empilhar outra igual por cima.
class WordSearchScreenRegistration {
  /// Envelope exibido pela tela (`null` = raiz da conversa).
  final String? envelopeId;

  /// Rota da tela na pilha do Navigator.
  final Route<dynamic> route;

  /// Rola a tela até a mensagem e a destaca (usado ao voltar para
  /// uma tela que já estava na pilha).
  final Future<void> Function(String messageId) revealMessage;

  const WordSearchScreenRegistration({
    required this.envelopeId,
    required this.route,
    required this.revealMessage,
  });
}

/// Sessão da pesquisa simples (palavra na conversa), compartilhada
/// por referência entre as telas da mesma conversa: raiz e
/// envelopes (inclusive aninhados) leem e alteram o MESMO estado —
/// consulta, ocorrências, posição atual e contagem nunca divergem
/// ao entrar ou sair de um envelope, e fechar a busca numa tela
/// fecha em todas.
///
/// A sessão também guarda o registro das telas abertas da conversa
/// (ver [WordSearchScreenRegistration]) para a navegação entre
/// envelopes não empilhar telas duplicadas.
class WordSearchSession extends ChangeNotifier {
  bool _active = false;
  String _query = '';
  List<SearchHit> _hits = const [];
  int _currentHit = 0; // índice em _hits
  int _currentOccurrence = 0; // índice em _hits[_currentHit].matches

  final List<WordSearchScreenRegistration> _screens = [];

  bool get active => _active;
  String get query => _query;
  List<SearchHit> get hits => _hits;

  /// Ocorrência atual, ou `null` sem busca ativa.
  SearchHit? get currentHit =>
      _active && _hits.isNotEmpty ? _hits[_currentHit] : null;

  /// Quantas ocorrências existem no total (soma de `steps`).
  int get totalOccurrences {
    var total = 0;
    for (final hit in _hits) {
      total += hit.steps;
    }
    return total;
  }

  /// Posição plana (1-based) da ocorrência atual dentro do total.
  int get currentOccurrenceFlat {
    var flat = 0;
    for (var i = 0; i < _currentHit && i < _hits.length; i++) {
      flat += _hits[i].steps;
    }
    return flat + _currentOccurrence + 1;
  }

  /// Começa (ou recomeça) a busca na primeira ocorrência.
  void start(String query, List<SearchHit> hits) {
    _active = true;
    _query = query;
    _hits = hits;
    _currentHit = 0;
    _currentOccurrence = 0;
    notifyListeners();
  }

  /// Fecha a busca em todas as telas que compartilham a sessão.
  void close() {
    if (!_active && _hits.isEmpty && _query.isEmpty) return;
    _active = false;
    _query = '';
    _hits = const [];
    _currentHit = 0;
    _currentOccurrence = 0;
    notifyListeners();
  }

  /// Avança para a próxima ocorrência (com volta ao início no fim).
  void next() {
    if (_hits.isEmpty) return;
    final hit = _hits[_currentHit];
    if (_currentOccurrence + 1 < hit.steps) {
      _currentOccurrence++;
    } else if (_currentHit + 1 < _hits.length) {
      _currentHit++;
      _currentOccurrence = 0;
    } else {
      _currentHit = 0;
      _currentOccurrence = 0;
    }
    notifyListeners();
  }

  /// Volta para a ocorrência anterior (com volta ao fim no início).
  void previous() {
    if (_hits.isEmpty) return;
    if (_currentOccurrence > 0) {
      _currentOccurrence--;
    } else if (_currentHit > 0) {
      _currentHit--;
      _currentOccurrence = _hits[_currentHit].steps - 1;
    } else {
      _currentHit = _hits.length - 1;
      _currentOccurrence = _hits[_currentHit].steps - 1;
    }
    notifyListeners();
  }

  /// Destaque de busca para uma mensagem. `null` se ela não casou.
  SearchHighlight? highlightFor(Message message) {
    if (!_active || _hits.isEmpty) return null;
    final hitIndex = _hits.indexWhere((hit) => hit.message.id == message.id);
    if (hitIndex < 0) return null;
    final hit = _hits[hitIndex];
    return SearchHighlight(
      matches: hit.matches,
      query: _query,
      currentMatch: hitIndex == _currentHit ? _currentOccurrence : -1,
      originalNameOnly: hit.matches.isEmpty,
    );
  }

  /// Registra uma tela da conversa (raiz ou envelope) na sessão.
  void registerScreen(WordSearchScreenRegistration registration) {
    _screens.removeWhere((screen) => screen.route == registration.route);
    _screens.add(registration);
  }

  /// Remove o registro de uma tela que saiu da pilha.
  void unregisterScreen(Route<dynamic> route) {
    _screens.removeWhere((screen) => screen.route == route);
  }

  /// Tela já aberta para [envelopeId], se houver — a mais recente
  /// na pilha. É para ela que a navegação volta, em vez de empilhar
  /// uma duplicada.
  WordSearchScreenRegistration? screenForEnvelope(String? envelopeId) {
    for (final screen in _screens.reversed) {
      if (screen.envelopeId == envelopeId) return screen;
    }
    return null;
  }
}
