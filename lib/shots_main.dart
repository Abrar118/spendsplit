// Screenshot run only, never merged. Fills the app with made-up data and opens
// the screen named in Documents/shot.txt.
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';

import 'app.dart';
import 'bootstrap.dart';
import 'data/database/app_database.dart';
import 'features/sms_import/message_pattern.dart';
import 'features/sms_import/pattern_marking.dart';
import 'features/sms_import/screens/message_pattern_editor_screen.dart';
import 'features/transactions/widgets/add_transaction_sheet.dart';
import 'providers/providers.dart';

const _sample =
    'Demo Bank\nBDT 1,250.00 debited from A/C 1234***111 on 05-Jan-27\n'
    'Balance BDT 20,000.50';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  final documents = await getApplicationDocumentsDirectory();
  final file = File('${documents.path}/shot.txt');
  final shot = file.existsSync() ? file.readAsStringSync().trim() : 'home';
  final container = ProviderContainer(overrides: await bootstrapOverrides());
  await _seed(container);
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SpendSplitApp(),
    ),
  );
  await _open(container, shot);
}

Future<void> _seed(ProviderContainer container) async {
  final accounts = await container.read(accountsProvider.future);
  if (accounts.length > 1) return;
  final repository = container.read(accountRepositoryProvider);
  final settings = container.read(appSettingsProvider.notifier);
  await settings.setInitialBalance(30000);
  await repository.update(
    accounts.first.copyWith(name: 'Everyday', digits: '111'),
  );
  final dps = await repository.create(
    name: 'DPS',
    digits: '777',
    openingBalance: 120000,
  );
  await repository.create(
    name: 'Emergency',
    digits: '888',
    openingBalance: 45000,
  );
  await settings.setMessagePatterns([
    MessagePattern(
      id: 'demo',
      name: 'Demo Bank card',
      sample: _sample,
      marks: marksFromRoles(tokenize(_sample), suggestRoles(tokenize(_sample))),
    ),
  ]);

  final db = container.read(appDatabaseProvider);
  final categories = await db.select(db.categoriesTable).get();
  int category(String name) => categories
      .firstWhere((c) => c.name == name && !c.isDollarCategory)
      .id;
  final now = DateTime.now();
  Future<void> add(
    String type,
    double amount,
    int hoursAgo,
    String note, {
    String? categoryName,
    int? account,
    bool transfer = false,
    String? sms,
  }) => db.transactionDao.insertTransaction(
    TransactionsTableCompanion.insert(
      type: type,
      amount: amount,
      date: now.subtract(Duration(hours: hoursAgo)),
      note: Value(note),
      categoryId: Value(
        categoryName == null ? null : category(categoryName),
      ),
      source: Value(type == 'income' && !transfer ? 'salary' : null),
      accountId: Value(account),
      isTransfer: Value(transfer),
      smsRef: Value(sms),
      needsReview: Value(sms != null),
    ),
  );
  await add('income', 85000, 200, 'Salary');
  await add('expense', 3450, 150, 'Sample Mart', categoryName: 'Food');
  await add('expense', 1200, 120, 'Ride', categoryName: 'Transport');
  await add('expense', 2100, 90, 'Electricity', categoryName: 'Utilities');
  await add('expense', 15000, 70, 'To DPS', transfer: true);
  await add('income', 15000, 70, 'From Everyday', account: dps, transfer: true);
  await add('expense', 640, 20, 'Cafe', categoryName: 'Food');
  Future<void> mail(double amount, int hoursAgo, String shop, String name) =>
      db.transactionDao.insertTransaction(
        TransactionsTableCompanion.insert(
          type: 'expense',
          amount: amount,
          date: now.subtract(Duration(hours: hoursAgo)),
          note: Value(shop),
          merchant: Value(shop),
          categoryId: Value(category(name)),
          emailId: Value('sample-$hoursAgo'),
          needsReview: const Value(true),
        ),
      );
  await mail(890, 5, 'SAMPLE PHARMACY', 'Health');
  await mail(460, 3, 'SAMPLE CAFE', 'Food');
}

Future<void> _open(ProviderContainer container, String shot) async {
  await Future<void>.delayed(const Duration(seconds: 2));
  final router = container.read(routerProvider);
  BuildContext context() =>
      router.routerDelegate.navigatorKey.currentContext!;
  Future<void> go(String path, {bool push = false}) async {
    if (push) {
      router.push(path);
    } else {
      router.go(path);
    }
    await Future<void>.delayed(const Duration(seconds: 1));
  }

  void select(int? id) =>
      container.read(selectedAccountProvider.notifier).state = id;

  switch (shot) {
    case 'home':
      break;
    case 'home_current':
      select(1);
    case 'home_savings':
      select(2);
    case 'history':
      await go('/transactions');
    case 'history_savings':
      select(2);
      await go('/transactions');
    case 'accounts':
      await go('/accounts', push: true);
    case 'account_edit':
      await go('/accounts', push: true);
      await _tap('DPS');
    case 'add_transfer':
      showAddTransactionSheet(context());
      await Future<void>.delayed(const Duration(seconds: 1));
      await _tap('Between my accounts');
      await Future<void>.delayed(const Duration(seconds: 1));
      await _scrollTo('Between my accounts');
    case 'formats':
      await go('/message-patterns', push: true);
    case 'format_editor':
      Navigator.of(context()).push(
        MaterialPageRoute<void>(
          builder: (_) => const MessagePatternEditorScreen(body: _sample),
        ),
      );
    case 'settings':
      await go('/settings', push: true);
      await _scrollTo('Bank accounts');
    case 'gmail':
      await go('/settings', push: true);
      await _scrollTo('Bank emails from Gmail');
      await _tap('Bank emails from Gmail');
  }
}

Element? _find(String text) {
  Element? found;
  void visit(Element element) {
    final widget = element.widget;
    if (widget is Text && widget.data == text) found = element;
    element.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement!.visitChildren(visit);
  return found;
}

/// Presses the tappable thing around [text].
Future<void> _tap(String text) async {
  await Future<void>.delayed(const Duration(milliseconds: 500));
  _find(text)?.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is InkWell && widget.onTap != null) {
      widget.onTap!();
      return false;
    }
    return true;
  });
}

Future<void> _scrollTo(String text) async {
  final element = _find(text);
  if (element != null) {
    await Scrollable.ensureVisible(element, alignment: 0.4);
  }
}
