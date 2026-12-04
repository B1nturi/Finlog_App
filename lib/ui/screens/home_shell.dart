import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import 'dashboard_screen.dart';
import 'debts_screen.dart';
import 'manage_screens.dart';
import 'planning_screen.dart';
import 'sync_center_screen.dart';
import 'transaction_form.dart';
import 'transactions_screen.dart';

/// Cloud icon in the app bar showing online/offline/pending state.
class SyncIndicator extends ConsumerWidget {
  const SyncIndicator({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncControllerProvider);
    final IconData icon;
    final Color color;
    final String tip;
    if (s.isSyncing) {
      icon = Icons.sync;
      color = kBrand;
      tip = 'Syncing…';
    } else if (s.failedCount > 0) {
      icon = Icons.sync_problem;
      color = kExpense;
      tip = '${s.failedCount} change(s) failed to sync';
    } else if (s.serverOnline == false) {
      icon = Icons.cloud_off_outlined;
      color = Colors.grey;
      tip = 'Server offline — ${s.pendingCount} change(s) saved on device';
    } else if (s.pendingCount > 0) {
      icon = Icons.cloud_upload_outlined;
      color = kDebt;
      tip = '${s.pendingCount} change(s) waiting to sync';
    } else {
      icon = Icons.cloud_done_outlined;
      color = kIncome;
      tip = 'Synced ${Formatters.timeAgo(s.lastSyncAt)}';
    }
    final count = s.pendingCount + s.failedCount;
    return IconButton(
      tooltip: tip,
      onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SyncCenterScreen())),
      icon: Badge(
        isLabelVisible: count > 0,
        label: Text('$count'),
        child: s.isSyncing
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
            : Icon(icon, color: color),
      ),
    );
  }
}

class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> with WidgetsBindingObserver {
  int _index = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Kick off a sync on launch (silently ignored if the server is down).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(syncControllerProvider.notifier).syncNow(silent: true);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(syncControllerProvider.notifier).syncNow(silent: true);
    }
  }

  static const _titles = ['Dashboard', 'Transactions', 'Debts & Loans', 'Planning', 'More'];

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    ref.listen(sessionProvider, (prev, next) {
      if (next.expired && !(prev?.expired ?? false)) {
        showSnack(context, 'Your session expired. Data is safe on this device — sign in again from More › Sign out to resume syncing.',
            error: true);
      }
    });

    final pages = const [
      DashboardScreen(),
      TransactionsScreen(),
      DebtsScreen(),
      PlanningScreen(),
      MoreScreen(),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(_index == 0 ? 'Hi, ${session.user?.name.split(' ').first ?? ''}' : _titles[_index]),
        actions: const [SyncIndicator(), SizedBox(width: 4)],
      ),
      body: IndexedStack(index: _index, children: pages),
      floatingActionButton: _index <= 2
          ? FloatingActionButton.extended(
              onPressed: () => showFormSheet(
                context,
                TransactionForm(debtMode: _index == 2),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Ledger'),
          NavigationDestination(icon: Icon(Icons.handshake_outlined), selectedIcon: Icon(Icons.handshake), label: 'Debts'),
          NavigationDestination(icon: Icon(Icons.flag_outlined), selectedIcon: Icon(Icons.flag), label: 'Planning'),
          NavigationDestination(icon: Icon(Icons.menu), label: 'More'),
        ],
      ),
    );
  }
}
