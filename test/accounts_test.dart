import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spendsplit/data/database/app_database.dart';
import 'package:spendsplit/data/models/accounts.dart';
import 'package:spendsplit/data/models/financial_summaries.dart';
import 'package:spendsplit/data/repositories/account_repository.dart';
import 'package:spendsplit/data/repositories/snapshot_service.dart';
import 'package:spendsplit/features/sms_import/message_pattern.dart';
import 'package:spendsplit/features/sms_import/sms_importer.dart';

// Made-up account numbers and amounts.
String trust(String account, int amount) =>
    'POS Txn\nTK $amount.00 DEBIT\nAC No $account\n05/01/2027 02:05 PM\n'
    'Balance TK 1000.00';

void main() {
  late AppDatabase db;
  late AccountRepository accounts;
  setUp(() {
    db = AppDatabase(executor: NativeDatabase.memory());
    accounts = AccountRepository(db);
  });
  tearDown(() => db.close());

  Future<List<TransactionsTableData>> rows() =>
      db.transactionDao.getTransactions();

  Future<void> add(String type, double amount, {int? account, bool? moved}) =>
      db.transactionDao.insertTransaction(
        TransactionsTableCompanion.insert(
          type: type,
          amount: amount,
          date: DateTime(2027, 1, 5),
          accountId: Value(account),
          isTransfer: Value(moved ?? false),
        ),
      );

  test('each account has its own balance', () async {
    final second = await accounts.create(name: 'Second', openingBalance: 500);
    await add('income', 100);
    await add('expense', 40, account: second);
    // Moving 200 from the main account to the second one.
    await add('expense', 200, moved: true);
    await add('income', 200, account: second, moved: true);

    final balances = accountBalances(
      accounts: await accounts.watchAccounts().first,
      transactions: await rows(),
      mainOpeningBalance: 1000,
      asOf: DateTime(2027, 2),
    );
    expect(balances.map((b) => b.balance), [900, 660]);

    final month = FinanceCalculators.monthlySummary(
      transactions: await rows(),
      month: DateTime(2027, 1),
    );
    expect((month.income, month.expenses), (100, 40));
  });

  test('deleting an account moves its entries to the main one', () async {
    final second = await accounts.create(name: 'Second');
    await add('expense', 40, account: second);
    expect(await accounts.entryCount(second), 1);

    await accounts.delete(second);
    expect((await rows()).single.accountId, isNull);
    await accounts.delete(mainAccountId);
    expect(await accounts.watchAccounts().first, hasLength(1));
  });

  test('messages go to the account whose digits they print', () async {
    final second = await accounts.create(name: 'Second', digits: '456');
    final result = await importSmsMessages(db, [
      InboxSms(body: trust('000***456', 10), receivedMillis: 1000),
      InboxSms(body: trust('000***123', 20), receivedMillis: 2000),
    ]);

    final byAmount = {for (final r in await rows()) r.amount: r.accountId};
    expect(byAmount, {10: second, 20: null});
    expect(result.balances.keys.toSet(), {second, mainAccountId});
  });

  test('a pattern can name its account', () async {
    final second = await accounts.create(name: 'Second');
    const body = 'Demo bank: Tk 30 spent';
    final pattern = MessagePattern(
      id: 'p',
      name: 'Demo',
      sample: body,
      marks: const [PatternMark(14, 16, FieldRole.amount)],
      isCredit: false,
      accountId: second,
    );
    await importSmsMessages(
      db,
      const [InboxSms(body: body, receivedMillis: 1000)],
      patterns: [pattern],
    );
    expect((await rows()).single.accountId, second);
  });

  test('a code message is never kept', () async {
    const changed = 'Tk 30 spent somewhere new';
    const withFooter =
        'Tk 40 debited, new wording. Never share your OTP or PIN. Call 16000';
    final result = await importSmsMessages(db, const [
      InboxSms(body: 'Your payment OTP is 123456', receivedMillis: 1000),
      InboxSms(
        body: 'Use OTP for your debit card payment: 4455',
        receivedMillis: 1500,
      ),
      InboxSms(body: changed, receivedMillis: 2000),
      InboxSms(body: withFooter, receivedMillis: 3000),
    ]);
    expect(result.unparsed, [changed, withFooter]);
  });

  test('a backup keeps accounts, and an old one restores to main', () async {
    final second = await accounts.create(name: 'Second', openingBalance: 500);
    await add('expense', 40, account: second);
    final service = SnapshotService(db);
    final backup = await service.exportTables();

    await accounts.delete(second);
    await service.importTables(backup);
    expect((await rows()).single.accountId, second);
    expect(await accounts.watchAccounts().first, hasLength(2));

    final old = {...backup}..remove('accounts');
    for (final row in old['transactions'] as List) {
      (row as Map)
        ..remove('accountId')
        ..remove('isTransfer');
    }
    await service.importTables(old);
    expect((await rows()).single.accountId, isNull);
    expect((await accounts.watchAccounts().first).single.id, mainAccountId);
  });

  group('savings accounts', () {
    // Main is Current with 1,000; a second account holds savings.
    Future<int> twoAccounts(double held) =>
        accounts.create(name: 'Saver', openingBalance: held);

    Future<(double, double, double)> split(int saver, double held) async {
      final summary = FinanceCalculators.balanceSummary(
        transactions: await rows(),
        initialBalance: 1000 + held,
        savingsAccounts: {saver},
        savingsOpening: held,
        asOf: DateTime(2027, 2),
      );
      return (
        summary.availableBalance,
        summary.savingsBalance,
        summary.totalBalance,
      );
    }

    test('their money is savings, not available', () async {
      final saver = await twoAccounts(500);
      expect(await split(saver, 500), (1000.0, 500.0, 1500.0));
    });

    test('goal money already there is not counted twice', () async {
      final saver = await twoAccounts(500);
      await add('savings_deposit', 300);
      expect(await split(saver, 500), (1000.0, 500.0, 1500.0));
    });

    test('goal money beyond them comes out of Current', () async {
      final saver = await twoAccounts(500);
      await add('savings_deposit', 700);
      expect(await split(saver, 500), (800.0, 700.0, 1500.0));
    });

    test('moving money across lowers Available, not the total', () async {
      final saver = await twoAccounts(0);
      await add('expense', 400, moved: true);
      await add('income', 400, account: saver, moved: true);
      expect(await split(saver, 0), (600.0, 400.0, 1000.0));

      final trend = FinanceCalculators.balanceTrend(
        transactions: await rows(),
        initialBalance: 1000,
        savingsAccounts: {saver},
        asOf: DateTime(2027, 1, 31),
      ).last;
      expect(
        (trend.available, trend.savings, trend.total),
        (600.0, 400.0, 1000.0),
      );
    });

    test('moving money across counts once as saved that month', () async {
      final saver = await twoAccounts(0);
      await add('expense', 400, moved: true);
      await add('income', 400, account: saver, moved: true);

      Future<double> saved() async => FinanceCalculators.monthlySummary(
        transactions: await rows(),
        month: DateTime(2027, 1),
        savingsAccounts: {saver},
      ).saved;
      expect(await saved(), 400);
      // A goal deposit for the same money adds nothing.
      await add('savings_deposit', 400);
      expect(await saved(), 400);
    });

    test('every account but Current is one', () async {
      final saver = await twoAccounts(0);
      final all = await db.select(db.accountsTable).get();
      expect(savingsAccountIds(all, mainAccountId), {saver});
      expect(savingsAccountIds(all, saver), {mainAccountId});
      expect(savingsAccountIds(all, 99), {saver});
    });
  });

  test(
    'an account can list several digits; unmatched goes to Current',
    () async {
      final second = await accounts.create(name: 'Second', digits: '345, 812');
      final third = await accounts.create(name: 'Third', digits: '900');
      await importSmsMessages(db, [
        InboxSms(body: trust('011***812', 10), receivedMillis: 1),
        InboxSms(body: trust('011***555', 20), receivedMillis: 2),
      ], currentAccountId: third);

      expect(
        {for (final row in await rows()) (row.amount, accountOf(row))},
        {(10.0, second), (20.0, third)},
      );
    },
  );
}
