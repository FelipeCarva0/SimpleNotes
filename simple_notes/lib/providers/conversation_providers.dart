import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../database/app_database.dart';
import '../repositories/conversation_repository.dart';
import '../repositories/calendar_repository.dart';
import '../models/conversation.dart';
import '../calendar/calendar_mark.dart';
import '../models/message.dart';
import '../storage/media_storage.dart';
import '../services/attachment_service.dart';
import '../services/backup_service.dart';
import 'security_providers.dart';

final appDatabaseProvider = Provider<AppDatabase>((ref) => AppDatabase());

final mediaStorageProvider = Provider<MediaStorage>((ref) => MediaStorage());

final conversationRepositoryProvider = Provider<ConversationRepository>(
  (ref) => ConversationRepository(
    ref.watch(appDatabaseProvider),
    ref.watch(mediaStorageProvider),
  ),
);

final calendarRepositoryProvider = Provider<CalendarRepository>((ref) {
  final repo = CalendarRepository(ref.watch(appDatabaseProvider));
  repo.keyProvider = (id) =>
      ref.read(conversationRepositoryProvider).unlockedKeyOrNull(id);
  return repo;
});

final calendarMarksProvider = StreamProvider<List<CalendarMark>>(
  (ref) => ref.watch(calendarRepositoryProvider).watchAll(),
);

final calendarMarksForConversationProvider =
    StreamProvider.autoDispose.family<List<CalendarMark>, String>(
      (ref, conversationId) => ref
          .watch(calendarRepositoryProvider)
          .watchByConversation(conversationId),
    );

final attachmentServiceProvider = Provider<AttachmentService>((ref) {
  final service = AttachmentService();
  ref.onDispose(service.dispose);
  return service;
});

final backupServiceProvider = Provider<BackupService>((ref) {
  return BackupService(
    db: ref.watch(appDatabaseProvider),
    repo: ref.watch(conversationRepositoryProvider),
    storage: ref.watch(mediaStorageProvider),
    shield: ref.watch(appLockShieldProvider),
  );
});

/// Lista da tela inicial (RF06), ordenada por atividade mais recente.
final conversationsStreamProvider = StreamProvider<List<Conversation>>(
  (ref) => ref.watch(conversationRepositoryProvider).watchAll(),
);

final conversationSummariesProvider = StreamProvider<List<ConversationSummary>>(
  (ref) => ref.watch(conversationRepositoryProvider).watchSummaries(),
);

/// autoDispose: descarta o cache ao sair da tela de chat, garantindo que
/// reabrir a Nota sempre busca o estado mais recente do banco.
final conversationByIdProvider = FutureProvider.autoDispose
    .family<Conversation?, String>((ref, id) {
      return ref.watch(conversationRepositoryProvider).getById(id);
    });

/// Anotações de uma Nota (RF02, RF03), ordenadas por `position` — usado
/// pela `ChatScreen` a partir da Sprint 1. `.family` porque cada Nota
/// tem seu próprio stream; sem `autoDispose` porque o widget que o observa
/// (`ChatScreen`) já está com escopo de vida igual ao da tela.
final messagesStreamProvider = StreamProvider.family<List<Message>, String>((
  ref,
  conversationId,
) {
  return ref
      .watch(conversationRepositoryProvider)
      .watchAllMessages(conversationId);
});

final envelopeItemCountProvider =
    StreamProvider.autoDispose.family<int, String>((ref, id) {
  return ref.watch(conversationRepositoryProvider).watchCountInEnvelope(id);
});

