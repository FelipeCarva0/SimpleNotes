import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../repositories/settings_repository.dart';

final settingsRepositoryProvider = Provider<SettingsRepository>(
  (_) => SettingsRepository(),
);

class SettingsNotifier extends StateNotifier<AppSettings> {
  final SettingsRepository repository;

  SettingsNotifier(this.repository) : super(const AppSettings()) {
    _load();
  }

  Future<void> _load() async {
    state = await repository.load();
  }

  Future<void> update(AppSettings settings) async {
    state = settings;
    await repository.save(settings);
  }
}

final settingsProvider = StateNotifierProvider<SettingsNotifier, AppSettings>(
  (ref) => SettingsNotifier(ref.watch(settingsRepositoryProvider)),
);
