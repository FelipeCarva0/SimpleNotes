import '../repositories/settings_repository.dart';

/// Sprint 21 (RF25) — resolução das preferências de visualização.
///
/// A escolha da conversa sobrepõe a global; sem escolha na conversa,
/// vale a global; sem global, vale o padrão.
///
/// Valores persistidos em `Conversations` (schema v7):
/// - `modoVisualizacao`: `null` = seguir global; `0` = Padrão; `1` = Caderno.
/// - `ocultarNomesMidia`: `null` = seguir global; `0` = mostrar; `1` = ocultar.
///
/// Valores inválidos gravados (ex.: de uma versão futura) caem para o
/// global, nunca quebram a renderização.

/// Valor de `modoVisualizacao` para o modo Padrão.
const int conversationViewStandardValue = 0;

/// Valor de `modoVisualizacao` para o modo Caderno.
const int conversationViewNotebookValue = 1;

/// Valor de `ocultarNomesMidia` para mostrar o nome.
const int hideMediaNamesShowValue = 0;

/// Valor de `ocultarNomesMidia` para ocultar o nome.
const int hideMediaNamesHideValue = 1;

ConversationViewMode resolveConversationView({
  required int? conversationMode,
  required ConversationViewMode globalMode,
}) {
  switch (conversationMode) {
    case conversationViewStandardValue:
      return ConversationViewMode.standard;
    case conversationViewNotebookValue:
      return ConversationViewMode.notebook;
    default:
      // `null` (seguir global) ou valor desconhecido: vale a global.
      return globalMode;
  }
}

bool resolveHideMediaNames({
  required int? conversationValue,
  required bool globalValue,
}) {
  switch (conversationValue) {
    case hideMediaNamesShowValue:
      return false;
    case hideMediaNamesHideValue:
      return true;
    default:
      // `null` (seguir global) ou valor desconhecido: vale a global.
      return globalValue;
  }
}
