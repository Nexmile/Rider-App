import 'dart:math';

import 'package:flutter/foundation.dart';

/// Who wrote a message in an order's chat between the rider and the
/// customer.
enum ChatSender {
  rider,
  customer,

  /// The server's own lines, such as "Chat closes an hour after delivery".
  system;

  static ChatSender fromWire(Object? raw) => switch (raw) {
    'rider' => rider,
    'customer' => customer,
    _ => system,
  };
}

/// Where one of the rider's own messages stands.
enum ChatDelivery { sending, sent, failed }

/// One message in an order's chat.
@immutable
class ChatMessage {
  const ChatMessage({
    required this.clientId,
    required this.sender,
    required this.body,
    this.id,
    this.quickReply,
    this.systemCode,
    this.createdAt,
    this.delivery = ChatDelivery.sent,
  });

  /// The server's id, which only grows. Null until the server has it.
  final int? id;

  /// Made on the phone that wrote it and sent again unchanged on a retry, so
  /// the server keeps one copy however often it is sent.
  final String clientId;

  final ChatSender sender;

  /// The words as typed, or a quick reply in the sender's language.
  final String body;

  /// A quick reply's code (`arrived`, `leave_at_door` …), so each side shows
  /// it in its own language. Null for typed text.
  final String? quickReply;

  /// What a system line says, as a code (`rider_changed` …), so it reads in
  /// the rider's language. [body] is the server's English fallback.
  final String? systemCode;

  final DateTime? createdAt;
  final ChatDelivery delivery;

  bool get isMine => sender == ChatSender.rider;

  ChatMessage copyWith({ChatDelivery? delivery}) => ChatMessage(
    id: id,
    clientId: clientId,
    sender: sender,
    body: body,
    quickReply: quickReply,
    systemCode: systemCode,
    createdAt: createdAt,
    delivery: delivery ?? this.delivery,
  );

  static ChatMessage? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final int? id = _int(raw['id']);
    final String body = '${raw['body'] ?? ''}'.trim();
    if (id == null || body.isEmpty) return null;
    final String code = '${raw['quick_reply'] ?? ''}'.trim();
    final String system = '${raw['system_code'] ?? ''}'.trim();
    final String clientId = '${raw['client_id'] ?? ''}'.trim();
    return ChatMessage(
      id: id,
      clientId: clientId.isEmpty ? 'server-$id' : clientId,
      sender: ChatSender.fromWire(raw['sender']),
      body: body,
      quickReply: code.isEmpty ? null : code,
      systemCode: system.isEmpty ? null : system,
      createdAt: DateTime.tryParse('${raw['created_at'] ?? ''}'),
    );
  }
}

/// One read of `GET /v1/rider/orders/{id}/chat/messages`.
@immutable
class ChatPage {
  const ChatPage({
    required this.messages,
    this.canSend = true,
    this.seenUpTo,
    this.customerName,
    this.customerPhone,
  });

  /// Oldest first.
  final List<ChatMessage> messages;

  /// False once the chat has closed.
  final bool canSend;

  /// The newest of the rider's messages the customer has read.
  final int? seenUpTo;

  final String? customerName;
  final String? customerPhone;

  static ChatPage fromResponse(Map<String, dynamic> response) {
    final Object? data = response['data'];
    final Object? rawMeta = response['meta'];
    final Map<String, dynamic> meta =
        rawMeta is Map<String, dynamic> ? rawMeta : const <String, dynamic>{};
    // `contact`: who receives the order, which is not always the account
    // holder (someone ordering for their parents). The same person as the
    // delivery card's contact. `customer` was the first draft's name.
    final Object? rawCustomer = meta['contact'] ?? meta['customer'];
    final Map<String, dynamic> customer =
        rawCustomer is Map<String, dynamic>
            ? rawCustomer
            : const <String, dynamic>{};
    String? text(Object? raw) {
      final String value = '${raw ?? ''}'.trim();
      return value.isEmpty ? null : value;
    }

    return ChatPage(
      messages: <ChatMessage>[
        for (final Object? raw in data is List ? data : const <Object?>[])
          if (ChatMessage.fromJson(raw) case final ChatMessage message) message,
      ],
      canSend:
          meta['can_send'] == null ||
          meta['can_send'] == true ||
          '${meta['can_send']}' == 'true' ||
          '${meta['can_send']}' == '1',
      seenUpTo: _int(meta['read_up_to_id']),
      customerName: text(customer['name']),
      customerPhone: text(customer['phone']),
    );
  }
}

/// `chat` on the rider's own order: whether it has a chat, and how many of
/// the customer's messages are unread. Null from a server without the chat,
/// and the delivery screen then shows no chat button.
@immutable
class OrderChatInfo {
  const OrderChatInfo({
    this.enabled = false,
    this.canSend = false,
    this.unread = 0,
  });

  final bool enabled;
  final bool canSend;
  final int unread;

  static OrderChatInfo? fromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    bool flag(Object? value) =>
        value == true || '$value' == 'true' || '$value' == '1';
    return OrderChatInfo(
      enabled: flag(raw['enabled']),
      canSend: flag(raw['can_send']),
      unread: _int(raw['unread']) ?? 0,
    );
  }
}

int? _int(Object? raw) => switch (raw) {
  final int value => value,
  final num value => value.toInt(),
  final String value => int.tryParse(value.trim()),
  _ => null,
};

/// A random version-4 UUID, made once per message and kept for its retries.
String newClientId([Random? random]) {
  final Random r = random ?? Random.secure();
  final List<int> bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final String hex =
      bytes.map((int b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
