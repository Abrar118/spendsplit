import '../../core/utils/date_utils.dart';
import '../database/app_database.dart';
import 'accounts.dart';

class BalanceSummary {
  const BalanceSummary({
    required this.totalBalance,
    required this.savingsBalance,
    required this.availableBalance,
  });

  final double totalBalance;
  final double savingsBalance;
  final double availableBalance;
}

class MonthlyFinanceSummary {
  const MonthlyFinanceSummary({
    required this.month,
    required this.income,
    required this.expenses,
    required this.saved,
  });

  final DateTime month;
  final double income;
  final double expenses;
  final double saved;
}

class MonthlyCategoryBreakdown {
  const MonthlyCategoryBreakdown({
    required this.categoryId,
    required this.name,
    required this.iconKey,
    required this.colorValue,
    required this.amount,
    required this.share,
    this.monthlyLimit,
  });

  final int? categoryId;
  final String name;
  final String iconKey;
  final int colorValue;
  final double amount;
  final double share;

  /// Optional per-category monthly spending cap. Null when the category has no
  /// budget set (or is the uncategorized bucket).
  final double? monthlyLimit;
}

class MonthlyAnalytics {
  const MonthlyAnalytics({
    required this.summary,
    required this.incomeDelta,
    required this.expenseDelta,
    required this.savingsRate,
    required this.transactionCount,
    required this.categories,
  });

  final MonthlyFinanceSummary summary;
  final double incomeDelta;
  final double expenseDelta;
  final double savingsRate;
  final int transactionCount;
  final List<MonthlyCategoryBreakdown> categories;

  String? get topCategoryName =>
      categories.isEmpty ? null : categories.first.name;
}

class DollarTrackerSummary {
  const DollarTrackerSummary({
    required this.year,
    required this.annualLimit,
    required this.spentYtd,
    required this.remaining,
    required this.pacePerDay,
    required this.projectedYearEnd,
    required this.projectedVsLimit,
    required this.hasPace,
  });

  final int year;
  final double annualLimit;
  final double spentYtd;
  final double remaining;

  /// Average USD spent per elapsed day of [year].
  final double pacePerDay;

  /// [pacePerDay] extrapolated across the whole year.
  final double projectedYearEnd;

  /// [projectedYearEnd] minus [annualLimit] — positive means projected over.
  final double projectedVsLimit;

  /// False until [FinanceCalculators.minPaceDays] into the year; don't show
  /// the projection before then.
  final bool hasPace;

  /// Projected to end the year over the limit (only once [hasPace]).
  bool get projectedOver => hasPace && projectedVsLimit > 0;
}

class SavingsInsights {
  const SavingsInsights({
    required this.averageMonthlySavings,
    required this.monthOverMonthDelta,
  });

  final double averageMonthlySavings;
  final double monthOverMonthDelta;
}

class BalancePoint {
  const BalancePoint({
    required this.month,
    required this.total,
    required this.savings,
    required this.available,
  });

  final DateTime month;
  final double total;
  final double savings;
  final double available;
}

class GoalProjection {
  const GoalProjection({
    required this.weeklyRate,
    required this.estimatedCompletion,
    required this.requiredWeeklyForDeadline,
  });

  /// Net linked contributions per week since the first contribution.
  final double weeklyRate;

  /// When the goal is projected to be fully funded at [weeklyRate].
  /// Null when there is no positive contribution rate to project from.
  final DateTime? estimatedCompletion;

  /// Weekly amount needed to hit the goal by its deadline. Null when the
  /// goal has no deadline.
  final double? requiredWeeklyForDeadline;
}

class MonthRecap {
  const MonthRecap({
    required this.month,
    required this.income,
    required this.expenses,
    required this.netSaved,
    required this.savingsRate,
    required this.topCategories,
    required this.budgetDelta,
    required this.expenseVsPrevMonth,
    this.categoryChanges = const [],
  });

  final DateTime month;
  final double income;
  final double expenses;
  final double netSaved;
  final double savingsRate;
  final List<MonthlyCategoryBreakdown> topCategories;

  /// `monthlyExpenseBudget - expenses` when a budget is set (positive = under).
  /// Null when there is no global monthly budget.
  final double? budgetDelta;

  /// Proportional change in expenses vs. the previous month.
  final double expenseVsPrevMonth;

