// ignore_for_file: constant_identifier_names
import '../../core/utils/formatters.dart';

enum AccountType {
  CASH,
  BANK,
  CARD,
  MOBILE_WALLET,
  SAVINGS,
  INVESTMENT,
  OTHER;

  String get label => switch (this) {
        AccountType.CASH => 'Cash',
        AccountType.BANK => 'Bank',
        AccountType.CARD => 'Card',
        AccountType.MOBILE_WALLET => 'Mobile Wallet',
        AccountType.SAVINGS => 'Savings',
        AccountType.INVESTMENT => 'Investment',
        AccountType.OTHER => 'Other',
      };

  static AccountType fromString(String? v) => AccountType.values.firstWhere(
        (e) => e.name == v?.toUpperCase(),
        orElse: () => AccountType.BANK,
      );
}

enum CategoryKind {
  INCOME,
  EXPENSE;

  String get label => this == CategoryKind.INCOME ? 'Income' : 'Expense';

  static CategoryKind fromString(String? v) =>
      v?.toUpperCase() == 'INCOME' ? CategoryKind.INCOME : CategoryKind.EXPENSE;
}

enum ContactKind {
  PERSON,
  BANK,
  BUSINESS;

  String get label => switch (this) {
        ContactKind.PERSON => 'Person',
        ContactKind.BANK => 'Bank',
        ContactKind.BUSINESS => 'Business',
      };

  static ContactKind fromString(String? v) => ContactKind.values.firstWhere(
        (e) => e.name == v?.toUpperCase(),
        orElse: () => ContactKind.PERSON,
      );
}

enum TxnKind {
  INCOME,
  EXPENSE,
  TRANSFER,
  BORROW,
  LEND,
  REPAY,
  COLLECT;

  String get label => switch (this) {
        TxnKind.INCOME => 'Income',
        TxnKind.EXPENSE => 'Expense',
        TxnKind.TRANSFER => 'Transfer',
        TxnKind.BORROW => 'Borrow',
        TxnKind.LEND => 'Lend',
        TxnKind.REPAY => 'Repay',
        TxnKind.COLLECT => 'Collect',
      };

  bool get isInflow =>
      this == TxnKind.INCOME || this == TxnKind.BORROW || this == TxnKind.COLLECT;

  bool get isDebt =>
      this == TxnKind.BORROW ||
      this == TxnKind.LEND ||
      this == TxnKind.REPAY ||
      this == TxnKind.COLLECT;

  bool get isStandard => !isDebt;

  static TxnKind fromString(String? v) => TxnKind.values.firstWhere(
        (e) => e.name == v?.toUpperCase(),
        orElse: () => TxnKind.EXPENSE,
      );
}

enum DepositSchemeType {
  DPS,
  FDR,
  SANCHAYPATRA,
  SOMITI,
  OTHER;

  String get label => switch (this) {
        DepositSchemeType.DPS => 'DPS',
        DepositSchemeType.FDR => 'FDR',
        DepositSchemeType.SANCHAYPATRA => 'Sanchaypatra',
        DepositSchemeType.SOMITI => 'Somiti',
        DepositSchemeType.OTHER => 'Other',
      };

  static DepositSchemeType fromString(String? v) => DepositSchemeType.values.firstWhere(
        (e) => e.name == v?.toUpperCase(),
        orElse: () => DepositSchemeType.DPS,
      );
}

class AppUser {
  final int id;
  final String name;
  final String email;
  final String role;
  final String baseCurrency;
  final String timezone;

  const AppUser({
    required this.id,
    required this.name,
    required this.email,
    required this.role,
    required this.baseCurrency,
    this.timezone = 'Asia/Dhaka',
  });

  factory AppUser.fromJson(Map<String, dynamic> j) => AppUser(
        id: (j['id'] as num).toInt(),
        name: (j['name'] as String?) ?? '',
        email: (j['email'] as String?) ?? '',
        role: (j['role'] as String?) ?? 'USER',
        baseCurrency: (j['baseCurrency'] as String?) ?? 'BDT',
        timezone: (j['timezone'] as String?) ?? 'Asia/Dhaka',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'role': role,
        'baseCurrency': baseCurrency,
        'timezone': timezone,
      };

  AppUser copyWith({String? name, String? email, String? baseCurrency, String? timezone}) => AppUser(
        id: id,
        name: name ?? this.name,
        email: email ?? this.email,
        role: role,
        baseCurrency: baseCurrency ?? this.baseCurrency,
        timezone: timezone ?? this.timezone,
      );
}

class PlanInfo {
  final int id;
  final String name;
  final String slug;
  final double price;
  final String currency;

