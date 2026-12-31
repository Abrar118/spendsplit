import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spendsplit/data/database/app_database.dart';
import 'package:spendsplit/data/repositories/secure_storage_repository.dart';
import 'package:spendsplit/features/gmail_import/gmail_api.dart';
import 'package:spendsplit/features/gmail_import/gmail_controller.dart';
import 'package:spendsplit/features/gmail_import/gmail_importer.dart';
import 'package:spendsplit/features/gmail_import/trust_email_parser.dart';
import 'package:spendsplit/features/sms_import/sms_importer.dart';
import 'package:spendsplit/providers/providers.dart';

// Made-up values in the shape of the bank's alert emails.
const debitHtml = '''
<html><head><style>td { color: red; }</style></head><body>
<p>Dear Sample Person,</p>
<p>POS Transaction of <b>TK 1,250.00</b> Debit from account 011***111 on
05/03/2026.</p>
<table>
<tr><td><b>POS Transaction Details:</b></td></tr>
<tr><td>Account</td><td>:</td><td>011***111</td></tr>
<tr><td>Type</td><td>:</td><td>POS</td></tr>
<tr><td>Amount</td><td>:</td><td>TK 1,250.00 (Debit)</td></tr>
<tr><td>Remarks</td><td>:</td><td>SAMPLE MART &gt;DHAKA / 000000 / 000000</td></tr>
<tr><td>Txn Date</td><td>:</td><td>06/03/2026</td></tr>
<tr><td>Approved</td><td>:</td><td>Thu, 05 Mar 2026, 9:15 pm</td></tr>
</table></body></html>''';

/// Some alert types leave the colons out.
const creditHtml = '''
<div>CLG Transaction of TK 500.00 Credit to account 011***111</div>
<table>
<tr><td>Account</td><td>011***111</td></tr>
<tr><td>Type</td><td>CLG</td></tr>
<tr><td>Amount</td><td>TK 500.00 (Credit)</td></tr>
<tr><td>Remarks</td><td>RV / OTHER BANK / SAMPLE BRANCH / 000 /</td></tr>
<tr><td>Approved</td><td>Fri, 06 Mar 2026, 12:05 am</td></tr>
</table>''';

// The text for the debit above, sent the same minute.
const debitSms =
    'POS Txn\nTK 1,250.00 DEBIT\nAC No 011***111\n05/03/2026 09:15 PM\n'
    'Balance TK 9000.00';

AlertEmail email(String id, String html, [int millis = 1]) =>
    AlertEmail(id: id, receivedMillis: millis, text: htmlToText(html));

String encoded(String text) => base64Url.encode(utf8.encode(text));

/// Stands in for Google: [mail] is id -> (html, received millis).
class FakeGoogle {
  final mail = <String, (String, int)>{};
  final requests = <Uri>[];
  final bodies = <String>[];
  String from = 'Trust Bank <noreply@tblbd.com>';
  bool expired = false;