  /// Categories well above or below their usual spend, biggest change
  /// first (at most two).
  final List<CategoryChange> categoryChanges;
}

class CategoryChange {
  const CategoryChange({
    required this.category,
    required this.usual,
    required this.change,
  });

  final MonthlyCategoryBreakdown category;

  /// Average monthly spend over the three months before the recap month.
  final double usual;

  /// `(this month - usual) / usual`, e.g. 0.4 for +40%.
  final double change;
}

class UpcomingSummary {
  const UpcomingSummary({required this.entries, required this.availableAfter});

  /// Future-dated transactions, soonest first.
  final List<TransactionsTableData> entries;

  /// Available once every entry in [entries] has posted.
  final double availableAfter;
}

abstract final class FinanceCalculators {
  static const double _epsilon = 1e-9;

  /// Savings is what goal deposits have set aside, or what the savings
  /// accounts hold if that is more: goal money counts as part of those
  /// accounts first, so it is never counted twice.
  static double _savings(double setAside, double? held) =>
      held == null || setAside > held ? setAside : held;

  static double _flow(TransactionsTableData entry) => switch (entry.type) {
    'income' => entry.amount,
    'expense' => -entry.amount,
    _ => 0,
  };

  static BalanceSummary balanceSummary({
    required Iterable<TransactionsTableData> transactions,
    required double initialBalance,
    Set<int> savingsAccounts = const {},
    double savingsOpening = 0,
    DateTime? asOf,
  }) {
    final cutoff = asOf ?? DateTime.now();
    final posted = transactions.where((entry) => !entry.date.isAfter(cutoff));
    final income = _sumByType(posted, const {'income'});
    final expenses = _sumByType(posted, const {'expense'});
    final savingsDeposits = _sumByType(posted, const {'savings_deposit'});
    final savingsWithdrawals = _sumByType(posted, const {'savings_withdrawal'});

    final totalBalance = initialBalance + income - expenses;
    final savingsBalance = _savings(
      savingsDeposits - savingsWithdrawals,
      savingsAccounts.isEmpty
          ? null
          : posted
                .where((entry) => savingsAccounts.contains(accountOf(entry)))
                .fold<double>(savingsOpening, (sum, e) => sum + _flow(e)),
    );

    return BalanceSummary(
      totalBalance: totalBalance,
      savingsBalance: savingsBalance,
      availableBalance: totalBalance - savingsBalance,
    );
  }

  /// Future-dated entries and what Available becomes once they post. A
  /// savings deposit lowers Available (the money moves to Savings), a
  /// withdrawal raises it, matching [balanceSummary].
  static UpcomingSummary upcoming({
    required Iterable<TransactionsTableData> transactions,
    required double availableNow,
    DateTime? asOf,
  }) {
    final now = asOf ?? DateTime.now();
    final entries =
        transactions.where((entry) => entry.date.isAfter(now)).toList()
          ..sort((a, b) => a.date.compareTo(b.date));
    var available = availableNow;
    for (final entry in entries) {
      available += switch (entry.type) {
        'income' || 'savings_withdrawal' => entry.amount,
        'expense' || 'savings_deposit' => -entry.amount,
        _ => 0.0,
      };
    }
    return UpcomingSummary(entries: entries, availableAfter: available);
  }

  static MonthlyFinanceSummary monthlySummary({
    required Iterable<TransactionsTableData> transactions,
    required DateTime month,
    Set<int> savingsAccounts = const {},
  }) {
    final scoped = transactions.where(
      (entry) => !entry.isTransfer && _isSameMonth(entry.date, month),
    );

    return MonthlyFinanceSummary(
      month: DateTime(month.year, month.month),
      income: _sumByType(scoped, const {'income'}),
      expenses: _sumByType(scoped, const {'expense'}),
      saved: _monthSaved(
        _sumByType(scoped, const {'savings_deposit'}) -
            _sumByType(scoped, const {'savings_withdrawal'}),
        transactions
            .where(
              (entry) =>
                  entry.isTransfer &&
                  savingsAccounts.contains(accountOf(entry)) &&
                  _isSameMonth(entry.date, month),
            )
            .fold(0.0, (sum, entry) => sum + _flow(entry)),
      ),
    );
  }

