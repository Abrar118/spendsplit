import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/constants/enums.dart';
import '../data/database/app_database.dart';
import '../data/models/accounts.dart';
import '../data/models/app_settings.dart';
import '../data/models/financial_summaries.dart';
import '../data/repositories/account_repository.dart';
import '../data/repositories/category_repository.dart';
import '../data/repositories/dollar_tracker_repository.dart';
import '../data/repositories/savings_repository.dart';
import '../data/repositories/settings_repository.dart';
import '../data/repositories/secure_storage_repository.dart';
import '../data/repositories/snapshot_service.dart';
import '../data/repositories/transaction_repository.dart';
import '../data/repositories/transaction_template_repository.dart';
import '../features/sms_import/message_pattern.dart';

final sharedPreferencesProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError('sharedPreferencesProvider must be overridden');
});

final secureStorageProvider = Provider<SecureStorageRepository>((ref) {
  throw UnimplementedError('secureStorageProvider must be overridden');
});

/// Pre-loaded at startup from secure storage so providers can read synchronously.
final secureCardNumberProvider = Provider<String>((ref) => '');
final secureInitialBalanceProvider = Provider<double>((ref) => 0.0);

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});

final transactionRepositoryProvider = Provider<TransactionRepository>((ref) {
  return TransactionRepository(ref.watch(appDatabaseProvider).transactionDao);
});

final categoryRepositoryProvider = Provider<CategoryRepository>((ref) {
  return CategoryRepository(ref.watch(appDatabaseProvider).categoryDao);
});

final savingsRepositoryProvider = Provider<SavingsRepository>((ref) {
  return SavingsRepository(ref.watch(appDatabaseProvider).savingsGoalDao);
});

final dollarTrackerRepositoryProvider = Provider<DollarTrackerRepository>((
  ref,
) {
  return DollarTrackerRepository(
    ref.watch(appDatabaseProvider).dollarExpenseDao,
  );
});

final settingsRepositoryProvider = Provider<SettingsRepository>((ref) {
  return SettingsRepository(ref.watch(sharedPreferencesProvider));
});

class SettingsController extends Notifier<AppSettings> {
  @override
  AppSettings build() {
    final base = ref.watch(settingsRepositoryProvider).loadSettings();
    // Override card number and initial balance from secure storage
    return base.copyWith(
      cardNumber: ref.read(secureCardNumberProvider),
      initialBalance: ref.read(secureInitialBalanceProvider),
    );
  }

  Future<void> setBiometricEnabled(bool value) async {
    await ref.read(settingsRepositoryProvider).setBiometricEnabled(value);
    state = state.copyWith(biometricEnabled: value);
  }

  Future<void> setDollarAnnualLimit(double value) async {
    await ref.read(settingsRepositoryProvider).setDollarAnnualLimit(value);
    state = state.copyWith(dollarAnnualLimit: value);
  }

  Future<void> setDollarLimitYear(int value) async {
    await ref.read(settingsRepositoryProvider).setDollarLimitYear(value);
    state = state.copyWith(dollarLimitYear: value);
  }

  Future<void> setInitialBalance(double value) async {
    await ref.read(secureStorageProvider).setInitialBalance(value);
    state = state.copyWith(initialBalance: value);
  }

  Future<void> setMonthlyExpenseBudget(double value) async {
    await ref.read(settingsRepositoryProvider).setMonthlyExpenseBudget(value);
    state = state.copyWith(monthlyExpenseBudget: value);
  }

  Future<void> dismissRecapForMonth(String monthKey) async {
    await ref.read(settingsRepositoryProvider).setRecapDismissedMonth(monthKey);
    state = state.copyWith(recapDismissedMonth: monthKey);
  }

  Future<void> setCardNumber(String value) async {
    await ref.read(secureStorageProvider).setCardNumber(value);
    state = state.copyWith(cardNumber: value);
  }

  /// Re-reads SharedPreferences from disk. Each Dart engine (app and the SMS
  /// background one) caches its own copy, so a value the other engine wrote
  /// is invisible until this runs. Keystore values aren't affected.
  Future<void> reloadFromDisk() async {
    await ref.read(sharedPreferencesProvider).reload();
    state = ref
        .read(settingsRepositoryProvider)
        .loadSettings()
        .copyWith(
          cardNumber: state.cardNumber,
          initialBalance: state.initialBalance,
        );
  }

