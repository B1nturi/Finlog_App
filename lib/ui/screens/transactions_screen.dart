import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import 'transaction_form.dart';

class TransactionTile extends ConsumerWidget {
  final TransactionModel txn;
  const TransactionTile({super.key, required this.txn});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final color = kindColor(txn.kind);
    final sign = txn.kind == TxnKind.TRANSFER
        ? ''
        : (txn.kind.isInflow ? '+' : '-');
    final subtitleParts = <String>[
      Formatters.friendlyDate(txn.txnDate),
      if (txn.kind != TxnKind.TRANSFER && txn.accountName != null)
        txn.accountName!,
      if (txn.notes != null && txn.notes!.isNotEmpty) txn.notes!,
      if (txn.settlementAllocations.isNotEmpty)
        'Allocated ${txn.settlementAllocations.map((a) => Formatters.money(a.amount, currency: ref.watch(sessionProvider).currency)).join(' + ')} across loans',
    ];
    return ListTile(
      onTap: () => showFormSheet(context, TransactionForm(existing: txn)),
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: 0.12),
        child: Icon(kindIcon(txn.kind), color: color, size: 20),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              txn.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          PendingBadge(pending: txn.isPendingSync),
        ],
      ),
      subtitle: Text(
        subtitleParts.join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            '$sign${Formatters.money(txn.amount, currency: ref.watch(sessionProvider).currency)}',
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (txn.feeAmount > 0)
            Text(
              '+${Formatters.money(txn.feeAmount, currency: ref.watch(sessionProvider).currency)} fee',
              style: TextStyle(
                fontSize: 11,
                color: Colors.grey.shade600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
        ],
      ),
    );
  }
}

class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  String _search = '';
  TxnKind? _kind;
  int? _accountId;
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final TxnFilter filter = (
      scope: 'all',
      kind: _kind,
      accountId: _accountId,
      contactId: null,
      search: _search,
    );
    final txns = ref.watch(transactionsProvider(filter));
    final accounts =
        ref.watch(accountsProvider(true)).value ?? const <AccountModel>[];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Search notes, category, contact…',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _search.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () => setState(() {
                        _searchCtrl.clear();
                        _search = '';
                      }),
                    ),
            ),
            onChanged: (v) => setState(() => _search = v),
          ),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: ChoiceChip(
                  label: const Text('All'),
                  selected: _kind == null,
                  onSelected: (_) => setState(() => _kind = null),
                ),
              ),
              for (final k in TxnKind.values)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ChoiceChip(
                    label: Text(k.label),
                    selected: _kind == k,
                    onSelected: (sel) => setState(() => _kind = sel ? k : null),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: PopupMenuButton<int?>(
                  initialValue: _accountId,
                  onSelected: (v) =>
                      setState(() => _accountId = v == -999999 ? null : v),
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: -999999,
                      child: Text('All accounts'),
                    ),
                    for (final a in accounts)
                      PopupMenuItem(value: a.id, child: Text(a.name)),
                  ],
                  child: Chip(
                    avatar: const Icon(
                      Icons.account_balance_wallet_outlined,
                      size: 16,
                    ),
                    label: Text(
                      _accountId == null
                          ? 'Account'
                          : accounts
                                    .where((a) => a.id == _accountId)
                                    .map((a) => a.name)
                                    .firstOrNull ??
                                'Account',
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: AsyncBody(
            value: txns,
            builder: (list) {
              if (list.isEmpty) {
                return const EmptyState(
                  icon: Icons.receipt_long_outlined,
                  title: 'No transactions',
                  message: 'Tap “Add” to record income, expenses or transfers.',
                );
              }
              final income = list
                  .where((t) => t.kind == TxnKind.INCOME)
                  .fold<double>(0, (s, t) => s + t.amount);
              final expense = list
                  .where((t) => t.kind == TxnKind.EXPENSE)
                  .fold<double>(0, (s, t) => s + t.amount);
              // Group by date
              final groups = <String, List<TransactionModel>>{};
              for (final t in list) {
                (groups[t.txnDate] ??= []).add(t);
              }
              return RefreshIndicator(
                onRefresh: () =>
                    ref.read(syncControllerProvider.notifier).syncNow(),
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 96),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Row(
                        children: [
                          Text(
                            '${list.length} entries',
                            style: TextStyle(color: Colors.grey.shade600),
                          ),
                          const Spacer(),
                          Money(
                            income,
                            showSign: true,
                            style: const TextStyle(
                              color: kIncome,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Money(
                            -expense,
                            style: const TextStyle(
                              color: kExpense,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    for (final entry in groups.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Text(
                          Formatters.friendlyDate(entry.key),
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(color: Colors.grey.shade700),
                        ),
                      ),
                      Card(
                        margin: const EdgeInsets.symmetric(horizontal: 12),
                        child: Column(
                          children: [
                            for (final t in entry.value)
                              TransactionTile(txn: t),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
