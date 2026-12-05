import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';

class PlanningScreen extends StatelessWidget {
  const PlanningScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const DefaultTabController(
      length: 3,
      child: Column(
        children: [
          TabBar(tabs: [Tab(text: 'Budgets'), Tab(text: 'Goals'), Tab(text: 'DPS & FDR')]),
          Expanded(child: TabBarView(children: [_BudgetsTab(), _GoalsTab(), _DepositsTab()])),
        ],
      ),
    );
  }
}

// ── Budgets ──────────────────────────────────────────────────────────────────

class _BudgetsTab extends ConsumerWidget {
  const _BudgetsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final budgets = ref.watch(budgetsProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        heroTag: 'budget-fab',
        onPressed: () => showFormSheet(context, const BudgetForm()),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody(
        value: budgets,
        builder: (list) {
          if (list.isEmpty) {
            return const EmptyState(
              icon: Icons.pie_chart_outline,
              title: 'No budgets',
              message: 'Set a monthly limit on an expense category to track spending.',
            );
          }
          final active = list.where((b) => b.isActive);
          final totalLimit = active.fold<double>(0, (s, b) => s + b.limit);
          final totalSpent = active.fold<double>(0, (s, b) => s + b.spent);
          return ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 96),
            children: [
              SectionCard(
                title: Formatters.monthLabel(Formatters.currentMonthIso()),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Money(totalSpent, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                      Text('  of ${money(ref, totalLimit)}', style: TextStyle(color: Colors.grey.shade600)),
                    ]),
                    const SizedBox(height: 8),
                    ProgressBar(
                      fraction: totalLimit > 0 ? totalSpent / totalLimit : 0,
                      color: totalSpent > totalLimit ? kExpense : kBrand,
                    ),
                  ],
                ),
              ),
              for (final b in list) _BudgetCard(budget: b),
            ],
          );
        },
      ),
    );
  }
}

