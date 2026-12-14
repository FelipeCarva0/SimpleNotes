// main.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker_android/image_picker_android.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Liga o Photo Picker do Android (a aba de galeria que sobe ao
  // escolher foto/vídeo). Sem isso, o image_picker usa o seletor
  // genérico de arquivos (ACTION_GET_CONTENT) e a seleção
  // múltipla de fotos/vídeos cai no gerenciador de arquivos.
  // Vale para a nota e para a folha; em aparelhos sem o
  // Photo Picker, o Android volta ao seletor genérico sozinho.
  final imagePickerImplementation = ImagePickerPlatform.instance;
  if (imagePickerImplementation is ImagePickerAndroid) {
    imagePickerImplementation.useAndroidPhotoPicker = true;
  }
  await initializeDateFormatting(); // todos os idiomas do app
  runApp(const ProviderScope(child: EnveloNotesApp()));
}
