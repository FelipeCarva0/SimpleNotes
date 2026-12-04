bool wouldCreateCycle({
  required String movingEnvelopeId,
  required String? newParentId,
  required Map<String, String?> parentById,
}) {
  var current = newParentId;
  final visited = <String>{};
  while (current != null) {
    if (current == movingEnvelopeId || !visited.add(current)) return true;
    current = parentById[current];
  }
  return false;
}

Set<String> collectEnvelopeSubtree(
  String rootId,
  Map<String, String?> parentById,
) {
  final childrenByParent = <String, List<String>>{};
  for (final entry in parentById.entries) {
    final parentId = entry.value;
    if (parentId != null) {
      (childrenByParent[parentId] ??= []).add(entry.key);
    }
  }

  final subtree = <String>{rootId};
  final pending = <String>[rootId];
  while (pending.isNotEmpty) {
    final parentId = pending.removeLast();
    for (final childId in childrenByParent[parentId] ?? const <String>[]) {
      if (subtree.add(childId)) pending.add(childId);
    }
  }
  return subtree;
}