class _BudgetCard extends ConsumerWidget {
  final BudgetModel budget;
  const _BudgetCard({required this.budget});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final b = budget;
    final color = b.status == 'exceeded' ? kExpense : (b.status == 'warning' ? kDebt : kIncome);
    return Opacity(
      opacity: b.isActive ? 1 : 0.5,
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => showFormSheet(context, BudgetForm(existing: b)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                    child: Row(children: [
                      Flexible(child: Text(b.categoryPath, style: const TextStyle(fontWeight: FontWeight.w600))),
                      PendingBadge(pending: b.isPendingSync),
                    ]),
                  ),
                  Text('${b.percentage}%', style: TextStyle(color: color, fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 8),
                ProgressBar(fraction: b.percentage / 100, color: color),
                const SizedBox(height: 8),
                Row(children: [
                  Text('${money(ref, b.spent)} spent', style: const TextStyle(fontSize: 13)),
                  const Spacer(),
                  Text(
                    b.remaining >= 0 ? '${money(ref, b.remaining)} left' : '${money(ref, -b.remaining)} over',
                    style: TextStyle(fontSize: 13, color: b.remaining >= 0 ? Colors.grey.shade700 : kExpense),
                  ),
                ]),
                if (b.carryOver > 0)
                  Text('Includes ${money(ref, b.carryOver)} rolled over', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class BudgetForm extends ConsumerStatefulWidget {
  final BudgetModel? existing;
  const BudgetForm({super.key, this.existing});

  @override
  ConsumerState<BudgetForm> createState() => _BudgetFormState();
}

class _BudgetFormState extends ConsumerState<BudgetForm> {
  int? _categoryId;
  final _amount = TextEditingController();
  double _threshold = 80;
  bool _rollover = false;
  bool _active = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _categoryId = e.categoryId;
      _amount.text = e.amount.toStringAsFixed(e.amount == e.amount.roundToDouble() ? 0 : 2);
      _threshold = e.alertThreshold.toDouble();
      _rollover = e.rollover;
      _active = e.isActive;
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = parseAmount(_amount.text);
    if (_categoryId == null) return setState(() => _error = 'Choose a category');
    if (amount == null || amount <= 0) return setState(() => _error = 'Enter a monthly limit');
    final existingBudgets = ref.read(budgetsProvider).value ?? const <BudgetModel>[];
    if (existingBudgets.any((b) => b.categoryId == _categoryId && b.id != widget.existing?.id)) {
      return setState(() => _error = 'That category already has a budget');
    }
    await ref.read(databaseProvider).saveBudget(
          id: widget.existing?.id,
          categoryId: _categoryId!,
          amount: amount,
          alertThreshold: _threshold.round(),
          rollover: _rollover,
          isActive: _active,
        );
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (!await confirmDialog(context, title: 'Delete budget?', message: 'Spending history is not affected.')) return;
    await ref.read(databaseProvider).deleteBudget(widget.existing!.id);
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cats = (ref.watch(categoriesProvider(false)).value ?? const <CategoryModel>[])
        .where((c) => c.kind == CategoryKind.EXPENSE)
        .toList();
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHeader(title: widget.existing == null ? 'New budget' : 'Edit budget', onDelete: widget.existing == null ? null : _delete),
          DropdownButtonFormField<int>(
            initialValue: cats.any((c) => c.id == _categoryId) ? _categoryId : null,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Expense category', prefixIcon: Icon(Icons.category_outlined)),
            items: [for (final c in cats) DropdownMenuItem(value: c.id, child: Text(c.path, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _categoryId = v),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Monthly limit', prefixIcon: Icon(Icons.payments_outlined)),
          ),
          const SizedBox(height: 16),
          Text('Alert at ${_threshold.round()}%'),
          Slider(value: _threshold, min: 10, max: 100, divisions: 18, onChanged: (v) => setState(() => _threshold = v)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Roll over unspent amount'),
            value: _rollover,
            onChanged: (v) => setState(() => _rollover = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Active'),
            value: _active,
            onChanged: (v) => setState(() => _active = v),
          ),
          if (_error != null) Text(_error!, style: const TextStyle(color: kExpense)),
          const SizedBox(height: 12),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

// ── Goals ────────────────────────────────────────────────────────────────────

class _GoalsTab extends ConsumerWidget {
  const _GoalsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goals = ref.watch(goalsProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        heroTag: 'goal-fab',
        onPressed: () => showFormSheet(context, const GoalForm()),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody(
        value: goals,
        builder: (list) => list.isEmpty
            ? const EmptyState(icon: Icons.flag_outlined, title: 'No savings goals', message: 'Save toward something — a trip, a laptop, an emergency fund.')
            : ListView(
                padding: const EdgeInsets.only(top: 8, bottom: 96),
                children: [for (final g in list) _GoalCard(goal: g)],
              ),
      ),
    );
  }
}

class _GoalCard extends ConsumerWidget {
  final GoalModel goal;
  const _GoalCard({required this.goal});

  Future<void> _contribute(BuildContext context, WidgetRef ref, {required bool withdraw}) async {
    final ctrl = TextEditingController();
    final value = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(withdraw ? 'Withdraw from goal' : 'Add to goal'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Amount'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, parseAmount(ctrl.text)), child: const Text('OK')),
        ],
      ),
    );
    if (value == null || value <= 0) return;
    if (withdraw && value > goal.savedAmount) {
      if (context.mounted) showSnack(context, 'You cannot withdraw more than has been saved', error: true);
      return;
    }
    await ref.read(databaseProvider).contributeToGoal(goal.id, withdraw ? -value : value);
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final g = goal;
    final color = Formatters.parseColor(g.color);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => showFormSheet(context, GoalForm(existing: g)),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(g.isAchieved ? Icons.emoji_events : Icons.flag, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Row(children: [
                    Flexible(child: Text(g.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16))),
                    PendingBadge(pending: g.isPendingSync),
                  ]),
                ),
                Text('${g.percentage}%', style: TextStyle(color: color, fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 10),
              ProgressBar(fraction: g.percentage / 100, color: color),
              const SizedBox(height: 8),
              Row(children: [
                Text('${money(ref, g.current)} of ${money(ref, g.targetAmount)}', style: const TextStyle(fontSize: 13)),
                const Spacer(),
                if (g.targetDate != null)
                  Text(
                    g.isOverdue ? 'Overdue' : 'by ${Formatters.friendlyDate(g.targetDate)}',
                    style: TextStyle(fontSize: 12, color: g.isOverdue ? kExpense : Colors.grey.shade600),
                  ),
              ]),
              if (g.monthlyNeeded != null)
                Text('Save ${money(ref, g.monthlyNeeded!)}/month to hit the target',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              if (g.accountId != null)
                Text('Tracks account: ${g.accountName ?? ''}', style: TextStyle(fontSize: 12, color: Colors.grey.shade600))
              else
                Row(children: [
                  TextButton.icon(
                    onPressed: () => _contribute(context, ref, withdraw: false),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('Add'),
                  ),
                  TextButton.icon(
                    onPressed: g.savedAmount > 0 ? () => _contribute(context, ref, withdraw: true) : null,
                    icon: const Icon(Icons.remove, size: 18),
                    label: const Text('Withdraw'),
                  ),
                ]),
            ],
          ),
        ),
      ),
    );
  }
}

class GoalForm extends ConsumerStatefulWidget {
  final GoalModel? existing;
  const GoalForm({super.key, this.existing});

