import 'package:meta/meta.dart';

/// Author of a chat turn.
enum MessageRole {
  system('system'),
  user('user'),
  assistant('assistant'),
  tool('tool');

  const MessageRole(this.wireName);

  /// Name used by provider APIs and in CSV/JSON logs.
  final String wireName;

  static MessageRole fromWireName(String name) => MessageRole.values.firstWhere(
        (r) => r.wireName == name,
        orElse: () =>
            throw ArgumentError.value(name, 'name', 'unknown message role'),
      );
}

/// One message of a conversation.
///
/// [pinned] messages are never dropped by a strategy (like `system` messages);
/// they are truncated only when the mandatory messages alone exceed the budget.
@immutable
class ChatMessage {
  const ChatMessage({
    required this.role,
    required this.content,
    this.pinned = false,
    this.metadata = const <String, Object?>{},
  });

  const ChatMessage.system(String content, {bool pinned = false})
      : this(role: MessageRole.system, content: content, pinned: pinned);

  const ChatMessage.user(String content, {bool pinned = false})
      : this(role: MessageRole.user, content: content, pinned: pinned);

  const ChatMessage.assistant(String content, {bool pinned = false})
      : this(role: MessageRole.assistant, content: content, pinned: pinned);

  const ChatMessage.tool(String content, {bool pinned = false})
      : this(role: MessageRole.tool, content: content, pinned: pinned);

  factory ChatMessage.fromJson(Map<String, Object?> json) => ChatMessage(
        role: MessageRole.fromWireName(json['role'] as String),
        content: json['content'] as String,
        pinned: json['pinned'] as bool? ?? false,
        metadata: Map<String, Object?>.unmodifiable(
            (json['metadata'] as Map<String, Object?>?) ??
                const <String, Object?>{}),
      );

  final MessageRole role;
  final String content;
  final bool pinned;
  final Map<String, Object?> metadata;

  /// System and pinned messages must survive every strategy.
  bool get isMandatory => pinned || role == MessageRole.system;

  ChatMessage copyWith({
    MessageRole? role,
    String? content,
    bool? pinned,
    Map<String, Object?>? metadata,
  }) =>
      ChatMessage(
        role: role ?? this.role,
        content: content ?? this.content,
        pinned: pinned ?? this.pinned,
        metadata: metadata ?? this.metadata,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'role': role.wireName,
        'content': content,
        if (pinned) 'pinned': true,
        if (metadata.isNotEmpty) 'metadata': metadata,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChatMessage &&
          other.role == role &&
          other.content == content &&
          other.pinned == pinned &&
          _mapEquals(other.metadata, metadata);

  @override
  int get hashCode => Object.hash(role, content, pinned, metadata.length);

  @override
  String toString() {
    final preview =
        content.length > 40 ? '${content.substring(0, 40)}…' : content;
    return 'ChatMessage(${role.wireName}${pinned ? ', pinned' : ''}: "$preview")';
  }
}

bool _mapEquals(Map<String, Object?> a, Map<String, Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) return false;
  }
  return true;
}