  Future<void> enableSmsImport(int nowMillis) async {
    await ref.read(settingsRepositoryProvider).setSmsImportSince(nowMillis);
    state = state.copyWith(smsImportSince: () => nowMillis);
  }

  Future<void> disableSmsImport() async {
    await ref.read(settingsRepositoryProvider).setSmsImportSince(null);
    state = state.copyWith(smsImportSince: () => null);
  }

  /// Advances the watermark, seen refs and bank balance after an import.
  /// No-op when import was switched off while it ran, so it can't re-enable
  /// itself.
  Future<void> recordSmsImport({
    required int watermark,
    required List<String> seenRefs,
    double? balance,
    DateTime? balanceAt,
  }) async {
    final since = state.smsImportSince;
    if (since == null) return;
    final repo = ref.read(settingsRepositoryProvider);
    if (watermark > since) {
      await repo.setSmsImportSince(watermark);
      state = state.copyWith(smsImportSince: () => watermark);
    }
    await repo.setSmsSeenRefs(seenRefs);
    state = state.copyWith(smsSeenRefs: seenRefs);
    final currentAt = state.bankBalanceAt;
    if (balance != null &&
        balanceAt != null &&
        (currentAt == null || !balanceAt.isBefore(currentAt))) {
      await repo.setBankBalance(balance, balanceAt);
      state = state.copyWith(
        bankBalance: () => balance,
        bankBalanceAt: () => balanceAt,
      );
    }
  }

  /// Keeps messages that looked like transactions but didn't parse, so a new
  /// pattern can read them later.
  Future<void> recordUnread(List<UnreadMessage> messages) async {
    if (messages.isEmpty) return;
    final known = {for (final m in state.unread) m.ref};
    await setUnread([
      ...state.unread,
      ...messages.where((m) => known.add(m.ref)),
    ]);
  }

  /// Replaces the kept messages with [messages], newest [maxUnread] only.
  Future<void> setUnread(List<UnreadMessage> messages) async {
    final kept = messages.length <= maxUnread
        ? messages
        : messages.sublist(messages.length - maxUnread);
    await ref.read(settingsRepositoryProvider).setUnread(kept);
    state = state.copyWith(unread: kept);
  }

  Future<void> setCurrentAccountId(int id) async {
    await ref.read(settingsRepositoryProvider).setCurrentAccountId(id);
    state = state.copyWith(currentAccountId: id);
  }

  Future<void> setMessagePatterns(List<MessagePattern> patterns) async {
    await ref.read(settingsRepositoryProvider).setMessagePatterns(patterns);
    state = state.copyWith(messagePatterns: patterns);
  }

  /// The newest bank balance seen for an account other than the main one
  /// (whose balance goes through [recordSmsImport]).
  Future<void> recordAccountBankBalance(
    int accountId,
    double balance,
    DateTime at,
  ) async {
    if (!state.smsImportEnabled) return;
    final current = state.accountBankBalances[accountId];
    if (current != null && at.isBefore(current.at)) return;
    final next = {
      ...state.accountBankBalances,
      accountId: (balance: balance, at: at),
    };
    await ref.read(settingsRepositoryProvider).setAccountBankBalances(next);
    state = state.copyWith(accountBankBalances: next);
  }

  /// Backup restore. Permissions aren't in a backup, so the backup's SMS
  /// watermark is kept only when this phone already grants READ_SMS;
  /// otherwise import goes off. Bank balances are always cleared and the next
  /// import repopulates them. Returns true when this switched import off.
  Future<bool> restoreSmsImport({
    required int? since,
    required bool readGranted,
  }) async {
    final wasEnabled = state.smsImportEnabled;
    final next = readGranted ? since : null;
    final repo = ref.read(settingsRepositoryProvider);
    await repo.setSmsImportSince(next);
    await repo.setSmsSeenRefs(const []);
    await repo.setBankBalance(null, null);
    await repo.setAccountBankBalances(const {});
    state = state.copyWith(
      accountBankBalances: const {},
      smsImportSince: () => next,
      smsSeenRefs: const [],
      bankBalance: () => null,
      bankBalanceAt: () => null,
    );
    return wasEnabled && next == null;
  }
}

