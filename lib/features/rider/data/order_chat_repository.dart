import '../../../core/network/api_client.dart';
import '../../../core/network/api_exception.dart';
import 'chat_models.dart';

/// The chat between the rider and the customer of the order in hand.
abstract class OrderChatRepository {
  /// `GET /v1/rider/orders/{id}/chat/messages`: everything after [afterId],
  /// oldest first, or the whole thread without it. Reading marks the
  /// customer's messages read.
  Future<ChatPage> messages(String orderId, {int? afterId});

  /// `POST /v1/rider/orders/{id}/chat/messages`. [clientId] is sent again
  /// unchanged on a retry, so the server keeps one copy.
  Future<ChatMessage> send(
    String orderId, {
    required String body,
    required String clientId,
    String? quickReply,
  });
}

/// No chat: what a build without the server gets. The chat button only shows
/// for an order whose `chat` says it has one, so this is not reached.
class NoOrderChat implements OrderChatRepository {
  const NoOrderChat();

  static const ApiException _none = ApiException(
    kind: ApiErrorKind.server,
    statusCode: 404,
  );

  @override
  Future<ChatPage> messages(String orderId, {int? afterId}) async =>
      throw _none;

  @override
  Future<ChatMessage> send(
    String orderId, {
    required String body,
    required String clientId,
    String? quickReply,
  }) async => throw _none;
}

class ApiOrderChatRepository implements OrderChatRepository {
  const ApiOrderChatRepository(this._client);

  final ApiClient _client;

  @override
  Future<ChatPage> messages(String orderId, {int? afterId}) async {
    final Map<String, dynamic> response = await _client.get(
      '/v1/rider/orders/$orderId/chat/messages',
      query: <String, String>{if (afterId != null) 'after_id': '$afterId'},
    );
    return ChatPage.fromResponse(response);
  }

  @override
  Future<ChatMessage> send(
    String orderId, {
    required String body,
    required String clientId,
    String? quickReply,
  }) async {
    final Map<String, dynamic> response = await _client.post(
      '/v1/rider/orders/$orderId/chat/messages',
      body: <String, dynamic>{
        'body': body,
        'client_id': clientId,
        if (quickReply != null) 'quick_reply': quickReply,
      },
    );
    return ChatMessage.fromJson(response['data']) ??
        ChatMessage(
          clientId: clientId,
          sender: ChatSender.rider,
          body: body,
          quickReply: quickReply,
          createdAt: DateTime.now(),
        );
  }
}
