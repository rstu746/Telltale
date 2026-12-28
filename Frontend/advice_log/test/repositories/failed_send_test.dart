import 'dart:io';

import 'package:advice_log/pages/chat/bloc/chat_bloc.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/entry_settling.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String _t(String key, {Map<String, String>? args}) => key;

/// Something the reply needs fails (here the device health data) until
/// [down] is false. The model is never what a save waits for.
class _Flaky {
  bool down = true;

  String? healthContext() {
    if (down) throw const SocketException('offline');
    return null;
  }
}

void main() {
  late Directory dir;
  late ChatRepository repo;
  late _Flaky engine;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_retry');
    await Database.initForTesting(dir.path);
    engine = _Flaky();
    repo = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _t),
      ),
      SettingsRepository(),
      healthContext: () => engine.healthContext(),
    );
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('a failed reply keeps one entry with the message, and retry answers '
      'it without storing it twice', () async {
    Object? error;
    try {
      await repo.sendMessage(
        content: 'My knee hurts after running',
        languageCode: 'en',
      );
    } catch (e) {
      error = e;
    }
    expect(error, isA<ReplyFailedException>());
    final chatId = (error! as ReplyFailedException).chatId;
    expect(Database.getAllChats().map((c) => c.id), [chatId]);
    final kept = Database.getMessagesForChat(chatId);
    expect(kept.map((m) => m.isByUser), [true]);
    expect(ChatRepository.awaitsReply(kept), isTrue);

    engine.down = false;
    final result = await repo.retryReply(chatId: chatId, languageCode: 'en');
    expect(Database.getAllChats(), hasLength(1));
    expect(result.chat.messages.map((m) => m.isByUser), [true, false]);
    expect(
      result.chat.messages.where((m) => m.isByUser).single.content,
      'My knee hurts after running',
    );
    expect(ChatRepository.awaitsReply(result.chat.messages), isFalse);

    // Retrying an answered entry changes nothing.
    final again = await repo.retryReply(chatId: chatId, languageCode: 'en');
    expect(again.chat.messages, hasLength(2));
  });

  test(
    'a follow-up note does not count as a message waiting for a reply',
    () async {
      final chat = await Database.createChat(title: 'Knee');
      await Database.createMessage(
        chatId: chat.id,
        content: 'Knee hurts',
        isByUser: true,
      );
      await Database.createMessage(
        chatId: chat.id,
        content: 'Sorry to hear.',
        isByUser: false,
      );
      await repo.addFollowUp(chat.id, 'Update: feeling better today.');
      expect(
        ChatRepository.awaitsReply(Database.getMessagesForChat(chat.id)),
        isFalse,
      );
    },
  );

  test('the chat screen offers "Try again" and asks its questions once per '
      'turn', () async {
    final bloc = ChatBloc(repo);
    final states = <ChatState>[];
    final sub = bloc.stream.listen(states.add);
    Future<void> settle() async {
      while (bloc.state.isLoading || bloc.state is InitialChatState) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    bloc.add(InitialChatEvent());
    await Future<void>.delayed(Duration.zero);
    bloc.add(SendMessageEvent(message: 'My knee hurts after running'));
    await Future<void>.delayed(Duration.zero);
    await settle();
    expect(bloc.state, isA<ExistingChatState>());
    expect(bloc.state.canRetry, isTrue);
    expect(bloc.state.errorKey, 'chat.error_send');
    expect(bloc.state.chat!.messages, hasLength(1));

    engine.down = false;
    states.clear();
    bloc.add(RetryReplyEvent());
    await Future<void>.delayed(Duration.zero);
    await settle();
    expect(bloc.state.canRetry, isFalse);
    expect(bloc.state.chat!.messages, hasLength(2));
    expect(Database.getAllChats(), hasLength(1));
    // While the turn runs, the questions worked out before it stay; the
    // new ones come with the finished reply.
    final streaming = states.whereType<LoadingMessageState>().toList();
    expect(streaming, isNotEmpty);
    for (final s in streaming) {
      expect(identical(s.questions, streaming.first.questions), isTrue);
    }
    // The same as the bloc works out: the entry's questions once it is
    // settled.
    final done = bloc.state.chat!;
    final settled =
        EntrySettling.settledAt(
          done.messages,
          confirmed: done.chat.classificationConfirmed,
          now: clock.now(),
        ) !=
        null;
    expect(
      bloc.state.questions.map((q) => q.id),
      settled
          ? repo.openQuestions(done.chat).map((q) => q.id)
          : const <String>[],
    );

    await sub.cancel();
    await bloc.close();
  });

  test(
    'a send that fails before anything is stored gives the text back',
    () async {
      final bloc = ChatBloc(_BrokenRepository());
      bloc.add(InitialChatEvent());
      await Future<void>.delayed(Duration.zero);
      bloc.add(SendMessageEvent(message: 'Headache'));
      while (bloc.state is! NewChatState || bloc.state.errorKey == null) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(bloc.state.unsentText, 'Headache');
      expect(Database.getAllChats(), isEmpty);
      await bloc.close();
    },
  );
}

/// Fails before any entry is made.
class _BrokenRepository extends ChatRepository {
  _BrokenRepository()
    : super(
        AssistantService(
          engine: () => null,
          guided: GuidedAssistant(translate: _t),
        ),
        SettingsRepository(),
      );

  @override
  Future<ChatTurnResult> sendMessage({
    String? chatId,
    required String content,
    required String languageCode,
    void Function(String partial)? onPartial,
    DateTime? at,
    List<String> things = const [],
  }) => Future.error(StateError('no storage'));
}