  /// Goal deposits and money moved into savings accounts can be the same
  /// money, so a month that has both counts the larger, not the sum.
  static double _monthSaved(double setAside, double movedIn) {
    if (movedIn == 0) return setAside;
    if (setAside == 0) return movedIn;
    return setAside > movedIn ? setAside : movedIn;
  }

  static DollarTrackerSummary dollarSummary({
    required Iterable<DollarExpensesTableData> expenses,
    required double annualLimit,
    required int year,
    DateTime? asOf,
  }) {
    final now = asOf ?? DateTime.now();
    final spentYtd = expenses
        .where(
          (expense) => expense.date.year == year && !expense.date.isAfter(now),
        )
        .fold<double>(0, (sum, expense) => sum + expense.amount);

    final refInYear = now.year == year
        ? now
        : (now.year > year ? DateTime(year, 12, 31) : DateTime(year));
    final dayOfYear = refInYear.difference(DateTime(year)).inDays + 1;
    final daysInYear = DateTime(year + 1).difference(DateTime(year)).inDays;
    final pacePerDay = dayOfYear <= 0 ? 0.0 : spentYtd / dayOfYear;
    final projectedYearEnd = pacePerDay * daysInYear;

    return DollarTrackerSummary(
      year: year,
      annualLimit: annualLimit,
      spentYtd: spentYtd,
      remaining: annualLimit - spentYtd,
      pacePerDay: pacePerDay,
      projectedYearEnd: projectedYearEnd,
      projectedVsLimit: projectedYearEnd - annualLimit,
      hasPace: dayOfYear >= minPaceDays,
    );
  }

  /// Days into the year before a USD pace is shown. Earlier, one annual
  /// payment extrapolates to many times the limit.
  static const minPaceDays = 30;

  /// End-of-month Available / Savings / Total for the trailing [months]
  /// window. Transactions before the window fold into the first point;
  /// months with no activity carry the previous value forward.
  static List<BalancePoint> balanceTrend({
    required Iterable<TransactionsTableData> transactions,
    required double initialBalance,
    Set<int> savingsAccounts = const {},
    double savingsOpening = 0,
    int months = 6,
    DateTime? asOf,
  }) {
    final now = asOf ?? DateTime.now();
    final firstMonth = DateTime(now.year, now.month - (months - 1));
    final sorted = transactions.toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    var total = initialBalance;
    var setAside = 0.0;
    var held = savingsOpening;
    var index = 0;
    final points = <BalancePoint>[];

    for (var i = 0; i < months; i++) {
      final monthStart = DateTime(firstMonth.year, firstMonth.month + i);
      final nextMonth = DateTime(firstMonth.year, firstMonth.month + i + 1);
      while (index < sorted.length && sorted[index].date.isBefore(nextMonth)) {
        final entry = sorted[index];
        if (savingsAccounts.contains(accountOf(entry))) held += _flow(entry);
        switch (entry.type) {
          case 'income':
            total += entry.amount;
          case 'expense':
            total -= entry.amount;
          case 'savings_deposit':
            setAside += entry.amount;
          case 'savings_withdrawal':
            setAside -= entry.amount;
        }
        index++;
      }
      final savings = _savings(setAside, savingsAccounts.isEmpty ? null : held);
      points.add(
        BalancePoint(
          month: monthStart,
          total: total,
          savings: savings,
          available: total - savings,
        ),
      );
    }
    return points;
  }

  static SavingsInsights savingsInsights({
    required Iterable<TransactionsTableData> transactions,
    required DateTime referenceMonth,
  }) {
    int monthIndex(DateTime date) => date.year * 12 + date.month - 1;
    final referenceIndex = monthIndex(referenceMonth);
    final bucketedSavings = <int, double>{};

    for (final entry in transactions) {
      final monthKey = monthIndex(entry.date);
      if (monthKey > referenceIndex) continue;
      final delta = switch (entry.type) {
        'savings_deposit' => entry.amount,
        'savings_withdrawal' => -entry.amount,
        _ => 0.0,
      };
      if (_isNearZero(delta)) continue;
      bucketedSavings.update(
        monthKey,
        (value) => value + delta,
        ifAbsent: () => delta,
      );
    }

    if (bucketedSavings.isEmpty) {
      return const SavingsInsights(
        averageMonthlySavings: 0,
        monthOverMonthDelta: 0,
      );
    }

    // Spread over every month since saving started, quiet ones included.
    final firstIndex = bucketedSavings.keys.reduce((a, b) => a < b ? a : b);
    final average =
        bucketedSavings.values.fold<double>(0, (sum, value) => sum + value) /
        (referenceIndex - firstIndex + 1);

    final current = monthlySummary(
      transactions: transactions,
      month: referenceMonth,
    ).saved;
    final previousMonth = DateTime(
      referenceMonth.year,
      referenceMonth.month - 1,
    );
    final previous = monthlySummary(
      transactions: transactions,
      month: previousMonth,
    ).saved;

    // Divide by |previous| so the sign always says better (+) or worse (-),
    // even when last month was a net withdrawal.
    final delta = _isNearZero(previous)
        ? (_isNearZero(current) ? 0.0 : (current > 0 ? 1.0 : -1.0))
        : (current - previous) / previous.abs();

    return SavingsInsights(
      averageMonthlySavings: average,
      monthOverMonthDelta: delta,
    );
  }