final appSettingsProvider = NotifierProvider<SettingsController, AppSettings>(
  SettingsController.new,
);

final categoriesProvider = StreamProvider((ref) {
  return ref.watch(categoryRepositoryProvider).watchMainCategories();
});

final dollarCategoriesProvider = StreamProvider((ref) {
  return ref.watch(categoryRepositoryProvider).watchDollarCategories();
});

final transactionsProvider = StreamProvider((ref) {
  return ref.watch(transactionRepositoryProvider).watchTransactions();
});

final savingsGoalsProvider = StreamProvider((ref) {
  return ref.watch(savingsRepositoryProvider).watchGoals();
});

final dollarExpensesProvider = StreamProvider((ref) {
  return ref.watch(dollarTrackerRepositoryProvider).watchExpenses();
});

final dollarExpensesForYearProvider =
    StreamProvider.family<List<DollarExpensesTableData>, int>((ref, year) {
      return ref
          .watch(dollarTrackerRepositoryProvider)
          .watchExpensesForYear(year);
    });

/// Bumped on resume and at midnight (see `SpendSplitApp`). Date-based
/// providers watch it so "today", "this month" and the future-dated cutoff
/// move on while the app stays in memory. Read `DateTime.now()` alongside it
/// rather than storing a time here: a stored time would lag behind entries
/// saved after the last bump.
final clockTickProvider = StateProvider<int>((ref) => 0);

/// Transactions dated up to now. Balances, charts and summaries use these, so
/// a future-dated entry counts once its date arrives. Lists show everything.
final postedTransactionsProvider =
    Provider<AsyncValue<List<TransactionsTableData>>>((ref) {
      ref.watch(clockTickProvider);
      final now = DateTime.now();
      return ref
          .watch(transactionsProvider)
          .whenData(
            (entries) =>
                entries.where((entry) => !entry.date.isAfter(now)).toList(),
          );
    });

final accountRepositoryProvider = Provider<AccountRepository>((ref) {
  return AccountRepository(ref.watch(appDatabaseProvider));
});

final accountsProvider = StreamProvider((ref) {
  return ref.watch(accountRepositoryProvider).watchAccounts();
});

/// The starting balances of every account together.
final openingBalanceProvider = Provider<AsyncValue<double>>((ref) {
  final main = ref.watch(appSettingsProvider).initialBalance;
  return ref
      .watch(accountsProvider)
      .whenData(
        (accounts) => accounts
            .where((account) => account.id != mainAccountId)
            .fold(main, (sum, account) => sum + account.openingBalance),
      );
});

final accountBalancesProvider = Provider<List<AccountBalance>>((ref) {
  final accounts = ref.watch(accountsProvider).valueOrNull;
  final transactions = ref.watch(postedTransactionsProvider).valueOrNull;
  if (accounts == null || transactions == null) return const [];
  return accountBalances(
    accounts: accounts,
    transactions: transactions,
    mainOpeningBalance: ref.watch(appSettingsProvider).initialBalance,
    asOf: DateTime.now(),
  );
});

/// The account picked on Home or History. Null is every account together.
final selectedAccountProvider = StateProvider<int?>((ref) => null);

/// [selectedAccountProvider], as long as there is still such a choice.
final viewedAccountIdProvider = Provider<int?>((ref) {
  final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];
  final selected = ref.watch(selectedAccountProvider);
  return accounts.length > 1 && accounts.any((a) => a.id == selected)
      ? selected
      : null;
});

final currentAccountIdProvider = Provider<int>((ref) {
  final id = ref.watch(appSettingsProvider.select((s) => s.currentAccountId));
  final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];
  return accounts.isEmpty || accounts.any((a) => a.id == id)
      ? id
      : mainAccountId;
});

