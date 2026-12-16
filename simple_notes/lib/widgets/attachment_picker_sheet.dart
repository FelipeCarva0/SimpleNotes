import 'package:flutter/material.dart';
import '../l10n/translations.dart';

enum AttachmentAction {
  camera,
  /// Foto ou vídeo da galeria, **seleção múltipla** (Sprint 7 — 7.3).
  gallery,
  /// Gravação de vídeo única pela câmera.
  video,
  audioRecord,
  /// Áudio existente no dispositivo, seleção múltipla.
  audioFile,
  /// Documento, seleção múltipla.
  document,
  createDocument,
  /// Sprint 23 (RF27) — abre o editor de folha para criar uma nova.
  createFolha,
  createChecklist,
  createTable,
}

/// Bottom sheet de escolha do tipo de anexo (RF02.3 / Sprint 7 — 7.3).
/// Devolve a [AttachmentAction] escolhida, ou null se fechado.
Future<AttachmentAction?> showAttachmentPickerSheet(BuildContext context) {
  return showModalBottomSheet<AttachmentAction>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) {
      final size = MediaQuery.sizeOf(context);
      final isLandscape = size.width > size.height && size.width >= 560;
      final tiles = <Widget>[
            _tile(context, Icons.photo_camera_outlined, tr('Tirar foto'),
                AttachmentAction.camera),
            _tile(context, Icons.photo_library_outlined,
                tr('Galeria (fotos e vídeos)'), AttachmentAction.gallery),
            _tile(context, Icons.videocam_outlined, tr('Gravar vídeo'),
                AttachmentAction.video),
            _tile(context, Icons.mic_none, tr('Gravar áudio'),
                AttachmentAction.audioRecord),
            _tile(context, Icons.audiotrack_outlined,
                tr('Áudio do dispositivo'), AttachmentAction.audioFile),
            _tile(context, Icons.insert_drive_file_outlined,
                tr('Documentos'), AttachmentAction.document),
            _tile(context, Icons.note_add_outlined, tr('Criar documento'),
                AttachmentAction.createDocument),
            _tile(context, Icons.draw_outlined, tr('Criar folha'),
                AttachmentAction.createFolha),
            _tile(context, Icons.checklist_outlined,
                tr('Lista de tarefas'), AttachmentAction.createChecklist),
            _tile(context, Icons.table_chart_outlined, tr('Tabela'),
                AttachmentAction.createTable),
      ];
      return SafeArea(
        child: SingleChildScrollView(
          // Na horizontal as opções vão em duas colunas lado a
          // lado, para caberem sem rolar com a altura curta.
          child: isLandscape
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: tiles.sublist(0, 5),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: tiles.sublist(5),
                      ),
                    ),
                  ],
                )
              : Column(mainAxisSize: MainAxisSize.min, children: tiles),
        ),
      );
    },
  );
}

Widget _tile(
  BuildContext context,
  IconData icon,
  String label,
  AttachmentAction action,
) {
  return ListTile(
    leading: Icon(icon),
    title: Text(label),
    onTap: () => Navigator.pop(context, action),
  );
}
