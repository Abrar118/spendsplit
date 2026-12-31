import 'package:drift/drift.dart';

import '../../data/database/app_database.dart';
import '../../data/models/accounts.dart';

/// How far apart the text and the email for one payment can be dated: a bank
/// may stamp one with the posting day instead of the moment.
const twinWindow = Duration(hours: 36);

/// The entry that the other source already made for this payment, closest in
/// time, or null. [fromEmail] says which source is asking: an email looks for
/// an entry made by a text that has no email yet, and the other way round, so
/// two equal payments stay two entries.
Future<TransactionsTableData?> findTwin(
  AppDatabase db, {
  required bool fromEmail,
  required String type,
  required double amount,
  required int accountId,
  required DateTime date,
}) async {
  final rows =
      await (db.select(db.transactionsTable)..where(
            (t) =>
                t.type.equals(type) &
                (fromEmail
                    ? t.smsRef.isNotNull() & t.emailId.isNull()
                    : t.emailId.isNotNull() & t.smsRef.isNull()),
          ))
          .get();

  TransactionsTableData? closest;
  var gap = twinWindow;
  for (final row in rows) {
    final apart = row.date.difference(date).abs();
    if ((row.amount - amount).abs() < 0.005 &&
        accountOf(row) == accountId &&
        apart <= gap) {
      closest = row;
      gap = apart;
    }
  }
  return closest;
}
