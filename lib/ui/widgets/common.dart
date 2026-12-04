import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/providers.dart';

const kBrand = Color(0xFF4F46E5);
const kIncome = Color(0xFF059669);
const kExpense = Color(0xFFDC2626);
const kTransfer = Color(0xFF0284C7);
const kDebt = Color(0xFFD97706);

Color kindColor(TxnKind k) => switch (k) {
      TxnKind.INCOME || TxnKind.COLLECT || TxnKind.BORROW => kIncome,
      TxnKind.EXPENSE || TxnKind.LEND || TxnKind.REPAY => kExpense,
      TxnKind.TRANSFER => kTransfer,
    };

IconData kindIcon(TxnKind k) => switch (k) {
      TxnKind.INCOME => Icons.south_west_rounded,
      TxnKind.EXPENSE => Icons.north_east_rounded,
      TxnKind.TRANSFER => Icons.swap_horiz_rounded,
      TxnKind.BORROW => Icons.call_received_rounded,
      TxnKind.LEND => Icons.call_made_rounded,
      TxnKind.REPAY => Icons.keyboard_return_rounded,
      TxnKind.COLLECT => Icons.savings_outlined,
    };

IconData accountIcon(AccountType t) => switch (t) {
      AccountType.CASH => Icons.payments_outlined,
      AccountType.BANK => Icons.account_balance_outlined,
      AccountType.CARD => Icons.credit_card,
      AccountType.MOBILE_WALLET => Icons.phone_android,
      AccountType.SAVINGS => Icons.savings_outlined,
      AccountType.INVESTMENT => Icons.trending_up,
      AccountType.OTHER => Icons.wallet_outlined,
    };

/// Formats money in the signed-in user's base currency.
class Money extends ConsumerWidget {
  final num value;
  final TextStyle? style;
  final bool showSign;
  final bool compact;
  final String? currency;

  const Money(this.value, {super.key, this.style, this.showSign = false, this.compact = false, this.currency});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cur = currency ?? ref.watch(sessionProvider).currency;
    return Text(
      Formatters.money(value, currency: cur, showSign: showSign, compact: compact),
      style: (style ?? const TextStyle()).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
    );
  }
}

String money(WidgetRef ref, num v, {bool showSign = false}) =>
    Formatters.money(v, currency: ref.read(sessionProvider).currency, showSign: showSign);

/// Small cloud badge for rows that have not reached the server yet.
class PendingBadge extends StatelessWidget {
  final bool pending;
  const PendingBadge({super.key, required this.pending});

  @override
  Widget build(BuildContext context) {
    if (!pending) return const SizedBox.shrink();
    return const Tooltip(
      message: 'Saved on this device — waiting to sync',
      child: Padding(
        padding: EdgeInsets.only(left: 6),
        child: Icon(Icons.cloud_upload_outlined, size: 15, color: kDebt),
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const SectionCard({super.key, this.title, this.trailing, required this.child, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Expanded(child: Text(title!, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
                    ?trailing,
                  ],
                ),
              ),
            child,
          ],
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            Text(title, style: Theme.of(context).textTheme.titleMedium, textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(message!, textAlign: TextAlign.center, style: TextStyle(color: Colors.grey.shade600)),
            ],
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    );
  }
}

class AsyncBody<T> extends StatelessWidget {
  final AsyncValue<T> value;
  final Widget Function(T data) builder;

  const AsyncBody({super.key, required this.value, required this.builder});

  @override
  Widget build(BuildContext context) {
    return value.when(
      data: builder,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => EmptyState(icon: Icons.error_outline, title: 'Something went wrong', message: e.toString()),
    );
  }
}

class ProgressBar extends StatelessWidget {
  final double fraction;
  final Color color;
  const ProgressBar({super.key, required this.fraction, required this.color});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: LinearProgressIndicator(
        value: fraction.clamp(0.0, 1.0),
        minHeight: 8,
        color: color,
        backgroundColor: color.withValues(alpha: 0.12),
      ),
    );
  }
}

class ColorPickerRow extends StatelessWidget {
  final String? value;
  final ValueChanged<String> onChanged;
  const ColorPickerRow({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        for (final hex in Formatters.colorSwatches)
          GestureDetector(
            onTap: () => onChanged(hex),
            child: CircleAvatar(
              radius: 16,
              backgroundColor: Formatters.parseColor(hex),
              child: value?.toUpperCase() == hex.toUpperCase()
                  ? const Icon(Icons.check, color: Colors.white, size: 18)
                  : null,
            ),
          ),
      ],
    );
  }
}

void showSnack(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: error ? kExpense : null,
      behavior: SnackBarBehavior.floating,
    ));
}

Future<bool> confirmDialog(BuildContext context, {required String title, required String message, String confirm = 'Delete'}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kExpense),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirm),
        ),
      ],
    ),
  );
  return ok ?? false;
}

/// Opens a scrollable bottom sheet form.
Future<T?> showFormSheet<T>(BuildContext context, Widget child) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: child,
    ),
  );
}

/// Tiny date field that opens a date picker. Value is YYYY-MM-DD.
class DateField extends StatelessWidget {
  final String label;
  final String? value;
  final ValueChanged<String?> onChanged;
  final bool clearable;

  const DateField({super.key, required this.label, required this.value, required this.onChanged, this.clearable = false});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () async {
        final initial = DateTime.tryParse(value ?? '') ?? DateTime.now();
        final picked = await showDatePicker(
          context: context,
          initialDate: initial,
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
        );
        if (picked != null) {
          onChanged(Formatters.dateOnly(picked.toIso8601String()));
        }
      },
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.event_outlined),
          suffixIcon: clearable && value != null
              ? IconButton(icon: const Icon(Icons.clear), onPressed: () => onChanged(null))
              : null,
        ),
        child: Text(value == null ? 'Not set' : Formatters.friendlyDate(value)),
      ),
    );
  }
}

double? parseAmount(String raw) {
  final v = double.tryParse(raw.replaceAll(',', '').trim());
  if (v == null || v.isNaN || v.isInfinite) return null;
  return v;
}

