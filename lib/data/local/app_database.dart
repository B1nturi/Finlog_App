import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

import '../../core/utils/formatters.dart';
import '../models/models.dart';

const _uuid = Uuid();

class SyncTombstoneRecord {
  final String entity;
  final int entityId;
  const SyncTombstoneRecord({required this.entity, required this.entityId});

  factory SyncTombstoneRecord.fromApi(Map<String, dynamic> j) => SyncTombstoneRecord(
        entity: j['entity'] as String,
        entityId: (j['entityId'] as num).toInt(),
      );
}

int _count(List<Map<String, Object?>> rows) {
  if (rows.isEmpty) return 0;
  final v = rows.first.values.first;
  return v is num ? v.toInt() : 0;
}

class AppDatabase {
  Database? _db;
  final String? overridePath;
  final DatabaseFactory? overrideFactory;

  AppDatabase({this.overridePath, this.overrideFactory});

  Future<Database> get db async {
    if (_db != null) return _db!;
    _db = await _open();
    return _db!;
  }

  Future<Database> _open() async {
    final DatabaseFactory factory;
    if (overrideFactory != null) {
      factory = overrideFactory!;
    } else if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      sqfliteFfiInit();
      factory = databaseFactoryFfi;
    } else {
      factory = sqflite.databaseFactory;
    }
    final String dbPath;
    if (overridePath != null) {
      dbPath = overridePath!;
    } else {
      final dir = await getApplicationDocumentsDirectory();
      dbPath = p.join(dir.path, 'finlog_offline_v1.db');
    }