  static MonthlyAnalytics monthlyAnalytics({
    required Iterable<TransactionsTableData> transactions,
    required Iterable<CategoriesTableData> categories,
    required DateTime month,
    Map<int, double> categoryBudgets = const {},
    Set<int> savingsAccounts = const {},
  }) {
    final normalizedMonth = DateTime(month.year, month.month);
    final currentSummary = monthlySummary(
      transactions: transactions,
      month: normalizedMonth,
      savingsAccounts: savingsAccounts,
    );
    final previousSummary = monthlySummary(
      transactions: transactions,
      month: DateTime(normalizedMonth.year, normalizedMonth.month - 1),
      savingsAccounts: savingsAccounts,
    );
    final scopedTransactions = transactions
        .where(
          (entry) =>
              !entry.isTransfer && _isSameMonth(entry.date, normalizedMonth),
        )
        .toList();
    final expenseTransactions = scopedTransactions
        .where((entry) => entry.type == 'expense')
        .toList();
    final categoriesById = {
      for (final category in categories) category.id: category,
    };
    final amountByCategory = <int?, double>{};

    for (final entry in expenseTransactions) {
      amountByCategory.update(
        entry.categoryId,
        (value) => value + entry.amount,
        ifAbsent: () => entry.amount,
      );
    }

    final breakdown = amountByCategory.entries.map((entry) {
      final category = categoriesById[entry.key];
      final amount = entry.value;
      return MonthlyCategoryBreakdown(
        categoryId: entry.key,
        name: category?.name ?? 'Uncategorized',
        iconKey: category?.icon ?? 'more_horiz',
        colorValue: category?.color ?? 0xFF8892A7,
        amount: amount,
        share: currentSummary.expenses <= 0
            ? 0
            : amount / currentSummary.expenses,
        monthlyLimit: entry.key == null ? null : categoryBudgets[entry.key],
      );
    }).toList()..sort((a, b) => b.amount.compareTo(a.amount));

    return MonthlyAnalytics(
      summary: currentSummary,
      incomeDelta: _monthDelta(
        current: currentSummary.income,
        previous: previousSummary.income,
      ),
      expenseDelta: _monthDelta(
        current: currentSummary.expenses,
        previous: previousSummary.expenses,
      ),
      savingsRate: currentSummary.income <= 0
          ? 0
          : currentSummary.saved / currentSummary.income,
      transactionCount: scopedTransactions.length,
      categories: breakdown,
    );
  }