  const PlanInfo({
    required this.id,
    required this.name,
    required this.slug,
    required this.price,
    required this.currency,
  });

  factory PlanInfo.fromJson(Map<String, dynamic> j) => PlanInfo(
        id: (j['id'] as num?)?.toInt() ?? 0,
        name: (j['name'] as String?) ?? 'Free',
        slug: (j['slug'] as String?) ?? 'free',
        price: (j['price'] as num?)?.toDouble() ?? 0,
        currency: (j['currency'] as String?) ?? 'USD',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'slug': slug,
        'price': price,
        'currency': currency,
      };
}

class AccountModel {
  final int id;
  final String name;
  final AccountType type;
  final String currency;
  final double openingBalance;
  final String? color;
  final String? icon;
  final bool excludeFromTotal;
  final int sortOrder;
  final String? archivedAt;
  final double balance;
  final String syncStatus;

  const AccountModel({
    required this.id,
    required this.name,
    required this.type,
    required this.currency,
    this.openingBalance = 0,
    this.color,
    this.icon,
    this.excludeFromTotal = false,
    this.sortOrder = 0,
    this.archivedAt,
    this.balance = 0,
    this.syncStatus = 'synced',
  });

  bool get isArchived => archivedAt != null && archivedAt!.isNotEmpty;
  bool get isPendingSync => syncStatus != 'synced';

  factory AccountModel.fromApi(Map<String, dynamic> j) => AccountModel(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String,
        type: AccountType.fromString(j['type'] as String?),
        currency: (j['currency'] as String?) ?? 'BDT',
        openingBalance: (j['openingBalance'] as num?)?.toDouble() ?? 0,
        color: j['color'] as String?,
        icon: j['icon'] as String?,
        excludeFromTotal: j['excludeFromTotal'] == true,
        sortOrder: (j['sortOrder'] as num?)?.toInt() ?? 0,
        archivedAt: j['archivedAt'] as String?,
        balance: (j['balance'] as num?)?.toDouble() ?? 0,
        syncStatus: 'synced',
      );
}

class CategoryModel {
  final int id;
  final String name;
  final CategoryKind kind;
  final bool isGroup;
  final int? parentId;
  final String? icon;
  final String? color;
  final String? archivedAt;
  final String path;
  final int transactionCount;
  final String syncStatus;

  const CategoryModel({
    required this.id,
    required this.name,
    required this.kind,
    this.isGroup = false,
    this.parentId,
    this.icon,
    this.color,
    this.archivedAt,
    String? path,
    this.transactionCount = 0,
    this.syncStatus = 'synced',
  }) : path = path ?? name;

  bool get isArchived => archivedAt != null && archivedAt!.isNotEmpty;
  bool get isPendingSync => syncStatus != 'synced';

  factory CategoryModel.fromApi(Map<String, dynamic> j) => CategoryModel(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String,
        kind: CategoryKind.fromString(j['kind'] as String?),
        isGroup: j['isGroup'] == true,
        parentId: (j['parentId'] as num?)?.toInt(),
        icon: j['icon'] as String?,
        color: j['color'] as String?,
        archivedAt: j['archivedAt'] as String?,
        path: (j['path'] as String?) ?? (j['name'] as String),
        transactionCount: (j['transactionCount'] as num?)?.toInt() ?? 0,
        syncStatus: 'synced',
      );
}

class DebtSummary {
  final double totalLent;
  final double totalCollected;
  final double outstandingLent;
  final double totalBorrowed;
  final double totalRepaid;
  final double outstandingBorrowed;
  final double net;
  final String status; // 'they_owe' | 'you_owe' | 'settled'
  final int transactionCount;

  const DebtSummary({
    this.totalLent = 0,
    this.totalCollected = 0,
    this.outstandingLent = 0,
    this.totalBorrowed = 0,
    this.totalRepaid = 0,
    this.outstandingBorrowed = 0,
    this.net = 0,
    this.status = 'settled',
    this.transactionCount = 0,
  });
}

class ContactModel {
  final int id;
  final String name;
  final ContactKind kind;
  final String? phone;
  final String? email;
  final String? notes;
  final String? archivedAt;
  final DebtSummary debt;
  final String syncStatus;

  const ContactModel({
    required this.id,
    required this.name,
    required this.kind,
    this.phone,
    this.email,
    this.notes,
    this.archivedAt,
    this.debt = const DebtSummary(),
    this.syncStatus = 'synced',
  });

  bool get isArchived => archivedAt != null && archivedAt!.isNotEmpty;
  bool get isPendingSync => syncStatus != 'synced';