/// The savings accounts and what they started with.
final savingsAccountsProvider = Provider<({Set<int> ids, double opening})>((
  ref,
) {
  final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];
  final ids = savingsAccountIds(accounts, ref.watch(currentAccountIdProvider));
  final main = ref.watch(appSettingsProvider.select((s) => s.initialBalance));
  return (
    ids: ids,
    opening: accounts
        .where((a) => ids.contains(a.id))
        .fold(
          0.0,
          (sum, a) => sum + (a.id == mainAccountId ? main : a.openingBalance),
        ),
  );
});

final balanceSummaryProvider = Provider<AsyncValue<BalanceSummary>>((ref) {
  final opening = ref.watch(openingBalanceProvider);
  final transactions = ref.watch(postedTransactionsProvider);
  final savings = ref.watch(savingsAccountsProvider);
  if (!opening.hasValue) return const AsyncLoading();

  return transactions.whenData(
    (entries) => FinanceCalculators.balanceSummary(
      transactions: entries,
      initialBalance: opening.value!,
      savingsAccounts: savings.ids,
      savingsOpening: savings.opening,
    ),
  );
});

final balanceTrendProvider = Provider<AsyncValue<List<BalancePoint>>>((ref) {
  final transactions = ref.watch(postedTransactionsProvider);
  final opening = ref.watch(openingBalanceProvider);
  final savings = ref.watch(savingsAccountsProvider);
  if (!opening.hasValue) return const AsyncLoading();

  return transactions.whenData(
    (entries) => FinanceCalculators.balanceTrend(
      transactions: entries,
      initialBalance: opening.value!,
      savingsAccounts: savings.ids,
      savingsOpening: savings.opening,
    ),
  );
});

final currentMonthSummaryProvider = Provider<AsyncValue<MonthlyFinanceSummary>>(
  (ref) {
    final transactions = ref.watch(postedTransactionsProvider);
    final month = DateTime.now();
    final savings = ref.watch(savingsAccountsProvider).ids;

    return transactions.whenData(
      (entries) => FinanceCalculators.monthlySummary(
        transactions: entries,
        month: month,
        savingsAccounts: savings,
      ),
    );
  },
);

final monthlySummaryProvider =
    Provider.family<AsyncValue<MonthlyFinanceSummary>, DateTime>((ref, month) {
      final transactions = ref.watch(postedTransactionsProvider);
      final savings = ref.watch(savingsAccountsProvider).ids;

      return transactions.whenData(
        (entries) => FinanceCalculators.monthlySummary(
          transactions: entries,
          month: month,
          savingsAccounts: savings,
        ),
      );
    });

final monthlyAnalyticsProvider =
    Provider.family<AsyncValue<MonthlyAnalytics>, DateTime>((ref, month) {
      final transactions = ref.watch(postedTransactionsProvider);
      final categories = ref.watch(categoriesProvider);

      if (transactions.hasError) {
        return AsyncError(
          transactions.error!,
          transactions.asError?.stackTrace ?? StackTrace.current,
        );
      }

      if (categories.hasError) {
        return AsyncError(
          categories.error!,
          categories.asError?.stackTrace ?? StackTrace.current,
        );
      }

      if (!transactions.hasValue || !categories.hasValue) {
        return const AsyncLoading();
      }

      final budgets =
          ref.watch(categoryBudgetsProvider).valueOrNull ??
          const <int, double>{};

      return AsyncData(
        FinanceCalculators.monthlyAnalytics(
          transactions: transactions.value!,
          categories: categories.value!,
          month: month,
          categoryBudgets: budgets,
          savingsAccounts: ref.watch(savingsAccountsProvider).ids,
        ),
      );
    });

final dollarTrackerSummaryProvider = Provider<AsyncValue<DollarTrackerSummary>>(
  (ref) {
    final settings = ref.watch(appSettingsProvider);
    final expenses = ref.watch(dollarExpensesProvider);
    ref.watch(clockTickProvider);
    // The calendar year, not `dollarLimitYear`: that only advances once the
    // rollover prompt in the tracker is answered.
    final year = DateTime.now().year;

    return expenses.whenData(
      (entries) => FinanceCalculators.dollarSummary(
        expenses: entries,
        annualLimit: settings.dollarAnnualLimit,
        year: year,
      ),
    );
  },
);