  @override
  ConsumerState<GoalForm> createState() => _GoalFormState();
}

class _GoalFormState extends ConsumerState<GoalForm> {
  final _name = TextEditingController();
  final _target = TextEditingController();
  final _saved = TextEditingController();
  int? _accountId;
  String? _targetDate;
  String? _color = Formatters.colorSwatches.first;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _name.text = e.name;
      _target.text = e.targetAmount.toStringAsFixed(0);
      _saved.text = e.savedAmount.toStringAsFixed(0);
      _accountId = e.accountId;
      _targetDate = e.targetDate;
      _color = e.color ?? _color;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _target.dispose();
    _saved.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final target = parseAmount(_target.text);
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Enter a name');
    if (target == null || target <= 0) return setState(() => _error = 'Enter a target amount');
    final saved = parseAmount(_saved.text) ?? 0;
    await ref.read(databaseProvider).saveGoal(
          id: widget.existing?.id,
          name: _name.text,
          targetAmount: target,
          accountId: _accountId,
          savedAmount: saved < 0 ? 0 : saved,
          targetDate: _targetDate,
          color: _color,
        );
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (!await confirmDialog(context, title: 'Delete goal?', message: 'This removes the goal only.')) return;
    await ref.read(databaseProvider).deleteGoal(widget.existing!.id);
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider(false)).value ?? const <AccountModel>[];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHeader(title: widget.existing == null ? 'New goal' : 'Edit goal', onDelete: widget.existing == null ? null : _delete),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name', prefixIcon: Icon(Icons.flag_outlined))),
          const SizedBox(height: 12),
          TextField(
            controller: _target,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Target amount', prefixIcon: Icon(Icons.payments_outlined)),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            initialValue: accounts.any((a) => a.id == _accountId) ? _accountId : null,
            decoration: const InputDecoration(labelText: 'Track progress with', prefixIcon: Icon(Icons.link)),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('Manual contributions')),
              for (final a in accounts) DropdownMenuItem<int?>(value: a.id, child: Text('Account: ${a.name}')),
            ],
            onChanged: (v) => setState(() => _accountId = v),
          ),
          if (_accountId == null && widget.existing == null) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _saved,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Already saved (optional)', prefixIcon: Icon(Icons.savings_outlined)),
            ),
          ],
          const SizedBox(height: 12),
          DateField(label: 'Target date (optional)', value: _targetDate, clearable: true, onChanged: (v) => setState(() => _targetDate = v)),
          const SizedBox(height: 16),
          ColorPickerRow(value: _color, onChanged: (v) => setState(() => _color = v)),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: kExpense))),
          const SizedBox(height: 20),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

class _SheetHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onDelete;
  const _SheetHeader({required this.title, this.onDelete});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold))),
          if (onDelete != null) IconButton(onPressed: onDelete, icon: const Icon(Icons.delete_outline, color: kExpense)),
        ]),
      );
}

// ── Deposits (DPS / FDR / Sanchaypatra / Somiti) ─────────────────────────────