  factory ContactModel.fromApi(Map<String, dynamic> j) => ContactModel(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String,
        kind: ContactKind.fromString(j['kind'] as String?),
        phone: j['phone'] as String?,
        email: j['email'] as String?,
        notes: j['notes'] as String?,
        archivedAt: j['archivedAt'] as String?,
        syncStatus: 'synced',
      );
}

class TagModel {
  final int id;
  final String name;
  final String? color;
  final int transactionCount;
  final String syncStatus;

  const TagModel({
    required this.id,
    required this.name,
    this.color,
    this.transactionCount = 0,
    this.syncStatus = 'synced',
  });

  bool get isPendingSync => syncStatus != 'synced';

  factory TagModel.fromApi(Map<String, dynamic> j) => TagModel(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String,
        color: j['color'] as String?,
        transactionCount: (j['transactionCount'] as num?)?.toInt() ?? 0,
        syncStatus: 'synced',
      );
}

class TransactionModel {
  final int id;
  final TxnKind kind;
  final double amount;
  final double feeAmount;
  final String txnDate; // YYYY-MM-DD
  final int accountId;
  final int? toAccountId;
  final int? categoryId;
  final int? contactId;
  final String? notes;
  final String? dueDate; // YYYY-MM-DD
  final int? loanId;
  final List<LoanAllocationModel> settlementAllocations;
  final String createdAt;
  final String? accountName;
  final String? accountColor;
  final String? toAccountName;
  final String? categoryName;
  final String? categoryPath;
  final String? categoryColor;
  final String? contactName;
  final List<TagModel> tags;
  final String syncStatus;

  const TransactionModel({
    required this.id,
    required this.kind,
    required this.amount,
    this.feeAmount = 0,
    required this.txnDate,
    required this.accountId,
    this.toAccountId,
    this.categoryId,
    this.contactId,
    this.notes,
    this.dueDate,
    this.loanId,
    this.settlementAllocations = const [],
    required this.createdAt,
    this.accountName,
    this.accountColor,
    this.toAccountName,
    this.categoryName,
    this.categoryPath,
    this.categoryColor,
    this.contactName,
    this.tags = const [],
    this.syncStatus = 'synced',
  });

  bool get isPendingSync => syncStatus != 'synced';

  String get title {
    if (kind == TxnKind.TRANSFER) {
      return '${accountName ?? 'Account'} → ${toAccountName ?? 'Account'}';
    }
    if (kind.isDebt) {
      return '${kind.label} · ${contactName ?? 'Contact'}';
    }
    return categoryPath ?? categoryName ?? kind.label;
  }

  factory TransactionModel.fromApi(Map<String, dynamic> j) {
    final rawTags = (j['tags'] as List<dynamic>?) ?? const [];
    final rawAllocations = (j['settlementAllocations'] as List<dynamic>?) ?? const [];
    return TransactionModel(
      id: (j['id'] as num).toInt(),
      kind: TxnKind.fromString(j['kind'] as String?),
      amount: (j['amount'] as num).toDouble(),
      feeAmount: (j['feeAmount'] as num?)?.toDouble() ?? 0,
      txnDate: Formatters.dateOnly(j['txnDate'] as String?),
      accountId: (j['accountId'] as num).toInt(),
      toAccountId: (j['toAccountId'] as num?)?.toInt(),
      categoryId: (j['categoryId'] as num?)?.toInt(),
      contactId: (j['contactId'] as num?)?.toInt(),
      notes: j['notes'] as String?,
      dueDate: j['dueDate'] == null ? null : Formatters.dateOnly(j['dueDate'] as String?),
      loanId: (j['loanId'] as num?)?.toInt(),
      settlementAllocations: rawAllocations
          .whereType<Map<String, dynamic>>()
          .map(LoanAllocationModel.fromApi)
          .toList(),
      createdAt: (j['createdAt'] as String?) ?? DateTime.now().toIso8601String(),
      accountName: (j['account'] as Map<String, dynamic>?)?['name'] as String?,
      accountColor: (j['account'] as Map<String, dynamic>?)?['color'] as String?,
      toAccountName: (j['toAccount'] as Map<String, dynamic>?)?['name'] as String?,
      categoryName: (j['category'] as Map<String, dynamic>?)?['name'] as String?,
      categoryColor: (j['category'] as Map<String, dynamic>?)?['color'] as String?,
      contactName: (j['contact'] as Map<String, dynamic>?)?['name'] as String?,
      tags: rawTags
          .whereType<Map<String, dynamic>>()
          .map(TagModel.fromApi)
          .toList(),
      syncStatus: 'synced',
    );
  }
}

