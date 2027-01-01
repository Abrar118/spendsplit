import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spendsplit/core/theme/app_theme.dart';
import 'package:spendsplit/data/database/app_database.dart';
import 'package:spendsplit/features/accounts/screens/accounts_screen.dart';
import 'package:spendsplit/data/models/financial_summaries.dart';
import 'package:spendsplit/features/accounts/widgets/account_switcher.dart';
import 'package:spendsplit/features/accounts/widgets/home_balance.dart';
import 'package:spendsplit/features/sms_import/screens/message_pattern_editor_screen.dart';
import 'package:spendsplit/features/sms_import/screens/message_patterns_screen.dart';
import 'package:spendsplit/features/sms_import/sms_import_runner.dart';
import 'package:spendsplit/features/transactions/widgets/add_transaction_sheet.dart';
import 'package:spendsplit/providers/providers.dart';

// Made-up bank wording.
const message =
    'Demo Bank\nBDT 1,250.00 debited from A/C 1234***789 on 05-Jan-27\n'
    'Balance BDT 20,000.50';

void main() {
  Future<(ProviderContainer, AppDatabase)> pump(
    WidgetTester tester,
    Widget home, {
    Map<String, Object> prefs = const {},
    // A narrow phone, to catch overflow.
    double width = 320,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(prefs);
    final preferences = await SharedPreferences.getInstance();
    final db = AppDatabase(executor: NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        appDatabaseProvider.overrideWithValue(db),
      ],
    );
    await tester.runAsync(() async {
      await container.read(accountsProvider.future);
      await container.read(categoriesProvider.future);
      await container.read(transactionsProvider.future);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(theme: AppTheme.dark(), home: home),
      ),
    );
    await tester.pumpAndSettle();
    return (container, db);
  }

  // The database streams were opened in real async, so their updates need it.
  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> close(
    WidgetTester tester,
    ProviderContainer container,
    AppDatabase db,
  ) async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    final closing = db.close();
    await tester.pump(const Duration(milliseconds: 1));
    await closing;
  }

  testWidgets('a pasted message can be saved as a format', (tester) async {
    final (container, db) = await pump(
      tester,
      const MessagePatternEditorScreen(body: message),
    );
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.widgetWithText(TextField, 'Format name'),
      200,
      scrollable: list,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Format name'),
      'Demo',
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Save'), 200, scrollable: list);
    expect(find.textContaining('Reads as: money out'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final pattern = container.read(appSettingsProvider).messagePatterns.single;
    final parsed = pattern.parse(message, DateTime(2027))!;
    expect(
      (parsed.amount, parsed.balance, parsed.account),
      (1250.0, 20000.5, '789'),
    );
    expect(tester.takeException(), isNull);
    await close(tester, container, db);
  });

  testWidgets('unread messages and accounts render', (tester) async {
    final (container, db) = await pump(
      tester,
      const MessagePatternsScreen(),
      prefs: {'sms_unread': '[{"body":"Tk 30 spent somewhere","at":1000}]'},
    );
    expect(find.text('Tk 30 spent somewhere'), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(container.read(appSettingsProvider).unread, isEmpty);
    await close(tester, container, db);
  });

  testWidgets('a second account can be added', (tester) async {
    final (container, db) = await pump(tester, const AccountsScreen());
    await tester.tap(find.text('Add account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Second');
    await tester.enterText(
      find.widgetWithText(TextField, 'Starting balance'),
      '500',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(find.text('Second'), findsOneWidget);
    expect(container.read(openingBalanceProvider).value, 500);
    expect(tester.takeException(), isNull);
    await close(tester, container, db);
  });

  testWidgets('a new transfer adds both sides', (tester) async {
    final (container, db) = await pump(
      tester,
      // The sheet's existing date row needs more room with the test font.
      width: 600,
      Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              const AccountSwitcher(),
              TextButton(
                onPressed: () => showAddTransactionSheet(context),
                child: const Text('Open'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => container.read(accountRepositoryProvider).create(name: 'Second'),
    );
    await settle(tester);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '200');
    await tester.ensureVisible(find.text('Between my accounts'));
    await tester.tap(find.text('Between my accounts'));
    await tester.pumpAndSettle();
    // "To" lists the accounts other than the chosen one.
    await tester.ensureVisible(find.text('To'));
    await tester.tap(find.text('Second').last);
    await tester.pumpAndSettle();

    final dynamic save = tester
        .widget<FilledButton>(
          find.ancestor(
            of: find.text('Save'),
            matching: find.byType(FilledButton),
          ),
        )
        .onPressed;
    await tester.runAsync(() async => await (save() as Future<void>));
    await tester.pumpAndSettle();

    final rows = (await tester.runAsync(db.transactionDao.getTransactions))!;
    expect(
      {for (final r in rows) (r.type, r.accountId, r.isTransfer, r.amount)},
      {('expense', null, true, 200.0), ('income', 2, true, 200.0)},
    );
    expect(tester.takeException(), isNull);
    await close(tester, container, db);
  });

  testWidgets('Home shows every account together or one of them', (
    tester,
  ) async {
    final (container, db) = await pump(
      tester,
      prefs: {'secure_initial_balance': 0},
      Scaffold(
        body: SingleChildScrollView(
          child: Consumer(
            builder: (context, ref, _) => HomeBalance(
              summary:
                  ref.watch(balanceSummaryProvider).valueOrNull ??
                  const BalanceSummary(
                    totalBalance: 0,
                    savingsBalance: 0,
                    availableBalance: 0,
                  ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => container
          .read(accountRepositoryProvider)
          .create(name: 'A rainy day fund', openingBalance: 500),
    );
    await settle(tester);
    expect(find.text('Combined balance'), findsOneWidget);

    await tester.ensureVisible(find.text('A rainy day fund'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A rainy day fund'));
    await tester.pumpAndSettle();
    expect(find.text('Savings account'), findsOneWidget);
    expect(container.read(viewedAccountIdProvider), 2);

    // A swipe moves on, back round to every account.
    await tester.fling(
      find.text('Savings account'),
      const Offset(-200, 0),
      1000,
    );
    await tester.pumpAndSettle();
    expect(find.text('Combined balance'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester, container, db);
  });

  testWidgets('the Current account can be moved, digits not shared', (
    tester,
  ) async {
    final (container, db) = await pump(tester, const AccountsScreen());
    await tester.runAsync(
      () => container
          .read(accountRepositoryProvider)
          .create(name: 'Second', digits: '345'),
    );
    await settle(tester);

    await tester.tap(find.text('Add account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'Third');
    await tester.enterText(find.byType(TextField).at(1), '345');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Second already uses 345'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(1), '777, 888');
    await tester.ensureVisible(find.text('Current account'));
    await tester.tap(find.byType(Switch));
    await tester.tap(find.text('Save'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await settle(tester);

    expect(container.read(currentAccountIdProvider), 3);
    expect(
      find.text('Current · messages ending 777, 888 and unmatched'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await close(tester, container, db);
  });

  test('a new format reads the messages kept earlier', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final db = AppDatabase(executor: NativeDatabase.memory());
    final folder = Directory.systemTemp.createTempSync('inbox');
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        appDatabaseProvider.overrideWithValue(db),
        smsImportRunnerProvider.overrideWith(
          (ref) => SmsImportRunner(
            ref,
            inboxDirectory: () async => folder,
            readInboxFile: (file) => file.readAsString(),
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
      folder.deleteSync(recursive: true);
    });
    final runner = container.read(smsImportRunnerProvider);
    File('${folder.path}/a.txt').writeAsStringSync(message);

    expect(await runner.run(), 0);
    expect(container.read(appSettingsProvider).unread, hasLength(1));

    const marks =
        '[{"id":"p","name":"Demo","sample":"BDT 5 debited\\nBalance BDT 9",'
        '"marks":[{"start":4,"end":5,"role":"amount"},'
        '{"start":6,"end":13,"role":"direction"}],"isCredit":null,'
        '"accountId":null}]';
    await preferences.setString('message_patterns', marks);
    await container.read(appSettingsProvider.notifier).reloadFromDisk();
    expect(await runner.retryUnread(), 1);
    expect(container.read(appSettingsProvider).unread, isEmpty);
    expect((await db.transactionDao.getTransactions()).single.amount, 1250);
  });
}
