import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/network/api_exception.dart';
import '../data/chat_models.dart';
import '../data/order_chat_repository.dart';
import '../data/rider_failure.dart';

/// One order's chat with its customer, for as long as the chat screen is
/// open.
///
/// Reads the thread once, then asks for anything newer every [pollEvery];
/// a push brings the rider back when the screen is closed. A message shows
/// the moment it is sent and is confirmed when the server answers; one that
/// fails stays on screen to be tried again with the same `client_id`.
class OrderChatController extends ChangeNotifier {
  OrderChatController({
    required OrderChatRepository repository,
    required this.orderId,
    this.pollEvery = const Duration(seconds: 4),
  }) : _repository = repository;

  final OrderChatRepository _repository;
  final String orderId;
  final Duration pollEvery;

  List<ChatMessage> _messages = <ChatMessage>[];
  bool _loading = false;
  bool _polling = false;
  bool _canSend = true;
  int? _seenUpTo;
  RiderFailure? _failure;
  String? _customerName;
  String? _customerPhone;
  Timer? _timer;
  bool _disposed = false;

  /// Oldest first.
  List<ChatMessage> get messages => List<ChatMessage>.unmodifiable(_messages);
  bool get isLoading => _loading;
  bool get canSend => _canSend;
  RiderFailure? get failure => _failure;
  String? get customerName => _customerName;
  String? get customerPhone => _customerPhone;

  bool isSeen(ChatMessage message) {
    final int? id = message.id;
    final int? seen = _seenUpTo;
    return message.isMine && id != null && seen != null && id <= seen;
  }

  int? get _lastId {
    int? last;
    for (final ChatMessage m in _messages) {
      final int? id = m.id;
      if (id != null && (last == null || id > last)) last = id;
    }
    return last;
  }

  Future<void> open() async {
    _loading = true;
    _failure = null;
    _notify();
    try {
      _take(await _repository.messages(orderId), replace: true);
    } on ApiException catch (error) {
      _failure = riderFailureFrom(
        error,
        validationFailure: RiderFailure.unknown,
      );
    } finally {
      _loading = false;
      _notify();
    }
    _timer?.cancel();
    _timer = Timer.periodic(pollEvery, (_) => _poll());
  }

  /// Reads anything new now rather than at the next poll: a push said there
  /// is something.
  Future<void> refreshNow() => _poll();

  Future<void> _poll() async {
    if (_polling || _disposed) return;
    _polling = true;
    try {
      _take(await _repository.messages(orderId, afterId: _lastId));
      _failure = null;
      _notify();
    } on ApiException {
      // A dropped poll is not worth an error; the next one retries.
    } finally {
      _polling = false;
    }
  }

  void _take(ChatPage page, {bool replace = false}) {
    if (replace) {
      _messages = <ChatMessage>[
        ...page.messages,
        for (final ChatMessage m in _messages)
          if (m.id == null &&
              !page.messages.any((ChatMessage s) => s.clientId == m.clientId))
            m,
      ];
    } else {
      for (final ChatMessage incoming in page.messages) {
        final int same = _messages.indexWhere(
          (ChatMessage m) =>
              m.clientId == incoming.clientId ||
              (m.id != null && m.id == incoming.id),
        );
        if (same >= 0) {
          _messages[same] = incoming;
        } else {
          _messages.add(incoming);
        }
      }
    }
    _canSend = page.canSend;
    _seenUpTo = page.seenUpTo ?? _seenUpTo;
    _customerName = page.customerName ?? _customerName;
    _customerPhone = page.customerPhone ?? _customerPhone;
  }

  /// Sends [body], typed or a quick reply's text with its [quickReply] code.
  /// The server's own words for a refusal, if it refused.
  Future<String?> send(String body, {String? quickReply}) async {
    final String text = body.trim();
    if (text.isEmpty || !_canSend) return null;
    final ChatMessage local = ChatMessage(
      clientId: newClientId(),
      sender: ChatSender.rider,
      body: text,
      quickReply: quickReply,
      createdAt: DateTime.now(),
      delivery: ChatDelivery.sending,
    );
    _messages.add(local);
    _notify();
    return _deliver(local);
  }

  Future<String?> retry(ChatMessage message) async {
    if (message.delivery != ChatDelivery.failed || !_canSend) return null;
    final ChatMessage again = message.copyWith(delivery: ChatDelivery.sending);
    _replace(again);
    _notify();
    return _deliver(again);
  }

  Future<String?> _deliver(ChatMessage message) async {
    try {
      final ChatMessage sent = await _repository.send(
        orderId,
        body: message.body,
        clientId: message.clientId,
        quickReply: message.quickReply,
      );
      _replace(sent.copyWith(delivery: ChatDelivery.sent));
      return null;
    } on ApiException catch (error) {
      _replace(message.copyWith(delivery: ChatDelivery.failed));
      if (error.statusCode == 409) _canSend = false;
      return error.isValidation || error.statusCode == 409
          ? error.message
          : null;
    } finally {
      _notify();
    }
  }

  void _replace(ChatMessage message) {
    final int at = _messages.indexWhere(
      (ChatMessage m) => m.clientId == message.clientId,
    );
    if (at >= 0) _messages[at] = message;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