class LoanAllocationModel {
  final int loanId;
  final double amount;

  const LoanAllocationModel({required this.loanId, required this.amount});

  factory LoanAllocationModel.fromApi(Map<String, dynamic> json) => LoanAllocationModel(
        loanId: (json['loanId'] as num).toInt(),
        amount: (json['amount'] as num).toDouble(),
      );
}

class LoanModel {
  final int id;
  final TxnKind kind; // BORROW or LEND
  final double amount;
  final double settled;
  final double outstanding;
  final String txnDate;
  final String? dueDate;
  final int accountId;
  final String? accountName;
  final int contactId;
  final String contactName;
  final String? notes;
  final bool isSettled;
  final bool isOverdue;
  final String syncStatus;

  const LoanModel({
    required this.id,
    required this.kind,
    required this.amount,
    required this.settled,
    required this.outstanding,
    required this.txnDate,
    this.dueDate,
    required this.accountId,
    this.accountName,
    required this.contactId,
    required this.contactName,
    this.notes,
    required this.isSettled,
    required this.isOverdue,
    this.syncStatus = 'synced',
  });

  bool get isReceivable => kind == TxnKind.LEND;
}

class BudgetModel {
  final int id;
  final int categoryId;
  final String categoryPath;
  final String? categoryColor;
  final double amount;
  final int alertThreshold;
  final bool rollover;
  final bool isActive;
  final double carryOver;
  final double limit;
  final double spent;
  final double remaining;
  final int percentage;
  final String status; // 'ok' | 'warning' | 'exceeded'
  final String syncStatus;

  const BudgetModel({
    required this.id,
    required this.categoryId,
    required this.categoryPath,
    this.categoryColor,
    required this.amount,
    this.alertThreshold = 80,
    this.rollover = false,
    this.isActive = true,
    this.carryOver = 0,
    required this.limit,
    this.spent = 0,
    required this.remaining,
    this.percentage = 0,
    this.status = 'ok',
    this.syncStatus = 'synced',
  });

  bool get isPendingSync => syncStatus != 'synced';

  factory BudgetModel.fromApi(Map<String, dynamic> j) => BudgetModel(
        id: (j['id'] as num).toInt(),
        categoryId: (j['categoryId'] as num).toInt(),
        categoryPath: (j['categoryPath'] as String?) ??
            ((j['category'] as Map<String, dynamic>?)?['name'] as String? ?? 'Category'),
        categoryColor: (j['category'] as Map<String, dynamic>?)?['color'] as String?,
        amount: (j['amount'] as num).toDouble(),
        alertThreshold: (j['alertThreshold'] as num?)?.toInt() ?? 80,
        rollover: j['rollover'] == true,
        isActive: j['isActive'] != false,
        carryOver: (j['carryOver'] as num?)?.toDouble() ?? 0,
        limit: (j['limit'] as num?)?.toDouble() ?? (j['amount'] as num).toDouble(),
        spent: (j['spent'] as num?)?.toDouble() ?? 0,
        remaining: (j['remaining'] as num?)?.toDouble() ?? 0,
        percentage: (j['percentage'] as num?)?.toInt() ?? 0,
        status: (j['status'] as String?) ?? 'ok',
        syncStatus: 'synced',
      );
}

class GoalModel {
  final int id;
  final String name;
  final double targetAmount;
  final int? accountId;
  final String? accountName;
  final double savedAmount;
  final String? targetDate;
  final String? color;
  final String? icon;
  final String? achievedAt;
  final double current;
  final double remaining;
  final int percentage;
  final double? monthlyNeeded;
  final bool isOverdue;
  final String syncStatus;

  const GoalModel({
    required this.id,
    required this.name,
    required this.targetAmount,
    this.accountId,
    this.accountName,
    this.savedAmount = 0,
    this.targetDate,
    this.color,
    this.icon,
    this.achievedAt,
    this.current = 0,
    this.remaining = 0,
    this.percentage = 0,
    this.monthlyNeeded,
    this.isOverdue = false,
    this.syncStatus = 'synced',
  });

  bool get isPendingSync => syncStatus != 'synced';
  bool get isAchieved => (achievedAt != null && achievedAt!.isNotEmpty) || current >= targetAmount;

