import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import 'manage_screens.dart';
import 'transactions_screen.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(dashboardProvider);
    return AsyncBody(
      value: data,
      builder: (d) => RefreshIndicator(
        onRefresh: () => ref.read(syncControllerProvider.notifier).syncNow(),
        child: ListView(
          padding: const EdgeInsets.only(top: 4, bottom: 96),
          children: [
            const _OfflineBanner(),
            _BalanceHero(data: d),
            if (d.receivable > 0 || d.payable > 0)
              SectionCard(
                title: 'Debts & loans',
                child: Row(
                  children: [
                    Expanded(child: _Stat(label: 'Owed to you', value: d.receivable, color: kIncome)),
                    Expanded(child: _Stat(label: 'You owe', value: d.payable, color: kExpense)),
                  ],
                ),
              ),
            SectionCard(
              title: 'Accounts',
              trailing: TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountsScreen())),
                child: const Text('Manage'),
              ),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: d.accounts.isEmpty
                  ? const Text('No accounts yet — add one under More › Accounts.')
                  : Column(
                      children: [
                        for (final a in d.accounts)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              radius: 16,
                              backgroundColor: Formatters.parseColor(a.color).withValues(alpha: 0.15),
                              child: Icon(accountIcon(a.type), size: 16, color: Formatters.parseColor(a.color)),
                            ),
                            title: Row(children: [Flexible(child: Text(a.name)), PendingBadge(pending: a.isPendingSync)]),
                            trailing: Money(a.balance,
                                style: TextStyle(fontWeight: FontWeight.w600, color: a.balance < 0 ? kExpense : null)),
                          ),
                      ],
                    ),
            ),
            SectionCard(title: 'Cash flow · last 6 months', child: _CashflowChart(points: d.cashflowSeries)),
            if (d.topExpenseCategories.isNotEmpty)
              SectionCard(
                title: 'Top spending this month',
                child: Column(
                  children: [
                    for (final c in d.topExpenseCategories)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Expanded(child: Text(c.name)),
                              Money(c.amount, style: const TextStyle(fontWeight: FontWeight.w600)),
                            ]),
                            const SizedBox(height: 4),
                            ProgressBar(fraction: c.percentage / 100, color: Formatters.parseColor(c.color)),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            if (d.alertBudgets.isNotEmpty)
              SectionCard(
                title: 'Budget alerts',
                child: Column(
                  children: [
                    for (final b in d.alertBudgets)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(b.status == 'exceeded' ? Icons.error_outline : Icons.warning_amber_rounded,
                            color: b.status == 'exceeded' ? kExpense : kDebt),
                        title: Text(b.categoryPath),
                        subtitle: Text('${money(ref, b.spent)} of ${money(ref, b.limit)}'),
                        trailing: Text('${b.percentage}%',
                            style: TextStyle(fontWeight: FontWeight.bold, color: b.status == 'exceeded' ? kExpense : kDebt)),
                      ),
                  ],
                ),
              ),
            SectionCard(
              title: 'Recent activity',
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
              child: d.recentTransactions.isEmpty
                  ? const Padding(padding: EdgeInsets.all(12), child: Text('Nothing recorded yet.'))
                  : Column(children: [for (final t in d.recentTransactions) TransactionTile(txn: t)]),
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflineBanner extends ConsumerWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncControllerProvider);
    if (s.serverOnline != false) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.grey.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_outlined, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              s.pendingCount > 0
                  ? 'Offline · ${s.pendingCount} change(s) saved on this device will sync automatically.'
                  : 'Offline · You can keep working, changes sync when the server is back.',
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}

class _BalanceHero extends StatelessWidget {
  final DashboardData data;
  const _BalanceHero({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(colors: [Color(0xFF4F46E5), Color(0xFF7C3AED)]),
      ),
      child: DefaultTextStyle(
        style: const TextStyle(color: Colors.white),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Total balance', style: TextStyle(color: Colors.white70)),
            const SizedBox(height: 4),
            Money(data.totalBalance, style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            Text('This month · ${Formatters.monthLabel(Formatters.currentMonthIso())}',
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _HeroStat(icon: Icons.south_west_rounded, label: 'Income', value: data.monthIncome)),
                Expanded(child: _HeroStat(icon: Icons.north_east_rounded, label: 'Expense', value: data.monthExpense)),
                Expanded(child: _HeroStat(icon: Icons.balance, label: 'Net', value: data.monthNet)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroStat extends StatelessWidget {
  final IconData icon;
  final String label;
  final double value;
  const _HeroStat({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Icon(icon, size: 14, color: Colors.white70),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ]),
        const SizedBox(height: 2),
        Money(value, compact: true, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final double value;
  final Color color;
  const _Stat({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
        const SizedBox(height: 2),
        Money(value, style: TextStyle(color: color, fontSize: 18, fontWeight: FontWeight.bold)),
      ],
    );
  }
}

class _CashflowChart extends StatelessWidget {
  final List<MonthlyCashflowPoint> points;
  const _CashflowChart({required this.points});

  @override
  Widget build(BuildContext context) {
    final maxV = points.fold<double>(0, (m, p) => math.max(m, math.max(p.income, p.expense)));
    if (maxV <= 0) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Text('No income or expenses yet.'));
    }
    return Column(
      children: [
        SizedBox(
          height: 140,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final p in points)
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            _bar(p.income / maxV, kIncome),
                            const SizedBox(width: 3),
                            _bar(p.expense / maxV, kExpense),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(Formatters.shortMonth(p.month), style: const TextStyle(fontSize: 11)),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        const Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _Legend(color: kIncome, label: 'Income'),
            SizedBox(width: 16),
            _Legend(color: kExpense, label: 'Expense'),
          ],
        ),
      ],
    );
  }

  Widget _bar(double f, Color c) => LayoutBuilder(
        builder: (context, box) => Container(
          width: 10,
          height: math.max(2, box.maxHeight * f.clamp(0.0, 1.0)),
          decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(4)),
        ),
      );
}

class _Legend extends StatelessWidget {
  final Color color;
  final String label;
  const _Legend({required this.color, required this.label});

  @override
  Widget build(BuildContext context) => Row(children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 12)),
      ]);
}

