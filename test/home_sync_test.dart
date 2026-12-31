import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spendsplit/features/home_sync/home_sync.dart';
import 'package:spendsplit/features/home_sync/home_sync_client.dart';
import 'package:spendsplit/data/database/app_database.dart';
import 'package:spendsplit/data/models/app_settings.dart';
import 'package:spendsplit/data/repositories/snapshot_service.dart';
import 'package:spendsplit/features/home_sync/home_sync_dialog.dart';
import 'package:spendsplit/features/home_sync/home_sync_providers.dart';

void main() {
  final sent = <(Uri, String, String)>[];
  HomeSyncError? failure;

  Future<HomeSync> setup() async {
    SharedPreferences.setMockInitialValues({});
    sent.clear();
    failure = null;
    return HomeSync(
      await SharedPreferences.getInstance(),
      'spendsplit',
      () async => '{"app":"spendsplit"}',
      post: (url, code, body) async {
        if (failure != null) throw failure!;
        sent.add((url, code, body));
      },
    );
  }

  test('only sends plain http inside a home network', () {
    expect(
      homeSyncUrl('100.101.2.3', 'spendsplit').toString(),
      'http://100.101.2.3:8765/spendsplit',
    );
    expect(homeSyncUrl('192.168.1.5:9000', 'spendsplit')!.port, 9000);
    expect(homeSyncUrl('mymac.tail1234.ts.net', 'spendsplit'), isNotNull);
    expect(homeSyncUrl('8.8.8.8', 'spendsplit'), isNull);
    expect(homeSyncUrl('example.com', 'spendsplit'), isNull);
    expect(homeSyncUrl('https://example.com', 'spendsplit'), isNotNull);
    expect(homeSyncUrl('', 'spendsplit'), isNull);
  });

  test('sends nothing until it is turned on', () async {
    final sync = await setup();

    await sync.send();
    expect(sent, isEmpty);
    expect(sync.status, 'Off');
    expect(await sync.turnOn('example.com', 'abc'), isFalse);

    expect(await sync.turnOn('100.101.2.3', 'abc'), isTrue);
    await sync.send();
    expect(sent.single.$1.path, '/spendsplit');
    expect(sent.single.$2, 'abc');
    expect(sync.lastSent, isNotNull);
  });

  test('keeps the reason when a send fails', () async {
    final sync = await setup();
    await sync.turnOn('100.101.2.3', 'abc');
    failure = const HomeSyncError('the code is wrong.');

    await sync.send();

    expect(sync.status, 'Not sent: the code is wrong.');
    expect(sync.lastSent, isNull);
  });

  test('posts the code and body to the receiver', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final received = server.first.then((request) async {
      final body = await request.cast<List<int>>().fold<List<int>>(
        [],
        (all, part) => all..addAll(part),
      );
      final code = request.headers.value('x-sync-code');
      request.response.statusCode = 200;
      await request.response.close();
      return (code, String.fromCharCodes(body));
    });

    await postToHome(
      homeSyncUrl('127.0.0.1:${server.port}', 'spendsplit')!,
      'abc',
      '{"ok":1}',
    );

    expect(await received, ('abc', '{"ok":1}'));
  });

  testWidgets('the dialog turns sync on and sends', (tester) async {
    final sync = await setup();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => HomeSyncDialog(sync: sync),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, '100.101.2.3');
    await tester.enterText(find.byType(TextField).last, 'abc');
    await tester.tap(find.text('Save and send'));
    await tester.pumpAndSettle();

    expect(sync.isOn, isTrue);
    expect(sent, hasLength(1));
    expect(find.byType(HomeSyncDialog), findsNothing);
  });

  test('the report copy leaves out the card number and SMS text', () async {
    final db = AppDatabase(executor: NativeDatabase.memory());
    addTearDown(db.close);
    await db
        .into(db.transactionsTable)
        .insert(
          TransactionsTableCompanion.insert(
            type: 'expense',
            amount: 120,
            date: DateTime(2026, 1, 2),
            smsRef: const Value('1|secret bank text'),
          ),
        );

    final body = await homeSyncPayload(
      SnapshotService(db),
      AppSettings(
        biometricEnabled: false,
        dollarAnnualLimit: 12000,
        dollarLimitYear: 2026,
        initialBalance: 500,
        cardNumber: '1111222233334444',
      ),
      DateTime(2026, 1, 3),
    );
    final data = jsonDecode(body) as Map<String, dynamic>;

    expect(data['version'], 'report');
    expect(body, isNot(contains('1111222233334444')));
    expect(body, isNot(contains('secret bank text')));
    expect((data['transactions'] as List).single['amount'], 120);
    expect((data['settings'] as Map)['initialBalance'], 500);
  });
}
