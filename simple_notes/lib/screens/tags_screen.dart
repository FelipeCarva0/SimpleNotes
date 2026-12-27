import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/tag.dart';
import '../providers/tag_providers.dart';
import '../utils/tag_colors.dart';
import '../widgets/tag_chip.dart';
import '../widgets/tag_editor_dialog.dart';
import '../widgets/app_state_view.dart';
import '../l10n/translations.dart';
import '../widgets/landscape_form_dialog.dart';

/// RF04 — gerenciamento global de Tags: criar, renomear, trocar cor e
/// excluir. Excluir só remove a Tag; as anotações permanecem.
class TagsScreen extends ConsumerWidget {
  final String conversationId;
  const TagsScreen({super.key, required this.conversationId});

  Future<void> _delete(BuildContext context, WidgetRef ref, Tag tag) async {
    final repo = ref.read(tagRepositoryProvider);
    final count = await repo.countMessages(tag.id);
    if (!context.mounted) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => StandardDialog(
        icon: Icons.label_off_outlined,
        title: Text(tr('Excluir tag?')),
        content: Text(
          count == 0
              ? tr('A tag "${tag.nome}" não está em nenhuma anotação.')
              : '${tr('A tag "${tag.nome}" será removida de $count ')}'
                    '${count == 1 ? tr('anotação') : tr('anotações')}. '
                    '${tr('As anotações permanecem, apenas perdem a tag.')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('Cancelar')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Excluir')),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await repo.delete(tag.id);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tagsAsync = ref.watch(tagsStreamProvider(conversationId));
    final counts = ref
        .watch(tagUsageCountsProvider)
        .maybeWhen(data: (m) => m, orElse: () => const <String, int>{});

    final scale = MediaQuery.textScalerOf(context).scale(1);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: (28 * scale + 10).clamp(56.0, 110.0),
        title: const Text('Tags'),
      ),
      body: tagsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) {
          debugPrint('Falha ao carregar tags: $error');
          return AppStateView(
            icon: Icons.cloud_off_outlined,
            title: tr('Não foi possível carregar as tags'),
            message: tr('Tente novamente.'),
            isError: true,
            action: FilledButton.tonal(
              onPressed: () =>
                  ref.invalidate(tagsStreamProvider(conversationId)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.refresh),
                  const SizedBox(width: 8),
                  WrappingButtonLabel(tr('Tentar novamente'), reserve: 160),
                ],
              ),
            ),
          );
        },
        data: (tags) {
          if (tags.isEmpty) {
            return AppStateView(
              icon: Icons.label_outline,
              title: tr('Nenhuma tag ainda'),
              message: tr('Crie tags para organizar suas anotações.'),
              action: FilledButton(
                onPressed: () =>
                    showCreateTagDialog(context, ref, conversationId),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.add),
                    const SizedBox(width: 8),
                    WrappingButtonLabel(tr('Criar tag'), reserve: 160),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            itemCount: tags.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final tag = tags[index];
              final used = counts[tag.id] ?? 0;
              return ListTile(
                // ITEM 5 — ícone identificador na cor da tag; o chip
                // continua sendo o título.
                leading: Icon(
                  Icons.label,
                  color: tagColorFromHex(tag.cor),
                ),
                title: Align(
                  alignment: Alignment.centerLeft,
                  child: TagChip(
                    tag: tag,
                    maxWidth: 220 * scale.clamp(1.0, 2.0),
                  ),
                ),
                subtitle: Text(
                  used == 0
                      ? tr('Sem anotações')
                      : '$used ${used == 1 ? tr('anotação') : tr('anotações')}',
                ),
                onTap: () => showEditTagDialog(context, ref, tag),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: tr('Editar'),
                      onPressed: () => showEditTagDialog(context, ref, tag),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: tr('Excluir'),
                      onPressed: () => _delete(context, ref, tag),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        heroTag: null,
        onPressed: () => showCreateTagDialog(context, ref, conversationId),
        tooltip: tr('Nova tag'),
        child: const Icon(Icons.add),
      ),
    );
  }
}
