import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/categories.dart';
import '../../core/constants/enums.dart';
import '../../core/utils/currency_formatter.dart';
import '../../data/database/app_database.dart';
import '../../data/models/financial_summaries.dart';
import '../../providers/providers.dart';
import 'quick_entry_parser.dart';

/// Screens Siri and Shortcuts can open. The names match the Swift `AppEnum`.
enum SiriScreen {
  home(AppRoute.dashboard),
  history(AppRoute.transactions),
  monthly(AppRoute.monthly),
  graphs(AppRoute.graphs),
  goals(AppRoute.goals),
  dollarTracker(AppRoute.dollarTracker),
  settings(AppRoute.settings),
  export(AppRoute.exportData);

  const SiriScreen(this.route);

  final AppRoute route;
}

/// Everything Siri, Shortcuts and on-device models can do, using the same
/// repositories and rules as the screens. The Swift side
/// (`SiriIntents.swift`) only passes parameters in and speaks the message.
///
/// Every reply is `{ok: bool, message: String, items: List<Map>}`.
///
/// With the app lock on, entries can be added but amounts are never read
/// back.
class SiriActions {
  SiriActions(
    this._container, {
    this.onOpenScreen,
    this.refresh,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ProviderContainer _container;

  /// Only set when the app has a UI.
  final void Function(SiriScreen screen)? onOpenScreen;

  /// Runs before anything that reads balances (imports waiting bank SMS).
  final Future<void> Function()? refresh;

  final DateTime Function() _now;

  static const _listLimit = 100;
  static const _lockedMessage =
      'App lock is on, so I will not read amounts out. Open SpendSplit.';

  AppDatabase get _db => _container.read(appDatabaseProvider);
  bool get _locked => _container.read(appSettingsProvider).biometricEnabled;

  Future<Map<String, Object?>> handle(
    String method,
    Map<Object?, Object?> args,
  ) async {
    try {
      return await _handle(method, args);
    } on _Refusal catch (refusal) {
      return _fail(refusal.message);
    } on Exception {
      return _fail('SpendSplit could not do that. Open the app.');
    }
  }

  Future<Map<String, Object?>> _handle(
    String method,
    Map<Object?, Object?> args,
  ) async {
    String text(String key) => (args[key] as String? ?? '').trim();
    int? id(String key) => (args[key] as num?)?.toInt();
    double amount([String key = 'amount']) {
      final value = (args[key] as num?)?.toDouble();
      if (value == null || !value.isFinite || value <= 0) {
        throw const _Refusal('The amount has to be more than zero.');
      }
      return value;
    }

    final query = text('query').toLowerCase();
    bool matches(String value) => value.toLowerCase().contains(query);

    switch (method) {
      // A copy of the data for the user's own reports.
      case 'exportData':
        return _exportData();

      // Lists, used by Siri to offer choices.
      case 'listCategories':
        final rows = await _db.categoryDao.getMainCategories();
        return _items([
          for (final c in rows)
            if (matches(c.name)) _item(c.id, c.name),
        ]);
      case 'listDollarCategories':
        final rows = await _dollarCategories();
        return _items([
          for (final c in rows)
            if (matches(c.name)) _item(c.id, c.name),
        ]);
      case 'listGoals':
        final rows = await _db.savingsGoalDao.getGoals();
        return _items([
          for (final g in rows)
            if (matches(g.name)) _item(g.id, g.name),
        ]);
      case 'listTemplates':
        final rows = await _db.transactionTemplateDao.watchTemplates().first;
        return _items([
          for (final t in rows)
            if (matches(t.name)) _item(t.id, t.name),
        ]);
      case 'listEntries':
        if (_locked) return _items(const []);
        return _items(await _entryItems(query));

      // Adding
      case 'addExpense':
        final value = amount();
        final category = await _category(id('categoryId'));
        await _addEntry(
          TransactionType.expense,
          value,
          categoryId: category.id,
          note: text('note'),
          date: _date(args['date']),
        );
        return _ok(await _added('${_money(value)} for ${category.name}'));
      case 'addIncome':
        final value = amount();
        final source = text('source').isEmpty ? 'other' : text('source');
        await _addEntry(
          TransactionType.income,
          value,
          source: source,
          note: text('note'),
          date: _date(args['date']),
        );
        return _ok(await _added('${_money(value)} of income'));
      case 'saveToSavings':
        return _moveSavings(
          TransactionType.savingsDeposit,
          amount(),
          id('goalId'),
          text('note'),
        );
      case 'withdrawSavings':
        return _moveSavings(
          TransactionType.savingsWithdrawal,
          amount(),
          id('goalId'),
          text('note'),
        );
      case 'addDollarExpense':
        return _addDollar(amount(), text('purpose'), id('categoryId'));
      case 'quickAdd':
        return _quickAdd(text('text'));
      case 'logTemplate':
        return _logTemplate(id('id'), (args['amount'] as num?)?.toDouble());

      // Reading
      case 'balance':
        final summary = await _balance();
        return _ok(
          'Available ${_money(summary.availableBalance)}, '
          'savings ${_money(summary.savingsBalance)}, '
          'total ${_money(summary.totalBalance)}.',
          value: summary.availableBalance,
        );
      case 'monthSummary':
        return _monthSummary();
      case 'dollarRemaining':
        await _beforeRead();
        final expenses = await _db.dollarExpenseDao.watchExpenses().first;
        final dollars = FinanceCalculators.dollarSummary(
          expenses: expenses,
          annualLimit: _container.read(appSettingsProvider).dollarAnnualLimit,
          year: _now().year,
          asOf: _now(),
        );
        return _ok(
          '${formatUsdAmount(dollars.remaining, fractionDigits: 2)} left this '
          'year, ${formatUsdAmount(dollars.spentYtd, fractionDigits: 2)} spent.',
          value: dollars.remaining,
        );
      case 'goalProgress':
        await _beforeRead();
        final goals = await _db.savingsGoalDao.getGoals(
          includeCompleted: false,
        );
        return _ok(
          goals.isEmpty
              ? 'You have no open goals.'
              : [
                  for (final g in goals.take(5))
                    '${g.name} ${_money(g.currentAmount)} of '
                        '${_money(g.targetAmount)}',
                ].join(', '),
        );
      case 'recentEntries':
        await _beforeRead();
        final recent = (await _entryItems('')).take(5).toList();
        return _ok(
          recent.isEmpty
              ? 'No entries yet.'
              : [for (final e in recent) e['title']].join(', '),
          items: recent,
        );

      // Changing
      case 'deleteLastEntry':
        final last = await _lastEntry();
        if (last == null) return _fail('There is nothing to delete.');
        return _deleteEntry(last);
      case 'describeLastEntry':
        final last = await _lastEntry();
        if (last == null) return _fail('There is nothing to delete.');
        return _ok(
          _locked ? 'your last entry' : await _describe(last),
          items: [_item(last.id, '')],
        );
      case 'deleteEntry':
        return _deleteEntry(await _entry(id('id')));
      case 'editEntry':
        return _editEntry(
          await _entry(id('id')),
          (args['amount'] as num?)?.toDouble(),
          id('categoryId'),
          text('note'),
        );
      case 'createGoal':
        final name = text('name');
        if (name.isEmpty) return _fail('The goal needs a name.');
        final target = amount('target');
        await _db.savingsGoalDao.insertGoal(
          SavingsGoalsTableCompanion.insert(
            name: name,
            targetAmount: target,
            deadline: Value(DateTime.tryParse(text('date'))),
          ),
        );
        return _ok('Created the goal $name.');
      case 'completeGoal':
        final goal = await _goal(id('id'));
        await _db.savingsGoalDao.updateGoal(
          goal.copyWith(isCompleted: true, completedAt: Value(_now())),
        );
        return _ok('Marked ${goal.name} complete.');
      case 'deleteGoal':
        final goal = await _goal(id('id'));
        await _db.savingsGoalDao.deleteGoalWithReferenceCleanup(goal.id);
        return _ok('Deleted the goal ${goal.name}.');
      case 'setMonthlyBudget':
        final value = amount();
        await _container
            .read(appSettingsProvider.notifier)
            .setMonthlyExpenseBudget(value);
        return _ok('Monthly budget set to ${_money(value)}.');
      case 'setCategoryBudget':
        final category = await _category(id('categoryId'));
        final value = (args['amount'] as num?)?.toDouble() ?? -1;
        if (!value.isFinite || value < 0) {
          return _fail('The budget cannot be negative.');
        }
        if (value == 0) {
          await _db.categoryBudgetDao.clearBudget(category.id);
          return _ok('Removed the ${category.name} budget.');
        }
        await _db.categoryBudgetDao.setBudget(category.id, value);
        return _ok('${category.name} budget set to ${_money(value)}.');
      case 'addCategory':
        return _addCategory(text('name'));
      case 'setDollarLimit':
        final value = amount();
        final settings = _container.read(appSettingsProvider.notifier);
        await settings.setDollarAnnualLimit(value);
        await settings.setDollarLimitYear(_now().year);
        return _ok('Dollar limit set to ${formatUsdAmount(value)}.');

      // App
      case 'openScreen':
        final screen = SiriScreen.values
            .where((s) => s.name == text('screen'))
            .firstOrNull;
        if (screen == null || onOpenScreen == null) {
          return _fail('Open SpendSplit to do that.');
        }
        onOpenScreen!(screen);
        return _ok('Opening SpendSplit.');
    }
    return _fail('SpendSplit does not know how to do that.');
  }

  // -------------------------------------------------------------------
  // Writes

  Future<void> _addEntry(
    TransactionType type,
    double amount, {
    int? categoryId,
    int? goalId,
    String? source,
    String note = '',
    DateTime? date,
  }) async {
    // Same transaction as the add sheet: the entry and its goal move
    // together or not at all.
    await _db.transaction(() async {
      await _db.transactionDao.insertTransaction(
        TransactionsTableCompanion.insert(
          type: type.dbValue,
          amount: amount,
          categoryId: Value(categoryId),
          savingsGoalId: Value(goalId),
          source: Value(source),
          note: Value(note.isEmpty ? null : note),
          date: date ?? _now(),
        ),
      );
      if (goalId != null) {
        await _adjustGoal(goalId, _goalDelta(type, amount));
      }
    });
  }

  Future<Map<String, Object?>> _moveSavings(
    TransactionType type,
    double amount,
    int? goalId,
    String note,
  ) async {
    final goal = goalId == null ? null : await _goal(goalId);
    await _addEntry(type, amount, goalId: goal?.id, note: note);
    final verb = type == TransactionType.savingsDeposit
        ? 'Saved ${_money(amount)}'
        : 'Took ${_money(amount)} out of savings';
    final where = goal == null
        ? ''
        : type == TransactionType.savingsDeposit
        ? ' towards ${goal.name}'
        : ' from ${goal.name}';
    return _ok('$verb$where.');
  }

  Future<Map<String, Object?>> _addDollar(
    double amount,
    String purpose,
    int? categoryId,
  ) async {
    final categories = await _dollarCategories();
    final category =
        categories.where((c) => c.id == categoryId).firstOrNull ??
        categories.where((c) => c.name == 'Subscription').firstOrNull ??
        categories.firstOrNull;
    if (category == null) return _fail('There is no dollar category.');
    final label = purpose.isEmpty ? category.name : purpose;
    await _db.dollarExpenseDao.insertExpense(
      DollarExpensesTableCompanion.insert(
        amount: amount,
        purpose: label,
        categoryId: category.id,
        date: _now(),
      ),
    );
    return _ok(
      'Added ${formatUsdAmount(amount, fractionDigits: 2)} for $label to the '
      'Dollar Tracker.',
    );
  }

  Future<Map<String, Object?>> _quickAdd(String input) async {
    if (input.isEmpty) return _fail('Tell me what to add.');
    final main = await _db.categoryDao.getMainCategories();
    final dollar = await _dollarCategories();
    var entry = parseQuickEntry(
      input,
      categories: [for (final c in main) c.name],
    );
    if (entry?.kind == QuickEntryKind.dollar) {
      entry = parseQuickEntry(
        input,
        categories: [for (final c in dollar) c.name],
      );
    }
    if (entry == null) {
      return _fail('I could not tell the amount in "$input".');
    }
    switch (entry.kind) {
      case QuickEntryKind.expense:
        final name = entry.category ?? DefaultCategories.other;
        final category = main.firstWhere(
          (c) => c.name == name,
          orElse: () => main.first,
        );
        await _addEntry(
          TransactionType.expense,
          entry.amount,
          categoryId: category.id,
          note: entry.note,
        );
        return _ok(
          await _added('${_money(entry.amount)} for ${category.name}'),
        );
      case QuickEntryKind.income:
        await _addEntry(
          TransactionType.income,
          entry.amount,
          source: entry.incomeSource,
          note: entry.note,
        );
        return _ok(await _added('${_money(entry.amount)} of income'));
      case QuickEntryKind.deposit:
        return _moveSavings(
          TransactionType.savingsDeposit,
          entry.amount,
          null,
          entry.note,
        );
      case QuickEntryKind.withdrawal:
        return _moveSavings(
          TransactionType.savingsWithdrawal,
          entry.amount,
          null,
          entry.note,
        );
      case QuickEntryKind.dollar:
        final category = dollar
            .where((c) => c.name == entry!.category)
            .firstOrNull;
        return _addDollar(entry.amount, entry.note, category?.id);
    }
  }

  Future<Map<String, Object?>> _logTemplate(int? id, double? amount) async {
    final templates = await _db.transactionTemplateDao.watchTemplates().first;
    final template = templates.where((t) => t.id == id).firstOrNull;
    if (template == null) return _fail('That template no longer exists.');
    final value = amount ?? template.amount;
    if (value == null || !value.isFinite || value <= 0) {
      return _fail('${template.name} has no amount. Say how much.');
    }
    final type = TransactionType.fromDbValue(template.type);
    var categoryId = type == TransactionType.expense
        ? template.categoryId
        : null;
    if (type == TransactionType.expense && categoryId == null) {
      categoryId = (await _db.categoryDao.getMainCategories())
          .where((c) => c.name == DefaultCategories.other)
          .firstOrNull
          ?.id;
    }
    await _addEntry(
      type,
      value,
      categoryId: categoryId,
      source: type == TransactionType.income ? template.source : null,
      note: template.note ?? '',
    );
    await _db.transactionTemplateDao.markUsed(template.id);
    return _ok('Logged ${template.name}.');
  }

  Future<Map<String, Object?>> _deleteEntry(TransactionsTableData entry) async {
    final spoken = _locked ? 'the entry' : await _describe(entry);
    await _db.transaction(() async {
      await _db.transactionDao.deleteTransactionById(entry.id);
      final goalId = entry.savingsGoalId;
      if (goalId != null) {
        final type = TransactionType.fromDbValue(entry.type);
        await _adjustGoal(goalId, -_goalDelta(type, entry.amount));
      }
    });
    return _ok('Deleted $spoken.');
  }

  Future<Map<String, Object?>> _editEntry(
    TransactionsTableData entry,
    double? amount,
    int? categoryId,
    String note,
  ) async {
    if (amount != null && (!amount.isFinite || amount <= 0)) {
      return _fail('The amount has to be more than zero.');
    }
    if (amount == null && categoryId == null && note.isEmpty) {
      return _fail('Nothing to change.');
    }
    final type = TransactionType.fromDbValue(entry.type);
    final category = categoryId != null && type == TransactionType.expense
        ? await _category(categoryId)
        : null;
    await _db.transaction(() async {
      await _db.transactionDao.updateTransaction(
        entry.copyWith(
          amount: amount ?? entry.amount,
          categoryId: category == null
              ? const Value.absent()
              : Value(category.id),
          note: note.isEmpty ? const Value.absent() : Value(note),
          // Saving counts as reviewed, as in the edit sheet.
          needsReview: false,
        ),
      );
      final goalId = entry.savingsGoalId;
      if (goalId != null && amount != null) {
        await _adjustGoal(
          goalId,
          _goalDelta(type, amount) - _goalDelta(type, entry.amount),
        );
      }
    });
    return _ok('Updated the entry.');
  }

  Future<Map<String, Object?>> _addCategory(String name) async {
    if (name.isEmpty) return _fail('The category needs a name.');
    final existing = await _db.categoryDao.getMainCategories();
    if (existing.any((c) => c.name.toLowerCase() == name.toLowerCase())) {
      return _fail('$name already exists.');
    }
    await _db.categoryDao.insertCategory(
      CategoriesTableCompanion.insert(
        name: name,
        icon: 'misc',
        color: CategoryColors
            .swatches[existing.length % CategoryColors.swatches.length],
        isPredefined: const Value(false),
        isDollarCategory: const Value(false),
      ),
    );
    return _ok('Added the category $name.');
  }

  Future<void> _adjustGoal(int goalId, double delta) async {
    final ok = await _db.savingsGoalDao.adjustCurrentAmountBy(goalId, delta);
    // Thrown inside the transaction, so the entry is rolled back too.
    if (!ok) {
      throw const _Refusal('That goal does not have enough saved.');
    }
  }

  static double _goalDelta(TransactionType type, double amount) =>
      switch (type) {
        TransactionType.savingsDeposit => amount,
        TransactionType.savingsWithdrawal => -amount,
        _ => 0,
      };

  // -------------------------------------------------------------------
  // Reads

  /// Refuses when the app lock is on, and picks up waiting bank SMS.
  Future<void> _beforeRead() async {
    if (_locked) throw const _Refusal(_lockedMessage);
    await refresh?.call();
  }

  Future<BalanceSummary> _balance() async {
    await _beforeRead();
    return FinanceCalculators.balanceSummary(
      transactions: await _db.transactionDao.getTransactions(),
      initialBalance: _container.read(appSettingsProvider).initialBalance,
      asOf: _now(),
    );
  }

  /// The data in the backup's shape, without the card number and SMS text.
  /// Marked `report` so Restore refuses it. Off while the app lock is on.
  Future<Map<String, Object?>> _exportData() async {
    await _beforeRead();
    final settings = _container.read(appSettingsProvider);
    final tables = await _container
        .read(snapshotServiceProvider)
        .exportTables();
    for (final row in tables['transactions'] as List) {
      (row as Map).remove('smsRef');
    }
    return {
      ..._ok('Exported your SpendSplit data.'),
      'data': jsonEncode({
        'version': 'report',
        'app': 'spendsplit',
        'exportedAt': _now().toIso8601String(),
        'settings': {
          'dollarAnnualLimit': settings.dollarAnnualLimit,
          'dollarLimitYear': settings.dollarLimitYear,
          'initialBalance': settings.initialBalance,
          'monthlyExpenseBudget': settings.monthlyExpenseBudget,
        },
        ...tables,
      }),
    };
  }

  Future<Map<String, Object?>> _monthSummary() async {
    await _beforeRead();
    final now = _now();
    final posted = (await _db.transactionDao.getTransactions()).where(
      (t) => !t.date.isAfter(now),
    );
    final month = FinanceCalculators.monthlySummary(
      transactions: posted,
      month: now,
    );
    final budget = _container.read(appSettingsProvider).monthlyExpenseBudget;
    final left = budget <= 0
        ? ''
        : budget >= month.expenses
        ? ' ${_money(budget - month.expenses)} of the budget is left.'
        : ' You are ${_money(month.expenses - budget)} over budget.';
    return _ok(
      'This month: spent ${_money(month.expenses)}, '
      'income ${_money(month.income)}, saved ${_money(month.saved)}.$left',
      value: month.expenses,
    );
  }

  Future<List<CategoriesTableData>> _dollarCategories() =>
      _db.categoryDao.watchDollarCategories().first;

  /// The entry added most recently, whatever date it carries.
  Future<TransactionsTableData?> _lastEntry() async {
    final all = await _db.transactionDao.getTransactions();
    if (all.isEmpty) return null;
    return all.reduce((a, b) {
      final order = a.createdAt.compareTo(b.createdAt);
      if (order != 0) return order > 0 ? a : b;
      return a.id > b.id ? a : b;
    });
  }

  Future<List<Map<String, Object>>> _entryItems(String query) async {
    final entries = await _db.transactionDao.getTransactions();
    final names = await _categoryNames();
    final items = <Map<String, Object>>[];
    for (final entry in entries) {
      final title = _title(entry, names);
      final note = entry.note ?? '';
      if (!'$title $note'.toLowerCase().contains(query)) continue;
      final day = entry.date.toIso8601String().substring(0, 10);
      items.add(_item(entry.id, title, note.isEmpty ? day : '$day, $note'));
      if (items.length == _listLimit) break;
    }
    return items;
  }

  Future<Map<int, String>> _categoryNames() async => {
    for (final c in await _db.categoryDao.getMainCategories()) c.id: c.name,
  };

  String _title(TransactionsTableData entry, Map<int, String> names) {
    final what = switch (TransactionType.fromDbValue(entry.type)) {
      TransactionType.expense => names[entry.categoryId] ?? 'expense',
      TransactionType.income => 'income',
      TransactionType.savingsDeposit => 'savings',
      TransactionType.savingsWithdrawal => 'savings withdrawal',
    };
    return '${_money(entry.amount)} $what';
  }

  Future<String> _describe(TransactionsTableData entry) async =>
      _title(entry, await _categoryNames());

  Future<String> _added(String what) async {
    if (_locked) return 'Added $what.';
    final summary = await _balance();
    return 'Added $what. ${_money(summary.availableBalance)} available.';
  }

  // -------------------------------------------------------------------

  Future<CategoriesTableData> _category(int? id) async {
    final row = id == null ? null : await _db.categoryDao.getCategoryById(id);
    if (row == null || row.isDollarCategory) {
      throw const _Refusal('That category no longer exists.');
    }
    return row;
  }

  Future<SavingsGoalsTableData> _goal(int? id) async {
    final row = id == null ? null : await _db.savingsGoalDao.getGoalById(id);
    if (row == null) throw const _Refusal('That goal no longer exists.');
    return row;
  }

  Future<TransactionsTableData> _entry(int? id) async {
    final row = id == null
        ? null
        : await _db.transactionDao.getTransactionById(id);
    if (row == null) throw const _Refusal('That entry no longer exists.');
    return row;
  }

  /// `yyyy-MM-dd` from Swift at the current time of day, or now.
  DateTime _date(Object? raw) {
    final parsed = raw is String ? DateTime.tryParse(raw) : null;
    final now = _now();
    if (parsed == null) return now;
    return DateTime(
      parsed.year,
      parsed.month,
      parsed.day,
      now.hour,
      now.minute,
      now.second,
    );
  }

  static String _money(double amount) => formatBdtExact(amount);

  static Map<String, Object> _item(
    int id,
    String title, [
    String subtitle = '',
  ]) => {'id': id, 'title': title, 'subtitle': subtitle};

  static Map<String, Object?> _items(List<Map<String, Object>> items) =>
      _ok('', items: items);

  static Map<String, Object?> _ok(
    String message, {
    List<Map<String, Object>> items = const [],
    double? value,
  }) => {'ok': true, 'message': message, 'items': items, 'value': value};

  static Map<String, Object?> _fail(String message) => {
    'ok': false,
    'message': message,
    'items': const <Map<String, Object>>[],
  };
}

class _Refusal implements Exception {
  const _Refusal(this.message);

  final String message;
}
