import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../../core/design/design.dart';
import '../../../../core/push/open_chat.dart';
import '../../../../generated/l10n/app_localizations.dart';
import '../../data/chat_models.dart';
import '../../data/order_chat_repository.dart';
import '../../data/rider_failure.dart';
import '../../state/order_chat_controller.dart';
import '../orders/widgets/contact_actions.dart' show dial;

/// The rider's one-tap replies, in the order they are offered.
const List<String> riderQuickReplies = <String>[
  'on_my_way',
  'at_restaurant',
  'arrived',
  'traffic',
  'cant_find',
  'come_to_gate',
];

/// A quick reply's words in this rider's language, for the rider's own codes
/// and the customer's. A message carries its code as well as the sender's
/// words, so the customer's "Please leave it at the door" reads in the
/// rider's language. Null for a code this build does not know.
String? chatQuickReplyText(AppLocalizations l10n, String? code) =>
    switch (code) {
      'on_my_way' => l10n.chatQrOnMyWay,
      'at_restaurant' => l10n.chatQrAtRestaurant,
      'arrived' => l10n.chatQrArrived,
      'traffic' => l10n.chatQrTraffic,
      'cant_find' => l10n.chatQrCantFind,
      'come_to_gate' => l10n.chatQrComeToGate,
      'leave_at_door' => l10n.chatQrLeaveAtDoor,
      'call_on_arrival' => l10n.chatQrCallOnArrival,
      'coming_down' => l10n.chatQrComingDown,
      'wait_few_minutes' => l10n.chatQrWaitFewMinutes,
      _ => null,
    };

/// A system line's words in this rider's language. Null for a code this
/// build does not know, which is then shown in the server's English.
String? chatSystemText(AppLocalizations l10n, String? code) => switch (code) {
  'rider_changed' => l10n.chatSystemRiderChanged,
  _ => null,
};

/// The rider's chat with the customer of the order in hand.
///
/// Built for someone on a bike: large one-tap replies first, and a reminder
/// to stop before typing. Opened from the delivery screen, or from a chat
/// notification.
class OrderChatScreen extends StatefulWidget {
  const OrderChatScreen({
    super.key,
    required this.orderId,
    this.orderNumber,
    this.customerName,
    this.customerPhone,
  });

  final String orderId;
  final String? orderNumber;
  final String? customerName;
  final String? customerPhone;

  static Route<void> route({
    required String orderId,
    String? orderNumber,
    String? customerName,
    String? customerPhone,
  }) => MaterialPageRoute<void>(
    settings: const RouteSettings(name: '/order/chat'),
    builder:
        (_) => OrderChatScreen(
          orderId: orderId,
          orderNumber: orderNumber,
          customerName: customerName,
          customerPhone: customerPhone,
        ),
  );

  @override
  State<OrderChatScreen> createState() => _OrderChatScreenState();
}

class _OrderChatScreenState extends State<OrderChatScreen> {
  late final OrderChatController _chat = OrderChatController(
    repository: context.read<OrderChatRepository>(),
    orderId: widget.orderId,
  );
  final TextEditingController _field = TextEditingController();
  StreamSubscription<void>? _nudges;

  @override
  void initState() {
    super.initState();
    _chat.open();
    _field.addListener(() => setState(() {}));
    // A push for this thread reads it at once, and is not also shown as a
    // notification over it.
    OpenChat.opened(widget.orderId);
    _nudges = OpenChat.nudges.listen((_) => _chat.refreshNow());
  }

  @override
  void dispose() {
    _nudges?.cancel();
    OpenChat.closed(widget.orderId);
    _chat.dispose();
    _field.dispose();
    super.dispose();
  }

  Future<void> _send(String text, {String? quickReply}) async {
    HapticFeedback.lightImpact();
    final String? refusal = await _chat.send(text, quickReply: quickReply);
    if (refusal != null && mounted) _say(refusal);
  }

