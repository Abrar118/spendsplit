import 'package:drift/drift.dart';

import '../../core/constants/categories.dart';
import '../../core/constants/enums.dart';
import '../../data/database/app_database.dart';
import '../../data/models/accounts.dart';
import '../sms_import/auto_category.dart';
import '../sms_import/message_twin.dart';
import '../sms_import/sms_importer.dart';
import 'trust_email_parser.dart';

/// One bank email as fetched from Gmail.
class AlertEmail {
  const AlertEmail({
    required this.id,
    required this.receivedMillis,
    required this.text,
  });

  final String id;
  final int receivedMillis;
  final String text;
}

/// Adds an entry per alert email, or attaches the email to the entry the text
/// message already made. Returns how many entries were added.
Future<int> importAlertEmails(
  AppDatabase db,
  List<AlertEmail> emails, {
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
    for (final email in emails) {
      final parsed = parseTrustBankEmail(
        email.text,
        DateTime.fromMillisecondsSinceEpoch(email.receivedMillis),
      );
      if (parsed == null) continue;
      final known = await (db.select(
        db.transactionsTable,
      )..where((t) => t.emailId.equals(email.id))).getSingleOrNull();
      if (known != null) continue;

      final type = parsed.isCredit
          ? TransactionType.income.dbValue
          : TransactionType.expense.dbValue;
      final (accountId, _) = accountForMessage(
        parsed,
        accounts,
        currentAccountId: currentAccountId,
      );
      final category = parsed.isCredit
          ? null
          : await categoryFor(db, parsed.merchant);
      final twin = await findTwin(
        db,
        fromEmail: true,
        type: type,
        amount: parsed.amount,
        accountId: accountId,
        digits: parsed.account,
        date: parsed.dateTime,
      );
      if (twin != null) {
        // The email names the shop; keep the user's own note once reviewed.
        await (db.update(
          db.transactionsTable,
        )..where((t) => t.id.equals(twin.id))).write(
          TransactionsTableCompanion(
            emailId: Value(email.id),
            merchant: Value(parsed.merchant),
            note: twin.needsReview ? Value(parsed.label) : const Value.absent(),
            categoryId: twin.needsReview && category != null
                ? Value(category)
                : const Value.absent(),
          ),
        );
        continue;
      }

      final row = await db
          .into(db.transactionsTable)
          .insertReturningOrNull(
            TransactionsTableCompanion.insert(
              type: type,
              amount: parsed.amount,
              categoryId: Value(parsed.isCredit ? null : category ?? other?.id),
              merchant: Value(parsed.merchant),
              source: Value(
                parsed.isCredit ? IncomeSource.other.dbValue : null,
              ),
              note: Value(parsed.label),
              date: parsed.dateTime,
              emailId: Value(email.id),
              needsReview: const Value(true),
              accountId: Value(storedAccountId(accountId)),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      if (row != null) inserted++;
    }
    return inserted;
  });
}
