import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../state/providers.dart';
import '../widgets/common.dart';
import 'login_screen.dart';
import 'sync_center_screen.dart';

// ── More Screen ──────────────────────────────────────────────────────────────

class MoreScreen extends ConsumerWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final sync = ref.watch(syncControllerProvider);
    final config = ref.watch(configProvider);
    final user = session.user;

    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        if (user != null)
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: ListTile(
              leading: CircleAvatar(
                backgroundColor: kBrand.withValues(alpha: 0.14),
                child: Text(
                  user.name.isEmpty ? '?' : user.name[0].toUpperCase(),
                  style: const TextStyle(color: kBrand, fontWeight: FontWeight.bold),
                ),
              ),
              title: Text(user.name, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text('${user.email} · ${user.baseCurrency}'),
              trailing: session.plan == null
                  ? null
                  : Chip(
                      label: Text(session.plan!.name, style: const TextStyle(fontSize: 12)),
                      visualDensity: VisualDensity.compact,
                    ),
            ),
          ),
        SectionCard(
          title: 'Manage',
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: const Text('Accounts'),
                subtitle: const Text('Cash, banks, cards, mobile wallets'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AccountsScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.category_outlined),
                title: const Text('Categories'),
                subtitle: const Text('Income & expense categories'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CategoriesScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.people_outline),
                title: const Text('Contacts'),
                subtitle: const Text('People, banks & businesses'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ContactsScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.label_outline),
                title: const Text('Tags'),
                subtitle: const Text('Labels for grouping transactions'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TagsScreen())),
              ),
            ],
          ),
        ),
        SectionCard(
          title: 'Sync & Server',
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                  sync.failedCount > 0
                      ? Icons.sync_problem
                      : (sync.serverOnline == false ? Icons.cloud_off_outlined : Icons.sync),
                  color: sync.failedCount > 0 ? kExpense : kBrand,
                ),
                title: const Text('Sync Center'),
                subtitle: Text(
                  sync.pendingCount + sync.failedCount > 0
                      ? '${sync.pendingCount} pending · ${sync.failedCount} failed'
                      : 'Last synced ${Formatters.timeAgo(sync.lastSyncAt)}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SyncCenterScreen())),
              ),
              ListTile(
                leading: const Icon(Icons.dns_outlined),
                title: const Text('Server URL'),
                subtitle: Text(config.serverUrl, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => showServerDialog(context, ref),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: kExpense,
              side: const BorderSide(color: kExpense),
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            onPressed: () async {
              final pending = ref.read(syncControllerProvider).pendingCount;
              final msg = pending > 0
                  ? 'You have $pending unsynced change(s) on this device. Signing out will clear local data.'
                  : 'This clears cached local data on this device. Your synced data remains on the server.';
              if (!await confirmDialog(context, title: 'Sign out?', message: msg, confirm: 'Sign out')) return;
              await ref.read(sessionProvider.notifier).logout();
            },
            icon: const Icon(Icons.logout),
            label: const Text('Sign out'),
          ),
        ),
      ],
    );
  }
}

// ── Accounts ─────────────────────────────────────────────────────────────────

