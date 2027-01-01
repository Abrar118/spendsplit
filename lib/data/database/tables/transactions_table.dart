import 'package:drift/drift.dart';

@TableIndex(name: 'transactions_sms_ref', columns: {#smsRef}, unique: true)
@TableIndex(name: 'transactions_email_id', columns: {#emailId}, unique: true)
class TransactionsTable extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get type => text()();

  RealColumn get amount => real()();

  IntColumn get categoryId => integer().nullable()();

  IntColumn get savingsGoalId => integer().nullable()();

  TextColumn get source => text().nullable()();

  TextColumn get note => text().nullable()();

  DateTimeColumn get date => dateTime()();

  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  /// `<provider receive millis>|<full SMS body>` for SMS-imported rows, null
  /// for anything entered by hand. The unique index blocks double imports.
  TextColumn get smsRef => text().nullable()();

  BoolColumn get needsReview => boolean().withDefault(const Constant(false))();

  /// Null is the main account (see `mainAccountId`).
  IntColumn get accountId => integer().nullable()();

  /// Money moved between the user's own accounts: it changes account
  /// balances but isn't spending or income.
  BoolColumn get isTransfer => boolean().withDefault(const Constant(false))();

  /// Gmail message id of the bank alert email for this entry, if one was
  /// imported. An entry can have both this and [smsRef].
  TextColumn get emailId => text().nullable()();

  /// The shop an imported payment names, kept so that a category chosen once
  /// applies to it again. Null when the message names none.
  TextColumn get merchant => text().nullable()();
}