  /// Projects when a goal will be funded from the cadence of its linked
  /// contributions. [linkedTransactions] must already be filtered to the
  /// goal (`savingsGoalId == goal.id`).
  static GoalProjection goalProjection({
    required SavingsGoalsTableData goal,
    required Iterable<TransactionsTableData> linkedTransactions,
    DateTime? asOf,
  }) {
    final now = asOf ?? DateTime.now();
    final linked =
        linkedTransactions.where((t) => !t.date.isAfter(now)).toList()
          ..sort((a, b) => a.date.compareTo(b.date));

    var net = 0.0;
    for (final t in linked) {
      net += switch (t.type) {
        'savings_deposit' => t.amount,
        'savings_withdrawal' => -t.amount,
        _ => 0.0,
      };
    }

    final remaining = (goal.targetAmount - goal.currentAmount) <= 0
        ? 0.0
        : goal.targetAmount - goal.currentAmount;

    double weeklyRate = 0;
    if (linked.isNotEmpty && net > _epsilon) {
      final elapsedDays = now.difference(linked.first.date).inDays;
      final weeks = elapsedDays < 7 ? 1.0 : elapsedDays / 7.0;
      weeklyRate = net / weeks;
    }

    DateTime? estimatedCompletion;
    if (weeklyRate > _epsilon && remaining > _epsilon) {
      final weeksLeft = remaining / weeklyRate;
      estimatedCompletion = now.add(Duration(days: (weeksLeft * 7).ceil()));
    }

    // Null once the deadline day has passed: there's no weekly amount left
    // that would still hit it.
    double? requiredWeeklyForDeadline;
    final deadline = goal.deadline;
    if (deadline != null) {
      final daysUntil = calendarDaysUntil(deadline, from: now);
      if (daysUntil >= 0) {
        final weeksUntil = daysUntil < 7 ? 1.0 : daysUntil / 7.0;
        requiredWeeklyForDeadline = remaining / weeksUntil;
      }
    }

    return GoalProjection(
      weeklyRate: weeklyRate,
      estimatedCompletion: estimatedCompletion,
      requiredWeeklyForDeadline: requiredWeeklyForDeadline,
    );
  }

  /// A summary of the given [month] for the month-end recap card.
  static MonthRecap monthRecap({
    required DateTime month,
    required Iterable<TransactionsTableData> transactions,
    required Iterable<CategoriesTableData> categories,
    Map<int, double> categoryBudgets = const {},
    double monthlyExpenseBudget = 0,
    Set<int> savingsAccounts = const {},
  }) {
    final analytics = monthlyAnalytics(
      transactions: transactions,
      categories: categories,
      month: month,
      categoryBudgets: categoryBudgets,
      savingsAccounts: savingsAccounts,
    );
    final expenses = analytics.summary.expenses;

    // "Usual" = average of the three months before, quiet months as zero.
    final usualById = <int?, double>{};
    for (var back = 1; back <= 3; back++) {
      final earlier = DateTime(month.year, month.month - back);
      for (final entry in transactions) {
        if (entry.type != 'expense' ||
            entry.isTransfer ||
            !_isSameMonth(entry.date, earlier)) {
          continue;
        }
        usualById.update(
          entry.categoryId,
          (value) => value + entry.amount / 3,
          ifAbsent: () => entry.amount / 3,
        );
      }
    }
    final changes =
        <CategoryChange>[
            for (final category in analytics.categories)
              if ((usualById[category.categoryId] ?? 0) >= _minUsualForChange)
                CategoryChange(
                  category: category,
                  usual: usualById[category.categoryId]!,
                  change:
                      (category.amount - usualById[category.categoryId]!) /
                      usualById[category.categoryId]!,
                ),
          ].where((c) => c.change.abs() >= _minRecapChange).toList()
          ..sort((a, b) => b.change.abs().compareTo(a.change.abs()));

    return MonthRecap(
      month: DateTime(month.year, month.month),
      income: analytics.summary.income,
      expenses: expenses,
      netSaved: analytics.summary.saved,
      savingsRate: analytics.savingsRate,
      topCategories: analytics.categories.take(3).toList(),
      budgetDelta: monthlyExpenseBudget > 0
          ? monthlyExpenseBudget - expenses
          : null,
      expenseVsPrevMonth: analytics.expenseDelta,
      categoryChanges: changes.take(2).toList(),
    );
  }

  /// A category change is worth a line only past these: a 25% swing on a
  /// usual spend of at least ৳500/month (smaller ones are noise).
  static const _minRecapChange = 0.25;
  static const _minUsualForChange = 500.0;

  static double _sumByType(
    Iterable<TransactionsTableData> transactions,
    Set<String> types,
  ) {
    return transactions
        .where((entry) => types.contains(entry.type))
        .fold<double>(0, (sum, entry) => sum + entry.amount);
  }

  static bool _isSameMonth(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month;
  }

  static double _monthDelta({
    required double current,
    required double previous,
  }) {
    if (_isNearZero(previous)) {
      return _isNearZero(current) ? 0 : 1;
    }

    return (current - previous) / previous;
  }

  static bool _isNearZero(double value) => value.abs() < _epsilon;
}
