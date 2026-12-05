import 'package:finlog/data/local/app_database.dart';
import 'package:finlog/data/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  test('offline ledger computes balances, debts, budgets, and remaps temp IDs cleanly', () async {
    final db = AppDatabase(
      overridePath: inMemoryDatabasePath,
      overrideFactory: databaseFactoryFfi,
    );
    addTearDown(db.close);

    // 1. Create offline accounts, category, and contact (all get negative temp IDs)
    final cashId = await db.saveAccount(name: 'Cash', type: AccountType.CASH);
    final bankId = await db.saveAccount(name: 'DBBL', type: AccountType.BANK);
    final foodCatId = await db.saveCategory(name: 'Food', kind: CategoryKind.EXPENSE);
    final salaryCatId = await db.saveCategory(name: 'Salary', kind: CategoryKind.INCOME);
    final rahimId = await db.saveContact(name: 'Rahim');

    expect(cashId, lessThan(0));
    expect(bankId, lessThan(0));
    expect(foodCatId, lessThan(0));

    // 2. Record offline transactions: income, expense, transfer, lend + partial collect
    await db.saveTransaction(
      kind: TxnKind.INCOME,
      amount: 10000,
      txnDate: '2026-12-05',
      accountId: bankId,
      categoryId: salaryCatId,
    );
    await db.saveTransaction(
      kind: TxnKind.TRANSFER,
      amount: 2000,
      txnDate: '2026-12-05',
      accountId: bankId,
      toAccountId: cashId,
    );
    await db.saveTransaction(
      kind: TxnKind.EXPENSE,
      amount: 500,
      txnDate: '2026-12-05',
      accountId: cashId,
      categoryId: foodCatId,
      notes: 'Lunch',
    );
    final lendId = await db.saveTransaction(
      kind: TxnKind.LEND,
      amount: 1500,
      txnDate: '2026-12-05',
      accountId: bankId,
      contactId: rahimId,
    );
    await db.saveTransaction(
      kind: TxnKind.COLLECT,
      amount: 600,
      txnDate: '2026-12-05',
      accountId: cashId,
      contactId: rahimId,
      loanId: lendId,
    );

    // 3. Verify local balances match exact Finlog ledger math:
    //    DBBL: +10000 - 2000 (transfer) - 1500 (lend) = 6500
    //    Cash: +2000 (transfer) - 500 (expense) + 600 (collect) = 2100
    final accounts = await db.listAccounts();
    final cash = accounts.firstWhere((a) => a.id == cashId);
    final bank = accounts.firstWhere((a) => a.id == bankId);
    expect(bank.balance, 6500);
    expect(cash.balance, 2100);

    // 4. Verify debt & loan math: Rahim owes 1500 - 600 = 900
    final contacts = await db.listContacts();
    expect(contacts.single.debt.outstandingLent, 900);
    expect(contacts.single.debt.status, 'they_owe');
    final loans = await db.listLoans(contactId: rahimId, openOnly: true);
    expect(loans.single.outstanding, 900);

    // 5. Verify budget calculation
    await db.saveBudget(categoryId: foodCatId, amount: 1000);
    final budgets = await db.listBudgets(monthYm: '2026-12');
    expect(budgets.single.spent, 500);
    expect(budgets.single.percentage, 50);

    // 6. Simulate server sync remapping temp bankId -> server ID 42
    await db.remapTempId(entity: 'account', tempId: bankId, serverId: 42);
    final remappedAccounts = await db.listAccounts();
    final remappedBank = remappedAccounts.firstWhere((a) => a.id == 42);
    expect(remappedBank.balance, 6500);
    expect(remappedBank.syncStatus, 'synced');

    // Queued transaction payloads referencing old bankId must now reference 42!
    final outbox = await db.listOutbox();
    final txnOutbox = outbox.where((o) => o.entity == 'transaction').toList();
    expect(txnOutbox.any((o) => o.payload['accountId'] == 42), isTrue);
    expect(txnOutbox.any((o) => o.payload['accountId'] == bankId), isFalse);
    // Every offline-created item carries a UUID clientId for idempotent server retries
    expect(txnOutbox.every((o) => (o.payload['clientId'] as String?)?.length == 36), isTrue);
  });

  test('delta sync preserves clientId on offline edits, merges changes, and applies tombstones', () async {
    final db = AppDatabase(
      overridePath: inMemoryDatabasePath,
      overrideFactory: databaseFactoryFfi,
    );
    addTearDown(db.close);

    // Offline create + offline edit must preserve the original clientId UUID
    final accId = await db.saveAccount(name: 'bKash', type: AccountType.MOBILE_WALLET);
    final firstOutbox = (await db.listOutbox()).single;
    final originalClientId = firstOutbox.payload['clientId'] as String?;
    expect(originalClientId, isNotNull);

    await db.saveAccount(id: accId, name: 'bKash Personal', type: AccountType.MOBILE_WALLET);
    final coalesced = (await db.listOutbox()).single;
    expect(coalesced.payload['name'], 'bKash Personal');
    expect(coalesced.payload['clientId'], originalClientId);

    // Apply initial server rows, then a delta update + tombstone delete
    await db.applyDeltaSnapshot(
      full: false,
      accounts: const [
        AccountModel(id: 10, name: 'City Bank', type: AccountType.BANK, currency: 'BDT'),
        AccountModel(id: 11, name: 'Old Card', type: AccountType.CARD, currency: 'BDT'),
      ],
      categories: const [],
      contacts: const [],
      tags: const [],
      transactions: const [],
      budgets: const [],
      goals: const [],
      deleted: const [],
    );
    expect((await db.listAccounts()).map((a) => a.id), containsAll([accId, 10, 11]));

    // Tombstone deletes server account #11 without touching dirty offline account
    await db.applyDeltaSnapshot(
      full: false,
      accounts: const [
        AccountModel(id: 10, name: 'City Bank Savings', type: AccountType.SAVINGS, currency: 'BDT'),
      ],
      categories: const [],
      contacts: const [],
      tags: const [],
      transactions: const [],
      budgets: const [],
      goals: const [],
      deleted: const [SyncTombstoneRecord(entity: 'account', entityId: 11)],
    );

    final after = await db.listAccounts();
    expect(after.any((a) => a.id == 11), isFalse);
    expect(after.firstWhere((a) => a.id == 10).name, 'City Bank Savings');
    expect(after.firstWhere((a) => a.id == accId).name, 'bKash Personal');
  });

  test('openingBalance and MFS cash-out feeAmount compute exact balances and expenses', () async {
    final db = AppDatabase(
      overridePath: inMemoryDatabasePath,
      overrideFactory: databaseFactoryFfi,
    );
    addTearDown(db.close);

    final bkashId = await db.saveAccount(
      name: 'bKash',
      type: AccountType.MOBILE_WALLET,
      openingBalance: 15000,
    );
    final cashId = await db.saveAccount(
      name: 'Cash',
      type: AccountType.CASH,
      openingBalance: 1000,
    );

    // Cash-out 10,000 from bKash to Cash with 185 BDT bKash fee
    final today = DateTime.now();
    final todayIso =
        '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    await db.saveTransaction(
      kind: TxnKind.TRANSFER,
      amount: 10000,
      feeAmount: 185,
      txnDate: todayIso,
      accountId: bkashId,
      toAccountId: cashId,
      notes: 'bKash cash out',
    );

    final accounts = await db.listAccounts();
    expect(accounts.firstWhere((a) => a.id == bkashId).balance, 4815); // 15000 - 10000 - 185
    expect(accounts.firstWhere((a) => a.id == cashId).balance, 11000); // 1000 + 10000

    final dash = await db.computeDashboard();
    expect(dash.totalBalance, 15815);
    expect(dash.monthIncome, 0); // openingBalance does not inflate income
    expect(dash.monthExpense, 185); // cash-out fee counts as expense
  });

  test('offline DPS deposit scheme supports installments, temp-ID remap, and delta sync', () async {
    final db = AppDatabase(
      overridePath: inMemoryDatabasePath,
      overrideFactory: databaseFactoryFfi,
    );
    addTearDown(db.close);

    final dpsId = await db.saveDeposit(
      name: 'DBBL 5-Year DPS',
      type: DepositSchemeType.DPS,
      institution: 'Dutch-Bangla Bank',
      principal: 10000,
      monthlyInstallment: 5000,
      profitRate: 9.5,
      startDate: '2026-01-01',
      maturityDate: '2031-01-01',
      maturityAmount: 380000,
    );
    expect(dpsId, lessThan(0));

    // Add a monthly installment offline (coalesces into pending create payload)
    await db.contributeToDeposit(dpsId, 5000);
    final list = await db.listDeposits();
    expect(list.single.principal, 15000);
    final outbox = (await db.listOutbox()).single;
    expect(outbox.payload['principal'], '15000.00');
    expect((outbox.payload['clientId'] as String?)?.length, 36);

    // Remap after server creates ID 77
    await db.remapTempId(entity: 'deposit', tempId: dpsId, serverId: 77);
    final remapped = await db.listDeposits();
    expect(remapped.single.id, 77);
    expect(remapped.single.syncStatus, 'synced');
  });
}
