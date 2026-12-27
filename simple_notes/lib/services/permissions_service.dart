import 'package:flutter/services.dart';

/// Estado de uma permissão do Android, como a tela de permissões
/// mostra. [unknown] é só falha de leitura (canal ausente, erro da
/// plataforma, plataforma sem o canal — testes/desktop): nunca vem
/// do Android, que responde sempre um dos outros três.
enum AppPermissionStatus { granted, denied, notApplicable, unknown }

/// Uma permissão declarada no AndroidManifest e seu estado atual.
/// [key] é a chave estável do contrato com o MainActivity:
/// `camera`, `microphone`, `notifications`, `exactAlarm`,
/// `biometric`, `storage`, `boot` ou `vibrate`.
class AppPermissionInfo {
  final String key;
  final AppPermissionStatus status;

  const AppPermissionInfo({required this.key, required this.status});

  @override
  bool operator ==(Object other) =>
      other is AppPermissionInfo &&
      other.key == key &&
      other.status == status;

  @override
  int get hashCode => Object.hash(key, status);

  @override
  String toString() => 'AppPermissionInfo($key, $status)';
}

/// Chaves de todas as permissões declaradas no AndroidManifest, na
/// ordem em que a tela as lista. Nada além do manifesto entra aqui.
const List<String> appPermissionKeys = [
  'camera',
  'microphone',
  'notifications',
  'exactAlarm',
  'biometric',
  'storage',
  'boot',
  'vibrate',
];

/// Converte o mapa cru do canal (`chave -> "granted" | "denied" |
/// "notApplicable"`) na lista completa, na ordem de
/// [appPermissionKeys]. Chave ausente ou valor desconhecido vira
/// [AppPermissionStatus.unknown]; chave estranha é ignorada. Função
/// pura, testável sem canal.
List<AppPermissionInfo> parseAppPermissionsStatus(Object? raw) {
  final map = raw is Map ? raw : const <Object?, Object?>{};
  return [
    for (final key in appPermissionKeys)
      AppPermissionInfo(key: key, status: _parseStatus(map[key])),
  ];
}

AppPermissionStatus _parseStatus(Object? value) {
  return switch (value) {
    'granted' => AppPermissionStatus.granted,
    'denied' => AppPermissionStatus.denied,
    'notApplicable' => AppPermissionStatus.notApplicable,
    _ => AppPermissionStatus.unknown,
  };
}

/// Ponte com o canal nativo `simple_notes/permissions`
/// (MainActivity.kt), sem dependência nova:
///
/// - `status` → mapa chave → `granted`/`denied`/`notApplicable`.
///   Só lê: abrir a tela não pede permissão nenhuma.
/// - `request` {key} → pede a permissão de runtime pelo diálogo do
///   sistema e devolve o mapa de estados já atualizado.
/// - `openAppSettings` → página da aplicação nas configurações do
///   sistema (é lá que se desativa uma permissão ativa: o Android
///   não deixa a aplicação revogar a própria permissão).
/// - `openExactAlarmSettings` → tela do sistema dos alarmes exatos
///   (permissão especial, sem diálogo de runtime).
///
/// Nenhum método lança: erro da plataforma ou canal ausente viram
/// estados [AppPermissionStatus.unknown] / `false`, sem crash.
class PermissionsService {
  static const MethodChannel channel = MethodChannel(
    'simple_notes/permissions',
  );

  final MethodChannel _channel;

  const PermissionsService({MethodChannel methodChannel = channel})
    : _channel = methodChannel;

  /// Estado atual de todas as permissões, sem pedir nenhuma.
  Future<List<AppPermissionInfo>> status() async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('status');
      return parseAppPermissionsStatus(raw);
    } on PlatformException {
      return parseAppPermissionsStatus(null);
    } on MissingPluginException {
      return parseAppPermissionsStatus(null);
    }
  }

  /// Pede a permissão de runtime [key] pelo diálogo do sistema e
  /// devolve os estados atualizados. Para permissão normal,
  /// especial ou que não se aplica neste aparelho, o nativo só
  /// devolve o estado atual, sem diálogo.
  Future<List<AppPermissionInfo>> request(String key) async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>(
        'request',
        {'key': key},
      );
      return parseAppPermissionsStatus(raw);
    } on PlatformException {
      return parseAppPermissionsStatus(null);
    } on MissingPluginException {
      return parseAppPermissionsStatus(null);
    }
  }

  /// Abre a página da aplicação nas configurações do sistema.
  /// `false` se não deu para abrir.
  Future<bool> openAppSettings() => _open('openAppSettings');

  /// Abre a tela do sistema dos alarmes exatos (com reserva para a
  /// página da aplicação). `false` se não deu para abrir.
  Future<bool> openExactAlarmSettings() => _open('openExactAlarmSettings');

  Future<bool> _open(String method) async {
    try {
      return await _channel.invokeMethod<bool>(method) ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