  factory GoalModel.fromApi(Map<String, dynamic> j) => GoalModel(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String,
        targetAmount: (j['targetAmount'] as num).toDouble(),
        accountId: (j['accountId'] as num?)?.toInt(),
        accountName: (j['account'] as Map<String, dynamic>?)?['name'] as String?,
        savedAmount: (j['savedAmount'] as num?)?.toDouble() ?? 0,
        targetDate: j['targetDate'] == null ? null : Formatters.dateOnly(j['targetDate'] as String?),
        color: j['color'] as String?,
        icon: j['icon'] as String?,
        achievedAt: j['achievedAt'] as String?,
        current: (j['current'] as num?)?.toDouble() ?? 0,
        remaining: (j['remaining'] as num?)?.toDouble() ?? 0,
        percentage: (j['percentage'] as num?)?.toInt() ?? 0,
        monthlyNeeded: (j['monthlyNeeded'] as num?)?.toDouble(),
        isOverdue: j['isOverdue'] == true,
        syncStatus: 'synced',
      );
}

class DepositSchemeModel {
  final int id;
  final String name;
  final DepositSchemeType type;
  final String? institution;
  final double principal;
  final double? monthlyInstallment;
  final double? profitRate;
  final String startDate;
  final String? maturityDate;
  final double? maturityAmount;
  final int? accountId;
  final String? accountName;
  final bool autoDeduct;
  final String? notes;
  final bool isActive;
  final String syncStatus;

  const DepositSchemeModel({
    required this.id,
    required this.name,
    required this.type,
    this.institution,
    this.principal = 0,
    this.monthlyInstallment,
    this.profitRate,
    required this.startDate,
    this.maturityDate,
    this.maturityAmount,
    this.accountId,
    this.accountName,
    this.autoDeduct = false,
    this.notes,
    this.isActive = true,
    this.syncStatus = 'synced',
  });

  bool get isPendingSync => syncStatus != 'synced';
  bool get isMatured => maturityDate != null && maturityDate!.compareTo(Formatters.todayIso()) <= 0;

  factory DepositSchemeModel.fromApi(Map<String, dynamic> j) => DepositSchemeModel(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String,
        type: DepositSchemeType.fromString(j['type'] as String?),
        institution: j['institution'] as String?,
        principal: (j['principal'] as num?)?.toDouble() ?? 0,
        monthlyInstallment: (j['monthlyInstallment'] as num?)?.toDouble(),
        profitRate: (j['profitRate'] as num?)?.toDouble(),
        startDate: Formatters.dateOnly(j['startDate'] as String?),
        maturityDate: j['maturityDate'] == null ? null : Formatters.dateOnly(j['maturityDate'] as String?),
        maturityAmount: (j['maturityAmount'] as num?)?.toDouble(),
        accountId: (j['accountId'] as num?)?.toInt(),
        accountName: (j['account'] as Map<String, dynamic>?)?['name'] as String?,
        autoDeduct: j['autoDeduct'] == true,
        notes: j['notes'] as String?,
        isActive: j['isActive'] != false,
        syncStatus: 'synced',
      );
}

class OutboxItem {
  final int id;
  final String entity; // account | category | contact | tag | transaction | budget | goal
  final String action; // create | update | delete | contribute
  final int entityId;
  final Map<String, dynamic> payload;
  final String status; // pending | failed
  final String? errorMessage;
  final String createdAt;

  const OutboxItem({
    required this.id,
    required this.entity,
    required this.action,
    required this.entityId,
    required this.payload,
    required this.status,
    this.errorMessage,
    required this.createdAt,
  });

  String get description {
    final name = payload['name'] ?? payload['notes'] ?? payload['kind'] ?? '#$entityId';
    return '${action.toUpperCase()} $entity ($name)';
  }
}

class MonthlyCashflowPoint {
  final String month; // YYYY-MM
  final double income;
  final double expense;

  const MonthlyCashflowPoint({
    required this.month,
    required this.income,
    required this.expense,
  });
}

class CategorySpendPoint {
  final int categoryId;
  final String name;
  final String color;
  final double amount;
  final double percentage;

  const CategorySpendPoint({
    required this.categoryId,
    required this.name,
    required this.color,
    required this.amount,
    required this.percentage,
  });
}

class DashboardData {
  final double totalBalance;
  final double monthIncome;
  final double monthExpense;
  final double monthNet;
  final double receivable;
  final double payable;
  final List<AccountModel> accounts;
  final List<MonthlyCashflowPoint> cashflowSeries;
  final List<CategorySpendPoint> topExpenseCategories;
  final List<BudgetModel> alertBudgets;
  final List<TransactionModel> recentTransactions;

  const DashboardData({
    required this.totalBalance,
    required this.monthIncome,
    required this.monthExpense,
    required this.monthNet,
    required this.receivable,
    required this.payable,
    required this.accounts,
    required this.cashflowSeries,
    required this.topExpenseCategories,
    required this.alertBudgets,
    required this.recentTransactions,
  });
}