  Future<void> _sendTyped() async {
    final String text = _field.text.trim();
    if (text.isEmpty) return;
    _field.clear();
    await _send(text);
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    final NxTokens t = context.nx;

    return ListenableBuilder(
      listenable: _chat,
      builder: (BuildContext context, _) {
        final String? name = _chat.customerName ?? widget.customerName;
        final String? phone = _chat.customerPhone ?? widget.customerPhone;
        final String? number = widget.orderNumber;
        return Scaffold(
          backgroundColor: t.ground,
          appBar: AppBar(
            backgroundColor: t.surface,
            titleSpacing: 0,
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  name ?? l10n.chatCustomer,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NxType.titleSmall.copyWith(
                    color: t.ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  <String>[
                    l10n.chatCustomer,
                    if (number != null && number.isNotEmpty)
                      l10n.chatOrderNumber(number),
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NxType.caption.copyWith(color: t.inkMuted),
                ),
              ],
            ),
            actions: <Widget>[
              if (phone != null && phone.isNotEmpty)
                IconButton(
                  key: const ValueKey<String>('order-chat-call'),
                  tooltip: l10n.callCustomer,
                  color: t.primary,
                  icon: const Icon(Icons.call_rounded),
                  onPressed: () => dial(phone),
                ),
              const SizedBox(width: NxSpace.xxs),
            ],
          ),
          body: Column(
            children: <Widget>[
              const _StopFirst(),
              Expanded(child: _thread(context)),
              if (_chat.canSend)
                _Composer(
                  field: _field,
                  onSend: _sendTyped,
                  onQuickReply:
                      (String code, String text) =>
                          _send(text, quickReply: code),
                )
              else
                const _Closed(),
            ],
          ),
        );
      },
    );
  }

  Widget _thread(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    final NxTokens t = context.nx;
    final List<ChatMessage> messages = _chat.messages;

    if (_chat.isLoading && messages.isEmpty) {
      return Center(child: CircularProgressIndicator(color: t.primary));
    }
    if (_chat.failure != null && messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(NxSpace.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                (_chat.failure ?? RiderFailure.unknown).message(l10n),
                textAlign: TextAlign.center,
                style: NxType.body.copyWith(color: t.ink),
              ),
              const SizedBox(height: NxSpace.sm),
              OutlinedButton(onPressed: _chat.open, child: Text(l10n.retry)),
            ],
          ),
        ),
      );
    }
    if (messages.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: NxSpace.xxl),
          child: Text(
            l10n.chatEmpty,
            key: const ValueKey<String>('order-chat-empty'),
            textAlign: TextAlign.center,
            style: NxType.body.copyWith(color: t.inkMuted, height: 1.5),
          ),
        ),
      );
    }
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(
        NxSpace.md,
        NxSpace.sm,
        NxSpace.md,
        NxSpace.sm,
      ),
      itemCount: messages.length,
      itemBuilder: (BuildContext context, int index) {
        final ChatMessage message = messages[messages.length - 1 - index];
        return _Bubble(
          key: ValueKey<String>('order-chat-message-${message.clientId}'),
          message: message,
          seen: _chat.isSeen(message),
          onRetry: () async {
            final String? refusal = await _chat.retry(message);
            if (refusal != null && mounted) _say(refusal);
          },
        );
      },
    );
  }
}

/// "Stop before you type": the one rule of chatting on a bike.
class _StopFirst extends StatelessWidget {
  const _StopFirst();

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    final NxTokens t = context.nx;
    return Container(
      key: const ValueKey<String>('order-chat-safety'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        NxSpace.md,
        NxSpace.sm,
        NxSpace.md,
        NxSpace.sm,
      ),
      color: t.actionSoft,
      child: Row(
        children: <Widget>[
          Icon(Icons.two_wheeler_rounded, color: t.actionText, size: 26),
          const SizedBox(width: NxSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  l10n.chatSafetyTitle,
                  style: NxType.titleSmall.copyWith(
                    fontSize: 15,
                    color: t.actionText,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  l10n.chatSafetyBody,
                  style: NxType.bodySmall.copyWith(color: t.actionText),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    super.key,
    required this.message,
    required this.seen,
    required this.onRetry,
  });

  final ChatMessage message;
  final bool seen;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    final NxTokens t = context.nx;
    // A code wins over the sender's words: the reader's language, not theirs.
    final String text = message.sender == ChatSender.system
        ? chatSystemText(l10n, message.systemCode) ?? message.body
        : chatQuickReplyText(l10n, message.quickReply) ?? message.body;

    if (message.sender == ChatSender.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          vertical: NxSpace.xs,
          horizontal: NxSpace.xl,
        ),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: NxType.caption.copyWith(color: t.inkMuted),
        ),
      );
    }

