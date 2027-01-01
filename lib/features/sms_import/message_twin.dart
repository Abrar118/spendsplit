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
///
/// When the text and the email both print account [digits], those decide, so
/// an entry the user has moved to another account is still recognised.
/// Otherwise the account must match.
Future<TransactionsTableData?> findTwin(
  AppDatabase db, {
  required bool fromEmail,
  required String type,
  required double amount,
  required int accountId,
  required DateTime date,
  String? digits,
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
        _sameAccount(row, accountId, digits) &&
        apart <= gap) {
      closest = row;
      gap = apart;
    }
  }
  return closest;
}

bool _sameAccount(TransactionsTableData row, int accountId, String? digits) {
  final printed = _printedDigits(row.smsRef);
  if (digits != null && printed != null) {
    return sameAccountDigits(printed, digits);
  }
  return accountOf(row) == accountId;
}

/// The last digits of the account number a stored text prints, as in
/// "AC No 031***492".
String? _printedDigits(String? smsRef) {
  if (smsRef == null) return null;
  final number = RegExp(
    r'A/?C(?:\s*No)?\.?\s*[:\-]?\s*([\dxX*#-]*\d)',
    caseSensitive: false,
  ).firstMatch(smsRef.substring(smsRef.indexOf('|') + 1))?.group(1);
  final tail = number == null
      ? null
      : RegExp(r'\d+$').firstMatch(number)?.group(0);
  return tail == null || tail.length < 3 ? null : tail;
}