  Future<(int, String)> send(
    String method,
    Uri url, {
    Map<String, String> headers = const {},
    String? body,
  }) async {
    requests.add(url);
    if (body != null) bodies.add(body);
    if (url.path == '/token') {
      if (expired) return (400, '{"error": "invalid_grant"}');
      return (
        200,
        jsonEncode({
          'access_token': 'access',
          'refresh_token': 'refresh',
          'scope': gmailScope,
        }),
      );
    }
    if (url.path == '/revoke') return (200, '');
    if (url.path.endsWith('/profile')) {
      return (200, jsonEncode({'emailAddress': 'sample@example.com'}));
    }
    if (url.path.endsWith('/messages')) {
      return (
        200,
        jsonEncode({
          'messages': [
            for (final id in mail.keys) {'id': id},
          ],
        }),
      );
    }
    final (html, millis) = mail[url.pathSegments.last]!;
    return (
      200,
      jsonEncode({
        'internalDate': '$millis',
        'payload': {
          'mimeType': 'multipart/alternative',
          'headers': [
            {'name': 'From', 'value': from},
          ],
          'parts': [
            {
              'mimeType': 'text/html',
              'body': {'data': encoded(html)},
            },
          ],
        },
      }),
    );
  }
}

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase(executor: NativeDatabase.memory()));
  tearDown(() => db.close());

  Future<List<TransactionsTableData>> rows() => (db.select(
    db.transactionsTable,
  )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

  group('email parser', () {
    final received = DateTime(2030);

    test('reads a debit: amount, shop, account, approval time', () {
      final parsed = parseTrustBankEmail(htmlToText(debitHtml), received)!;
      expect(
        (parsed.amount, parsed.isCredit, parsed.label, parsed.account),
        (1250.0, false, 'SAMPLE MART', '111'),
      );
      expect(parsed.dateTime, DateTime(2026, 3, 5, 21, 15));
      expect(parsed.balance, isNull);
    });

    test('reads a credit without colons', () {
      final parsed = parseTrustBankEmail(htmlToText(creditHtml), received)!;
      expect(
        (parsed.amount, parsed.isCredit, parsed.label),
        (500.0, true, 'OTHER BANK'),
      );
      expect(parsed.dateTime, DateTime(2026, 3, 6, 0, 5));
    });

    test('other mail from the bank is ignored', () {
      expect(
        parseTrustBankEmail(htmlToText('<p>Your OTP is 000000</p>'), received),
        isNull,
      );
    });
  });

  group('one payment, one entry', () {
    const sms = InboxSms(body: debitSms, receivedMillis: 10);

    test('text first, then its email: the email adds the shop', () async {
      await importSmsMessages(db, const [sms]);
      expect(await importAlertEmails(db, [email('a', debitHtml)]), 0);

      final row = (await rows()).single;
      expect((row.smsRef, row.emailId), (sms.ref, 'a'));
      expect(row.note, 'SAMPLE MART');
    });

    test('a reviewed entry keeps its note', () async {
      await importSmsMessages(db, const [sms]);
      await db
          .update(db.transactionsTable)
          .write(
            const TransactionsTableCompanion(
              note: Value('Groceries'),
              needsReview: Value(false),
            ),
          );
      await importAlertEmails(db, [email('a', debitHtml)]);
      expect((await rows()).single.note, 'Groceries');
    });

    test('email first, then its text', () async {
      expect(await importAlertEmails(db, [email('a', debitHtml)]), 1);
      final result = await importSmsMessages(db, const [sms]);

      expect(result.inserted, 0);
      // The text still carries the balance.
      expect(result.balances.values.single.balance, 9000.0);
      final row = (await rows()).single;
      expect((row.smsRef, row.emailId), (sms.ref, 'a'));
    });

    test('two equal payments stay two entries', () async {
      await importSmsMessages(db, const [sms]);
      final added = await importAlertEmails(db, [
        email('a', debitHtml),
        email('b', debitHtml),
      ]);
      expect(added, 1);
      expect(await rows(), hasLength(2));
    });

    test('the same email twice is one entry', () async {
      await importAlertEmails(db, [email('a', debitHtml)]);
      expect(await importAlertEmails(db, [email('a', debitHtml)]), 0);
      expect(await rows(), hasLength(1));
    });

    test('a payment days apart is a different one', () async {
      await importSmsMessages(db, const [sms]);
      final later = debitHtml.replaceAll('05 Mar 2026', '08 Mar 2026');
      expect(await importAlertEmails(db, [email('a', later)]), 1);
    });
  });

  group('categories', () {
    Future<String> categoryName(TransactionsTableData row) async =>
        (await db.select(db.categoriesTable).get())
            .firstWhere((c) => c.id == row.categoryId)
            .name;

    test('the next payment at a shop takes the category chosen', () async {
      await importAlertEmails(db, [email('a', debitHtml)]);
      expect(await categoryName((await rows()).single), 'Other');

      final food = (await db.select(db.categoriesTable).get()).firstWhere(
        (c) => c.name == 'Food',
      );
      await db
          .update(db.transactionsTable)
          .write(
            TransactionsTableCompanion(
              categoryId: Value(food.id),
              note: const Value('Weekly shop'),
              needsReview: const Value(false),
            ),
          );
      final next = debitHtml.replaceAll('05 Mar 2026', '09 Mar 2026');
      await importAlertEmails(db, [email('b', next)]);
      expect(await categoryName((await rows()).last), 'Food');
    });

    test('a plain name is guessed before any choice', () async {
      final chemist = debitHtml.replaceAll('SAMPLE MART', 'SAMPLE PHARMACY 12');
      await importAlertEmails(db, [email('a', chemist)]);
      expect(await categoryName((await rows()).single), 'Health');
    });

    test('the email fills in the category of the text entry', () async {
      await importSmsMessages(db, const [
        InboxSms(body: debitSms, receivedMillis: 10),
      ]);
      final chemist = debitHtml.replaceAll('SAMPLE MART', 'SAMPLE PHARMACY');
      await importAlertEmails(db, [email('a', chemist)]);
      expect(await categoryName((await rows()).single), 'Health');
    });

    test('a moved entry is still recognised by its digits', () async {
      await db
          .into(db.accountsTable)
          .insert(AccountsTableCompanion.insert(name: 'Second'));
      await importSmsMessages(db, const [
        InboxSms(body: debitSms, receivedMillis: 10),
      ]);
      await db
          .update(db.transactionsTable)
          .write(const TransactionsTableCompanion(accountId: Value(2)));

      expect(await importAlertEmails(db, [email('a', debitHtml)]), 0);
      expect((await rows()).single.accountId, 2);
    });
  });

  group('Gmail account', () {
    late FakeGoogle google;
    late ProviderContainer container;
    Uri? signInPage;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      google = FakeGoogle();
      final prefs = await SharedPreferences.getInstance();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
          secureStorageProvider.overrideWithValue(
            SecureStorageRepository(const FlutterSecureStorage()),
          ),
          gmailApiProvider.overrideWithValue(GmailApi(send: google.send)),
          gmailBrowserProvider.overrideWithValue((url, scheme) async {
            signInPage = Uri.parse(url);
            return '$scheme:/oauth2redirect?code=c'
                '&state=${signInPage!.queryParameters['state']}';
          }),
        ],
      );
      addTearDown(container.dispose);
    });

    const clientId = '1-abc.apps.googleusercontent.com';
    GmailController controller() => container.read(gmailProvider.notifier);
    int soon() => DateTime.now().millisecondsSinceEpoch + 60000;

    test('sign-in asks to read mail only and proves itself', () async {
      expect(await controller().connect(clientId), isTrue);

      final asked = signInPage!.queryParameters;
      expect(asked['scope'], gmailScope);
      expect(asked['code_challenge_method'], 'S256');
      expect(
        asked['redirect_uri'],
        'com.googleusercontent.apps.1-abc:/oauth2redirect',
      );
      final exchange = Uri.splitQueryString(google.bodies.first);
      expect(exchange['code_verifier'], hasLength(43));
      expect(exchange.containsKey('client_secret'), isFalse);
      expect(container.read(gmailProvider).address, 'sample@example.com');
    });

    test('a wrong client ID is refused before any sign-in', () async {
      expect(await controller().connect('nope'), isFalse);
      expect(google.requests, isEmpty);
      expect(container.read(gmailProvider).error, isNotNull);
    });

    test('only mail after connecting, and only once', () async {
      google.mail['old'] = (debitHtml, 1000);
      await controller().connect(clientId);
      google.mail['new'] = (creditHtml, soon());

      expect(await controller().sync(), 1);
      expect((await rows()).single.emailId, 'new');

      // Deleted by the user: it must not come back.
      await db.delete(db.transactionsTable).go();
      expect(await controller().sync(), 0);
      expect(await rows(), isEmpty);
    });

    test('mail from another address is ignored', () async {
      await controller().connect(clientId);
      google
        ..from = '"noreply@tblbd.com" <someone@example.com>'
        ..mail['x'] = (debitHtml, soon());

      expect(await controller().sync(), 0);
      expect(await rows(), isEmpty);
    });

    test('an expired sign-in says so', () async {
      await controller().connect(clientId);
      google.expired = true;

      expect(await controller().sync(), 0);
      expect(
        container.read(gmailProvider).error,
        'Google sign-in expired. Connect again.',
      );
    });

    test('disconnect forgets the sign-in and tells Google', () async {
      await controller().connect(clientId);
      await controller().disconnect();

      expect(container.read(gmailProvider).connected, isFalse);
      expect(
        await container.read(secureStorageProvider).getGmailToken(),
        isNull,
      );
      expect(google.requests.last.path, '/revoke');
    });
  });
}
