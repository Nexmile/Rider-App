import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/design/design.dart';
import '../../generated/l10n/app_localizations.dart';
import '../auth/data/account_closure.dart';
import '../auth/data/auth_failure.dart';
import '../auth/state/auth_controller.dart';
import '../rider/presentation/orders/order_formatting.dart' show formatAmount;

/// Asks the server whether the account may close before offering the button,
/// then asks the rider. True only when they confirmed.
///
/// A reason it cannot close yet (an order in hand, money still to be paid
/// out) is shown first, in the server's own words: only the server knows
/// the amount. Wallet money that would be lost is confirmed here, on the
/// screen that asks.
Future<bool> confirmAccountClosure(BuildContext context) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (_) => const _ClosureSheet(),
    ) ??
    false;

class _ClosureSheet extends StatefulWidget {
  const _ClosureSheet();

  @override
  State<_ClosureSheet> createState() => _ClosureSheetState();
}

class _ClosureSheetState extends State<_ClosureSheet> {
  late Future<ClosureCheck> _check =
      context.read<AuthController>().checkClosure();

  /// Ticked to accept losing the wallet balance.
  bool _accepted = false;

  void _retry() =>
      setState(() => _check = context.read<AuthController>().checkClosure());

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = AppLocalizations.of(context);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(NxSpace.xl, 0, NxSpace.xl, NxSpace.xl),
      child: FutureBuilder<ClosureCheck>(
        future: _check,
        builder: (BuildContext context, AsyncSnapshot<ClosureCheck> snap) {
          final ClosureCheck? check = snap.data;
          if (check == null) return _checking(context, l10n);
          final AccountClosure? closure = check.closure;
          if (closure == null) {
            return _failed(context, l10n, check.failure ?? AuthFailure.unknown);
          }
          return closure.canClose
              ? _confirm(context, l10n, closure)
              : _blocked(context, l10n, closure);
        },
      ),
    );
  }

  Widget _title(BuildContext context, String text) => Text(
    text,
    style: NxType.title.copyWith(
      color: context.nx.ink,
      fontWeight: FontWeight.w800,
    ),
  );

  Widget _checking(BuildContext context, AppLocalizations l10n) {
    final NxTokens t = context.nx;
    return Column(
      key: const ValueKey<String>('closure-checking'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _title(context, l10n.deleteAccountTitle),
        const SizedBox(height: NxSpace.xl),
        Center(child: CircularProgressIndicator(color: t.primary)),
        const SizedBox(height: NxSpace.sm),
        Text(
          l10n.deleteAccountChecking,
          textAlign: TextAlign.center,
          style: NxType.bodySmall.copyWith(color: t.inkMuted),
        ),
        const SizedBox(height: NxSpace.sm),
      ],
    );
  }

  Widget _failed(
    BuildContext context,
    AppLocalizations l10n,
    AuthFailure failure,
  ) {
    final NxTokens t = context.nx;
    return Column(
      key: const ValueKey<String>('closure-failed'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _title(context, l10n.deleteAccountTitle),
        const SizedBox(height: NxSpace.sm),
        Text(failure.message(l10n), style: NxType.body.copyWith(color: t.ink)),
        const SizedBox(height: NxSpace.lg),
        NxPrimaryButton(label: l10n.retry, onPressed: _retry),
        const SizedBox(height: NxSpace.xs),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancelLabel),
        ),
      ],
    );
  }

  /// Not yet: each reason, in the server's words. Never permanent.
  Widget _blocked(
    BuildContext context,
    AppLocalizations l10n,
    AccountClosure closure,
  ) {
    final NxTokens t = context.nx;
    return Column(
      key: const ValueKey<String>('closure-blocked'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _title(context, l10n.deleteAccountBlockedTitle),
        const SizedBox(height: NxSpace.xs),
        Text(
          l10n.deleteAccountBlockedBody,
          style: NxType.bodySmall.copyWith(color: t.inkMuted),
        ),
        const SizedBox(height: NxSpace.md),
        for (final ClosureBlocker blocker in closure.blockers)
          Container(
            key: ValueKey<String>('closure-blocker-${blocker.code}'),
            margin: const EdgeInsets.only(bottom: NxSpace.xs),
            padding: const EdgeInsets.all(NxSpace.sm),
            decoration: BoxDecoration(
              color: t.actionSoft,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.info_outline_rounded, size: 20, color: t.actionText),
                const SizedBox(width: NxSpace.xs),
                Expanded(
                  child: Text(
                    blocker.message,
                    style: NxType.body.copyWith(color: t.ink, height: 1.45),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: NxSpace.md),
        NxPrimaryButton(
          label: l10n.closeLabel,
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }

  Widget _confirm(
    BuildContext context,
    AppLocalizations l10n,
    AccountClosure closure,
  ) {
    final NxTokens t = context.nx;
    final double lost = closure.forfeitedWalletBalance;
    final bool losesMoney = lost > 0;
    final String amount = formatAmount(l10n, lost);

    return Column(
      key: const ValueKey<String>('closure-confirm'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _title(context, l10n.deleteAccountTitle),
        const SizedBox(height: NxSpace.xs),
        Text(
          l10n.deleteAccountPermanent,
          style: NxType.body.copyWith(color: t.ink, height: 1.45),
        ),
        if (losesMoney) ...<Widget>[
          const SizedBox(height: NxSpace.md),
          // A Material, not a coloured box, so the tick box keeps its tap
          // highlight.
          Material(
            key: const ValueKey<String>('closure-forfeit'),
            color: t.dangerSoft,
            borderRadius: BorderRadius.circular(14),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    l10n.deleteAccountForfeit(amount),
                    style: NxType.bodySmall.copyWith(
                      color: t.danger,
                      fontWeight: FontWeight.w700,
                      height: 1.4,
                    ),
                  ),
                  CheckboxListTile(
                    key: const ValueKey<String>('closure-accept'),
                    value: _accepted,
                    onChanged:
                        (bool? value) =>
                            setState(() => _accepted = value ?? false),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: t.danger,
                    title: Text(
                      l10n.deleteAccountForfeitConfirm(amount),
                      style: NxType.bodySmall.copyWith(color: t.ink),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        if (closure.retained.isNotEmpty) ...<Widget>[
          const SizedBox(height: NxSpace.md),
          Text(
            l10n.deleteAccountKept,
            style: NxType.titleSmall.copyWith(
              color: t.ink,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: NxSpace.xxs),
          for (final String line in closure.retained)
            Padding(
              padding: const EdgeInsets.only(bottom: NxSpace.xxs),
              child: Text(
                '•  $line',
                style: NxType.bodySmall.copyWith(
                  color: t.inkMuted,
                  height: 1.4,
                ),
              ),
            ),
        ],
        const SizedBox(height: NxSpace.lg),
        FilledButton(
          key: const ValueKey<String>('closure-delete'),
          style: FilledButton.styleFrom(
            backgroundColor: t.danger,
            foregroundColor: t.onPrimary,
            minimumSize: const Size.fromHeight(52),
          ),
          onPressed:
              !losesMoney || _accepted
                  ? () => Navigator.of(context).pop(true)
                  : null,
          child: Text(l10n.deleteAccount),
        ),
        const SizedBox(height: NxSpace.xs),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancelLabel),
        ),
      ],
    );
  }
}