class _DepositsTab extends ConsumerWidget {
  const _DepositsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final deposits = ref.watch(depositsProvider);
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton(
        heroTag: 'deposit-fab',
        onPressed: () => showFormSheet(context, const DepositForm()),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody(
        value: deposits,
        builder: (list) {
          if (list.isEmpty) {
            return const EmptyState(
              icon: Icons.account_balance_outlined,
              title: 'No DPS or FDR schemes',
              message: 'Track bank DPS, FDR, Sanchaypatra, or Somiti installments and maturity dates.',
            );
          }
          final active = list.where((d) => d.isActive);
          final totalPrincipal = active.fold<double>(0, (s, d) => s + d.principal);
          final totalMonthly = active.fold<double>(0, (s, d) => s + (d.monthlyInstallment ?? 0));
          return ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 96),
            children: [
              SectionCard(
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Total deposited', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                          Money(totalPrincipal, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Monthly DPS/Somiti', style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
                          Money(totalMonthly, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: kBrand)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              for (final d in list) _DepositCard(deposit: d),
            ],
          );
        },
      ),
    );
  }
}

class _DepositCard extends ConsumerWidget {
  final DepositSchemeModel deposit;
  const _DepositCard({required this.deposit});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = deposit;
    return Opacity(
      opacity: d.isActive ? 1 : 0.55,
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => showFormSheet(context, DepositForm(existing: d)),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(child: Text(d.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16))),
                          PendingBadge(pending: d.isPendingSync),
                        ],
                      ),
                    ),
                    Chip(
                      label: Text(d.type.label, style: const TextStyle(fontSize: 11)),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    if (d.institution != null) d.institution!,
                    if (d.autoDeduct) 'Auto-recurring',
                    if (d.profitRate != null) '${d.profitRate!.toStringAsFixed(1)}% p.a.',
                    if (d.maturityDate != null)
                      d.isMatured ? 'Matured' : 'Matures ${Formatters.friendlyDate(d.maturityDate)}',
                  ].join(' · '),
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Money(d.principal, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    if (d.maturityAmount != null) ...[
                      Text('  →  ', style: TextStyle(color: Colors.grey.shade500)),
                      Money(d.maturityAmount!, style: const TextStyle(color: kIncome, fontWeight: FontWeight.w600)),
                    ],
                    const Spacer(),
                    if (d.isActive && d.monthlyInstallment != null && d.monthlyInstallment! > 0)
                      TextButton.icon(
                        onPressed: () async {
                          final db = ref.read(databaseProvider);
                          await db.contributeToDeposit(d.id, d.monthlyInstallment!);
                          if (d.accountId != null) {
                            await db.saveTransaction(
                              kind: TxnKind.EXPENSE,
                              amount: d.monthlyInstallment!,
                              txnDate: Formatters.todayIso(),
                              accountId: d.accountId!,
                              notes: '${d.name} installment',
                            );
                          }
                          await ref.read(syncControllerProvider.notifier).afterLocalWrite();
                          if (context.mounted) {
                            showSnack(
                              context,
                              d.accountId != null
                                  ? 'Paid ${money(ref, d.monthlyInstallment!)} & deducted from ${d.accountName ?? 'account'}'
                                  : 'Added ${money(ref, d.monthlyInstallment!)} installment',
                            );
                          }
                        },
                        icon: const Icon(Icons.add, size: 18),
                        label: Text(money(ref, d.monthlyInstallment!)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class DepositForm extends ConsumerStatefulWidget {
  final DepositSchemeModel? existing;
  const DepositForm({super.key, this.existing});

  @override
  ConsumerState<DepositForm> createState() => _DepositFormState();
}

class _DepositFormState extends ConsumerState<DepositForm> {
  final _name = TextEditingController();
  final _institution = TextEditingController();
  final _principal = TextEditingController();
  final _monthly = TextEditingController();
  final _rate = TextEditingController();
  final _maturityAmt = TextEditingController();
  final _notes = TextEditingController();
  DepositSchemeType _type = DepositSchemeType.DPS;
  late String _startDate;
  String? _maturityDate;
  int? _accountId;
  bool _autoDeduct = false;
  bool _isActive = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _name.text = e.name;
      _institution.text = e.institution ?? '';
      _principal.text = e.principal == 0 ? '' : e.principal.toStringAsFixed(0);
      _monthly.text = e.monthlyInstallment?.toStringAsFixed(0) ?? '';
      _rate.text = e.profitRate?.toString() ?? '';
      _maturityAmt.text = e.maturityAmount?.toStringAsFixed(0) ?? '';
      _notes.text = e.notes ?? '';
      _type = e.type;
      _startDate = e.startDate;
      _maturityDate = e.maturityDate;
      _accountId = e.accountId;
      _autoDeduct = e.autoDeduct;
      _isActive = e.isActive;
    } else {
      _startDate = Formatters.todayIso();
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _institution.dispose();
    _principal.dispose();
    _monthly.dispose();
    _rate.dispose();
    _maturityAmt.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Enter a name');
    final principal = _principal.text.trim().isEmpty ? 0.0 : parseAmount(_principal.text);
    if (principal == null || principal < 0) return setState(() => _error = 'Enter a valid principal amount');
    final monthly = _monthly.text.trim().isEmpty ? null : parseAmount(_monthly.text);
    final rate = _rate.text.trim().isEmpty ? null : parseAmount(_rate.text);
    final matAmt = _maturityAmt.text.trim().isEmpty ? null : parseAmount(_maturityAmt.text);
    if (_maturityDate != null && _maturityDate!.compareTo(_startDate) < 0) {
      return setState(() => _error = 'Maturity date cannot be before start date');
    }
    if (_autoDeduct) {
      if (_accountId == null) return setState(() => _error = 'Link an account to enable monthly auto-deduction');
      if (monthly == null || monthly <= 0) {
        return setState(() => _error = 'Enter a monthly installment greater than 0 for auto-deduction');
      }
    }

    await ref.read(databaseProvider).saveDeposit(
          id: widget.existing?.id,
          name: _name.text,
          type: _type,
          institution: _institution.text,
          principal: principal,
          monthlyInstallment: monthly,
          profitRate: rate,
          startDate: _startDate,
          maturityDate: _maturityDate,
          maturityAmount: matAmt,
          accountId: _accountId,
          autoDeduct: _autoDeduct,
          notes: _notes.text,
          isActive: _isActive,
        );
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (!await confirmDialog(context, title: 'Delete deposit scheme?', message: 'This removes the scheme record.')) return;
    await ref.read(databaseProvider).deleteDeposit(widget.existing!.id);
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final accounts = ref.watch(accountsProvider(false)).value ?? const <AccountModel>[];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHeader(
            title: widget.existing == null ? 'New DPS / FDR' : 'Edit deposit scheme',
            onDelete: widget.existing == null ? null : _delete,
          ),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name (e.g. DBBL 5-Year DPS)')),
          const SizedBox(height: 12),
          DropdownButtonFormField<DepositSchemeType>(
            initialValue: _type,
            decoration: const InputDecoration(labelText: 'Type'),
            items: [for (final t in DepositSchemeType.values) DropdownMenuItem(value: t, child: Text(t.label))],
            onChanged: (v) => setState(() => _type = v ?? _type),
          ),
          const SizedBox(height: 12),
          TextField(controller: _institution, decoration: const InputDecoration(labelText: 'Bank / Institution (optional)')),
          const SizedBox(height: 12),
          TextField(
            controller: _principal,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Total deposited / principal'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _monthly,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Monthly installment (DPS / Somiti, optional)'),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _rate,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Profit rate (%)'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _maturityAmt,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Maturity value'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          DateField(label: 'Start date', value: _startDate, onChanged: (v) => setState(() => _startDate = v ?? _startDate)),
          const SizedBox(height: 12),
          DateField(label: 'Maturity date (optional)', value: _maturityDate, clearable: true, onChanged: (v) => setState(() => _maturityDate = v)),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            initialValue: accounts.any((a) => a.id == _accountId) ? _accountId : null,
            decoration: const InputDecoration(labelText: 'Linked account (optional)'),
            items: [
              const DropdownMenuItem<int?>(value: null, child: Text('— None —')),
              for (final a in accounts) DropdownMenuItem<int?>(value: a.id, child: Text(a.name)),
            ],
            onChanged: (v) => setState(() => _accountId = v),
          ),
          const SizedBox(height: 12),
          TextField(controller: _notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes (optional)')),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Auto-deduct monthly'),
            subtitle: const Text('Automatically deducts installment from linked account every month'),
            value: _autoDeduct,
            onChanged: (v) => setState(() => _autoDeduct = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Active scheme'),
            value: _isActive,
            onChanged: (v) => setState(() => _isActive = v),
          ),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: kExpense))),
          const SizedBox(height: 16),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