class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountsProvider(false));
    return Scaffold(
      appBar: AppBar(title: const Text('Accounts')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => showFormSheet(context, const AccountForm()),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody(
        value: accounts,
        builder: (list) {
          if (list.isEmpty) {
            return const EmptyState(
              icon: Icons.account_balance_wallet_outlined,
              title: 'No accounts yet',
              message: 'Add your cash, bank, card or mobile wallet accounts.',
            );
          }
          final total = list.where((a) => !a.excludeFromTotal).fold<double>(0, (s, a) => s + a.balance);
          return ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 96),
            children: [
              SectionCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Total balance', style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
                    const SizedBox(height: 4),
                    Money(total, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              for (final a in list)
                Card(
                  margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: ListTile(
                    onTap: () => showFormSheet(context, AccountForm(existing: a)),
                    leading: CircleAvatar(
                      backgroundColor: Formatters.parseColor(a.color).withValues(alpha: 0.14),
                      child: Icon(accountIcon(a.type), color: Formatters.parseColor(a.color)),
                    ),
                    title: Row(children: [Flexible(child: Text(a.name)), PendingBadge(pending: a.isPendingSync)]),
                    subtitle: Text('${a.type.label}${a.excludeFromTotal ? ' · Excluded from total' : ''}'),
                    trailing: Money(
                      a.balance,
                      currency: a.currency,
                      style: TextStyle(fontWeight: FontWeight.w600, color: a.balance < 0 ? kExpense : null),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class AccountForm extends ConsumerStatefulWidget {
  final AccountModel? existing;
  const AccountForm({super.key, this.existing});

  @override
  ConsumerState<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends ConsumerState<AccountForm> {
  final _name = TextEditingController();
  final _currency = TextEditingController();
  final _openingBalance = TextEditingController();
  AccountType _type = AccountType.BANK;
  String? _color = Formatters.colorSwatches.first;
  bool _exclude = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _name.text = e.name;
      _currency.text = e.currency;
      _openingBalance.text = e.openingBalance == 0
          ? ''
          : e.openingBalance.toStringAsFixed(e.openingBalance == e.openingBalance.roundToDouble() ? 0 : 2);
      _type = e.type;
      _color = e.color ?? _color;
      _exclude = e.excludeFromTotal;
    } else {
      _currency.text = ref.read(sessionProvider).currency;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _currency.dispose();
    _openingBalance.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Enter an account name');
    final cur = _currency.text.trim().toUpperCase();
    if (cur.length != 3) return setState(() => _error = 'Use a 3-letter currency code (e.g. BDT, USD)');
    final opening = _openingBalance.text.trim().isEmpty ? 0.0 : parseAmount(_openingBalance.text);
    if (opening == null) return setState(() => _error = 'Enter a valid opening balance');
    await ref.read(databaseProvider).saveAccount(
          id: widget.existing?.id,
          name: _name.text,
          type: _type,
          currency: cur,
          openingBalance: opening,
          color: _color,
          excludeFromTotal: _exclude,
        );
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (!await confirmDialog(
      context,
      title: 'Delete or archive account?',
      message: 'Accounts with transactions will be archived; unused accounts are deleted.',
    )) {
      return;
    }
    try {
      await ref.read(databaseProvider).deleteOrArchiveAccount(widget.existing!.id);
      await ref.read(syncControllerProvider.notifier).afterLocalWrite();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(title: widget.existing == null ? 'New account' : 'Edit account', onDelete: widget.existing == null ? null : _delete),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Account name')),
          const SizedBox(height: 12),
          DropdownButtonFormField<AccountType>(
            initialValue: _type,
            decoration: const InputDecoration(labelText: 'Type'),
            items: [for (final t in AccountType.values) DropdownMenuItem(value: t, child: Text(t.label))],
            onChanged: (v) => setState(() => _type = v ?? _type),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _currency,
            textCapitalization: TextCapitalization.characters,
            maxLength: 3,
            decoration: const InputDecoration(labelText: 'Currency (3-letter code)', counterText: ''),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _openingBalance,
            keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
            decoration: const InputDecoration(
              labelText: 'Opening balance (optional)',
              hintText: 'Starting cash/bank/bKash balance',
              prefixIcon: Icon(Icons.savings_outlined),
            ),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Exclude from total balance'),
            value: _exclude,
            onChanged: (v) => setState(() => _exclude = v),
          ),
          const SizedBox(height: 8),
          ColorPickerRow(value: _color, onChanged: (v) => setState(() => _color = v)),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: kExpense))),
          const SizedBox(height: 20),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

// ── Categories ───────────────────────────────────────────────────────────────

class CategoriesScreen extends ConsumerWidget {
  const CategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cats = ref.watch(categoriesProvider(false));
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Categories'),
          bottom: const TabBar(tabs: [Tab(text: 'Expense'), Tab(text: 'Income')]),
        ),
        floatingActionButton: FloatingActionButton(
          onPressed: () => showFormSheet(context, const CategoryForm()),
          child: const Icon(Icons.add),
        ),
        body: AsyncBody(
          value: cats,
          builder: (list) => TabBarView(
            children: [
              _CategoryList(items: list.where((c) => c.kind == CategoryKind.EXPENSE).toList()),
              _CategoryList(items: list.where((c) => c.kind == CategoryKind.INCOME).toList()),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryList extends StatelessWidget {
  final List<CategoryModel> items;
  const _CategoryList({required this.items});

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const EmptyState(icon: Icons.category_outlined, title: 'No categories', message: 'Tap + to add a category.');
    }
    return ListView.builder(
      padding: const EdgeInsets.only(top: 8, bottom: 96),
      itemCount: items.length,
      itemBuilder: (ctx, i) {
        final c = items[i];
        final color = Formatters.parseColor(c.color);
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: ListTile(
            onTap: () => showFormSheet(ctx, CategoryForm(existing: c)),
            leading: CircleAvatar(
              backgroundColor: color.withValues(alpha: 0.14),
              child: Icon(c.isGroup ? Icons.folder_outlined : Icons.label_outline, color: color, size: 20),
            ),
            title: Row(children: [Flexible(child: Text(c.path)), PendingBadge(pending: c.isPendingSync)]),
            subtitle: Text(c.isGroup ? 'Group category' : '${c.transactionCount} transaction(s)'),
          ),
        );
      },
    );
  }
}

class CategoryForm extends ConsumerStatefulWidget {
  final CategoryModel? existing;
  const CategoryForm({super.key, this.existing});

  @override
  ConsumerState<CategoryForm> createState() => _CategoryFormState();
}

class _CategoryFormState extends ConsumerState<CategoryForm> {
  final _name = TextEditingController();
  CategoryKind _kind = CategoryKind.EXPENSE;
  bool _isGroup = false;
  int? _parentId;
  String? _color = Formatters.colorSwatches.first;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _name.text = e.name;
      _kind = e.kind;
      _isGroup = e.isGroup;
      _parentId = e.parentId;
      _color = e.color ?? _color;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Enter a name');
    await ref.read(databaseProvider).saveCategory(
          id: widget.existing?.id,
          name: _name.text,
          kind: _kind,
          isGroup: _isGroup,
          parentId: _parentId,
          color: _color,
        );
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (!await confirmDialog(context, title: 'Delete or archive category?', message: 'Used categories will be archived.')) return;
    try {
      await ref.read(databaseProvider).deleteCategory(widget.existing!.id);
      await ref.read(syncControllerProvider.notifier).afterLocalWrite();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final groups = (ref.watch(categoriesProvider(false)).value ?? const <CategoryModel>[])
        .where((c) => c.kind == _kind && c.isGroup && c.id != widget.existing?.id)
        .toList();
    if (_parentId != null && !groups.any((g) => g.id == _parentId)) _parentId = null;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(title: widget.existing == null ? 'New category' : 'Edit category', onDelete: widget.existing == null ? null : _delete),
          SegmentedButton<CategoryKind>(
            segments: const [
              ButtonSegment(value: CategoryKind.EXPENSE, label: Text('Expense')),
              ButtonSegment(value: CategoryKind.INCOME, label: Text('Income')),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(height: 12),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 12),
          if (groups.isNotEmpty)
            DropdownButtonFormField<int?>(
              initialValue: _parentId,
              decoration: const InputDecoration(labelText: 'Parent group (optional)'),
              items: [
                const DropdownMenuItem<int?>(value: null, child: Text('— Top level —')),
                for (final g in groups) DropdownMenuItem<int?>(value: g.id, child: Text(g.path)),
              ],
              onChanged: (v) => setState(() => _parentId = v),
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Group category (contains subcategories)'),
            value: _isGroup,
            onChanged: (v) => setState(() => _isGroup = v),
          ),
          const SizedBox(height: 8),
          ColorPickerRow(value: _color, onChanged: (v) => setState(() => _color = v)),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: kExpense))),
          const SizedBox(height: 20),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

// ── Contacts ─────────────────────────────────────────────────────────────────

class ContactsScreen extends ConsumerWidget {
  const ContactsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contacts = ref.watch(contactsProvider(false));
    return Scaffold(
      appBar: AppBar(title: const Text('Contacts')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => showFormSheet(context, const ContactForm()),
        child: const Icon(Icons.person_add_alt),
      ),
      body: AsyncBody(
        value: contacts,
        builder: (list) => list.isEmpty
            ? const EmptyState(icon: Icons.people_outline, title: 'No contacts yet', message: 'Tap + to add a person, bank or business.')
            : ListView.builder(
                padding: const EdgeInsets.only(top: 8, bottom: 96),
                itemCount: list.length,
                itemBuilder: (ctx, i) {
                  final c = list[i];
                  return Card(
                    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: ListTile(
                      onTap: () => showFormSheet(ctx, ContactForm(existing: c)),
                      leading: CircleAvatar(child: Text(c.name.isEmpty ? '?' : c.name[0].toUpperCase())),
                      title: Row(children: [Flexible(child: Text(c.name)), PendingBadge(pending: c.isPendingSync)]),
                      subtitle: Text([c.kind.label, if (c.phone != null) c.phone!].join(' · ')),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class ContactForm extends ConsumerStatefulWidget {
  final ContactModel? existing;
  const ContactForm({super.key, this.existing});

  @override
  ConsumerState<ContactForm> createState() => _ContactFormState();
}

class _ContactFormState extends ConsumerState<ContactForm> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _notes = TextEditingController();
  ContactKind _kind = ContactKind.PERSON;
  String? _error;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e != null) {
      _name.text = e.name;
      _phone.text = e.phone ?? '';
      _email.text = e.email ?? '';
      _notes.text = e.notes ?? '';
      _kind = e.kind;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return setState(() => _error = 'Enter a name');
    await ref.read(databaseProvider).saveContact(
          id: widget.existing?.id,
          name: _name.text,
          kind: _kind,
          phone: _phone.text,
          email: _email.text,
          notes: _notes.text,
        );
    await ref.read(syncControllerProvider.notifier).afterLocalWrite();
    if (mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (!await confirmDialog(context, title: 'Delete or archive contact?', message: 'Contacts with debt records will be archived.')) return;
    try {
      await ref.read(databaseProvider).deleteContact(widget.existing!.id);
      await ref.read(syncControllerProvider.notifier).afterLocalWrite();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(title: widget.existing == null ? 'New contact' : 'Edit contact', onDelete: widget.existing == null ? null : _delete),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 12),
          DropdownButtonFormField<ContactKind>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: 'Kind'),
            items: [for (final k in ContactKind.values) DropdownMenuItem(value: k, child: Text(k.label))],
            onChanged: (v) => setState(() => _kind = v ?? _kind),
          ),
          const SizedBox(height: 12),
          TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Phone (optional)')),
          const SizedBox(height: 12),
          TextField(controller: _email, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration(labelText: 'Email (optional)')),
          const SizedBox(height: 12),
          TextField(controller: _notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notes (optional)')),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: kExpense))),
          const SizedBox(height: 20),
          FilledButton(onPressed: _save, child: const Text('Save')),
        ],
      ),
    );
  }
}

// ── Tags ─────────────────────────────────────────────────────────────────────

class TagsScreen extends ConsumerWidget {
  const TagsScreen({super.key});

  Future<void> _openForm(BuildContext context, WidgetRef ref, [TagModel? existing]) async {
    final name = TextEditingController(text: existing?.name ?? '');
    var color = existing?.color ?? Formatters.colorSwatches.first;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(existing == null ? 'New tag' : 'Edit tag'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Tag name', prefixText: '#')),
              const SizedBox(height: 14),
              ColorPickerRow(value: color, onChanged: (v) => setState(() => color = v)),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (name.text.trim().isEmpty) return;
                await ref.read(databaseProvider).saveTag(id: existing?.id, name: name.text, color: color);
                await ref.read(syncControllerProvider.notifier).afterLocalWrite();
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tags = ref.watch(tagsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Tags')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _openForm(context, ref),
        child: const Icon(Icons.add),
      ),
      body: AsyncBody(
        value: tags,
        builder: (list) => list.isEmpty
            ? const EmptyState(icon: Icons.label_outline, title: 'No tags yet', message: 'Tags let you cross-cut transactions across categories.')
            : ListView.builder(
                padding: const EdgeInsets.only(top: 8, bottom: 96),
                itemCount: list.length,
                itemBuilder: (ctx, i) {
                  final t = list[i];
                  return Card(
                    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: ListTile(
                      onTap: () => _openForm(ctx, ref, t),
                      leading: CircleAvatar(backgroundColor: Formatters.parseColor(t.color), radius: 14),
                      title: Row(children: [Flexible(child: Text('#${t.name}')), PendingBadge(pending: t.isPendingSync)]),
                      trailing: Text('${t.transactionCount}'),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  final VoidCallback? onDelete;
  const _Header({required this.title, this.onDelete});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Row(children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold))),
          if (onDelete != null) IconButton(onPressed: onDelete, icon: const Icon(Icons.delete_outline, color: kExpense)),
        ]),
      );
}

