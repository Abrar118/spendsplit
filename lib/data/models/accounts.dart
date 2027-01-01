import '../database/app_database.dart';

/// The account every entry belonged to before there were several. Entries
/// with a null `accountId` are in it.
const mainAccountId = 1;

int accountOf(TransactionsTableData entry) => entry.accountId ?? mainAccountId;

/// How a new entry stores its account: the main one as null.
int? storedAccountId(int accountId) =>
    accountId == mainAccountId ? null : accountId;

/// What every account, or just those in [only], started with. The main
/// account's figure is kept outside the table, so it is passed in.
double startingBalance(
  Iterable<AccountsTableData> accounts,
  double mainOpening, {
  Set<int>? only,
}) {
  var total = only == null || only.contains(mainAccountId) ? mainOpening : 0.0;
  for (final account in accounts) {
    if (account.id != mainAccountId && (only?.contains(account.id) ?? true)) {
      total += account.openingBalance;
    }
  }
  return total;
}

class AccountBalance {
  const AccountBalance(this.account, this.balance);

  final AccountsTableData account;
  final double balance;
}

/// Every account but the Current one holds savings. An unknown [currentId]
/// means the main account is Current.
Set<int> savingsAccountIds(
  Iterable<AccountsTableData> accounts,
  int currentId,
) {
  final current = accounts.any((a) => a.id == currentId)
      ? currentId
      : mainAccountId;
  return {
    for (final account in accounts)
      if (account.id != current) account.id,
  };
}

/// The digit groups saved on an account: "345, 812" is two.
Iterable<String> savedDigits(String digits) =>
    RegExp(r'\d+').allMatches(digits).map((m) => m.group(0)!);

/// Banks mask different amounts of the number, so compare the shorter tail.
bool sameAccountDigits(String saved, String printed) => savedDigits(saved).any(
  (a) =>
      a.length >= 3 &&
      printed.length >= 3 &&
      (a.endsWith(printed) || printed.endsWith(a)),
);

/// What each account holds: its starting balance plus its income and minus
/// its expenses up to [asOf]. Savings moves stay inside an account.
List<AccountBalance> accountBalances({
  required Iterable<AccountsTableData> accounts,
  required Iterable<TransactionsTableData> transactions,
  required double mainOpeningBalance,
  required DateTime asOf,
}) {
  final totals = <int, double>{
    for (final account in accounts)
      account.id: account.id == mainAccountId
          ? mainOpeningBalance
          : account.openingBalance,
  };
  for (final t in transactions) {
    if (t.date.isAfter(asOf)) continue;
    final delta = switch (t.type) {
      'income' => t.amount,
      'expense' => -t.amount,
      _ => 0.0,
    };
    final id = totals.containsKey(accountOf(t)) ? accountOf(t) : mainAccountId;
    totals.update(id, (total) => total + delta, ifAbsent: () => delta);
  }
  return [
    for (final account in accounts)
      AccountBalance(account, totals[account.id]!),
  ];
}
