import 'package:drift/drift.dart';

class AccountsTable extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get name => text()();

  /// Last digits the bank prints in its messages; empty if unknown.
  TextColumn get digits => text().withDefault(const Constant(''))();

  /// Balance before the first entry. Unused for the main account, whose
  /// starting balance stays in the keystore.
  RealColumn get openingBalance => real().withDefault(const Constant(0))();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();
}
