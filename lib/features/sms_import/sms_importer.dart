import 'package:drift/drift.dart';

import '../../core/constants/categories.dart';
import '../../core/constants/enums.dart';
import '../../data/database/app_database.dart';
import '../../data/models/accounts.dart';
import '../../data/models/app_settings.dart';
import 'auto_category.dart';
import 'message_pattern.dart';
import 'message_twin.dart';
import 'sms_parser.dart';

/// One row from the phone's SMS inbox.
class InboxSms {
  const InboxSms({required this.body, required this.receivedMillis});

  final String body;

  /// The provider's `date` column: when the phone received the SMS.
  final int receivedMillis;

  /// Stored in `sms_ref`; also how already-processed SMS are recognised.
  String get ref => '$receivedMillis|$body';
}

int receivedMillisOfRef(String ref) =>
    int.parse(ref.substring(0, ref.indexOf('|')));

class SmsImportResult {
  const SmsImportResult({
    required this.inserted,
    required this.newestReceivedMillis,
    this.latest,
    this.balances = const {},
    this.unread = const [],
  });

  final int inserted;

  /// Max receive time seen, parsed or not: the next watermark. Null when
  /// there were no messages.
  final int? newestReceivedMillis;

  /// The parsed message with the latest transaction time.
  final ParsedSms? latest;

  /// The newest trustworthy bank balance per account id.
  final Map<int, BankBalance> balances;

  /// Messages that look like transactions yet didn't parse: likely a format
  /// no pattern knows yet, not an OTP or a promo.
  final List<UnreadMessage> unread;

  List<String> get unparsed => [for (final m in unread) m.body];
}

final _looksLikeTransaction = RegExp(
  r'\b(debit(ed)?|credit(ed)?|withdraw(n|al)?|deposit(ed)?|purchase|spent|'
  r'paid|payment|received|transfer(red)?|balance)\b',
  caseSensitive: false,
);
// A code sent to open or approve something. A "never share your OTP" footer
// on a real alert must not count, so a code word has to lead into digits, or
// the message has to mention an OTP without reporting any money moving.
final _codeWithDigits = RegExp(
  r'\b(OTP|passcode|password|PIN|code)\b\)?\s*(is|:|-)?\s*\d{4,8}\b|'
  r'\b\d{4,8}\s+is\s+(your|the)\b',
  caseSensitive: false,
);
final _oneTime = RegExp(r'\b(OTP|one[- ]time)\b', caseSensitive: false);
final _moneyMoved = RegExp(
  r'\b(balance|debited|credited|withdrawn|deposited)\b',
  caseSensitive: false,
);

bool _isCode(String body) =>
    _codeWithDigits.hasMatch(body) ||
    (_oneTime.hasMatch(body) && !_moneyMoved.hasMatch(body));

/// Which account a message belongs to, and whether its printed balance can be
/// taken as that account's: the account its format names, else the one whose
/// digits it prints, else the Current one.
(int, bool) accountForMessage(
  ParsedSms parsed,
  List<AccountsTableData> accounts, {
  int currentAccountId = mainAccountId,
}) {
  final own = parsed.accountId;
  if (own != null && accounts.any((a) => a.id == own)) return (own, true);

  final digits = parsed.account;
  if (digits != null) {
    final matches = [
      for (final account in accounts)
        if (sameAccountDigits(account.digits, digits)) account,
    ];
    if (matches.length == 1) return (matches.single.id, true);
  }
  if (accounts.length <= 1) return (mainAccountId, true);

  // Unknown account: file it under Current for the user to check. Its balance
  // is Current's only if nothing says otherwise.
  final current =
      accounts.where((a) => a.id == currentAccountId).firstOrNull ??
      accounts.where((a) => a.id == mainAccountId).firstOrNull;
  return (
    current?.id ?? mainAccountId,
    parsed.builtIn && (current?.digits.isEmpty ?? true),
  );
}

/// Inserts one transaction per parseable message. Insert-only: never updates
/// or deletes, and the unique `sms_ref` index silently drops repeats.
Future<SmsImportResult> importSmsMessages(
  AppDatabase db,
  List<InboxSms> messages, {
  List<MessagePattern> patterns = const [],
  int currentAccountId = mainAccountId,
}) {
  return db.transaction(() async {
    final other =
        await (db.select(db.categoriesTable)..where(
              (c) =>
                  c.name.equals(DefaultCategories.other) &
                  c.isDollarCategory.equals(false),
            ))
            .getSingleOrNull();
    final accounts = await db.select(db.accountsTable).get();

    var inserted = 0;
    int? newest;
    ParsedSms? latest;
    final balances = <int, BankBalance>{};
    final unread = <UnreadMessage>[];
    for (final sms in messages) {
      if (newest == null || sms.receivedMillis > newest) {
        newest = sms.receivedMillis;
      }
      final parsed = parseBankMessage(
        sms.body,
        patterns: patterns,
        receivedAt: sms.receivedMillis > 0
            ? DateTime.fromMillisecondsSinceEpoch(sms.receivedMillis)
            : DateTime.now(),
      );
      if (parsed == null) {
        if (_looksLikeTransaction.hasMatch(sms.body) && !_isCode(sms.body)) {
          unread.add(
            UnreadMessage(body: sms.body, receivedMillis: sms.receivedMillis),
          );
        }
        continue;
      }
      if (latest == null || !parsed.dateTime.isBefore(latest.dateTime)) {
        latest = parsed;
      }
      final (accountId, trustBalance) = accountForMessage(
        parsed,
        accounts,
        currentAccountId: currentAccountId,
      );
      final balance = parsed.balance;
      if (balance != null && trustBalance) {
        final current = balances[accountId];
        if (current == null || !parsed.dateTime.isBefore(current.at)) {
          balances[accountId] = (balance: balance, at: parsed.dateTime);
        }
      }

      final type = parsed.isCredit
          ? TransactionType.income.dbValue
          : TransactionType.expense.dbValue;
      final known = await (db.select(
        db.transactionsTable,
      )..where((t) => t.smsRef.equals(sms.ref))).getSingleOrNull();
      if (known != null) continue;
      // Its email may have been imported first: then it's the same entry.
      final twin = await findTwin(
        db,
        fromEmail: false,
        type: type,
        amount: parsed.amount,
        accountId: accountId,
        digits: parsed.account,
        date: parsed.dateTime,
      );
      if (twin != null) {
        await (db.update(db.transactionsTable)
              ..where((t) => t.id.equals(twin.id)))
            .write(TransactionsTableCompanion(smsRef: Value(sms.ref)));
        continue;
      }

      final row = await db
          .into(db.transactionsTable)
          .insertReturningOrNull(
            TransactionsTableCompanion.insert(
              type: type,
              amount: parsed.amount,
              categoryId: Value(
                parsed.isCredit
                    ? null
                    : await categoryFor(db, parsed.merchant) ?? other?.id,
              ),
              merchant: Value(parsed.merchant),
              source: Value(
                parsed.isCredit ? IncomeSource.other.dbValue : null,
              ),
              note: Value(parsed.label),
              date: parsed.dateTime,
              smsRef: Value(sms.ref),
              needsReview: const Value(true),
              accountId: Value(storedAccountId(accountId)),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      if (row != null) inserted++;
    }

    return SmsImportResult(
      inserted: inserted,
      newestReceivedMillis: newest,
      latest: latest,
      balances: balances,
      unread: unread,
    );
  });
}
