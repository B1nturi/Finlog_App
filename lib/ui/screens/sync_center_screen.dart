import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import 'login_screen.dart';

class SyncCenterScreen extends ConsumerWidget {
  const SyncCenterScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sync = ref.watch(syncControllerProvider);
    final config = ref.watch(configProvider);
    final outbox = ref.watch(outboxProvider);

    final statusColor = sync.failedCount > 0
        ? kExpense
        : sync.serverOnline == false
            ? Colors.grey
            : sync.pendingCount > 0
                ? kDebt
                : kIncome;

    final statusTitle = sync.isSyncing
        ? 'Syncing with server…'
        : sync.serverOnline == false
            ? 'Server unreachable (Offline mode)'
            : sync.failedCount > 0
                ? '${sync.failedCount} item(s) need attention'
                : sync.pendingCount > 0
                    ? '${sync.pendingCount} change(s) ready to sync'
                    : 'All caught up';

    return Scaffold(
      appBar: AppBar(title: const Text('Sync Center')),
      body: ListView(
        padding: const EdgeInsets.only(top: 8, bottom: 32),
        children: [
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: statusColor.withValues(alpha: 0.14),
                      child: sync.isSyncing
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(
                              sync.serverOnline == false
                                  ? Icons.cloud_off_outlined
                                  : sync.failedCount > 0
                                      ? Icons.sync_problem
                                      : Icons.cloud_done_outlined,
                              color: statusColor,
                            ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(statusTitle, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                          Text(
                            'Last synced: ${Formatters.timeAgo(sync.lastSyncAt)}',
                            style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (sync.lastError != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: kExpense.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(sync.lastError!, style: const TextStyle(color: kExpense, fontSize: 13)),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: sync.isSyncing
                            ? null
                            : () async {
                                final res = await ref.read(syncControllerProvider.notifier).syncNow();
                                if (!context.mounted || res == null) return;
                                if (!res.serverReachable) {
                                  showSnack(context, 'Server is offline — changes stay safely queued on this device.');
                                } else if (res.error != null) {
                                  showSnack(context, res.error!, error: true);
                                } else {
                                  showSnack(context, 'Synced (${res.pushed} pushed${res.failed > 0 ? ', ${res.failed} failed' : ''})');
                                }
                              },
                        icon: const Icon(Icons.sync),
                        label: Text(sync.isSyncing ? 'Syncing…' : 'Sync now'),
                      ),
                    ),
                    if (sync.failedCount > 0) ...[
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: sync.isSyncing ? null : () => ref.read(syncControllerProvider.notifier).retryFailed(),
                        icon: const Icon(Icons.refresh),
                        label: const Text('Retry failed'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          SectionCard(
            title: 'Local server',
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.dns_outlined),
              title: Text(config.serverUrl),
              subtitle: const Text('Tap to change IP/port or test connection'),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => showServerDialog(context, ref),
            ),
          ),
          SectionCard(
            title: 'Queued local changes',
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
            child: AsyncBody(
              value: outbox,
              builder: (items) {
                if (items.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('No pending changes — everything on this device matches the server.'),
                  );
                }
                return Column(
                  children: [
                    for (final item in items) _OutboxTile(item: item),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _OutboxTile extends ConsumerWidget {
  final OutboxItem item;
  const _OutboxTile({required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final failed = item.status == 'failed';
    return ListTile(
      leading: Icon(
        failed ? Icons.error_outline : Icons.schedule,
        color: failed ? kExpense : kDebt,
      ),
      title: Text(item.description, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        failed ? (item.errorMessage ?? 'Sync rejected by server') : 'Waiting for server…',
        style: TextStyle(color: failed ? kExpense : Colors.grey.shade600, fontSize: 12),
      ),
      trailing: failed
          ? IconButton(
              tooltip: 'Discard failed change',
              icon: const Icon(Icons.delete_outline, color: kExpense),
              onPressed: () async {
                if (!await confirmDialog(
                  context,
                  title: 'Discard local change?',
                  message: 'This removes the failed change from the queue and refreshes from the server.',
                  confirm: 'Discard',
                )) {
                  return;
                }
                await ref.read(syncControllerProvider.notifier).discard(item.id);
              },
            )
          : null,
    );
  }
}

