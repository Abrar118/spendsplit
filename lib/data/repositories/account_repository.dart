import 'package:drift/drift.dart';

import '../database/app_database.dart';
import '../models/accounts.dart';

class AccountRepository {
  const AccountRepository(this._db);

  final AppDatabase _db;

  Stream<List<AccountsTableData>> watchAccounts() => (_db.select(
    _db.accountsTable,
  )..orderBy([(a) => OrderingTerm.asc(a.id)])).watch();

  Future<int> create({
    required String name,
    String digits = '',
    double openingBalance = 0,
  }) => _db
      .into(_db.accountsTable)
      .insert(
        AccountsTableCompanion.insert(
          name: name,
          digits: Value(digits),
          openingBalance: Value(openingBalance),
        ),
      );

  Future<void> update(AccountsTableData account) =>
      _db.update(_db.accountsTable).replace(account);

  Future<int> entryCount(int id) async {
    final count = _db.transactionsTable.id.count();
    final row =
        await (_db.selectOnly(_db.transactionsTable)
              ..addColumns([count])
              ..where(_db.transactionsTable.accountId.equals(id)))
            .getSingle();
    return row.read(count)!;
  }

  /// Moves the account's entries to the main one, then removes it. The main
  /// account can't be removed.
  Future<void> delete(int id) async {
    if (id == mainAccountId) return;
    await _db.transaction(() async {
      await (_db.update(_db.transactionsTable)
            ..where((t) => t.accountId.equals(id)))
          .write(const TransactionsTableCompanion(accountId: Value(null)));
      await (_db.delete(_db.accountsTable)..where((a) => a.id.equals(id))).go();
    });
  }
}
