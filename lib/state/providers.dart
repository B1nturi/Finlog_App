import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/config/app_config.dart';
import '../data/local/app_database.dart';
import '../data/models/models.dart';
import '../data/remote/api_client.dart';
import '../data/sync/sync_engine.dart';

// ── Infrastructure ───────────────────────────────────────────────────────────

final sharedPrefsProvider = Provider<SharedPreferences>(
  (ref) => throw UnimplementedError('Override sharedPrefsProvider in main()'),
);

final configProvider = Provider<AppConfigStore>((ref) => AppConfigStore(ref.watch(sharedPrefsProvider)));

final databaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
});

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient(ref.watch(configProvider)));

final syncEngineProvider = Provider<SyncEngine>(
  (ref) => SyncEngine(
    db: ref.watch(databaseProvider),
    api: ref.watch(apiClientProvider),
    config: ref.watch(configProvider),
  ),
);

/// Bumped after every local write or sync — all data providers watch it.
class DataVersion extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final dataVersionProvider = NotifierProvider<DataVersion, int>(DataVersion.new);

// ── Session ──────────────────────────────────────────────────────────────────

class SessionState {
  final AppUser? user;
  final PlanInfo? plan;
  final bool expired;

  const SessionState({this.user, this.plan, this.expired = false});

  bool get isLoggedIn => user != null;
  String get currency => user?.baseCurrency ?? 'BDT';
}

class SessionController extends Notifier<SessionState> {
  @override
  SessionState build() {
    final config = ref.watch(configProvider);
    ref.watch(apiClientProvider).onSessionExpired = () {
      state = SessionState(user: state.user, plan: state.plan, expired: true);
    };
    return SessionState(user: config.cachedUser, plan: config.cachedPlan);
  }

  Future<void> login(String email, String password) async {
    final api = ref.read(apiClientProvider);
    final result = await api.login(email, password);
    await _onAuthenticated(result.user);
  }

  Future<void> register(String name, String email, String password) async {
    final api = ref.read(apiClientProvider);
    final result = await api.register(name, email, password);
    await _onAuthenticated(result.user);
  }

  Future<void> _onAuthenticated(AppUser user) async {
    final config = ref.read(configProvider);
    final db = ref.read(databaseProvider);
    final previous = config.cachedUser;
    // Different user on this device → start from a clean local database.
    if (previous != null && previous.id != user.id) {
      await db.clearAllData();
      await config.setLastSyncAt(null);
      await config.setSyncCursor(null);
    }
    await config.setCachedUser(user);
    state = SessionState(user: user, plan: config.cachedPlan);
    // First sync downloads everything.
    unawaited(ref.read(syncControllerProvider.notifier).syncNow());
  }

  Future<void> logout() async {
    await ref.read(apiClientProvider).logout();
    await ref.read(databaseProvider).clearAllData();
    await ref.read(configProvider).clearSession();
    state = const SessionState();
    ref.read(dataVersionProvider.notifier).bump();
  }

  void refreshFromCache() {
    final c = ref.read(configProvider);
    state = SessionState(user: c.cachedUser ?? state.user, plan: c.cachedPlan, expired: state.expired);
  }
}

final sessionProvider = NotifierProvider<SessionController, SessionState>(SessionController.new);

// ── Sync status ──────────────────────────────────────────────────────────────

class SyncState {
  final bool isSyncing;
  final bool? serverOnline;
  final int pendingCount;
  final int failedCount;
  final DateTime? lastSyncAt;
  final String? lastError;

  const SyncState({
    this.isSyncing = false,
    this.serverOnline,
    this.pendingCount = 0,
    this.failedCount = 0,
    this.lastSyncAt,
    this.lastError,
  });

  SyncState copyWith({
    bool? isSyncing,
    bool? serverOnline,
    int? pendingCount,
    int? failedCount,
    DateTime? lastSyncAt,
    String? lastError,
    bool clearError = false,
  }) =>
      SyncState(
        isSyncing: isSyncing ?? this.isSyncing,
        serverOnline: serverOnline ?? this.serverOnline,
        pendingCount: pendingCount ?? this.pendingCount,
        failedCount: failedCount ?? this.failedCount,
        lastSyncAt: lastSyncAt ?? this.lastSyncAt,
        lastError: clearError ? null : (lastError ?? this.lastError),
      );
}

