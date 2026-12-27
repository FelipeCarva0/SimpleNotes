import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_notes/services/permissions_service.dart';

void main() {
  group('parseAppPermissionsStatus', () {
    test('mapa completo vira lista na ordem da tela', () {
      final infos = parseAppPermissionsStatus({
        'vibrate': 'granted',
        'camera': 'denied',
        'microphone': 'granted',
        'notifications': 'denied',
        'exactAlarm': 'granted',
        'biometric': 'granted',
        'storage': 'notApplicable',
        'boot': 'granted',
      });

      expect(infos.map((i) => i.key), appPermissionKeys);
      expect(infos[0].status, AppPermissionStatus.denied);
      expect(infos[5].status, AppPermissionStatus.notApplicable);
    });

    test('chave ausente, valor estranho e chave extra não quebram', () {
      final infos = parseAppPermissionsStatus({
        'camera': 'granted',
        'microphone': 'talvez',
        'internet': 'granted',
      });

      expect(infos, hasLength(appPermissionKeys.length));
      expect(infos[0].status, AppPermissionStatus.granted);
      expect(infos[1].status, AppPermissionStatus.unknown);
      expect(infos[2].status, AppPermissionStatus.unknown);
    });

    test('nulo ou não-mapa vira tudo unknown', () {
      for (final raw in [null, 'granted', 42]) {
        final infos = parseAppPermissionsStatus(raw);
        expect(
          infos.every((i) => i.status == AppPermissionStatus.unknown),
          isTrue,
        );
      }
    });
  });

  group('canal simple_notes/permissions', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      messenger.setMockMethodCallHandler(PermissionsService.channel, null);
    });

    test('status lê o mapa do nativo sem pedir nada', () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(PermissionsService.channel, (
        call,
      ) async {
        calls.add(call.method);
        return {'camera': 'granted', 'notifications': 'denied'};
      });

      final infos = await const PermissionsService().status();

      expect(calls, ['status']);
      expect(infos[0].status, AppPermissionStatus.granted);
      expect(infos[2].status, AppPermissionStatus.denied);
      expect(infos[1].status, AppPermissionStatus.unknown);
    });

    test('request envia a chave e devolve o estado atualizado', () async {
      Map<dynamic, dynamic>? sent;
      messenger.setMockMethodCallHandler(PermissionsService.channel, (
        call,
      ) async {
        if (call.method == 'request') {
          sent = call.arguments as Map<dynamic, dynamic>;
          return {'camera': 'granted'};
        }
        return null;
      });

      final infos = await const PermissionsService().request('camera');

      expect(sent?['key'], 'camera');
      expect(infos[0].status, AppPermissionStatus.granted);
    });

    test('abrir configurações devolve o bool do nativo', () async {
      messenger.setMockMethodCallHandler(PermissionsService.channel, (
        call,
      ) async {
        return call.method == 'openAppSettings';
      });

      const service = PermissionsService();
      expect(await service.openAppSettings(), isTrue);
      expect(await service.openExactAlarmSettings(), isFalse);
    });

    test('erro da plataforma vira unknown/false, sem lançar', () async {
      messenger.setMockMethodCallHandler(PermissionsService.channel, (
        call,
      ) async {
        throw PlatformException(code: 'busy');
      });

      const service = PermissionsService();
      final infos = await service.request('camera');
      expect(
        infos.every((i) => i.status == AppPermissionStatus.unknown),
        isTrue,
      );
      expect(await service.openAppSettings(), isFalse);
    });

    test('sem canal (testes/desktop) vira unknown/false', () async {
      messenger.setMockMethodCallHandler(PermissionsService.channel, null);

      const service = PermissionsService();
      final infos = await service.status();
      expect(
        infos.every((i) => i.status == AppPermissionStatus.unknown),
        isTrue,
      );
      expect(await service.openExactAlarmSettings(), isFalse);
    });
  });
}
