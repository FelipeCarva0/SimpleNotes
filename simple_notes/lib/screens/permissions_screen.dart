import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/translations.dart';
import '../providers/security_providers.dart';
import '../services/permissions_service.dart';
import '../widgets/app_state_view.dart';

/// Como cada permissão se liga/desliga:
/// - [runtime]: diálogo do sistema para ativar; desativar, só nas
///   configurações do sistema.
/// - [special]: sem diálogo (alarmes exatos); liga e desliga na
///   tela própria do sistema.
/// - [normal]: concedida na instalação, sempre ativa, sem botão.
enum _PermissionKind { runtime, special, normal }

/// "Gerenciar permissões": lista todas as permissões que a
/// aplicação declara no AndroidManifest e quais estão ativas,
/// facilitando ativar (diálogo do sistema) e desativar
/// (configurações do sistema — o Android não deixa a aplicação
/// revogar a própria permissão). Abrir a tela não pede permissão
/// nenhuma; o estado recarrega ao voltar das configurações do
/// sistema (`resumed`) e depois de cada pedido.
class PermissionsScreen extends ConsumerStatefulWidget {
  final PermissionsService service;

  const PermissionsScreen({
    super.key,
    this.service = const PermissionsService(),
  });

  @override
  ConsumerState<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends ConsumerState<PermissionsScreen>
    with WidgetsBindingObserver {
  List<AppPermissionInfo>? _infos;
  bool _loading = true;

  /// Chave com ação em andamento (pedido/abertura), para não
  /// disparar duas ao mesmo tempo nem recarregar no meio do pedido.
  String? _busyKey;

  /// Permissões já pedidas nesta visita e ainda negadas: pode ser
  /// negação definitiva ("não perguntar de novo"), em que o diálogo
  /// não aparece mais — aí o caminho é as configurações do sistema,
  /// e o botão delas aparece ao lado do "Ativar".
  final Set<String> _triedRequest = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Voltou das configurações do sistema (ou do diálogo de
    // permissão): relê o estado real. Durante um pedido nosso, o
    // próprio pedido devolve o estado atualizado ao terminar.
    if (state == AppLifecycleState.resumed && _busyKey == null) {
      _load();
    }
  }

  Future<void> _load() async {
    final infos = await widget.service.status();
    if (!mounted) return;
    setState(() {
      _infos = infos;
      _loading = false;
    });
  }

  Future<void> _retry() async {
    setState(() => _loading = true);
    await _load();
  }

  Future<void> _request(AppPermissionInfo info) async {
    setState(() => _busyKey = info.key);
    try {
      // Escudo: o diálogo do sistema pausa a aplicação e não pode
      // re-bloquear uma nota protegida no meio da ação (mesmo
      // padrão das configurações de lembretes).
      final infos = await ref
          .read(appLockShieldProvider)
          .run(() => widget.service.request(info.key));
      if (!mounted) return;
      setState(() {
        _infos = infos;
        _loading = false;
        final updated = infos.where((i) => i.key == info.key).firstOrNull;
        if (updated?.status == AppPermissionStatus.denied) {
          _triedRequest.add(info.key);
        } else {
          _triedRequest.remove(info.key);
        }
      });
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  Future<void> _openSettings(AppPermissionInfo info) async {
    setState(() => _busyKey = info.key);
    try {
      final opened = await ref.read(appLockShieldProvider).run(
        () => info.key == 'exactAlarm'
            ? widget.service.openExactAlarmSettings()
            : widget.service.openAppSettings(),
      );
      if (!mounted) return;
      if (!opened) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('Não foi possível abrir as configurações do sistema.'),
            ),
          ),
        );
      }
      // O estado novo é lido no `resumed`, ao voltar de lá.
    } finally {
      if (mounted) setState(() => _busyKey = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final infos = _infos;
    final allUnknown =
        infos != null &&
        infos.every((i) => i.status == AppPermissionStatus.unknown);

    final fontScale = MediaQuery.textScalerOf(context).scale(1);
    return Scaffold(
      appBar: AppBar(
        // Altura padrão até a fonte máxima (1,5); acima, cresce
        // para o título não cortar na vertical.
        toolbarHeight: fontScale <= 1.5 ? null : 36 * fontScale,
        title: Text(tr('Gerenciar permissões')),
      ),
      body: _loading && infos == null
          ? const Center(child: CircularProgressIndicator())
          : allUnknown
          ? AppStateView(
              icon: Icons.admin_panel_settings_outlined,
              title: tr('Não foi possível verificar as permissões'),
              message: tr(
                'O estado das permissões não pôde ser lido neste aparelho.',
              ),
              isError: true,
              action: FilledButton.icon(
                onPressed: _retry,
                icon: const Icon(Icons.refresh),
                label: Text(tr('Tentar de novo')),
              ),
            )
          : ListView(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 16,
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text(
                    tr(
                      'Aqui você vê todas as permissões que a aplicação '
                      'pede e quais estão ativas. Para desativar uma '
                      'permissão ativa, é preciso usar as configurações '
                      'do sistema: o Android não deixa a aplicação '
                      'revogar a própria permissão.',
                    ),
                  ),
                ),
                for (final info in infos ?? const <AppPermissionInfo>[]) ...[
                  const Divider(height: 1),
                  _permissionTile(context, info),
                ],
              ],
            ),
    );
  }

  Widget _permissionTile(BuildContext context, AppPermissionInfo info) {
    final scheme = Theme.of(context).colorScheme;
    final kind = _kindOf(info.key);
    final busy = _busyKey != null;
    final statusColor = switch (info.status) {
      AppPermissionStatus.granted => scheme.primary,
      AppPermissionStatus.denied => scheme.error,
      AppPermissionStatus.notApplicable => scheme.onSurfaceVariant,
      AppPermissionStatus.unknown => scheme.onSurfaceVariant,
    };

    final actions = <Widget>[];
    if (info.status == AppPermissionStatus.denied &&
        kind == _PermissionKind.runtime) {
      actions.add(
        FilledButton.icon(
          onPressed: busy ? null : () => _request(info),
          icon: const Icon(Icons.lock_open_outlined),
          label: Text(tr('Ativar')),
        ),
      );
      if (_triedRequest.contains(info.key)) {
        actions.add(
          OutlinedButton.icon(
            onPressed: busy ? null : () => _openSettings(info),
            icon: const Icon(Icons.settings_outlined),
            label: Text(tr('Abrir configurações do sistema')),
          ),
        );
      }
    } else if (kind != _PermissionKind.normal &&
        (info.status == AppPermissionStatus.granted ||
            info.status == AppPermissionStatus.denied)) {
      // Ativa de runtime e alarmes exatos (ativos ou negados) só
      // mudam nas configurações do sistema.
      actions.add(
        OutlinedButton.icon(
          onPressed: busy ? null : () => _openSettings(info),
          icon: const Icon(Icons.settings_outlined),
          label: Text(tr('Abrir configurações do sistema')),
        ),
      );
    }

    return ListTile(
      leading: Icon(_iconOf(info.key)),
      title: Text(_titleOf(info.key)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(_descriptionOf(info.key)),
          const SizedBox(height: 4),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(_statusIconOf(info.status), size: 18, color: statusColor),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  _statusLabelOf(info.status),
                  style: TextStyle(color: statusColor),
                ),
              ),
            ],
          ),
          if (kind == _PermissionKind.normal &&
              info.status == AppPermissionStatus.granted) ...[
            const SizedBox(height: 4),
            Text(tr('Sempre ativa; não há o que ligar ou desligar.')),
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: actions),
          ],
        ],
      ),
    );
  }

  _PermissionKind _kindOf(String key) {
    return switch (key) {
      'exactAlarm' => _PermissionKind.special,
      'biometric' || 'boot' || 'vibrate' => _PermissionKind.normal,
      _ => _PermissionKind.runtime,
    };
  }

  IconData _iconOf(String key) {
    return switch (key) {
      'camera' => Icons.photo_camera_outlined,
      'microphone' => Icons.mic_outlined,
      'notifications' => Icons.notifications_outlined,
      'exactAlarm' => Icons.alarm_outlined,
      'biometric' => Icons.fingerprint,
      'storage' => Icons.folder_outlined,
      'boot' => Icons.restart_alt,
      'vibrate' => Icons.vibration,
      _ => Icons.admin_panel_settings_outlined,
    };
  }

  String _titleOf(String key) {
    return switch (key) {
      'camera' => tr('Câmera'),
      'microphone' => tr('Microfone'),
      'notifications' => tr('Notificações'),
      'exactAlarm' => tr('Alarmes exatos'),
      'biometric' => tr('Biometria'),
      'storage' => tr('Arquivos do aparelho'),
      'boot' => tr('Iniciar com o aparelho'),
      'vibrate' => tr('Vibrar'),
      _ => key,
    };
  }

  String _descriptionOf(String key) {
    return switch (key) {
      'camera' => tr(
        'Tirar foto e gravar vídeo dentro da aplicação, para anexar a uma nota.',
      ),
      'microphone' => tr(
        'Gravar áudio e vídeo com som para anexar a uma nota.',
      ),
      'notifications' => tr('Mostrar os lembretes do calendário.'),
      'exactAlarm' => tr('Entregar o lembrete na hora certa, sem atraso.'),
      'biometric' => tr(
        'Desbloquear nota protegida com impressão digital ou rosto.',
      ),
      'storage' => tr('Ler arquivos no Android 12 ou anterior.'),
      'boot' => tr(
        'Reagendar os lembretes depois que o aparelho reinicia.',
      ),
      'vibrate' => tr('Vibrar quando um lembrete chega.'),
      _ => '',
    };
  }

  IconData _statusIconOf(AppPermissionStatus status) {
    return switch (status) {
      AppPermissionStatus.granted => Icons.check_circle_outline,
      AppPermissionStatus.denied => Icons.cancel_outlined,
      AppPermissionStatus.notApplicable => Icons.remove_circle_outline,
      AppPermissionStatus.unknown => Icons.help_outline,
    };
  }

  String _statusLabelOf(AppPermissionStatus status) {
    return switch (status) {
      AppPermissionStatus.granted => tr('Ativa'),
      AppPermissionStatus.denied => tr('Negada'),
      AppPermissionStatus.notApplicable => tr(
        'Não se aplica neste aparelho',
      ),
      AppPermissionStatus.unknown => tr('Não foi possível verificar'),
    };
  }
}
