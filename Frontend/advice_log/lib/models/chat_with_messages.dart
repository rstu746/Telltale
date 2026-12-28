import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/message.dart';

class ChatWithMessages {
  final Chat chat;
  final List<Message> messages;

  ChatWithMessages({required this.chat, required this.messages});

  String get id => chat.id;
  String get title => chat.title;
  DateTime get createdAt => chat.createdAt;
  bool get visible => chat.visible;

  Message? get latestMessage => messages.isEmpty ? null : messages.last;
  int get messageCount => messages.length;
  bool get hasMessages => messages.isNotEmpty;

  ChatWithMessages copyWith({Chat? chat, List<Message>? messages}) {
    return ChatWithMessages(
      chat: chat ?? this.chat,
      messages: messages ?? this.messages,
    );
  }
}
