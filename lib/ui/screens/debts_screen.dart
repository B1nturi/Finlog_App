import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import 'manage_screens.dart';
import 'transaction_form.dart';
import 'transactions_screen.dart';

class DebtsScreen extends ConsumerWidget {
  const DebtsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contacts = ref.watch(contactsProvider(false));
    return AsyncBody(
      value: contacts,
      builder: (list) {
        final receivable = list.fold<double>(0, (s, c) => s + c.debt.outstandingLent);
        final payable = list.fold<double>(0, (s, c) => s + c.debt.outstandingBorrowed);
        final withDebt = list.where((c) => c.debt.transactionCount > 0).toList()
          ..sort((a, b) => b.debt.net.abs().compareTo(a.debt.net.abs()));
        final others = list.where((c) => c.debt.transactionCount == 0).toList();

        return RefreshIndicator(
          onRefresh: () => ref.read(syncControllerProvider.notifier).syncNow(),
          child: ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 96),
            children: [
              SectionCard(
                child: Row(
                  children: [
                    Expanded(child: _Total(label: 'Owed to you', value: receivable, color: kIncome)),
                    Expanded(child: _Total(label: 'You owe', value: payable, color: kExpense)),
                    Expanded(child: _Total(label: 'Net', value: receivable - payable, color: kBrand)),
                  ],
                ),
              ),
              if (list.isEmpty)
                EmptyState(
                  icon: Icons.people_outline,
                  title: 'No contacts yet',
                  message: 'Add people, banks or businesses you lend to or borrow from.',
                  action: FilledButton.icon(
                    onPressed: () => showFormSheet(context, const ContactForm()),
                    icon: const Icon(Icons.person_add_alt),
                    label: const Text('Add contact'),
                  ),
                ),
              if (withDebt.isNotEmpty)
                SectionCard(
                  title: 'Balances',
                  padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                  child: Column(children: [for (final c in withDebt) _ContactDebtTile(contact: c)]),
                ),
              if (others.isNotEmpty)
                SectionCard(
                  title: 'Settled / no activity',
                  padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                  child: Column(children: [for (final c in others) _ContactDebtTile(contact: c)]),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _Total extends StatelessWidget {
  final String label;
  final double value;
  final Color color;
  const _Total({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
          Money(value, compact: true, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 17)),
        ],
      );
}

class _ContactDebtTile extends ConsumerWidget {
  final ContactModel contact;
  const _ContactDebtTile({required this.contact});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = contact.debt;
    final color = d.status == 'they_owe' ? kIncome : (d.status == 'you_owe' ? kExpense : Colors.grey);
    final label = d.status == 'they_owe' ? 'owes you' : (d.status == 'you_owe' ? 'you owe' : 'settled');
    return ListTile(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ContactDebtScreen(contactId: contact.id))),
      leading: CircleAvatar(child: Text(contact.name.isEmpty ? '?' : contact.name[0].toUpperCase())),
      title: Row(children: [Flexible(child: Text(contact.name)), PendingBadge(pending: contact.isPendingSync)]),
      subtitle: Text(label),
      trailing: Money(d.net.abs(), style: TextStyle(color: color, fontWeight: FontWeight.w600)),
    );
  }
}

/// One contact: summary, open loans (with "settle" action) and history.
class ContactDebtScreen extends ConsumerWidget {
  final int contactId;
  const ContactDebtScreen({super.key, required this.contactId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contacts = ref.watch(contactsProvider(true)).value ?? const <ContactModel>[];
    final contact = contacts.where((c) => c.id == contactId).firstOrNull;
    final loans = ref.watch(loansProvider(contactId));
    final TxnFilter filter = (scope: 'debt', kind: null, accountId: null, contactId: contactId, search: '');
    final history = ref.watch(transactionsProvider(filter));

    if (contact == null) {
      return Scaffold(appBar: AppBar(), body: const EmptyState(icon: Icons.person_off_outlined, title: 'Contact not found'));
    }
    final d = contact.debt;
    return Scaffold(
      appBar: AppBar(
        title: Text(contact.name),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => showFormSheet(context, ContactForm(existing: contact)),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showFormSheet(context, TransactionForm(debtMode: true, presetContactId: contactId)),
        icon: const Icon(Icons.add),
        label: const Text('Record'),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 96),
        children: [
          SectionCard(
            child: Column(
              children: [
                Row(children: [
                  Expanded(child: _Total(label: 'Lent', value: d.totalLent, color: kExpense)),
                  Expanded(child: _Total(label: 'Collected', value: d.totalCollected, color: kIncome)),
                  Expanded(child: _Total(label: 'Owes you', value: d.outstandingLent, color: kIncome)),
                ]),
                const Divider(height: 24),
                Row(children: [
                  Expanded(child: _Total(label: 'Borrowed', value: d.totalBorrowed, color: kIncome)),
                  Expanded(child: _Total(label: 'Repaid', value: d.totalRepaid, color: kExpense)),
                  Expanded(child: _Total(label: 'You owe', value: d.outstandingBorrowed, color: kExpense)),
                ]),
              ],
            ),
          ),
          SectionCard(
            title: 'Loans',
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
            child: AsyncBody(
              value: loans,
              builder: (list) => list.isEmpty
                  ? const Padding(padding: EdgeInsets.all(12), child: Text('No borrow/lend records.'))
                  : Column(
                      children: [
                        for (final l in list)
                          ListTile(
                            leading: Icon(
                              l.isSettled ? Icons.check_circle : (l.isOverdue ? Icons.error_outline : Icons.schedule),
                              color: l.isSettled ? kIncome : (l.isOverdue ? kExpense : kDebt),
                            ),
                            title: Text('${l.kind == TxnKind.LEND ? 'Lent' : 'Borrowed'} ${money(ref, l.amount)}'),
                            subtitle: Text([
                              Formatters.friendlyDate(l.txnDate),
                              if (l.dueDate != null) 'due ${Formatters.friendlyDate(l.dueDate)}',
                              l.isSettled ? 'settled' : '${money(ref, l.outstanding)} left',
                            ].join(' · ')),
                            trailing: l.isSettled
                                ? null
                                : TextButton(
                                    onPressed: () => showFormSheet(context, TransactionForm(settleLoan: l)),
                                    child: Text(l.kind == TxnKind.LEND ? 'Collect' : 'Repay'),
                                  ),
                          ),
                      ],
                    ),
            ),
          ),
          SectionCard(
            title: 'History',
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
            child: AsyncBody(
              value: history,
              builder: (list) => list.isEmpty
                  ? const Padding(padding: EdgeInsets.all(12), child: Text('No activity yet.'))
                  : Column(children: [for (final t in list) TransactionTile(txn: t)]),
            ),
          ),
        ],
      ),
    );
  }
}

