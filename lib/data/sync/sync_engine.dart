import '../local/app_database.dart';
import '../models/models.dart';
import '../remote/api_client.dart';
import '../../core/config/app_config.dart';

class SyncResult {
  final bool serverReachable;
  final int pushed;
  final int failed;
  final bool pulled;
  final String? error;

  const SyncResult({
    required this.serverReachable,
    this.pushed = 0,
    this.failed = 0,
    this.pulled = false,
    this.error,
  });
}

/// Offline-first sync:
///  1. PUSH — replay the local outbox (in order) against the API. New rows get a
///     negative temp id locally; after the server creates them the temp id is
///     remapped everywhere (rows, foreign keys, queued payloads).
///  2. PULL — download a full snapshot and merge it into SQLite, keeping any rows
///     that still have unsynced local changes.
class SyncEngine {
  final AppDatabase db;
  final ApiClient api;
  final AppConfigStore config;

  SyncEngine({required this.db, required this.api, required this.config});

  static const _paths = {
    'account': '/accounts',
    'category': '/categories',
    'contact': '/contacts',
    'tag': '/tags',
    'transaction': '/transactions',
    'budget': '/budgets',
    'goal': '/goals',
    'deposit': '/deposits',
  };

  static const _tables = {
    'account': 'accounts',
    'category': 'categories',
    'contact': 'contacts',
    'tag': 'tags',
    'transaction': 'transactions',
    'budget': 'budgets',
    'goal': 'goals',
    'deposit': 'deposits',
  };

  static const _refKeys = [
    'accountId',
    'toAccountId',
    'categoryId',
    'parentId',
    'contactId',
    'loanId',
  ];

  bool _running = false;
  bool get isRunning => _running;

  Future<SyncResult> run() async {
    if (_running)
      return const SyncResult(
        serverReachable: true,
        error: 'Sync already running',
      );
    _running = true;
    try {
      if (!await api.ping()) {
        return const SyncResult(
          serverReachable: false,
          error: 'Server offline',
        );
      }
      final (pushed, failed, stopError) = await _push();
      if (stopError != null) {
        return SyncResult(
          serverReachable: true,
          pushed: pushed,
          failed: failed,
          error: stopError,
        );
      }
      await _pull();
      await config.setLastSyncAt(DateTime.now());
      return SyncResult(
        serverReachable: true,
        pushed: pushed,
        failed: failed,
        pulled: true,
      );
    } on ApiException catch (e) {
      return SyncResult(serverReachable: !e.isNetwork, error: e.displayMessage);
    } catch (e) {
      return SyncResult(serverReachable: true, error: e.toString());
    } finally {
      _running = false;
    }
  }

  /// Returns (pushed, failed, fatalError). A fatal error (network/auth) stops the
  /// push and leaves the remaining items pending for the next attempt.
  Future<(int, int, String?)> _push() async {
    var pushed = 0;
    var failed = 0;
    final items = await db.listOutbox();
    for (final initial in items) {
      if (initial.status != 'pending') continue;
      // Re-read: earlier remaps may have rewritten this item's ids.
      final fresh = (await db.listOutbox())
          .where((o) => o.id == initial.id)
          .toList();
      if (fresh.isEmpty) continue;
      final item = fresh.first;

      final unresolved = _hasUnresolvedRef(item);
      if (unresolved) {
        await db.markOutboxFailed(
          item.id,
          'Depends on another item that has not synced yet',
        );
        failed++;
        continue;
      }

      try {
        await _pushOne(item);
        await db.removeOutboxItem(item.id);
        pushed++;
      } on ApiException catch (e) {
        if (e.isNetwork) return (pushed, failed, e.displayMessage);
        if (e.isAuth)
          return (pushed, failed, 'Session expired — sign in again to sync');
        if (e.isNotFound &&
            (item.action == 'delete' || item.action == 'update')) {
          // Already gone on the server — nothing to do.
          await db.removeOutboxItem(item.id);
          pushed++;
          continue;
        }
        if (e.isPermanent) {
          await db.markOutboxFailed(item.id, e.displayMessage);
          failed++;
          continue;
        }
        return (pushed, failed, e.displayMessage);
      }
    }
    return (pushed, failed, null);
  }

  bool _hasUnresolvedRef(OutboxItem item) {
    if (item.action != 'create' && item.entityId < 0) return true;
    for (final k in _refKeys) {
      final v = item.payload[k];
      if (v is num && v < 0) return true;
    }
    final tags = item.payload['tagIds'];
    if (tags is List && tags.any((t) => t is num && t < 0)) return true;
    final allocations = item.payload['loanAllocations'];
    if (allocations is List &&
        allocations.any(
          (allocation) =>
              allocation is Map &&
              allocation['loanId'] is num &&
              (allocation['loanId'] as num) < 0,
        )) {
      return true;
    }
    return false;
  }

  Future<void> _pushOne(OutboxItem item) async {
    final base = _paths[item.entity];
    if (base == null)
      throw ApiException(
        status: 400,
        code: 'UNKNOWN',
        message: 'Unknown entity ${item.entity}',
      );

    switch (item.action) {
      case 'create':
        final res = await api.post(base, item.payload);
        int? serverId;
        if (item.entity == 'transaction') {
          final list = (res as Map)['items'] as List;
          serverId = ((list.first as Map)['id'] as num).toInt();
        } else {
          serverId = ((res as Map)['id'] as num).toInt();
        }
        await db.remapTempId(
          entity: item.entity,
          tempId: item.entityId,
          serverId: serverId,
        );
        break;
      case 'update':
        await api.put('$base/${item.entityId}', item.payload);
        await db.markEntitySynced(_tables[item.entity]!, item.entityId);
        break;
      case 'delete':
        await api.delete('$base/${item.entityId}');
        break;
      case 'contribute':
        await api.post('$base/${item.entityId}/contribute', item.payload);
        await db.markEntitySynced(_tables[item.entity]!, item.entityId);
        break;
      default:
        throw ApiException(
          status: 400,
          code: 'UNKNOWN',
          message: 'Unknown action ${item.action}',
        );
    }
  }

  Future<void> _pull() async {
    final resp = await api.fetchSync(since: config.syncCursor);
    await db.applyDeltaSnapshot(
      full: resp.full,
      accounts: resp.accounts,
      categories: resp.categories,
      contacts: resp.contacts,
      tags: resp.tags,
      budgets: resp.budgets,
      goals: resp.goals,
      deposits: resp.deposits,
      transactions: resp.transactions,
      deleted: resp.deleted,
    );
    await config.setSyncCursor(resp.serverTime);
    if (resp.user != null) await config.setCachedUser(resp.user);
    if (resp.plan != null) await config.setCachedPlan(resp.plan);
  }
}