class SyncController extends Notifier<SyncState> {
  Timer? _timer;
  StreamSubscription<dynamic>? _connSub;

  @override
  SyncState build() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 45), (_) => _autoSync());
    _connSub?.cancel();
    _connSub = Connectivity().onConnectivityChanged.listen((_) => _autoSync());
    ref.onDispose(() {
      _timer?.cancel();
      _connSub?.cancel();
    });
    Future.microtask(refreshCounts);
    return SyncState(lastSyncAt: ref.read(configProvider).lastSyncAt);
  }

  Future<void> refreshCounts() async {
    final items = await ref.read(databaseProvider).listOutbox();
    state = state.copyWith(
      pendingCount: items.where((i) => i.status == 'pending').length,
      failedCount: items.where((i) => i.status == 'failed').length,
    );
  }

  /// Called after any local write: update counters and try to push right away.
  Future<void> afterLocalWrite() async {
    ref.read(dataVersionProvider.notifier).bump();
    await refreshCounts();
    unawaited(_autoSync());
  }

  Future<void> _autoSync() async {
    if (!ref.read(sessionProvider).isLoggedIn || state.isSyncing) return;
    await syncNow(silent: true);
  }

  Future<SyncResult?> syncNow({bool silent = false}) async {
    if (!ref.read(sessionProvider).isLoggedIn) return null;
    if (state.isSyncing) return null;
    state = state.copyWith(isSyncing: true, clearError: true);
    final result = await ref.read(syncEngineProvider).run();
    final config = ref.read(configProvider);
    state = state.copyWith(
      isSyncing: false,
      serverOnline: result.serverReachable,
      lastSyncAt: config.lastSyncAt,
      lastError: result.error,
      clearError: result.error == null,
    );
    await refreshCounts();
    if (result.pulled || result.pushed > 0) {
      ref.read(sessionProvider.notifier).refreshFromCache();
      ref.read(dataVersionProvider.notifier).bump();
    }
    return result;
  }

  Future<void> retryFailed() async {
    await ref.read(databaseProvider).retryAllFailedOutbox();
    await refreshCounts();
    await syncNow();
  }

  Future<void> discard(int outboxId) async {
    await ref.read(databaseProvider).removeOutboxItem(outboxId);
    // Reset sync cursor so the next pull fetches a clean full snapshot to restore server state.
    await ref.read(configProvider).setSyncCursor(null);
    await refreshCounts();
    await syncNow();
  }
}

final syncControllerProvider = NotifierProvider<SyncController, SyncState>(SyncController.new);

// ── Data (always read from local SQLite) ─────────────────────────────────────

final dashboardProvider = FutureProvider<DashboardData>((ref) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).computeDashboard();
});

final accountsProvider = FutureProvider.family<List<AccountModel>, bool>((ref, includeArchived) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).listAccounts(includeArchived: includeArchived);
});

final categoriesProvider = FutureProvider.family<List<CategoryModel>, bool>((ref, includeArchived) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).listCategories(includeArchived: includeArchived);
});

final contactsProvider = FutureProvider.family<List<ContactModel>, bool>((ref, includeArchived) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).listContacts(includeArchived: includeArchived);
});

final tagsProvider = FutureProvider<List<TagModel>>((ref) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).listTags();
});

typedef TxnFilter = ({String scope, TxnKind? kind, int? accountId, int? contactId, String search});

final transactionsProvider = FutureProvider.family<List<TransactionModel>, TxnFilter>((ref, f) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).listTransactions(
        scope: f.scope,
        kind: f.kind,
        accountId: f.accountId,
        contactId: f.contactId,
        search: f.search,
      );
});

final loansProvider = FutureProvider.family<List<LoanModel>, int?>((ref, contactId) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).listLoans(contactId: contactId);
});

final budgetsProvider = FutureProvider<List<BudgetModel>>((ref) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).listBudgets();
});

final goalsProvider = FutureProvider<List<GoalModel>>((ref) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).listGoals();
});

final depositsProvider = FutureProvider<List<DepositSchemeModel>>((ref) {
  ref.watch(dataVersionProvider);
  return ref.watch(databaseProvider).listDeposits();
});

final outboxProvider = FutureProvider<List<OutboxItem>>((ref) {
  ref.watch(dataVersionProvider);
  ref.watch(syncControllerProvider);
  return ref.watch(databaseProvider).listOutbox();
});

