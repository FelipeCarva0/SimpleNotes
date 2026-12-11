import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/tag.dart';
import '../providers/tag_providers.dart';
import '../utils/tag_colors.dart';
import '../widgets/tag_chip.dart';
import '../widgets/tag_editor_dialog.dart';
import '../widgets/app_state_view.dart';

/// RF04 — gerenciamento global de Tags: criar, renomear, trocar cor e
/// excluir. Excluir só remove a Tag; as mensagens permanecem.
class TagsScreen extends ConsumerWidget {
  final String conversationId;
  const TagsScreen({super.key, required this.conversationId});

  Future<void> _delete(BuildContext context, WidgetRef ref, Tag tag) async {
    final repo = ref.read(tagRepositoryProvider);
    final count = await repo.countMessages(tag.id);
    if (!context.mounted) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Excluir tag?'),
        content: Text(
          count == 0
              ? 'A tag "${tag.nome}" não está em nenhuma mensagem.'
              : 'A tag "${tag.nome}" será removida de $count '
                    '${count == 1 ? 'mensagem' : 'mensagens'}. '
                    'As mensagens permanecem, apenas perdem a tag.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Excluir'),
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

    return Scaffold(
      appBar: AppBar(title: const Text('Tags')),
      body: tagsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) {
          debugPrint('Falha ao carregar tags: $error');
          return AppStateView(
            icon: Icons.cloud_off_outlined,
            title: 'Não foi possível carregar as tags',
            message: 'Tente novamente.',
            isError: true,
            action: FilledButton.tonalIcon(
              onPressed: () =>
                  ref.invalidate(tagsStreamProvider(conversationId)),
              icon: const Icon(Icons.refresh),
              label: const Text('Tentar novamente'),
            ),
          );
        },
        data: (tags) {
          if (tags.isEmpty) {
            return AppStateView(
              icon: Icons.label_outline,
              title: 'Nenhuma tag ainda',
              message: 'Crie tags para organizar suas mensagens.',
              action: FilledButton.icon(
                onPressed: () =>
                    showCreateTagDialog(context, ref, conversationId),
                icon: const Icon(Icons.add),
                label: const Text('Criar tag'),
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
                  child: TagChip(tag: tag, maxWidth: 220),
                ),
                subtitle: Text(
                  used == 0
                      ? 'Sem mensagens'
                      : '$used ${used == 1 ? 'mensagem' : 'mensagens'}',
                ),
                onTap: () => showEditTagDialog(context, ref, tag),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      tooltip: 'Editar',
                      onPressed: () => showEditTagDialog(context, ref, tag),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Excluir',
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
        tooltip: 'Nova tag',
        child: const Icon(Icons.add),
      ),
    );
  }
}
