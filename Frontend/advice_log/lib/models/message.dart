import 'package:hive/hive.dart';

part 'message.g.dart';

@HiveType(typeId: 1)
class Message extends HiveObject {
  @HiveField(0)
  String chatId;

  @HiveField(1)
  String content;

  @HiveField(2)
  DateTime timestamp;

  @HiveField(3)
  bool isByUser;

  @HiveField(4)
  String? inResponseToId;

  Message({
    required this.chatId,
    required this.content,
    required this.timestamp,
    required this.isByUser,
    this.inResponseToId,
  });

  Message copyWith({
    String? chatId,
    String? content,
    DateTime? timestamp,
    bool? isByUser,
    String? inResponseToId,
  }) {
    return Message(
      chatId: chatId ?? this.chatId,
      content: content ?? this.content,
      timestamp: timestamp ?? this.timestamp,
      isByUser: isByUser ?? this.isByUser,
      inResponseToId: inResponseToId ?? this.inResponseToId,
    );
  }

  Map<String, dynamic> toJson() => {
    'chatId': chatId,
    'content': content,
    'timestamp': timestamp.toIso8601String(),
    'isByUser': isByUser,
    'inResponseToId': inResponseToId,
  };

  factory Message.fromJson(Map<String, dynamic> json) => Message(
    chatId: json['chatId'],
    content: json['content'],
    timestamp: DateTime.parse(json['timestamp']),
    isByUser: json['isByUser'],
    inResponseToId: json['inResponseToId'],
  );
}