    final bool mine = message.isMine;
    final bool failed = message.delivery == ChatDelivery.failed;
    final DateTime? at = message.createdAt;
    final String? time =
        at == null
            ? null
            : MaterialLocalizations.of(
              context,
            ).formatTimeOfDay(TimeOfDay.fromDateTime(at.toLocal()));
    final String? status =
        !mine
            ? time
            : switch (message.delivery) {
              ChatDelivery.sending => l10n.chatSending,
              ChatDelivery.failed => l10n.chatNotSent,
              ChatDelivery.sent => <String>[
                if (time != null) time,
                seen ? l10n.chatSeen : l10n.chatSent,
              ].join(' · '),
            };

    final Widget bubble = Container(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.78,
      ),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: mine ? (failed ? t.dangerSoft : t.primary) : t.surface,
        border: mine ? null : Border.all(color: t.hairline),
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(18),
          topRight: const Radius.circular(18),
          bottomLeft: Radius.circular(mine ? 18 : 4),
          bottomRight: Radius.circular(mine ? 4 : 18),
        ),
      ),
      child: Text(
        text,
        style: NxType.body.copyWith(
          color: mine ? (failed ? t.danger : t.onPrimary) : t.ink,
          height: 1.4,
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NxSpace.xxs),
      child: Column(
        crossAxisAlignment:
            mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: <Widget>[
          if (failed)
            InkWell(
              key: ValueKey<String>('order-chat-retry-${message.clientId}'),
              borderRadius: BorderRadius.circular(18),
              onTap: onRetry,
              child: bubble,
            )
          else
            bubble,
          if (status != null)
            Padding(
              padding: const EdgeInsets.only(top: 3, left: 4, right: 4),
              child: Text(
                status,
                style: NxType.caption.copyWith(
                  color: failed ? t.danger : t.inkMuted,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Large quick replies, then a text field for when the rider has stopped.
class _Composer extends StatelessWidget {
  const _Composer({
    required this.field,
    required this.onSend,
    required this.onQuickReply,
  });

  final TextEditingController field;
  final VoidCallback onSend;
  final void Function(String code, String text) onQuickReply;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    final NxTokens t = context.nx;
    final bool hasText = field.text.trim().isNotEmpty;
    // While the keyboard is up the rider has stopped to type, and the
    // replies would only squeeze the thread.
    final bool typing = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Material(
      color: t.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            NxSpace.sm,
            NxSpace.sm,
            NxSpace.sm,
            NxSpace.sm,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (!typing) ...<Widget>[
                Wrap(
                  spacing: NxSpace.xs,
                  runSpacing: NxSpace.xs,
                  children: <Widget>[
                    for (final String code in riderQuickReplies)
                      if (chatQuickReplyText(l10n, code) case final String text)
                        Material(
                          color: t.primarySoft,
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            key: ValueKey<String>('order-chat-qr-$code'),
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => onQuickReply(code, text),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              child: Text(
                                text,
                                style: NxType.bodySmall.copyWith(
                                  color: t.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
                const SizedBox(height: NxSpace.sm),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const ValueKey<String>('order-chat-field'),
                      controller: field,
                      minLines: 1,
                      maxLines: 3,
                      maxLength: 500,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: l10n.chatHint,
                        counterText: '',
                        filled: true,
                        fillColor: t.surfaceMuted,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: NxSpace.md,
                          vertical: NxSpace.sm,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: NxSpace.xs),
                  IconButton.filled(
                    key: const ValueKey<String>('order-chat-send'),
                    tooltip: l10n.chatSend,
                    style: IconButton.styleFrom(
                      backgroundColor: t.primary,
                      foregroundColor: t.onPrimary,
                      minimumSize: const Size.square(48),
                    ),
                    onPressed: hasText ? onSend : null,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Closed extends StatelessWidget {
  const _Closed();

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    final NxTokens t = context.nx;
    return Material(
      color: t.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(NxSpace.md),
          child: Text(
            l10n.chatClosed,
            key: const ValueKey<String>('order-chat-closed'),
            textAlign: TextAlign.center,
            style: NxType.bodySmall.copyWith(color: t.inkMuted),
          ),
        ),
      ),
    );
  }
}
