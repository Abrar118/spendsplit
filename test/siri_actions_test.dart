import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spendsplit/core/utils/currency_formatter.dart';
import 'package:spendsplit/data/database/app_database.dart';
import 'package:spendsplit/features/siri/siri_actions.dart';
import 'package:spendsplit/providers/providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  Future<SiriActions> setup([Map<String, Object> prefs = const {}]) async {
    SharedPreferences.setMockInitialValues(prefs);
    db = AppDatabase(executor: NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        appDatabaseProvider.overrideWithValue(db),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    return SiriActions(container);
  }

  Future<int> foodId() async => (await db.categoryDao.getMainCategories())
      .firstWhere((c) => c.name == 'Food')
      .id;

  test('adds an expense and reads the balance', () async {
    final siri = await setup();
    await siri.handle('addIncome', {'amount': 1000.0});
    final added = await siri.handle('addExpense', {
      'amount': 250.0,
      'categoryId': await foodId(),
    });

    expect(added['ok'], isTrue);
    expect((await siri.handle('balance', {}))['value'], 750);
  });

  test('counts the other accounts, and adds to Current', () async {
    final siri = await setup({'current_account': 2});
    await db
        .into(db.accountsTable)
        .insert(
          AccountsTableCompanion.insert(
            name: 'Second',
            openingBalance: const Value(500),
          ),
        );

    await siri.handle('addIncome', {'amount': 1000.0});
    await db
        .into(db.transactionsTable)
        .insert(
          TransactionsTableCompanion.insert(
            type: 'income',
            amount: 200,
            date: DateTime.now(),
            isTransfer: const Value(true),
          ),
        );

    final balance = await siri.handle('balance', {});
    final month = await siri.handle('monthSummary', {});

    final added = (await db.transactionDao.getTransactions()).firstWhere(
      (t) => t.amount == 1000,
    );
    expect(added.accountId, 2);
    // The main account is savings now: the 200 moved into it.
    expect(balance['value'], 1500);
    expect(month['message'], contains('income ${formatBdtExact(1000)}'));
    expect(month['message'], contains('saved ${formatBdtExact(200)}'));
  });

  test('with the app lock on, adds but never reads amounts', () async {
    final siri = await setup({'biometric_enabled': true});

    final added = await siri.handle('quickAdd', {'text': '90 transport'});
    final balance = await siri.handle('balance', {});
    final entries = await siri.handle('listEntries', {});

    expect(added['message'], isNot(contains('available')));
    expect(balance['ok'], isFalse);
    expect(entries['items'], isEmpty);
    expect(await db.transactionDao.getTransactions(), hasLength(1));
  });

  test('a withdrawal the goal cannot cover changes nothing', () async {
    final siri = await setup();
    await siri.handle('createGoal', {'name': 'Laptop', 'target': 5000.0});
    final goal = (await db.savingsGoalDao.getGoals()).single;

    final reply = await siri.handle('withdrawSavings', {
      'amount': 100.0,
      'goalId': goal.id,
    });

    expect(reply['ok'], isFalse);
    expect(await db.transactionDao.getTransactions(), isEmpty);
  });

  test('deleting an entry gives the goal its money back', () async {
    final siri = await setup();
    await siri.handle('createGoal', {'name': 'Laptop', 'target': 5000.0});
    final goal = (await db.savingsGoalDao.getGoals()).single;
    await siri.handle('saveToSavings', {'amount': 300.0, 'goalId': goal.id});

    await siri.handle('deleteLastEntry', {});

    expect((await db.savingsGoalDao.getGoals()).single.currentAmount, 0);
  });
}