final dollarTrackerSummaryForYearProvider =
    Provider.family<AsyncValue<DollarTrackerSummary>, int>((ref, year) {
      final settings = ref.watch(appSettingsProvider);
      final expenses = ref.watch(dollarExpensesForYearProvider(year));
      ref.watch(clockTickProvider);

      return expenses.whenData(
        (entries) => FinanceCalculators.dollarSummary(
          expenses: entries,
          annualLimit: settings.dollarAnnualLimit,
          year: year,
        ),
      );
    });

final savingsInsightsProvider = Provider<AsyncValue<SavingsInsights>>((ref) {
  final transactions = ref.watch(postedTransactionsProvider);

  return transactions.whenData(
    (entries) => FinanceCalculators.savingsInsights(
      transactions: entries,
      referenceMonth: DateTime.now(),
    ),
  );
});

final snapshotServiceProvider = Provider<SnapshotService>((ref) {
  return SnapshotService(ref.watch(appDatabaseProvider));
});

final transactionTemplateRepositoryProvider =
    Provider<TransactionTemplateRepository>((ref) {
      return TransactionTemplateRepository(
        ref.watch(appDatabaseProvider).transactionTemplateDao,
      );
    });

final transactionTemplatesProvider = StreamProvider((ref) {
  return ref.watch(transactionTemplateRepositoryProvider).watchTemplates();
});

final categoryBudgetsProvider = StreamProvider<Map<int, double>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db.categoryBudgetDao.watchAll().map(
    (rows) => {for (final row in rows) row.categoryId: row.monthlyLimit},
  );
});

/// Templates flagged "monthly" that have no matching transaction in the
/// current calendar month. A match is the same type and, for
/// expense/savings templates with a category, the same category — or, for
/// income templates with a source, the same source. Amount is not compared.
final expectedThisMonthProvider = Provider<List<TransactionTemplatesTableData>>(
  (ref) {
    final templates =
        ref.watch(transactionTemplatesProvider).valueOrNull ?? const [];
    final txns = ref.watch(transactionsProvider).valueOrNull ?? const [];
    final monthly = templates.where((t) => t.isMonthly).toList();
    if (monthly.isEmpty) return const [];

    ref.watch(clockTickProvider);
    final now = DateTime.now();
    final thisMonth = txns.where(
      (t) =>
          !t.isTransfer && t.date.year == now.year && t.date.month == now.month,
    );

    bool logged(TransactionTemplatesTableData tpl) {
      return thisMonth.any((t) {
        if (t.type != tpl.type) return false;
        if (TransactionType.fromDbValue(tpl.type) == TransactionType.income) {
          return tpl.source == null || t.source == tpl.source;
        }
        return tpl.categoryId == null || t.categoryId == tpl.categoryId;
      });
    }

    return monthly.where((t) => !logged(t)).toList();
  },
);

/// Month-end recap for the **previous** calendar month.
final monthRecapProvider = Provider<AsyncValue<MonthRecap>>((ref) {
  final transactions = ref.watch(postedTransactionsProvider);
  final categories = ref.watch(categoriesProvider);
  final settings = ref.watch(appSettingsProvider);
  final budgets =
      ref.watch(categoryBudgetsProvider).valueOrNull ?? const <int, double>{};

  if (!transactions.hasValue || !categories.hasValue) {
    return const AsyncLoading();
  }

  final now = DateTime.now();
  return AsyncData(
    FinanceCalculators.monthRecap(
      month: DateTime(now.year, now.month - 1),
      transactions: transactions.value!,
      categories: categories.value!,
      categoryBudgets: budgets,
      monthlyExpenseBudget: settings.monthlyExpenseBudget,
      savingsAccounts: ref.watch(savingsAccountsProvider).ids,
    ),
  );
});

/// Up to three templates with the highest use count (used at least once),
/// surfaced as quick-apply chips in the add-transaction sheet.
final mostUsedTemplatesProvider = Provider<List<TransactionTemplatesTableData>>(
  (ref) {
    final templates =
        ref.watch(transactionTemplatesProvider).valueOrNull ?? const [];
    final used = templates.where((t) => t.useCount > 0).toList()
      ..sort((a, b) => b.useCount.compareTo(a.useCount));
    return used.take(3).toList();
  },
);