    return factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 6,
        onCreate: (db, _) async {
          await _createSchema(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            for (final table in [
              'accounts',
              'categories',
              'contacts',
              'tags',
              'transactions',
              'budgets',
              'goals',
            ]) {
              await db.execute('ALTER TABLE $table ADD COLUMN client_id TEXT');
            }
          }
          if (oldVersion < 3) {
            await db.execute('ALTER TABLE accounts ADD COLUMN opening_balance REAL NOT NULL DEFAULT 0');
            await db.execute('ALTER TABLE transactions ADD COLUMN fee_amount REAL NOT NULL DEFAULT 0');
          }
          if (oldVersion < 4) {
            await _createDepositsTable(db);
          } else if (oldVersion < 5) {
            await db.execute('ALTER TABLE deposits ADD COLUMN auto_deduct INTEGER NOT NULL DEFAULT 0');
          }
          if (oldVersion < 6) {
            await _createLoanSettlementAllocations(db);
          }
        },
      ),
    );
  }

  Future<void> close() async {
    final d = _db;
    _db = null;
    await d?.close();
  }

  Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    await db.insert('meta', {'key': 'next_temp_id', 'value': '-1'});

    await db.execute('''
      CREATE TABLE accounts (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        currency TEXT NOT NULL DEFAULT 'BDT',
        opening_balance REAL NOT NULL DEFAULT 0,
        color TEXT,
        icon TEXT,
        exclude_from_total INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        archived_at TEXT,
        client_id TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced'
      )
    ''');

    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        kind TEXT NOT NULL,
        is_group INTEGER NOT NULL DEFAULT 0,
        parent_id INTEGER,
        icon TEXT,
        color TEXT,
        archived_at TEXT,
        client_id TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced'
      )
    ''');

    await db.execute('''
      CREATE TABLE contacts (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        kind TEXT NOT NULL DEFAULT 'PERSON',
        phone TEXT,
        email TEXT,
        notes TEXT,
        archived_at TEXT,
        client_id TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced'
      )
    ''');

    await db.execute('''
      CREATE TABLE tags (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        color TEXT,
        client_id TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced'
      )
    ''');

    await db.execute('''
      CREATE TABLE transactions (
        id INTEGER PRIMARY KEY,
        kind TEXT NOT NULL,
        amount REAL NOT NULL,
        fee_amount REAL NOT NULL DEFAULT 0,
        txn_date TEXT NOT NULL,
        account_id INTEGER NOT NULL,
        to_account_id INTEGER,
        category_id INTEGER,
        contact_id INTEGER,
        notes TEXT,
        due_date TEXT,
        loan_id INTEGER,
        created_at TEXT NOT NULL,
        client_id TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced'
      )
    ''');
    await db.execute('CREATE INDEX idx_txns_date ON transactions(txn_date DESC, id DESC)');
    await db.execute('CREATE INDEX idx_txns_account ON transactions(account_id)');
    await db.execute('CREATE INDEX idx_txns_contact ON transactions(contact_id)');
    await db.execute('CREATE INDEX idx_txns_loan ON transactions(loan_id)');

    await _createLoanSettlementAllocations(db);

    await db.execute('''
      CREATE TABLE transaction_tags (
        transaction_id INTEGER NOT NULL,
        tag_id INTEGER NOT NULL,
        PRIMARY KEY (transaction_id, tag_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE budgets (
        id INTEGER PRIMARY KEY,
        category_id INTEGER NOT NULL,
        amount REAL NOT NULL,
        alert_threshold INTEGER NOT NULL DEFAULT 80,
        rollover INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1,
        client_id TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced'
      )
    ''');

    await db.execute('''
      CREATE TABLE goals (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        target_amount REAL NOT NULL,
        account_id INTEGER,
        saved_amount REAL NOT NULL DEFAULT 0,
        target_date TEXT,
        color TEXT,
        icon TEXT,
        achieved_at TEXT,
        client_id TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced'
      )
    ''');

    await db.execute('''
      CREATE TABLE sync_outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        entity TEXT NOT NULL,
        action TEXT NOT NULL,
        entity_id INTEGER NOT NULL,
        payload TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        error_message TEXT,
        created_at TEXT NOT NULL
      )
    ''');
    await _createDepositsTable(db);
  }

  Future<void> _createDepositsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS deposits (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT NOT NULL DEFAULT 'DPS',
        institution TEXT,
        principal REAL NOT NULL DEFAULT 0,
        monthly_installment REAL,
        profit_rate REAL,
        start_date TEXT NOT NULL,
        maturity_date TEXT,
        maturity_amount REAL,
        account_id INTEGER,
        auto_deduct INTEGER NOT NULL DEFAULT 0,
        notes TEXT,
        is_active INTEGER NOT NULL DEFAULT 1,
        client_id TEXT,
        sync_status TEXT NOT NULL DEFAULT 'synced'
      )
    ''');
  }

  Future<void> _createLoanSettlementAllocations(Database db) async {
    await db.execute('''
      CREATE TABLE loan_settlement_allocations (
        settlement_id INTEGER NOT NULL,
        loan_id INTEGER NOT NULL,
        amount REAL NOT NULL,
        PRIMARY KEY (settlement_id, loan_id)
      )
    ''');
    await db.execute('CREATE INDEX idx_loan_allocations_loan ON loan_settlement_allocations(loan_id)');
  }

  Future<void> clearAllData() async {
    final d = await db;
    await d.transaction((txn) async {
      for (final table in [
        'transaction_tags',
        'loan_settlement_allocations',
        'transactions',
        'budgets',
        'goals',
        'deposits',
        'accounts',
        'categories',
        'contacts',
        'tags',
        'sync_outbox',
      ]) {
        await txn.delete(table);
      }
      await txn.insert(
        'meta',
        {'key': 'next_temp_id', 'value': '-1'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  Future<int> _allocateTempId(DatabaseExecutor txn) async {
    final rows = await txn.query('meta', where: 'key = ?', whereArgs: ['next_temp_id']);
    final current = rows.isEmpty ? -1 : (int.tryParse(rows.first['value'] as String) ?? -1);
    final next = current - 1;
    await txn.insert(
      'meta',
      {'key': 'next_temp_id', 'value': next.toString()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return current;
  }

  // ── Outbox Management & Coalescing ─────────────────────────────────────────

  Future<void> _enqueueMutation(
    DatabaseExecutor txn, {
    required String entity,
    required String action,
    required int entityId,
    required Map<String, dynamic> payload,
  }) async {
    final now = DateTime.now().toIso8601String();
    // Coalesce updates/deletes on un-synced locally-created items (entityId < 0)
    if (entityId < 0 && action == 'update') {
      final existing = await txn.query(
        'sync_outbox',
        where: 'entity = ? AND entity_id = ? AND action = ?',
        whereArgs: [entity, entityId, 'create'],
      );
      if (existing.isNotEmpty) {
        final prevPayload = Map<String, dynamic>.from(
          jsonDecode(existing.first['payload'] as String) as Map<String, dynamic>,
        );
        final merged = Map<String, dynamic>.from(payload);
        if (prevPayload['clientId'] != null && merged['clientId'] == null) {
          merged['clientId'] = prevPayload['clientId'];
        }
        await txn.update(
          'sync_outbox',
          {
            'payload': jsonEncode(merged),
            'status': 'pending',
            'error_message': null,
          },
          where: 'id = ?',
          whereArgs: [existing.first['id']],
        );
        return;
      }
    }

    if (entityId < 0 && action == 'delete') {
      await txn.delete(
        'sync_outbox',
        where: 'entity = ? AND entity_id = ?',
        whereArgs: [entity, entityId],
      );
      return;
    }

    // Coalesce repeated updates to the same server entity while offline
    if (entityId > 0 && action == 'update') {
      final existing = await txn.query(
        'sync_outbox',
        where: 'entity = ? AND entity_id = ? AND action = ? AND status = ?',
        whereArgs: [entity, entityId, 'update', 'pending'],
      );
      if (existing.isNotEmpty) {
        final prevPayload = Map<String, dynamic>.from(
          jsonDecode(existing.first['payload'] as String) as Map<String, dynamic>,
        );
        final merged = Map<String, dynamic>.from(payload);
        if (prevPayload['clientId'] != null && merged['clientId'] == null) {
          merged['clientId'] = prevPayload['clientId'];
        }
        await txn.update(
          'sync_outbox',
          {
            'payload': jsonEncode(merged),
            'status': 'pending',
            'error_message': null,
          },
          where: 'id = ?',
          whereArgs: [existing.first['id']],
        );
        return;
      }
    }

    await txn.insert('sync_outbox', {
      'entity': entity,
      'action': action,
      'entity_id': entityId,
      'payload': jsonEncode(payload),
      'status': 'pending',
      'error_message': null,
      'created_at': now,
    });
  }

  Future<List<OutboxItem>> listOutbox() async {
    final d = await db;
    final rows = await d.query('sync_outbox', orderBy: 'id ASC');
    return rows
        .map(
          (r) => OutboxItem(
            id: r['id'] as int,
            entity: r['entity'] as String,
            action: r['action'] as String,
            entityId: r['entity_id'] as int,
            payload: (jsonDecode(r['payload'] as String) as Map<String, dynamic>),
            status: r['status'] as String,
            errorMessage: r['error_message'] as String?,
            createdAt: r['created_at'] as String,
          ),
        )
        .toList();
  }

  Future<void> removeOutboxItem(int id) async {
    final d = await db;
    await d.delete('sync_outbox', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> markOutboxFailed(int id, String message) async {
    final d = await db;
    await d.update(
      'sync_outbox',
      {'status': 'failed', 'error_message': message},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> retryAllFailedOutbox() async {
    final d = await db;
    await d.update(
      'sync_outbox',
      {'status': 'pending', 'error_message': null},
      where: 'status = ?',
      whereArgs: ['failed'],
    );
  }

  Future<void> markEntitySynced(String table, int id) async {
    final d = await db;
    await d.update(table, {'sync_status': 'synced'}, where: 'id = ?', whereArgs: [id]);
  }

  /// Atomically replaces a negative local temporary ID with its newly assigned server ID
  /// across the primary table, relational foreign keys, and queued outbox JSON payloads!
  Future<void> remapTempId({
    required String entity,
    required int tempId,
    required int serverId,
  }) async {
    if (tempId == serverId) return;
    final d = await db;
    await d.transaction((txn) async {
      switch (entity) {
        case 'account':
          await txn.update('accounts', {'id': serverId, 'sync_status': 'synced'},
              where: 'id = ?', whereArgs: [tempId]);
          await txn.update('transactions', {'account_id': serverId},
              where: 'account_id = ?', whereArgs: [tempId]);
          await txn.update('transactions', {'to_account_id': serverId},
              where: 'to_account_id = ?', whereArgs: [tempId]);
          await txn.update('goals', {'account_id': serverId},
              where: 'account_id = ?', whereArgs: [tempId]);
          await txn.update('deposits', {'account_id': serverId},
              where: 'account_id = ?', whereArgs: [tempId]);
          break;
        case 'category':
          await txn.update('categories', {'id': serverId, 'sync_status': 'synced'},
              where: 'id = ?', whereArgs: [tempId]);
          await txn.update('categories', {'parent_id': serverId},
              where: 'parent_id = ?', whereArgs: [tempId]);
          await txn.update('transactions', {'category_id': serverId},
              where: 'category_id = ?', whereArgs: [tempId]);
          await txn.update('budgets', {'category_id': serverId},
              where: 'category_id = ?', whereArgs: [tempId]);
          break;
        case 'contact':
          await txn.update('contacts', {'id': serverId, 'sync_status': 'synced'},
              where: 'id = ?', whereArgs: [tempId]);
          await txn.update('transactions', {'contact_id': serverId},
              where: 'contact_id = ?', whereArgs: [tempId]);
          break;
        case 'tag':
          await txn.update('tags', {'id': serverId, 'sync_status': 'synced'},
              where: 'id = ?', whereArgs: [tempId]);
          await txn.update('transaction_tags', {'tag_id': serverId},
              where: 'tag_id = ?', whereArgs: [tempId]);
          break;
        case 'transaction':
          await txn.update('transactions', {'id': serverId, 'sync_status': 'synced'},
              where: 'id = ?', whereArgs: [tempId]);
          await txn.update('transactions', {'loan_id': serverId},
              where: 'loan_id = ?', whereArgs: [tempId]);
          await txn.update('loan_settlement_allocations', {'settlement_id': serverId},
              where: 'settlement_id = ?', whereArgs: [tempId]);
          await txn.update('loan_settlement_allocations', {'loan_id': serverId},
              where: 'loan_id = ?', whereArgs: [tempId]);
          await txn.update('transaction_tags', {'transaction_id': serverId},
              where: 'transaction_id = ?', whereArgs: [tempId]);
          break;
        case 'budget':
          await txn.update('budgets', {'id': serverId, 'sync_status': 'synced'},
              where: 'id = ?', whereArgs: [tempId]);
          break;
        case 'goal':
          await txn.update('goals', {'id': serverId, 'sync_status': 'synced'},
              where: 'id = ?', whereArgs: [tempId]);
          break;
        case 'deposit':
          await txn.update('deposits', {'id': serverId, 'sync_status': 'synced'},
              where: 'id = ?', whereArgs: [tempId]);
          break;
      }

      // Rewrite remaining outbox items that reference tempId
      final outboxRows = await txn.query('sync_outbox');
      for (final row in outboxRows) {
        final outboxId = row['id'] as int;
        final rowEntity = row['entity'] as String;
        var rowEntityId = row['entity_id'] as int;
        final payload = Map<String, dynamic>.from(
          jsonDecode(row['payload'] as String) as Map<String, dynamic>,
        );
        var changed = false;

        if (rowEntity == entity && rowEntityId == tempId) {
          rowEntityId = serverId;
          changed = true;
        }

        void remapField(String key, String targetEntity) {
          if (entity == targetEntity && payload[key] == tempId) {
            payload[key] = serverId;
            changed = true;
          }
        }

        remapField('accountId', 'account');
        remapField('toAccountId', 'account');
        remapField('categoryId', 'category');
        remapField('parentId', 'category');
        remapField('contactId', 'contact');
        remapField('loanId', 'transaction');

        if (entity == 'transaction' && payload['loanAllocations'] is List) {
          final allocations = (payload['loanAllocations'] as List)
              .map((allocation) => Map<String, dynamic>.from(allocation as Map))
              .toList();
          for (final allocation in allocations) {
            if (allocation['loanId'] == tempId) {
              allocation['loanId'] = serverId;
              changed = true;
            }
          }
          payload['loanAllocations'] = allocations;
        }

        if (entity == 'tag' && payload['tagIds'] is List) {
          final list = (payload['tagIds'] as List).map((e) => (e as num).toInt()).toList();
          final idx = list.indexOf(tempId);
          if (idx != -1) {
            list[idx] = serverId;
            payload['tagIds'] = list;
            changed = true;
          }
        }

        if (changed) {
          await txn.update(
            'sync_outbox',
            {
              'entity_id': rowEntityId,
              'payload': jsonEncode(payload),
            },
            where: 'id = ?',
            whereArgs: [outboxId],
          );
        }
      }
    });
  }

  // ── Local Ledger Calculations (Exact Parity with Finlog Backend) ───────────

  Future<Map<int, double>> computeAccountBalances([DatabaseExecutor? exec]) async {
    final d = exec ?? await db;
    final accRows = await d.rawQuery('SELECT id, opening_balance FROM accounts');
    final rows = await d.rawQuery('''
      SELECT account_id, to_account_id, kind, amount, fee_amount FROM transactions
    ''');
    final balances = <int, double>{};
    void add(int id, double delta) {
      balances[id] = (balances[id] ?? 0.0) + delta;
    }

    for (final a in accRows) {
      final ob = (a['opening_balance'] as num?)?.toDouble() ?? 0.0;
      if (ob != 0.0) add(a['id'] as int, ob);
    }

    for (final r in rows) {
      final accountId = r['account_id'] as int;
      final toAccountId = r['to_account_id'] as int?;
      final kind = TxnKind.fromString(r['kind'] as String?);
      final amount = (r['amount'] as num).toDouble();
      final fee = (r['fee_amount'] as num?)?.toDouble() ?? 0.0;

      if (kind.isInflow) {
        add(accountId, amount);
      } else {
        add(accountId, -amount);
      }
      if (fee > 0) {
        add(accountId, -fee);
      }
      if (kind == TxnKind.TRANSFER && toAccountId != null) {
        add(toAccountId, amount);
      }
    }
    return balances;
  }

  Map<int, String> _buildCategoryPaths(List<Map<String, Object?>> rows) {
    final byId = {for (final r in rows) (r['id'] as int): r};
    final paths = <int, String>{};
    for (final r in rows) {
      final id = r['id'] as int;
      final parts = <String>[];
      Map<String, Object?>? cur = r;
      var guard = 0;
      while (cur != null && guard++ < 10) {
        parts.insert(0, cur['name'] as String);
        final pid = cur['parent_id'] as int?;
        cur = pid != null ? byId[pid] : null;
      }
      paths[id] = parts.join(' › ');
    }
    return paths;
  }

  List<int> _subtreeIds(List<Map<String, Object?>> cats, int rootId) {
    final children = <int, List<int>>{};
    for (final c in cats) {
      final pid = c['parent_id'] as int?;
      if (pid != null) {
        (children[pid] ??= []).add(c['id'] as int);
      }
    }
    final out = <int>[];
    final stack = <int>[rootId];
    while (stack.isNotEmpty) {
      final cur = stack.removeLast();
      out.add(cur);
      final kids = children[cur];
      if (kids != null) stack.addAll(kids);
    }
    return out;
  }

  // ── Accounts CRUD (Local-First) ────────────────────────────────────────────

  Future<List<AccountModel>> listAccounts({bool includeArchived = false}) async {
    final d = await db;
    final balances = await computeAccountBalances(d);
    final rows = await d.query(
      'accounts',
      where: includeArchived ? null : 'archived_at IS NULL',
      orderBy: 'sort_order ASC, name ASC',
    );
    return rows.map((r) {
      final id = r['id'] as int;
      return AccountModel(
        id: id,
        name: r['name'] as String,
        type: AccountType.fromString(r['type'] as String?),
        currency: (r['currency'] as String?) ?? 'BDT',
        openingBalance: (r['opening_balance'] as num?)?.toDouble() ?? 0.0,
        color: r['color'] as String?,
        icon: r['icon'] as String?,
        excludeFromTotal: (r['exclude_from_total'] as int? ?? 0) == 1,
        sortOrder: (r['sort_order'] as int?) ?? 0,
        archivedAt: r['archived_at'] as String?,
        balance: balances[id] ?? 0.0,
        syncStatus: (r['sync_status'] as String?) ?? 'synced',
      );
    }).toList();
  }

  Future<int> saveAccount({
    int? id,
    required String name,
    required AccountType type,
    String currency = 'BDT',
    double openingBalance = 0,
    String? color,
    String? icon,
    bool excludeFromTotal = false,
    int sortOrder = 0,
  }) async {
    final d = await db;
    final payload = {
      'name': name.trim(),
      'type': type.name,
      'currency': currency.trim().toUpperCase(),
      'openingBalance': openingBalance.toStringAsFixed(2),
      'color': color,
      'icon': icon,
      'excludeFromTotal': excludeFromTotal,
      'sortOrder': sortOrder,
    };

    return d.transaction((txn) async {
      if (id == null) {
        final tempId = await _allocateTempId(txn);
        final clientId = _uuid.v4();
        await txn.insert('accounts', {
          'id': tempId,
          'name': name.trim(),
          'type': type.name,
          'currency': currency.trim().toUpperCase(),
          'opening_balance': openingBalance,
          'color': color,
          'icon': icon,
          'exclude_from_total': excludeFromTotal ? 1 : 0,
          'sort_order': sortOrder,
          'archived_at': null,
          'client_id': clientId,
          'sync_status': 'pending_create',
        });
        await _enqueueMutation(
          txn,
          entity: 'account',
          action: 'create',
          entityId: tempId,
          payload: {...payload, 'clientId': clientId},
        );
        return tempId;
      } else {
        await txn.update(
          'accounts',
          {
            'name': name.trim(),
            'type': type.name,
            'currency': currency.trim().toUpperCase(),
            'opening_balance': openingBalance,
            'color': color,
            'icon': icon,
            'exclude_from_total': excludeFromTotal ? 1 : 0,
            'sort_order': sortOrder,
            'sync_status': id < 0 ? 'pending_create' : 'pending_update',
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await _enqueueMutation(
          txn,
          entity: 'account',
          action: 'update',
          entityId: id,
          payload: payload,
        );
        return id;
      }
    });
  }

  Future<void> deleteOrArchiveAccount(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      final usage = _count(await txn.rawQuery(
        'SELECT COUNT(*) FROM transactions WHERE account_id = ? OR to_account_id = ?',
        [id, id],
      ));
      if (usage > 0 && id < 0) {
        throw StateError('This item is used by unsynced transactions. Sync first, then archive it.');
      }
      if (usage > 0) {
        await txn.update(
          'accounts',
          {
            'archived_at': DateTime.now().toIso8601String(),
            'sync_status': 'pending_delete',
          },
          where: 'id = ?',
          whereArgs: [id],
        );
      } else {
        await txn.delete('accounts', where: 'id = ?', whereArgs: [id]);
      }
      await _enqueueMutation(
        txn,
        entity: 'account',
        action: 'delete',
        entityId: id,
        payload: {'id': id},
      );
    });
  }

  // ── Categories CRUD (Local-First) ──────────────────────────────────────────

  Future<List<CategoryModel>> listCategories({
    CategoryKind? kind,
    bool includeArchived = false,
  }) async {
    final d = await db;
    final allRows = await d.query('categories', orderBy: 'name ASC');
    final paths = _buildCategoryPaths(allRows);
    final countRows = await d.rawQuery(
      'SELECT category_id, COUNT(*) AS cnt FROM transactions WHERE category_id IS NOT NULL GROUP BY category_id',
    );
    final counts = {
      for (final r in countRows) (r['category_id'] as int): (r['cnt'] as int),
    };

    return allRows
        .where((r) => includeArchived || r['archived_at'] == null)
        .where((r) => kind == null || r['kind'] == kind.name)
        .map((r) {
          final id = r['id'] as int;
          return CategoryModel(
            id: id,
            name: r['name'] as String,
            kind: CategoryKind.fromString(r['kind'] as String?),
            isGroup: (r['is_group'] as int? ?? 0) == 1,
            parentId: r['parent_id'] as int?,
            icon: r['icon'] as String?,
            color: r['color'] as String?,
            archivedAt: r['archived_at'] as String?,
            path: paths[id] ?? (r['name'] as String),
            transactionCount: counts[id] ?? 0,
            syncStatus: (r['sync_status'] as String?) ?? 'synced',
          );
        })
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  }

  Future<int> saveCategory({
    int? id,
    required String name,
    required CategoryKind kind,
    bool isGroup = false,
    int? parentId,
    String? color,
    String? icon,
  }) async {
    final d = await db;
    final payload = {
      'name': name.trim(),
      'kind': kind.name,
      'isGroup': isGroup,
      'parentId': parentId,
      'color': color,
      'icon': icon,
    };
    return d.transaction((txn) async {
      if (id == null) {
        final tempId = await _allocateTempId(txn);
        final clientId = _uuid.v4();
        await txn.insert('categories', {
          'id': tempId,
          'name': name.trim(),
          'kind': kind.name,
          'is_group': isGroup ? 1 : 0,
          'parent_id': parentId,
          'color': color,
          'icon': icon,
          'archived_at': null,
          'client_id': clientId,
          'sync_status': 'pending_create',
        });
        await _enqueueMutation(
          txn,
          entity: 'category',
          action: 'create',
          entityId: tempId,
          payload: {...payload, 'clientId': clientId},
        );
        return tempId;
      } else {
        await txn.update(
          'categories',
          {
            'name': name.trim(),
            'kind': kind.name,
            'is_group': isGroup ? 1 : 0,
            'parent_id': parentId,
            'color': color,
            'icon': icon,
            'sync_status': id < 0 ? 'pending_create' : 'pending_update',
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await _enqueueMutation(
          txn,
          entity: 'category',
          action: 'update',
          entityId: id,
          payload: payload,
        );
        return id;
      }
    });
  }

  Future<void> deleteCategory(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      final usage = _count(
          await txn.rawQuery('SELECT COUNT(*) FROM transactions WHERE category_id = ?', [id]));
      if (usage > 0 && id < 0) {
        throw StateError('This item is used by unsynced transactions. Sync first, then archive it.');
      }
      if (usage > 0) {
        await txn.update(
          'categories',
          {'archived_at': DateTime.now().toIso8601String(), 'sync_status': 'pending_delete'},
          where: 'id = ?',
          whereArgs: [id],
        );
      } else {
        await txn.delete('categories', where: 'id = ?', whereArgs: [id]);
      }
      await _enqueueMutation(
        txn,
        entity: 'category',
        action: 'delete',
        entityId: id,
        payload: {'id': id},
      );
    });
  }

  // ── Contacts & Debts/Loans (Local-First) ───────────────────────────────────

  Future<Map<int, DebtSummary>> _computeDebtSummaries([DatabaseExecutor? exec]) async {
    final d = exec ?? await db;
    final rows = await d.rawQuery('''
      SELECT contact_id, kind, SUM(amount) AS total, COUNT(*) AS cnt
      FROM transactions
      WHERE contact_id IS NOT NULL
      GROUP BY contact_id, kind
    ''');
    final byContact = <int, Map<TxnKind, double>>{};
    final counts = <int, int>{};
    for (final r in rows) {
      final cid = r['contact_id'] as int;
      final kind = TxnKind.fromString(r['kind'] as String?);
      final sum = (r['total'] as num?)?.toDouble() ?? 0.0;
      final cnt = (r['cnt'] as int?) ?? 0;
      (byContact[cid] ??= {})[kind] = sum;
      counts[cid] = (counts[cid] ?? 0) + cnt;
    }

    final result = <int, DebtSummary>{};
    for (final entry in byContact.entries) {
      final m = entry.value;
      final lent = m[TxnKind.LEND] ?? 0.0;
      final collected = m[TxnKind.COLLECT] ?? 0.0;
      final borrowed = m[TxnKind.BORROW] ?? 0.0;
      final repaid = m[TxnKind.REPAY] ?? 0.0;
      final outLent = math.max(0.0, lent - collected);
      final outBorrowed = math.max(0.0, borrowed - repaid);
      final net = outLent - outBorrowed;
      result[entry.key] = DebtSummary(
        totalLent: lent,
        totalCollected: collected,
        outstandingLent: outLent,
        totalBorrowed: borrowed,
        totalRepaid: repaid,
        outstandingBorrowed: outBorrowed,
        net: net,
        status: net > 0.0001
            ? 'they_owe'
            : net < -0.0001
                ? 'you_owe'
                : 'settled',
        transactionCount: counts[entry.key] ?? 0,
      );
    }
    return result;
  }

  Future<List<ContactModel>> listContacts({bool includeArchived = false}) async {
    final d = await db;
    final debts = await _computeDebtSummaries(d);
    final rows = await d.query(
      'contacts',
      where: includeArchived ? null : 'archived_at IS NULL',
      orderBy: 'name ASC',
    );
    return rows.map((r) {
      final id = r['id'] as int;
      return ContactModel(
        id: id,
        name: r['name'] as String,
        kind: ContactKind.fromString(r['kind'] as String?),
        phone: r['phone'] as String?,
        email: r['email'] as String?,
        notes: r['notes'] as String?,
        archivedAt: r['archived_at'] as String?,
        debt: debts[id] ?? const DebtSummary(),
        syncStatus: (r['sync_status'] as String?) ?? 'synced',
      );
    }).toList();
  }

  Future<int> saveContact({
    int? id,
    required String name,
    ContactKind kind = ContactKind.PERSON,
    String? phone,
    String? email,
    String? notes,
  }) async {
    final d = await db;
    final cleanPhone = (phone?.trim().isEmpty ?? true) ? null : phone!.trim();
    final cleanEmail = (email?.trim().isEmpty ?? true) ? null : email!.trim();
    final cleanNotes = (notes?.trim().isEmpty ?? true) ? null : notes!.trim();
    final payload = {
      'name': name.trim(),
      'kind': kind.name,
      'phone': cleanPhone,
      'email': cleanEmail,
      'notes': cleanNotes,
    };
    return d.transaction((txn) async {
      if (id == null) {
        final tempId = await _allocateTempId(txn);
        final clientId = _uuid.v4();
        await txn.insert('contacts', {
          'id': tempId,
          'name': name.trim(),
          'kind': kind.name,
          'phone': cleanPhone,
          'email': cleanEmail,
          'notes': cleanNotes,
          'archived_at': null,
          'client_id': clientId,
          'sync_status': 'pending_create',
        });
        await _enqueueMutation(
          txn,
          entity: 'contact',
          action: 'create',
          entityId: tempId,
          payload: {...payload, 'clientId': clientId},
        );
        return tempId;
      } else {
        await txn.update(
          'contacts',
          {
            'name': name.trim(),
            'kind': kind.name,
            'phone': cleanPhone,
            'email': cleanEmail,
            'notes': cleanNotes,
            'sync_status': id < 0 ? 'pending_create' : 'pending_update',
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await _enqueueMutation(
          txn,
          entity: 'contact',
          action: 'update',
          entityId: id,
          payload: payload,
        );
        return id;
      }
    });
  }

  Future<void> deleteContact(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      final usage = _count(
          await txn.rawQuery('SELECT COUNT(*) FROM transactions WHERE contact_id = ?', [id]));
      if (usage > 0 && id < 0) {
        throw StateError('This item is used by unsynced transactions. Sync first, then archive it.');
      }
      if (usage > 0) {
        await txn.update(
          'contacts',
          {'archived_at': DateTime.now().toIso8601String(), 'sync_status': 'pending_delete'},
          where: 'id = ?',
          whereArgs: [id],
        );
      } else {
        await txn.delete('contacts', where: 'id = ?', whereArgs: [id]);
      }
      await _enqueueMutation(
        txn,
        entity: 'contact',
        action: 'delete',
        entityId: id,
        payload: {'id': id},
      );
    });
  }

  Future<List<LoanModel>> listLoans({int? contactId, bool openOnly = false}) async {
    final d = await db;
    final whereParts = <String>["t.kind IN ('BORROW', 'LEND')"];
    final args = <Object?>[];
    if (contactId != null) {
      whereParts.add('t.contact_id = ?');
      args.add(contactId);
    }

    final rows = await d.rawQuery('''
      SELECT t.*, c.name AS contact_name, a.name AS account_name
      FROM transactions t
      LEFT JOIN contacts c ON c.id = t.contact_id
      LEFT JOIN accounts a ON a.id = t.account_id
      WHERE ${whereParts.join(' AND ')}
      ORDER BY COALESCE(t.due_date, '9999-12-31') ASC, t.txn_date DESC
    ''', args);

    final settledRows = await d.rawQuery('''
      SELECT loan_id, SUM(amount) AS settled
      FROM transactions
      WHERE loan_id IS NOT NULL
      GROUP BY loan_id
    ''');
    final settledMap = {
      for (final r in settledRows)
        (r['loan_id'] as int): (r['settled'] as num?)?.toDouble() ?? 0.0,
    };
    final allocatedRows = await d.rawQuery('''
      SELECT loan_id, SUM(amount) AS settled
      FROM loan_settlement_allocations
      GROUP BY loan_id
    ''');
    for (final row in allocatedRows) {
      final loanId = row['loan_id'] as int;
      settledMap[loanId] = (settledMap[loanId] ?? 0.0) + ((row['settled'] as num?)?.toDouble() ?? 0.0);
    }

    final today = Formatters.todayIso();
    final loans = rows.map((r) {
      final id = r['id'] as int;
      final amt = (r['amount'] as num).toDouble();
      final settled = settledMap[id] ?? 0.0;
      final outstanding = math.max(0.0, amt - settled);
      final due = r['due_date'] as String?;
      final isSettled = outstanding <= 0.0001;
      final isOverdue = !isSettled && due != null && due.compareTo(today) < 0;
      return LoanModel(
        id: id,
        kind: TxnKind.fromString(r['kind'] as String?),
        amount: amt,
        settled: settled,
        outstanding: outstanding,
        txnDate: r['txn_date'] as String,
        dueDate: due,
        accountId: r['account_id'] as int,
        accountName: r['account_name'] as String?,
        contactId: (r['contact_id'] as int?) ?? 0,
        contactName: (r['contact_name'] as String?) ?? 'Contact',
        notes: r['notes'] as String?,
        isSettled: isSettled,
        isOverdue: isOverdue,
        syncStatus: (r['sync_status'] as String?) ?? 'synced',
      );
    }).toList();

    return openOnly ? loans.where((l) => !l.isSettled).toList() : loans;
  }

  // ── Tags CRUD ──────────────────────────────────────────────────────────────

  Future<List<TagModel>> listTags() async {
    final d = await db;
    final rows = await d.rawQuery('''
      SELECT t.*, COUNT(tt.transaction_id) AS cnt
      FROM tags t
      LEFT JOIN transaction_tags tt ON tt.tag_id = t.id
      GROUP BY t.id
      ORDER BY t.name ASC
    ''');
    return rows
        .map(
          (r) => TagModel(
            id: r['id'] as int,
            name: r['name'] as String,
            color: r['color'] as String?,
            transactionCount: (r['cnt'] as int?) ?? 0,
            syncStatus: (r['sync_status'] as String?) ?? 'synced',
          ),
        )
        .toList();
  }

  Future<int> saveTag({int? id, required String name, String? color}) async {
    final d = await db;
    final clean = name.trim().replaceFirst(RegExp(r'^#+'), '').trim();
    final payload = {'name': clean, 'color': color};
    return d.transaction((txn) async {
      if (id == null) {
        final tempId = await _allocateTempId(txn);
        final clientId = _uuid.v4();
        await txn.insert('tags', {
          'id': tempId,
          'name': clean,
          'color': color,
          'client_id': clientId,
          'sync_status': 'pending_create',
        });
        await _enqueueMutation(
          txn,
          entity: 'tag',
          action: 'create',
          entityId: tempId,
          payload: {...payload, 'clientId': clientId},
        );
        return tempId;
      } else {
        await txn.update(
          'tags',
          {
            'name': clean,
            'color': color,
            'sync_status': id < 0 ? 'pending_create' : 'pending_update',
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await _enqueueMutation(
          txn,
          entity: 'tag',
          action: 'update',
          entityId: id,
          payload: payload,
        );
        return id;
      }
    });
  }

  // ── Transactions CRUD (Local-First) ────────────────────────────────────────

  Future<List<TransactionModel>> listTransactions({
    String scope = 'all', // 'all' | 'standard' | 'debt'
    TxnKind? kind,
    int? accountId,
    int? categoryId,
    int? contactId,
    String? search,
    String? fromDate,
    String? toDate,
    int limit = 300,
  }) async {
    final d = await db;
    final catRows = await d.query('categories');
    final catPaths = _buildCategoryPaths(catRows);

    final where = <String>['1 = 1'];
    final args = <Object?>[];

    if (scope == 'standard') {
      where.add("t.kind IN ('INCOME', 'EXPENSE', 'TRANSFER')");
    } else if (scope == 'debt') {
      where.add("t.kind IN ('BORROW', 'LEND', 'REPAY', 'COLLECT')");
    }
    if (kind != null) {
      where.add('t.kind = ?');
      args.add(kind.name);
    }
    if (accountId != null) {
      where.add('(t.account_id = ? OR t.to_account_id = ?)');
      args.addAll([accountId, accountId]);
    }
    if (categoryId != null) {
      final subIds = _subtreeIds(catRows, categoryId);
      final placeholders = List.filled(subIds.length, '?').join(',');
      where.add('t.category_id IN ($placeholders)');
      args.addAll(subIds);
    }
    if (contactId != null) {
      where.add('t.contact_id = ?');
      args.add(contactId);
    }
    if (fromDate != null && fromDate.isNotEmpty) {
      where.add('t.txn_date >= ?');
      args.add(fromDate);
    }
    if (toDate != null && toDate.isNotEmpty) {
      where.add('t.txn_date <= ?');
      args.add(toDate);
    }
    if (search != null && search.trim().isNotEmpty) {
      final q = '%${search.trim().toLowerCase()}%';
      where.add(
        '(LOWER(COALESCE(t.notes, \'\')) LIKE ? OR LOWER(COALESCE(cat.name, \'\')) LIKE ? OR LOWER(COALESCE(con.name, \'\')) LIKE ? OR LOWER(COALESCE(acc.name, \'\')) LIKE ?)',
      );
      args.addAll([q, q, q, q]);
    }

    final rows = await d.rawQuery('''
      SELECT
        t.*,
        acc.name AS account_name,
        acc.color AS account_color,
        toacc.name AS to_account_name,
        cat.name AS category_name,
        cat.color AS category_color,
        con.name AS contact_name
      FROM transactions t
      LEFT JOIN accounts acc ON acc.id = t.account_id
      LEFT JOIN accounts toacc ON toacc.id = t.to_account_id
      LEFT JOIN categories cat ON cat.id = t.category_id
      LEFT JOIN contacts con ON con.id = t.contact_id
      WHERE ${where.join(' AND ')}
      ORDER BY t.txn_date DESC, ABS(t.id) DESC
      LIMIT ?
    ''', [...args, limit]);

    if (rows.isEmpty) return const [];

    final tagLinks = await d.rawQuery('''
      SELECT tt.transaction_id, tg.id, tg.name, tg.color, tg.sync_status
      FROM transaction_tags tt
      JOIN tags tg ON tg.id = tt.tag_id
    ''');
    final tagsByTxn = <int, List<TagModel>>{};
    for (final tl in tagLinks) {
      final tid = tl['transaction_id'] as int;
      (tagsByTxn[tid] ??= []).add(
        TagModel(
          id: tl['id'] as int,
          name: tl['name'] as String,
          color: tl['color'] as String?,
          syncStatus: (tl['sync_status'] as String?) ?? 'synced',
        ),
      );
    }

    final allocationLinks = await d.query('loan_settlement_allocations');
    final allocationsByTxn = <int, List<LoanAllocationModel>>{};
    for (final allocation in allocationLinks) {
      final settlementId = allocation['settlement_id'] as int;
      (allocationsByTxn[settlementId] ??= []).add(
        LoanAllocationModel(
          loanId: allocation['loan_id'] as int,
          amount: (allocation['amount'] as num).toDouble(),
        ),
      );
    }

    return rows.map((r) {
      final id = r['id'] as int;
      final cid = r['category_id'] as int?;
      return TransactionModel(
        id: id,
        kind: TxnKind.fromString(r['kind'] as String?),
        amount: (r['amount'] as num).toDouble(),
        feeAmount: (r['fee_amount'] as num?)?.toDouble() ?? 0.0,
        txnDate: r['txn_date'] as String,
        accountId: r['account_id'] as int,
        toAccountId: r['to_account_id'] as int?,
        categoryId: cid,
        contactId: r['contact_id'] as int?,
        notes: r['notes'] as String?,
        dueDate: r['due_date'] as String?,
        loanId: r['loan_id'] as int?,
        settlementAllocations: allocationsByTxn[id] ?? const [],
        createdAt: r['created_at'] as String,
        accountName: r['account_name'] as String?,
        accountColor: r['account_color'] as String?,
        toAccountName: r['to_account_name'] as String?,
        categoryName: r['category_name'] as String?,
        categoryPath: cid != null ? catPaths[cid] : null,
        categoryColor: r['category_color'] as String?,
        contactName: r['contact_name'] as String?,
        tags: tagsByTxn[id] ?? const [],
        syncStatus: (r['sync_status'] as String?) ?? 'synced',
      );
    }).toList();
  }

  Future<int> saveTransaction({
    int? id,
    required TxnKind kind,
    required double amount,
    double feeAmount = 0,
    required String txnDate,
    required int accountId,
    int? toAccountId,
    int? categoryId,
    int? contactId,
    String? notes,
    String? dueDate,
    int? loanId,
    List<LoanAllocationModel> loanAllocations = const [],
    List<int> tagIds = const [],
  }) async {
    final d = await db;
    final cleanFee = feeAmount < 0 ? 0.0 : feeAmount;
    final cleanDate = Formatters.dateOnly(txnDate);
    final cleanDue = (kind == TxnKind.BORROW || kind == TxnKind.LEND) &&
            dueDate != null &&
            dueDate.trim().isNotEmpty
        ? Formatters.dateOnly(dueDate)
        : null;
    final cleanNotes = (notes?.trim().isEmpty ?? true) ? null : notes!.trim();
    final cleanToAccount = kind == TxnKind.TRANSFER ? toAccountId : null;
    final cleanCategory =
        (kind == TxnKind.INCOME || kind == TxnKind.EXPENSE) ? categoryId : null;
    final cleanContact = kind.isDebt ? contactId : null;
    final cleanLoan =
        (kind == TxnKind.REPAY || kind == TxnKind.COLLECT) ? loanId : null;
    final cleanAllocations = (kind == TxnKind.REPAY || kind == TxnKind.COLLECT)
        ? loanAllocations
        : const <LoanAllocationModel>[];

    final payload = {
      'kind': kind.name,
      'amount': amount.toStringAsFixed(2),
      'feeAmount': cleanFee.toStringAsFixed(2),
      'txnDate': cleanDate,
      'accountId': accountId,
      'toAccountId': cleanToAccount,
      'categoryId': cleanCategory,
      'contactId': cleanContact,
      'notes': cleanNotes,
      'dueDate': cleanDue,
      'loanId': cleanLoan,
      'loanAllocations': [
        for (final allocation in cleanAllocations)
          {'loanId': allocation.loanId, 'amount': allocation.amount.toStringAsFixed(2)},
      ],
      'tagIds': tagIds,
    };

    return d.transaction((txn) async {
      final int targetId;
      if (id == null) {
        targetId = await _allocateTempId(txn);
        final clientId = _uuid.v4();
        await txn.insert('transactions', {
          'id': targetId,
          'kind': kind.name,
          'amount': amount,
          'fee_amount': cleanFee,
          'txn_date': cleanDate,
          'account_id': accountId,
          'to_account_id': cleanToAccount,
          'category_id': cleanCategory,
          'contact_id': cleanContact,
          'notes': cleanNotes,
          'due_date': cleanDue,
          'loan_id': cleanLoan,
          'created_at': DateTime.now().toIso8601String(),
          'client_id': clientId,
          'sync_status': 'pending_create',
        });
        for (final allocation in cleanAllocations) {
          await txn.insert('loan_settlement_allocations', {
            'settlement_id': targetId,
            'loan_id': allocation.loanId,
            'amount': allocation.amount,
          });
        }
        await _enqueueMutation(
          txn,
          entity: 'transaction',
          action: 'create',
          entityId: targetId,
          payload: {...payload, 'clientId': clientId},
        );
      } else {
        targetId = id;
        await txn.update(
          'transactions',
          {
            'kind': kind.name,
            'amount': amount,
            'fee_amount': cleanFee,
            'txn_date': cleanDate,
            'account_id': accountId,
            'to_account_id': cleanToAccount,
            'category_id': cleanCategory,
            'contact_id': cleanContact,
            'notes': cleanNotes,
            'due_date': cleanDue,
            'loan_id': cleanLoan,
            'sync_status': id < 0 ? 'pending_create' : 'pending_update',
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await txn.delete(
          'loan_settlement_allocations',
          where: 'settlement_id = ?',
          whereArgs: [id],
        );
        for (final allocation in cleanAllocations) {
          await txn.insert('loan_settlement_allocations', {
            'settlement_id': id,
            'loan_id': allocation.loanId,
            'amount': allocation.amount,
          });
        }
        await _enqueueMutation(
          txn,
          entity: 'transaction',
          action: 'update',
          entityId: id,
          payload: payload,
        );
      }

      await txn.delete('transaction_tags', where: 'transaction_id = ?', whereArgs: [targetId]);
      for (final tagId in tagIds.toSet()) {
        await txn.insert('transaction_tags', {
          'transaction_id': targetId,
          'tag_id': tagId,
        });
      }
      return targetId;
    });
  }

  Future<void> deleteTransaction(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.delete('transaction_tags', where: 'transaction_id = ?', whereArgs: [id]);
      await txn.delete(
        'loan_settlement_allocations',
        where: 'settlement_id = ? OR loan_id = ?',
        whereArgs: [id, id],
      );
      await txn.delete('transactions', where: 'id = ?', whereArgs: [id]);
      await _enqueueMutation(
        txn,
        entity: 'transaction',
        action: 'delete',
        entityId: id,
        payload: {'id': id},
      );
    });
  }

  // ── Budgets CRUD & Local Progress Computation ──────────────────────────────

  Future<List<BudgetModel>> listBudgets({String? monthYm}) async {
    final d = await db;
    final ym = monthYm ?? Formatters.currentMonthIso();
    final parts = ym.split('-');
    final year = int.parse(parts[0]);
    final month = int.parse(parts[1]);
    final prevDt = DateTime(year, month - 1, 1);
    final prevYm = Formatters.currentMonthIso(prevDt);

    final catRows = await d.query('categories');
    final catPaths = _buildCategoryPaths(catRows);
    final catColors = {for (final r in catRows) (r['id'] as int): r['color'] as String?};

    Future<Map<int, double>> spentForMonth(String targetYm) async {
      final rows = await d.rawQuery('''
        SELECT category_id, SUM(amount) AS total
        FROM transactions
        WHERE kind = 'EXPENSE' AND category_id IS NOT NULL AND substr(txn_date, 1, 7) = ?
        GROUP BY category_id
      ''', [targetYm]);
      return {
        for (final r in rows)
          (r['category_id'] as int): (r['total'] as num?)?.toDouble() ?? 0.0,
      };
    }

    final spent = await spentForMonth(ym);
    final prevSpent = await spentForMonth(prevYm);
    final budgetRows = await d.query('budgets');

    final list = budgetRows.map((b) {
      final id = b['id'] as int;
      final catId = b['category_id'] as int;
      final amt = (b['amount'] as num).toDouble();
      final threshold = (b['alert_threshold'] as int?) ?? 80;
      final rollover = (b['rollover'] as int? ?? 0) == 1;
      final isActive = (b['is_active'] as int? ?? 1) == 1;

      final subIds = _subtreeIds(catRows, catId);
      final used = subIds.fold<double>(0.0, (s, cid) => s + (spent[cid] ?? 0.0));
      final prevUsed = subIds.fold<double>(0.0, (s, cid) => s + (prevSpent[cid] ?? 0.0));
      final carry = rollover ? math.max(0.0, amt - prevUsed) : 0.0;
      final limit = amt + carry;
      final pct = limit > 0 ? ((used / limit) * 100).round() : 0;
      final status = pct >= 100
          ? 'exceeded'
          : pct >= threshold
              ? 'warning'
              : 'ok';

      return BudgetModel(
        id: id,
        categoryId: catId,
        categoryPath: catPaths[catId] ?? 'Category',
        categoryColor: catColors[catId],
        amount: amt,
        alertThreshold: threshold,
        rollover: rollover,
        isActive: isActive,
        carryOver: carry,
        limit: limit,
        spent: used,
        remaining: limit - used,
        percentage: pct,
        status: status,
        syncStatus: (b['sync_status'] as String?) ?? 'synced',
      );
    }).toList()
      ..sort((a, b) => a.categoryPath.compareTo(b.categoryPath));

    return list;
  }

  Future<int> saveBudget({
    int? id,
    required int categoryId,
    required double amount,
    int alertThreshold = 80,
    bool rollover = false,
    bool isActive = true,
  }) async {
    final d = await db;
    final payload = {
      'categoryId': categoryId,
      'amount': amount.toStringAsFixed(2),
      'alertThreshold': alertThreshold,
      'rollover': rollover,
      'isActive': isActive,
    };
    return d.transaction((txn) async {
      if (id == null) {
        final tempId = await _allocateTempId(txn);
        final clientId = _uuid.v4();
        await txn.insert('budgets', {
          'id': tempId,
          'category_id': categoryId,
          'amount': amount,
          'alert_threshold': alertThreshold,
          'rollover': rollover ? 1 : 0,
          'is_active': isActive ? 1 : 0,
          'client_id': clientId,
          'sync_status': 'pending_create',
        });
        await _enqueueMutation(
          txn,
          entity: 'budget',
          action: 'create',
          entityId: tempId,
          payload: {...payload, 'clientId': clientId},
        );
        return tempId;
      } else {
        await txn.update(
          'budgets',
          {
            'category_id': categoryId,
            'amount': amount,
            'alert_threshold': alertThreshold,
            'rollover': rollover ? 1 : 0,
            'is_active': isActive ? 1 : 0,
            'sync_status': id < 0 ? 'pending_create' : 'pending_update',
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await _enqueueMutation(
          txn,
          entity: 'budget',
          action: 'update',
          entityId: id,
          payload: payload,
        );
        return id;
      }
    });
  }

  Future<void> deleteBudget(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.delete('budgets', where: 'id = ?', whereArgs: [id]);
      await _enqueueMutation(
        txn,
        entity: 'budget',
        action: 'delete',
        entityId: id,
        payload: {'id': id},
      );
    });
  }

  // ── Savings Goals CRUD & Local Progress Computation ────────────────────────

  Future<List<GoalModel>> listGoals() async {
    final d = await db;
    final balances = await computeAccountBalances(d);
    final rows = await d.rawQuery('''
      SELECT g.*, a.name AS account_name
      FROM goals g
      LEFT JOIN accounts a ON a.id = g.account_id
      ORDER BY COALESCE(g.achieved_at, '9999-12-31') DESC, COALESCE(g.target_date, '9999-12-31') ASC
    ''');
    final today = Formatters.todayIso();
    final now = DateTime.now();

    return rows.map((r) {
      final id = r['id'] as int;
      final target = (r['target_amount'] as num).toDouble();
      final accId = r['account_id'] as int?;
      final saved = (r['saved_amount'] as num?)?.toDouble() ?? 0.0;
      final current = accId != null ? (balances[accId] ?? 0.0) : saved;
      final remaining = math.max(0.0, target - current);
      final pct = target > 0 ? ((current / target) * 100).round().clamp(0, 100) : 0;
      final targetDate = r['target_date'] as String?;
      final achievedAt = r['achieved_at'] as String?;

      double? monthlyNeeded;
      if (targetDate != null && remaining > 0) {
        final dt = DateTime.tryParse(targetDate);
        if (dt != null) {
          final monthsLeft = (dt.year - now.year) * 12 + (dt.month - now.month);
          if (monthsLeft > 0) monthlyNeeded = remaining / monthsLeft;
        }
      }

      return GoalModel(
        id: id,
        name: r['name'] as String,
        targetAmount: target,
        accountId: accId,
        accountName: r['account_name'] as String?,
        savedAmount: saved,
        targetDate: targetDate,
        color: r['color'] as String?,
        icon: r['icon'] as String?,
        achievedAt: achievedAt,
        current: current,
        remaining: remaining,
        percentage: pct,
        monthlyNeeded: monthlyNeeded,
        isOverdue: targetDate != null &&
            targetDate.compareTo(today) < 0 &&
            current < target,
        syncStatus: (r['sync_status'] as String?) ?? 'synced',
      );
    }).toList();
  }

  Future<int> saveGoal({
    int? id,
    required String name,
    required double targetAmount,
    int? accountId,
    double savedAmount = 0,
    String? targetDate,
    String? color,
  }) async {
    final d = await db;
    final cleanTargetDate =
        (targetDate?.trim().isEmpty ?? true) ? null : Formatters.dateOnly(targetDate);
    final payload = {
      'name': name.trim(),
      'targetAmount': targetAmount.toStringAsFixed(2),
      'accountId': accountId,
      if (accountId == null) 'savedAmount': savedAmount.toStringAsFixed(2),
      'targetDate': cleanTargetDate,
      'color': color,
    };

    return d.transaction((txn) async {
      if (id == null) {
        final tempId = await _allocateTempId(txn);
        final clientId = _uuid.v4();
        await txn.insert('goals', {
          'id': tempId,
          'name': name.trim(),
          'target_amount': targetAmount,
          'account_id': accountId,
          'saved_amount': accountId != null ? 0 : savedAmount,
          'target_date': cleanTargetDate,
          'color': color,
          'icon': null,
          'achieved_at': null,
          'client_id': clientId,
          'sync_status': 'pending_create',
        });
        await _enqueueMutation(
          txn,
          entity: 'goal',
          action: 'create',
          entityId: tempId,
          payload: {...payload, 'clientId': clientId},
        );
        return tempId;
      } else {
        await txn.update(
          'goals',
          {
            'name': name.trim(),
            'target_amount': targetAmount,
            'account_id': accountId,
            'saved_amount': accountId != null ? 0 : savedAmount,
            'target_date': cleanTargetDate,
            'color': color,
            'sync_status': id < 0 ? 'pending_create' : 'pending_update',
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await _enqueueMutation(
          txn,
          entity: 'goal',
          action: 'update',
          entityId: id,
          payload: payload,
        );
        return id;
      }
    });
  }

  Future<void> contributeToGoal(int id, double delta) async {
    final d = await db;
    await d.transaction((txn) async {
      final rows = await txn.query('goals', where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) return;
      final current = (rows.first['saved_amount'] as num?)?.toDouble() ?? 0.0;
      final next = math.max(0.0, current + delta);
      await txn.update(
        'goals',
        {
          'saved_amount': next,
          'sync_status': id < 0 ? 'pending_create' : 'pending_update',
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (id < 0) {
        final existing = await txn.query(
          'sync_outbox',
          where: 'entity = ? AND entity_id = ? AND action = ?',
          whereArgs: ['goal', id, 'create'],
        );
        if (existing.isNotEmpty) {
          final pMap = Map<String, dynamic>.from(
            jsonDecode(existing.first['payload'] as String) as Map<String, dynamic>,
          );
          pMap['savedAmount'] = next.toStringAsFixed(2);
          await txn.update(
            'sync_outbox',
            {'payload': jsonEncode(pMap)},
            where: 'id = ?',
            whereArgs: [existing.first['id']],
          );
          return;
        }
      }
      await txn.insert('sync_outbox', {
        'entity': 'goal',
        'action': 'contribute',
        'entity_id': id,
        'payload': jsonEncode({'amount': delta.toStringAsFixed(2)}),
        'status': 'pending',
        'error_message': null,
        'created_at': DateTime.now().toIso8601String(),
      });
    });
  }

  Future<void> deleteGoal(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.delete('goals', where: 'id = ?', whereArgs: [id]);
      await _enqueueMutation(
        txn,
        entity: 'goal',
        action: 'delete',
        entityId: id,
        payload: {'id': id},
      );
    });
  }

  // ── Deposit Schemes (DPS / FDR / Sanchaypatra / Somiti) ────────────────────

  Future<List<DepositSchemeModel>> listDeposits() async {
    final d = await db;
    final rows = await d.rawQuery('''
      SELECT ds.*, a.name AS account_name
      FROM deposits ds
      LEFT JOIN accounts a ON a.id = ds.account_id
      ORDER BY ds.is_active DESC, COALESCE(ds.maturity_date, '9999-12-31') ASC, ds.name ASC
    ''');
    return rows
        .map(
          (r) => DepositSchemeModel(
            id: r['id'] as int,
            name: r['name'] as String,
            type: DepositSchemeType.fromString(r['type'] as String?),
            institution: r['institution'] as String?,
            principal: (r['principal'] as num?)?.toDouble() ?? 0.0,
            monthlyInstallment: (r['monthly_installment'] as num?)?.toDouble(),
            profitRate: (r['profit_rate'] as num?)?.toDouble(),
            startDate: r['start_date'] as String,
            maturityDate: r['maturity_date'] as String?,
            maturityAmount: (r['maturity_amount'] as num?)?.toDouble(),
            accountId: r['account_id'] as int?,
            accountName: r['account_name'] as String?,
            autoDeduct: (r['auto_deduct'] as int? ?? 0) == 1,
            notes: r['notes'] as String?,
            isActive: (r['is_active'] as int? ?? 1) == 1,
            syncStatus: (r['sync_status'] as String?) ?? 'synced',
          ),
        )
        .toList();
  }

  Future<int> saveDeposit({
    int? id,
    required String name,
    required DepositSchemeType type,
    String? institution,
    double principal = 0,
    double? monthlyInstallment,
    double? profitRate,
    required String startDate,
    String? maturityDate,
    double? maturityAmount,
    int? accountId,
    bool autoDeduct = false,
    String? notes,
    bool isActive = true,
  }) async {
    final d = await db;
    final cleanInst = (institution?.trim().isEmpty ?? true) ? null : institution!.trim();
    final cleanNotes = (notes?.trim().isEmpty ?? true) ? null : notes!.trim();
    final cleanStart = Formatters.dateOnly(startDate);
    final cleanMaturity = (maturityDate?.trim().isEmpty ?? true) ? null : Formatters.dateOnly(maturityDate);
    final payload = {
      'name': name.trim(),
      'type': type.name,
      'institution': cleanInst,
      'principal': principal.toStringAsFixed(2),
      'monthlyInstallment': monthlyInstallment?.toStringAsFixed(2),
      'profitRate': profitRate?.toStringAsFixed(3),
      'startDate': cleanStart,
      'maturityDate': cleanMaturity,
      'maturityAmount': maturityAmount?.toStringAsFixed(2),
      'accountId': accountId,
      'autoDeduct': autoDeduct,
      'notes': cleanNotes,
      'isActive': isActive,
    };

    return d.transaction((txn) async {
      if (id == null) {
        final tempId = await _allocateTempId(txn);
        final clientId = _uuid.v4();
        await txn.insert('deposits', {
          'id': tempId,
          'name': name.trim(),
          'type': type.name,
          'institution': cleanInst,
          'principal': principal,
          'monthly_installment': monthlyInstallment,
          'profit_rate': profitRate,
          'start_date': cleanStart,
          'maturity_date': cleanMaturity,
          'maturity_amount': maturityAmount,
          'account_id': accountId,
          'auto_deduct': autoDeduct ? 1 : 0,
          'notes': cleanNotes,
          'is_active': isActive ? 1 : 0,
          'client_id': clientId,
          'sync_status': 'pending_create',
        });
        await _enqueueMutation(
          txn,
          entity: 'deposit',
          action: 'create',
          entityId: tempId,
          payload: {...payload, 'clientId': clientId},
        );
        return tempId;
      } else {
        await txn.update(
          'deposits',
          {
            'name': name.trim(),
            'type': type.name,
            'institution': cleanInst,
            'principal': principal,
            'monthly_installment': monthlyInstallment,
            'profit_rate': profitRate,
            'start_date': cleanStart,
            'maturity_date': cleanMaturity,
            'maturity_amount': maturityAmount,
            'account_id': accountId,
            'auto_deduct': autoDeduct ? 1 : 0,
            'notes': cleanNotes,
            'is_active': isActive ? 1 : 0,
            'sync_status': id < 0 ? 'pending_create' : 'pending_update',
          },
          where: 'id = ?',
          whereArgs: [id],
        );
        await _enqueueMutation(
          txn,
          entity: 'deposit',
          action: 'update',
          entityId: id,
          payload: payload,
        );
        return id;
      }
    });
  }

  Future<void> contributeToDeposit(int id, double delta) async {
    final d = await db;
    await d.transaction((txn) async {
      final rows = await txn.query('deposits', where: 'id = ?', whereArgs: [id]);
      if (rows.isEmpty) return;
      final current = (rows.first['principal'] as num?)?.toDouble() ?? 0.0;
      final next = math.max(0.0, current + delta);
      await txn.update(
        'deposits',
        {
          'principal': next,
          'sync_status': id < 0 ? 'pending_create' : 'pending_update',
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (id < 0) {
        final existing = await txn.query(
          'sync_outbox',
          where: 'entity = ? AND entity_id = ? AND action = ?',
          whereArgs: ['deposit', id, 'create'],
        );
        if (existing.isNotEmpty) {
          final pMap = Map<String, dynamic>.from(
            jsonDecode(existing.first['payload'] as String) as Map<String, dynamic>,
          );
          pMap['principal'] = next.toStringAsFixed(2);
          await txn.update(
            'sync_outbox',
            {'payload': jsonEncode(pMap)},
            where: 'id = ?',
            whereArgs: [existing.first['id']],
          );
          return;
        }
      }
      await txn.insert('sync_outbox', {
        'entity': 'deposit',
        'action': 'contribute',
        'entity_id': id,
        'payload': jsonEncode({'amount': delta.toStringAsFixed(2)}),
        'status': 'pending',
        'error_message': null,
        'created_at': DateTime.now().toIso8601String(),
      });
    });
  }

  Future<void> deleteDeposit(int id) async {
    final d = await db;
    await d.transaction((txn) async {
      await txn.delete('deposits', where: 'id = ?', whereArgs: [id]);
      await _enqueueMutation(
        txn,
        entity: 'deposit',
        action: 'delete',
        entityId: id,
        payload: {'id': id},
      );
    });
  }

  // ── Dashboard Overview (100% Local SQLite) ─────────────────────────────────

  Future<DashboardData> computeDashboard() async {
    final d = await db;
    final accounts = await listAccounts(includeArchived: false);
    final totalBalance = accounts
        .where((a) => !a.excludeFromTotal)
        .fold<double>(0.0, (s, a) => s + a.balance);

    final now = DateTime.now();
    final thisMonth = Formatters.currentMonthIso(now);

    final monthSums = await d.rawQuery('''
      SELECT kind, SUM(amount) AS total, SUM(fee_amount) AS fees
      FROM transactions
      WHERE substr(txn_date, 1, 7) = ?
      GROUP BY kind
    ''', [thisMonth]);
    var monthIncome = 0.0;
    var monthExpense = 0.0;
    for (final r in monthSums) {
      final k = r['kind'] as String?;
      final v = (r['total'] as num?)?.toDouble() ?? 0.0;
      final fee = (r['fees'] as num?)?.toDouble() ?? 0.0;
      if (k == 'INCOME') monthIncome += v;
      if (k == 'EXPENSE') monthExpense += v;
      monthExpense += fee;
    }

    final debts = await _computeDebtSummaries(d);
    var receivable = 0.0;
    var payable = 0.0;
    for (final s in debts.values) {
      receivable += s.outstandingLent;
      payable += s.outstandingBorrowed;
    }

    // Last 6 months cashflow series
    final months = List.generate(6, (i) {
      final dt = DateTime(now.year, now.month - (5 - i), 1);
      return Formatters.currentMonthIso(dt);
    });
    final startYm = months.first;
    final seriesRows = await d.rawQuery('''
      SELECT substr(txn_date, 1, 7) AS ym, kind, SUM(amount) AS total, SUM(fee_amount) AS fees
      FROM transactions
      WHERE substr(txn_date, 1, 7) >= ?
      GROUP BY ym, kind
    ''', [startYm]);
    final incMap = <String, double>{};
    final expMap = <String, double>{};
    for (final r in seriesRows) {
      final ym = r['ym'] as String;
      final total = (r['total'] as num?)?.toDouble() ?? 0.0;
      final fees = (r['fees'] as num?)?.toDouble() ?? 0.0;
      if (r['kind'] == 'INCOME') incMap[ym] = (incMap[ym] ?? 0.0) + total;
      if (r['kind'] == 'EXPENSE') expMap[ym] = (expMap[ym] ?? 0.0) + total;
      if (fees > 0) expMap[ym] = (expMap[ym] ?? 0.0) + fees;
    }
    final cashflow = months
        .map(
          (ym) => MonthlyCashflowPoint(
            month: ym,
            income: incMap[ym] ?? 0.0,
            expense: expMap[ym] ?? 0.0,
          ),
        )
        .toList();

    // Top expense categories this month
    final catSpendRows = await d.rawQuery('''
      SELECT c.id, c.name, c.color, SUM(t.amount) AS total
      FROM transactions t
      JOIN categories c ON c.id = t.category_id
      WHERE t.kind = 'EXPENSE' AND substr(t.txn_date, 1, 7) = ?
      GROUP BY c.id
      ORDER BY total DESC
      LIMIT 5
    ''', [thisMonth]);
    final catTotal = catSpendRows.fold<double>(
      0.0,
      (s, r) => s + ((r['total'] as num?)?.toDouble() ?? 0.0),
    );
    final topCats = catSpendRows.asMap().entries.map((e) {
      final idx = e.key;
      final r = e.value;
      final amt = (r['total'] as num?)?.toDouble() ?? 0.0;
      final fallbackHex = Formatters.colorSwatches[idx % Formatters.colorSwatches.length];
      return CategorySpendPoint(
        categoryId: r['id'] as int,
        name: r['name'] as String,
        color: (r['color'] as String?) ?? fallbackHex,
        amount: amt,
        percentage: catTotal > 0 ? (amt / catTotal) * 100 : 0,
      );
    }).toList();

    final budgets = await listBudgets(monthYm: thisMonth);
    final alertBudgets = budgets
        .where((b) => b.isActive && (b.status == 'warning' || b.status == 'exceeded'))
        .toList();

    final recent = await listTransactions(limit: 8);

    return DashboardData(
      totalBalance: totalBalance,
      monthIncome: monthIncome,
      monthExpense: monthExpense,
      monthNet: monthIncome - monthExpense,
      receivable: receivable,
      payable: payable,
      accounts: accounts,
      cashflowSeries: cashflow,
      topExpenseCategories: topCats,
      alertBudgets: alertBudgets,
      recentTransactions: recent,
    );
  }

  // ── Snapshot Upsert from Server (Pull Phase) ───────────────────────────────
  // Preserves any locally modified/created rows that still have pending/failed outbox entries!

  Future<void> replaceServerSnapshot({
    required List<AccountModel> accounts,
    required List<CategoryModel> categories,
    required List<ContactModel> contacts,
    required List<TagModel> tags,
    required List<TransactionModel> transactions,
    required List<BudgetModel> budgets,
    required List<GoalModel> goals,
    List<DepositSchemeModel> deposits = const [],
  }) async {
    final d = await db;
    await d.transaction((txn) async {
      final outbox = await txn.query('sync_outbox');
      final dirtyByEntity = <String, Set<int>>{};
      for (final o in outbox) {
        (dirtyByEntity[o['entity'] as String] ??= {}).add(o['entity_id'] as int);
      }

      Future<void> syncTable({
        required String table,
        required String entity,
        required Iterable<int> serverIds,
        required Future<void> Function(int id) upsertOne,
      }) async {
        final dirty = dirtyByEntity[entity] ?? const <int>{};
        // Remove synced positive-ID rows that no longer exist on the server
        final existing = await txn.query(table, columns: ['id', 'sync_status']);
        final serverSet = serverIds.toSet();
        for (final row in existing) {
          final id = row['id'] as int;
          if (id > 0 && !dirty.contains(id) && !serverSet.contains(id)) {
            await txn.delete(table, where: 'id = ?', whereArgs: [id]);
            if (table == 'transactions') {
              await txn.delete('transaction_tags', where: 'transaction_id = ?', whereArgs: [id]);
              await txn.delete(
                'loan_settlement_allocations',
                where: 'settlement_id = ? OR loan_id = ?',
                whereArgs: [id, id],
              );
            }
          }
        }
        for (final id in serverIds) {
          if (!dirty.contains(id)) {
            await upsertOne(id);
          }
        }
      }

      final accById = {for (final a in accounts) a.id: a};
      await syncTable(
        table: 'accounts',
        entity: 'account',
        serverIds: accById.keys,
        upsertOne: (id) async {
          final a = accById[id]!;
          await txn.insert(
            'accounts',
            {
              'id': a.id,
              'name': a.name,
              'type': a.type.name,
              'currency': a.currency,
              'opening_balance': a.openingBalance,
              'color': a.color,
              'icon': a.icon,
              'exclude_from_total': a.excludeFromTotal ? 1 : 0,
              'sort_order': a.sortOrder,
              'archived_at': a.archivedAt,
              'sync_status': 'synced',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        },
      );

      final catById = {for (final c in categories) c.id: c};
      await syncTable(
        table: 'categories',
        entity: 'category',
        serverIds: catById.keys,
        upsertOne: (id) async {
          final c = catById[id]!;
          await txn.insert(
            'categories',
            {
              'id': c.id,
              'name': c.name,
              'kind': c.kind.name,
              'is_group': c.isGroup ? 1 : 0,
              'parent_id': c.parentId,
              'color': c.color,
              'icon': c.icon,
              'archived_at': c.archivedAt,
              'sync_status': 'synced',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        },
      );

      final conById = {for (final c in contacts) c.id: c};
      await syncTable(
        table: 'contacts',
        entity: 'contact',
        serverIds: conById.keys,
        upsertOne: (id) async {
          final c = conById[id]!;
          await txn.insert(
            'contacts',
            {
              'id': c.id,
              'name': c.name,
              'kind': c.kind.name,
              'phone': c.phone,
              'email': c.email,
              'notes': c.notes,
              'archived_at': c.archivedAt,
              'sync_status': 'synced',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        },
      );

      final tagById = {for (final t in tags) t.id: t};
      await syncTable(
        table: 'tags',
        entity: 'tag',
        serverIds: tagById.keys,
        upsertOne: (id) async {
          final t = tagById[id]!;
          await txn.insert(
            'tags',
            {
              'id': t.id,
              'name': t.name,
              'color': t.color,
              'sync_status': 'synced',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        },
      );

      final txnById = {for (final t in transactions) t.id: t};
      await syncTable(
        table: 'transactions',
        entity: 'transaction',
        serverIds: txnById.keys,
        upsertOne: (id) async {
          final t = txnById[id]!;
          await txn.insert(
            'transactions',
            {
              'id': t.id,
              'kind': t.kind.name,
              'amount': t.amount,
              'fee_amount': t.feeAmount,
              'txn_date': t.txnDate,
              'account_id': t.accountId,
              'to_account_id': t.toAccountId,
              'category_id': t.categoryId,
              'contact_id': t.contactId,
              'notes': t.notes,
              'due_date': t.dueDate,
              'loan_id': t.loanId,
              'created_at': t.createdAt,
              'sync_status': 'synced',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          await txn.delete(
            'loan_settlement_allocations',
            where: 'settlement_id = ?',
            whereArgs: [t.id],
          );
          for (final allocation in t.settlementAllocations) {
            await txn.insert(
              'loan_settlement_allocations',
              {
                'settlement_id': t.id,
                'loan_id': allocation.loanId,
                'amount': allocation.amount,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await txn.delete('transaction_tags', where: 'transaction_id = ?', whereArgs: [t.id]);
          for (final tg in t.tags) {
            await txn.insert(
              'transaction_tags',
              {'transaction_id': t.id, 'tag_id': tg.id},
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        },
      );

      final budById = {for (final b in budgets) b.id: b};
      await syncTable(
        table: 'budgets',
        entity: 'budget',
        serverIds: budById.keys,
        upsertOne: (id) async {
          final b = budById[id]!;
          await txn.insert(
            'budgets',
            {
              'id': b.id,
              'category_id': b.categoryId,
              'amount': b.amount,
              'alert_threshold': b.alertThreshold,
              'rollover': b.rollover ? 1 : 0,
              'is_active': b.isActive ? 1 : 0,
              'sync_status': 'synced',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        },
      );

      final goalById = {for (final g in goals) g.id: g};
      await syncTable(
        table: 'goals',
        entity: 'goal',
        serverIds: goalById.keys,
        upsertOne: (id) async {
          final g = goalById[id]!;
          await txn.insert(
            'goals',
            {
              'id': g.id,
              'name': g.name,
              'target_amount': g.targetAmount,
              'account_id': g.accountId,
              'saved_amount': g.savedAmount,
              'target_date': g.targetDate,
              'color': g.color,
              'icon': g.icon,
              'achieved_at': g.achievedAt,
              'sync_status': 'synced',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        },
      );

      final depById = {for (final dp in deposits) dp.id: dp};
      await syncTable(
        table: 'deposits',
        entity: 'deposit',
        serverIds: depById.keys,
        upsertOne: (id) async {
          final dp = depById[id]!;
          await txn.insert(
            'deposits',
            {
              'id': dp.id,
              'name': dp.name,
              'type': dp.type.name,
              'institution': dp.institution,
              'principal': dp.principal,
              'monthly_installment': dp.monthlyInstallment,
              'profit_rate': dp.profitRate,
              'start_date': dp.startDate,
              'maturity_date': dp.maturityDate,
              'maturity_amount': dp.maturityAmount,
              'account_id': dp.accountId,
              'auto_deduct': dp.autoDeduct ? 1 : 0,
              'notes': dp.notes,
              'is_active': dp.isActive ? 1 : 0,
              'sync_status': 'synced',
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        },
      );
    });
  }

  /// Merges either a full server snapshot or an incremental delta + tombstones from `GET /api/sync`.
  Future<void> applyDeltaSnapshot({
    required bool full,
    required List<AccountModel> accounts,
    required List<CategoryModel> categories,
    required List<ContactModel> contacts,
    required List<TagModel> tags,
    required List<TransactionModel> transactions,
    required List<BudgetModel> budgets,
    required List<GoalModel> goals,
    List<DepositSchemeModel> deposits = const [],
    required List<SyncTombstoneRecord> deleted,
  }) async {
    if (full) {
      await replaceServerSnapshot(
        accounts: accounts,
        categories: categories,
        contacts: contacts,
        tags: tags,
        transactions: transactions,
        budgets: budgets,
        goals: goals,
        deposits: deposits,
      );
      return;
    }

    final d = await db;
    const entityTables = {
      'account': 'accounts',
      'category': 'categories',
      'contact': 'contacts',
      'tag': 'tags',
      'transaction': 'transactions',
      'budget': 'budgets',
      'goal': 'goals',
      'deposit': 'deposits',
    };

    await d.transaction((txn) async {
      final outbox = await txn.query('sync_outbox');
      final dirtyByEntity = <String, Set<int>>{};
      for (final o in outbox) {
        (dirtyByEntity[o['entity'] as String] ??= {}).add(o['entity_id'] as int);
      }
      bool isDirty(String entity, int id) => dirtyByEntity[entity]?.contains(id) ?? false;

      // 1. Apply tombstones for server-side hard deletes
      for (final t in deleted) {
        final table = entityTables[t.entity];
        if (table == null || isDirty(t.entity, t.entityId)) continue;
        await txn.delete(table, where: 'id = ?', whereArgs: [t.entityId]);
        if (table == 'transactions') {
          await txn.delete('transaction_tags', where: 'transaction_id = ?', whereArgs: [t.entityId]);
          await txn.delete(
            'loan_settlement_allocations',
            where: 'settlement_id = ? OR loan_id = ?',
            whereArgs: [t.entityId, t.entityId],
          );
        } else if (table == 'tags') {
          await txn.delete('transaction_tags', where: 'tag_id = ?', whereArgs: [t.entityId]);
        }
      }

      // 2. Upsert changed records
      for (final a in accounts) {
        if (isDirty('account', a.id)) continue;
        await txn.insert(
          'accounts',
          {
            'id': a.id,
            'name': a.name,
            'type': a.type.name,
            'currency': a.currency,
            'opening_balance': a.openingBalance,
            'color': a.color,
            'icon': a.icon,
            'exclude_from_total': a.excludeFromTotal ? 1 : 0,
            'sort_order': a.sortOrder,
            'archived_at': a.archivedAt,
            'sync_status': 'synced',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final c in categories) {
        if (isDirty('category', c.id)) continue;
        await txn.insert(
          'categories',
          {
            'id': c.id,
            'name': c.name,
            'kind': c.kind.name,
            'is_group': c.isGroup ? 1 : 0,
            'parent_id': c.parentId,
            'color': c.color,
            'icon': c.icon,
            'archived_at': c.archivedAt,
            'sync_status': 'synced',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final c in contacts) {
        if (isDirty('contact', c.id)) continue;
        await txn.insert(
          'contacts',
          {
            'id': c.id,
            'name': c.name,
            'kind': c.kind.name,
            'phone': c.phone,
            'email': c.email,
            'notes': c.notes,
            'archived_at': c.archivedAt,
            'sync_status': 'synced',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final t in tags) {
        if (isDirty('tag', t.id)) continue;
        await txn.insert(
          'tags',
          {'id': t.id, 'name': t.name, 'color': t.color, 'sync_status': 'synced'},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final t in transactions) {
        if (isDirty('transaction', t.id)) continue;
        await txn.insert(
          'transactions',
          {
            'id': t.id,
            'kind': t.kind.name,
            'amount': t.amount,
            'fee_amount': t.feeAmount,
            'txn_date': t.txnDate,
            'account_id': t.accountId,
            'to_account_id': t.toAccountId,
            'category_id': t.categoryId,
            'contact_id': t.contactId,
            'notes': t.notes,
            'due_date': t.dueDate,
            'loan_id': t.loanId,
            'created_at': t.createdAt,
            'sync_status': 'synced',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        await txn.delete(
          'loan_settlement_allocations',
          where: 'settlement_id = ?',
          whereArgs: [t.id],
        );
        for (final allocation in t.settlementAllocations) {
          await txn.insert(
            'loan_settlement_allocations',
            {
              'settlement_id': t.id,
              'loan_id': allocation.loanId,
              'amount': allocation.amount,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await txn.delete('transaction_tags', where: 'transaction_id = ?', whereArgs: [t.id]);
        for (final tg in t.tags) {
          await txn.insert(
            'transaction_tags',
            {'transaction_id': t.id, 'tag_id': tg.id},
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
        }
      }
      for (final b in budgets) {
        if (isDirty('budget', b.id)) continue;
        await txn.insert(
          'budgets',
          {
            'id': b.id,
            'category_id': b.categoryId,
            'amount': b.amount,
            'alert_threshold': b.alertThreshold,
            'rollover': b.rollover ? 1 : 0,
            'is_active': b.isActive ? 1 : 0,
            'sync_status': 'synced',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final g in goals) {
        if (isDirty('goal', g.id)) continue;
        await txn.insert(
          'goals',
          {
            'id': g.id,
            'name': g.name,
            'target_amount': g.targetAmount,
            'account_id': g.accountId,
            'saved_amount': g.savedAmount,
            'target_date': g.targetDate,
            'color': g.color,
            'icon': g.icon,
            'achieved_at': g.achievedAt,
            'sync_status': 'synced',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final dp in deposits) {
        if (isDirty('deposit', dp.id)) continue;
        await txn.insert(
          'deposits',
          {
            'id': dp.id,
            'name': dp.name,
            'type': dp.type.name,
            'institution': dp.institution,
            'principal': dp.principal,
            'monthly_installment': dp.monthlyInstallment,
            'profit_rate': dp.profitRate,
            'start_date': dp.startDate,
            'maturity_date': dp.maturityDate,
            'maturity_amount': dp.maturityAmount,
            'account_id': dp.accountId,
            'auto_deduct': dp.autoDeduct ? 1 : 0,
            'notes': dp.notes,
            'is_active': dp.isActive ? 1 : 0,
            'sync_status': 'synced',
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }
}

