import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simple_notes/calendar/timetable.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const item = TimetableItem(
    id: 'aula',
    title: 'Aula de redes',
    weekday: 3,
    startMinutes: 480,
    endMinutes: 600,
    colorIndex: 5,
  );

  group('configuração padrão e linhas', () {
    test('padrão é 06:00–22:00 de 2 em 2 horas', () {
      const config = TimetableConfig();
      expect(config.startMinutes, 360);
      expect(config.endMinutes, 1320);
      expect(config.stepMinutes, 120);
      expect(config.rowStarts, [360, 480, 600, 720, 840, 960, 1080, 1200]);
      expect(config.rowEnd(1200), 1320);
    });

    test('última linha pode ser parcial', () {
      const config = TimetableConfig(
        startMinutes: 360,
        endMinutes: 1300,
        stepMinutes: 120,
      );
      expect(config.rowStarts.last, 1200);
      expect(config.rowEnd(1200), 1300);
    });

    test('rowIndexFor separa dentro e fora da faixa', () {
      const config = TimetableConfig();
      expect(config.rowIndexFor(359), isNull);
      expect(config.rowIndexFor(360), 0);
      expect(config.rowIndexFor(479), 0);
      expect(config.rowIndexFor(480), 1);
      expect(config.rowIndexFor(1319), 7);
      expect(config.rowIndexFor(1320), isNull);
    });

    test('configuração inválida é normalizada sem travar a grade', () {
      const config = TimetableConfig(
        startMinutes: 600,
        endMinutes: 600,
        stepMinutes: 0,
      );
      final normalized = config.normalized;
      expect(normalized.endMinutes, greaterThan(normalized.startMinutes));
      expect(normalized.stepMinutes, 120);
      expect(normalized.rowStarts, isNotEmpty);
    });
  });

  group('JSON', () {
    test('round-trip de itens e configuração', () {
      const config = TimetableConfig(
        startMinutes: 420,
        endMinutes: 1260,
        stepMinutes: 60,
      );
      final items = TimetableStore.decodeItems(
        TimetableStore.encodeItems([item]),
      );
      expect(items, [item]);
      expect(
        TimetableConfig.fromJson(config.toJson()),
        config,
      );
    });

    test('JSON inválido volta ao vazio/padrão sem crash', () {
      expect(TimetableStore.decodeItems('não é json'), isEmpty);
      expect(TimetableStore.decodeItems('{"a":1}'), isEmpty);
      expect(TimetableStore.decodeItems(null), isEmpty);
      expect(TimetableStore.decodeConfig('lixo'), const TimetableConfig());
      expect(TimetableStore.decodeConfig('[1,2]'), const TimetableConfig());
      expect(TimetableStore.decodeConfig(null), const TimetableConfig());
    });

    test('entradas inválidas são descartadas e as válidas ficam', () {
      final encoded = TimetableStore.encodeItems([item]);
      final mixed =
          '[${encoded.substring(1, encoded.length - 1)},'
          '{"id":"x","title":"","weekday":9,"startMinutes":0,'
          '"endMinutes":60,"colorIndex":0},'
          '{"id":"y","title":"Invertido","weekday":1,'
          '"startMinutes":600,"endMinutes":480,"colorIndex":0},'
          '42]';
      expect(TimetableStore.decodeItems(mixed), [item]);
    });
  });

  group('store em SharedPreferences', () {
    test('salva e carrega itens e configuração', () async {
      SharedPreferences.setMockInitialValues({});
      const store = TimetableStore();
      const config = TimetableConfig(stepMinutes: 30);

      await store.saveItems([item]);
      await store.saveConfig(config);
      final loaded = await store.load();

      expect(loaded.items, [item]);
      expect(loaded.config, config);
    });

    test('preferências estragadas carregam vazio/padrão', () async {
      SharedPreferences.setMockInitialValues({
        TimetableStore.itemsKey: '###',
        TimetableStore.configKey: '{"startMinutes":"seis"}',
      });
      final loaded = await const TimetableStore().load();
      expect(loaded.items, isEmpty);
      expect(loaded.config, const TimetableConfig());
    });

    test('sem nada salvo carrega vazio/padrão', () async {
      SharedPreferences.setMockInitialValues({});
      final loaded = await const TimetableStore().load();
      expect(loaded.items, isEmpty);
      expect(loaded.config, const TimetableConfig());
    });
  });

  group('semana e formato', () {
    test('timetableWeekStart volta para a segunda-feira', () {
      // 27/12/2026 é domingo; a semana começa em 21/12 (segunda).
      expect(
        timetableWeekStart(DateTime(2026, 12, 27)),
        DateTime(2026, 12, 21),
      );
      expect(
        timetableWeekStart(DateTime(2026, 12, 21)),
        DateTime(2026, 12, 21),
      );
      expect(timetableWeekStart(DateTime(2026, 1, 1)), DateTime(2025, 12, 29));
    });

    test('formatTimetableMinutes usa HH:mm e aceita 24:00', () {
      expect(formatTimetableMinutes(360), '06:00');
      expect(formatTimetableMinutes(65), '01:05');
      expect(formatTimetableMinutes(1440), '24:00');
    });
  });
}
