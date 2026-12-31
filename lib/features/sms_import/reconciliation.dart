import '../../core/constants/enums.dart';
import '../../data/database/app_database.dart';
import '../../data/models/accounts.dart';

class BankReconciliation {
  const BankReconciliation({
    required this.bank,
    required this.app,
    this.accountId = mainAccountId,
    this.accountName,
  });

  final int accountId;

  /// Set only when there are several accounts.
  final String? accountName;

  final double bank;
  final double app;

  double get diff => bank - app;
}

/// An account's balance in the app (initial + income − expenses) counting only
/// transactions dated at or before [asOf]. Savings moves are ignored: they
/// stay in the same bank account.
double appTotalAsOf(
  Iterable<TransactionsTableData> transactions, {
  required double initialBalance,
  required DateTime asOf,
  int accountId = mainAccountId,
}) {
  var total = initialBalance;
  for (final t in transactions) {
    if (accountOf(t) != accountId || t.date.isAfter(asOf)) continue;
    if (t.type == TransactionType.income.dbValue) total += t.amount;
    if (t.type == TransactionType.expense.dbValue) total -= t.amount;
  }
  return total;
}
