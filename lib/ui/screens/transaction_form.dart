import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';

class _LoanAllocationDraft {
  int? loanId;
  final TextEditingController amount = TextEditingController();

  _LoanAllocationDraft({this.loanId, String amountText = ''}) {
    amount.text = amountText;
  }

  void dispose() => amount.dispose();
}

/// Create / edit any ledger entry (standard or debt). Saves to SQLite first,
/// then queues the change for sync.
class TransactionForm extends ConsumerStatefulWidget {
  final TransactionModel? existing;
  final bool debtMode;
  final TxnKind? initialKind;
  final int? presetContactId;
  final LoanModel? settleLoan;

  const TransactionForm({
    super.key,
    this.existing,
    this.debtMode = false,
    this.initialKind,
    this.presetContactId,
    this.settleLoan,
  });

  @override
  ConsumerState<TransactionForm> createState() => _TransactionFormState();
}

class _TransactionFormState extends ConsumerState<TransactionForm> {
  late TxnKind _kind;
  final _amount = TextEditingController();
  final _feeAmount = TextEditingController();
  final _notes = TextEditingController();
  late String _date;
  String? _dueDate;
  int? _accountId;
  int? _toAccountId;
  int? _categoryId;
  int? _contactId;
  int? _loanId;
  bool _splitSettlement = false;
  final List<_LoanAllocationDraft> _loanAllocations = [];
  final Set<int> _tagIds = {};
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    final loan = widget.settleLoan;
    if (e != null) {
      _kind = e.kind;
      _amount.text = _fmt(e.amount);
      _feeAmount.text = e.feeAmount > 0 ? _fmt(e.feeAmount) : '';
      _notes.text = e.notes ?? '';
      _date = e.txnDate;
      _dueDate = e.dueDate;
      _accountId = e.accountId;
      _toAccountId = e.toAccountId;
      _categoryId = e.categoryId;
      _contactId = e.contactId;
      _loanId = e.loanId;
      _splitSettlement = e.settlementAllocations.isNotEmpty;
      _loanAllocations.addAll(
        e.settlementAllocations.map(
          (allocation) => _LoanAllocationDraft(
            loanId: allocation.loanId,
            amountText: _fmt(allocation.amount),
          ),
        ),
      );
      _tagIds.addAll(e.tags.map((t) => t.id));
    } else if (loan != null) {
      _kind = loan.kind == TxnKind.LEND ? TxnKind.COLLECT : TxnKind.REPAY;
      _amount.text = _fmt(loan.outstanding);
      _date = Formatters.todayIso();
      _accountId = loan.accountId;
      _contactId = loan.contactId;
      _loanId = loan.id;
    } else {
      _kind = widget.initialKind ?? (widget.debtMode ? TxnKind.LEND : TxnKind.EXPENSE);
      _date = Formatters.todayIso();
      _contactId = widget.presetContactId;
    }
  }

  String _fmt(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  void dispose() {
    _amount.dispose();
    _feeAmount.dispose();
    _notes.dispose();
    for (final allocation in _loanAllocations) {
      allocation.dispose();
    }
    super.dispose();
  }

  void _resetLoanAllocations() {
    for (final allocation in _loanAllocations) {
      allocation.dispose();
    }
    _loanAllocations
      ..clear()
      ..addAll([_LoanAllocationDraft(), _LoanAllocationDraft()]);
  }

  Future<void> _save() async {
    final amount = parseAmount(_amount.text);
    final fee = _feeAmount.text.trim().isEmpty ? 0.0 : parseAmount(_feeAmount.text);
    String? err;
    if (amount == null || amount <= 0) {
      err = 'Enter an amount greater than 0';
    } else if (fee == null || fee < 0) {
      err = 'Fee must be 0 or greater';
    } else if (_accountId == null) {
      err = 'Choose an account';
    } else if (_kind == TxnKind.TRANSFER && (_toAccountId == null || _toAccountId == _accountId)) {
      err = 'Choose a different destination account';
    } else if (_kind.isDebt && _contactId == null) {
      err = 'Choose who this is with';
    } else if (_dueDate != null && _dueDate!.compareTo(_date) < 0) {
      err = 'Due date cannot be before the transaction date';
    }
    final loanAllocations = <LoanAllocationModel>[];
    final neededLoanKind = _kind == TxnKind.REPAY
        ? TxnKind.BORROW
        : (_kind == TxnKind.COLLECT ? TxnKind.LEND : null);
    if (err == null && _splitSettlement) {
      if (neededLoanKind == null) {
        err = 'Only repayments and collections can be split across loans';
      } else if (_loanAllocations.length < 2) {
        err = 'Choose at least two loans';
      } else {
        final selectedLoanIds = <int>{};
        var allocatedTotal = 0.0;
        for (final allocation in _loanAllocations) {
          final value = parseAmount(allocation.amount.text);
          if (allocation.loanId == null || value == null || value <= 0) {
            err = 'Choose a loan and enter a positive amount for each allocation';
            break;
          }
          if (!selectedLoanIds.add(allocation.loanId!)) {
            err = 'Choose each loan only once';
            break;
          }
          allocatedTotal += value;
          loanAllocations.add(LoanAllocationModel(loanId: allocation.loanId!, amount: value));
        }
        if (err == null && (allocatedTotal - amount!).abs() > 0.0001) {
          err = 'Loan allocations must add up to the payment amount';
        }
        if (err == null) {
          try {
            final availableLoans = await ref.read(databaseProvider).listLoans(contactId: _contactId);
            for (final allocation in loanAllocations) {
              final loan = availableLoans.where((item) => item.id == allocation.loanId).firstOrNull;
              if (loan == null || loan.kind != neededLoanKind) {
                err = 'A selected loan is no longer available for this payment';
                break;
              }
              final previouslyAllocated = widget.existing?.settlementAllocations
                      .where((item) => item.loanId == allocation.loanId)
                      .fold<double>(0, (total, item) => total + item.amount) ??
                  0.0;
              if (allocation.amount > loan.outstanding + previouslyAllocated + 0.0001) {
                err = 'An allocation is greater than the remaining balance on its loan';
                break;
              }
            }
          } catch (e) {
            setState(() => _error = e.toString());
            return;
          }
        }
      }
    }
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(databaseProvider).saveTransaction(
            id: widget.existing?.id,
            kind: _kind,
            amount: amount!,
            feeAmount: fee ?? 0,
            txnDate: _date,
            accountId: _accountId!,
            toAccountId: _toAccountId,
            categoryId: _categoryId,
            contactId: _contactId,
            notes: _notes.text,
            dueDate: _dueDate,
            loanId: _splitSettlement ? null : _loanId,
            loanAllocations: loanAllocations,
            tagIds: _tagIds.toList(),
          );
      await ref.read(syncControllerProvider.notifier).afterLocalWrite();
      if (mounted) {
        Navigator.pop(context, true);
        showSnack(context, widget.existing == null ? 'Saved' : 'Updated');
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final e = widget.existing;
    if (e == null) return;
    final ok = await confirmDialog(context, title: 'Delete transaction?', message: 'This cannot be undone.');
    if (!ok) return;
    await ref.read(databaseProvider).deleteTransaction(e.id);
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider(false)).value ?? const <AccountModel>[];
    final categories = ref.watch(categoriesProvider(false)).value ?? const <CategoryModel>[];
    final contacts = ref.watch(contactsProvider(false)).value ?? const <ContactModel>[];
    final tags = ref.watch(tagsProvider).value ?? const <TagModel>[];
    final loans = _contactId == null
        ? const <LoanModel>[]
        : (ref.watch(loansProvider(_contactId)).value ?? const <LoanModel>[]);

    final kinds = widget.debtMode || (widget.existing?.kind.isDebt ?? false) || widget.settleLoan != null
        ? const [TxnKind.LEND, TxnKind.BORROW, TxnKind.COLLECT, TxnKind.REPAY]
        : const [TxnKind.EXPENSE, TxnKind.INCOME, TxnKind.TRANSFER];

    final wantedCat = _kind == TxnKind.INCOME
        ? CategoryKind.INCOME
        : _kind == TxnKind.EXPENSE
            ? CategoryKind.EXPENSE
            : null;
    final catOptions = wantedCat == null ? <CategoryModel>[] : categories.where((c) => c.kind == wantedCat && !c.isGroup).toList();
    final neededLoanKind = _kind == TxnKind.REPAY ? TxnKind.BORROW : (_kind == TxnKind.COLLECT ? TxnKind.LEND : null);
    final allocatedLoanIds = {
      ..._loanAllocations.map((allocation) => allocation.loanId).whereType<int>(),
      ...?widget.existing?.settlementAllocations.map((allocation) => allocation.loanId),
    };
    final loanOptions = neededLoanKind == null
        ? <LoanModel>[]
        : loans.where((l) => l.kind == neededLoanKind && (!l.isSettled || l.id == _loanId || allocatedLoanIds.contains(l.id))).toList();
    final allocatedTotal = _loanAllocations.fold<double>(
      0,
      (total, allocation) => total + (parseAmount(allocation.amount.text) ?? 0),
    );

    // Keep selections valid when switching kind.
    if (_categoryId != null && !catOptions.any((c) => c.id == _categoryId)) _categoryId = null;
    if (_loanId != null && !loanOptions.any((l) => l.id == _loanId)) _loanId = null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(widget.existing == null ? 'New entry' : 'Edit entry',
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              ),
              if (widget.existing != null)
                IconButton(onPressed: _delete, icon: const Icon(Icons.delete_outline, color: kExpense)),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedButton<TxnKind>(
            segments: [
              for (final k in kinds) ButtonSegment(value: k, label: Text(k.label), icon: Icon(kindIcon(k), size: 16)),
            ],
            selected: {_kind},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() {
              if (_kind == s.first) return;
              _kind = s.first;
              _loanId = null;
              _splitSettlement = false;
              _resetLoanAllocations();
            }),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _amount,
            autofocus: widget.existing == null && widget.settleLoan == null,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              labelText: 'Amount',
              prefixText: '${Formatters.currencySymbol(ref.watch(sessionProvider).currency)} ',
            ),
            onChanged: (_) {
              if (_splitSettlement) setState(() {});
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _feeAmount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Fee / Charge (optional)',
              hintText: 'bKash/Nagad cash-out or bank fee',
              prefixText: '${Formatters.currencySymbol(ref.watch(sessionProvider).currency)} ',
            ),
          ),
          const SizedBox(height: 12),
          DateField(label: 'Date', value: _date, onChanged: (v) => setState(() => _date = v ?? _date)),
          const SizedBox(height: 12),
          if (accounts.isEmpty)
            const Text('Create an account first (More › Accounts).', style: TextStyle(color: kExpense))
          else
            DropdownButtonFormField<int>(
              initialValue: accounts.any((a) => a.id == _accountId) ? _accountId : null,
              decoration: InputDecoration(
                labelText: _kind == TxnKind.TRANSFER ? 'From account' : 'Account',
                prefixIcon: const Icon(Icons.account_balance_wallet_outlined),
              ),
              items: [
                for (final a in accounts) DropdownMenuItem(value: a.id, child: Text(a.name)),
              ],
              onChanged: (v) => setState(() => _accountId = v),
            ),
          if (_kind == TxnKind.TRANSFER) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: accounts.any((a) => a.id == _toAccountId) ? _toAccountId : null,
              decoration: const InputDecoration(labelText: 'To account', prefixIcon: Icon(Icons.arrow_forward)),
              items: [
                for (final a in accounts.where((a) => a.id != _accountId)) DropdownMenuItem(value: a.id, child: Text(a.name)),
              ],
              onChanged: (v) => setState(() => _toAccountId = v),
            ),
          ],
          if (wantedCat != null) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<int?>(
              key: ValueKey('cat-$_kind'),
              initialValue: _categoryId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Category (optional)', prefixIcon: Icon(Icons.category_outlined)),
              items: [
                const DropdownMenuItem<int?>(value: null, child: Text('— None —')),
                for (final c in catOptions) DropdownMenuItem<int?>(value: c.id, child: Text(c.path, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _categoryId = v),
            ),
          ],
          if (_kind.isDebt) ...[
            const SizedBox(height: 12),
            if (contacts.isEmpty)
              const Text('Add a contact first (More › Contacts).', style: TextStyle(color: kExpense))
            else
              DropdownButtonFormField<int>(
                initialValue: contacts.any((c) => c.id == _contactId) ? _contactId : null,
                decoration: const InputDecoration(labelText: 'Contact', prefixIcon: Icon(Icons.person_outline)),
                items: [for (final c in contacts) DropdownMenuItem(value: c.id, child: Text(c.name))],
                onChanged: (v) => setState(() {
                  _contactId = v;
                  _loanId = null;
                  _splitSettlement = false;
                  _resetLoanAllocations();
                }),
              ),
          ],
          if (_kind == TxnKind.BORROW || _kind == TxnKind.LEND) ...[
            const SizedBox(height: 12),
            DateField(label: 'Due date (optional)', value: _dueDate, clearable: true, onChanged: (v) => setState(() => _dueDate = v)),
          ],
          if (neededLoanKind != null && loanOptions.isNotEmpty) ...[
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('One loan')),
                ButtonSegment(value: true, label: Text('Split across loans')),
              ],
              selected: {_splitSettlement},
              showSelectedIcon: false,
              onSelectionChanged: (selection) => setState(() {
                _splitSettlement = selection.first;
                if (_splitSettlement) {
                  _loanId = null;
                  if (_loanAllocations.length < 2) _resetLoanAllocations();
                }
              }),
            ),
            const SizedBox(height: 10),
            if (!_splitSettlement)
              DropdownButtonFormField<int?>(
                key: ValueKey('loan-$_kind-$_contactId'),
                initialValue: _loanId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Settles which ${neededLoanKind == TxnKind.BORROW ? 'loan you took' : 'loan you gave'}? (optional)',
                  prefixIcon: const Icon(Icons.link),
                ),
                items: [
                  const DropdownMenuItem<int?>(value: null, child: Text('— General payment —')),
                  for (final l in loanOptions)
                    DropdownMenuItem<int?>(
                      value: l.id,
                      child: Text('${Formatters.friendlyDate(l.txnDate)} · ${money(ref, l.outstanding)} outstanding',
                          overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => _loanId = v),
              )
            else ...[
              const Text(
                'Allocate this single account payment across multiple loans. Allocations must equal the payment amount.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              Text(
                'Allocated ${Formatters.money(allocatedTotal, currency: ref.watch(sessionProvider).currency)} of ${Formatters.money(parseAmount(_amount.text) ?? 0, currency: ref.watch(sessionProvider).currency)}',
                style: TextStyle(
                  fontSize: 12,
                  color: (allocatedTotal - (parseAmount(_amount.text) ?? 0)).abs() <= 0.0001 ? kIncome : kDebt,
                ),
              ),
              const SizedBox(height: 8),
              for (final entry in _loanAllocations.asMap().entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<int?>(
                          key: ValueKey('allocation-${entry.key}-$_kind-$_contactId'),
                          initialValue: entry.value.loanId,
                          isExpanded: true,
                          decoration: InputDecoration(labelText: 'Loan ${entry.key + 1}'),
                          items: [
                            const DropdownMenuItem<int?>(value: null, child: Text('Choose loan')),
                            for (final loan in loanOptions.where((loan) =>
                                loan.id == entry.value.loanId ||
                                !_loanAllocations.any((other) =>
                                    !identical(other, entry.value) && other.loanId == loan.id)))
                              DropdownMenuItem<int?>(
                                value: loan.id,
                                child: Text(
                                  '${Formatters.friendlyDate(loan.txnDate)} · ${money(ref, loan.outstanding)} left',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          onChanged: (value) => setState(() => entry.value.loanId = value),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: entry.value.amount,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          decoration: const InputDecoration(labelText: 'Amount'),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      if (_loanAllocations.length > 2)
                        IconButton(
                          tooltip: 'Remove loan',
                          onPressed: () => setState(() {
                            _loanAllocations.removeAt(entry.key).dispose();
                          }),
                          icon: const Icon(Icons.remove_circle_outline),
                        ),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _loanAllocations.length >= 20
                      ? null
                      : () => setState(() => _loanAllocations.add(_LoanAllocationDraft())),
                  icon: const Icon(Icons.add),
                  label: const Text('Add another loan'),
                ),
              ),
            ],
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _notes,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Notes (optional)', prefixIcon: Icon(Icons.notes)),
          ),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final t in tags)
                  FilterChip(
                    label: Text('#${t.name}'),
                    selected: _tagIds.contains(t.id),
                    onSelected: (sel) => setState(() => sel ? _tagIds.add(t.id) : _tagIds.remove(t.id)),
                  ),
              ],
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: kExpense)),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            icon: const Icon(Icons.check),
            label: Text(_saving ? 'Saving…' : 'Save'),
          ),
          const SizedBox(height: 6),
          Text(
            'Saved on this device instantly and synced when the server is reachable.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }
}

