import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/models/app_settings.dart';
import '../../data/repositories/snapshot_service.dart';
import '../../providers/providers.dart';
import 'home_sync.dart';

/// The only fields that leave the phone. The card number, the account numbers'
/// digits and the stored SMS text are not on the list.
const _fields = {
  'accounts': ['id', 'openingBalance'],
  'categories': ['id', 'name', 'isDollarCategory'],
  'transactions': [
    'type',
    'amount',
    'categoryId',
    'savingsGoalId',
    'source',
    'note',
    'date',
    'accountId',
    'isTransfer',
  ],
  'savingsGoals': [
    'id',
    'name',
    'currentAmount',
    'targetAmount',
    'deadline',
    'isCompleted',
  ],
  'dollarExpenses': ['amount', 'purpose', 'categoryId', 'date'],
  'categoryBudgets': ['categoryId', 'monthlyLimit'],
};

/// The report copy. Marked `report`, so Restore refuses it.
Future<String> homeSyncPayload(
  SnapshotService snapshots,
  AppSettings settings,
  DateTime now,
) async {
  final tables = await snapshots.exportTables();
  return jsonEncode({
    'version': 'report',
    'app': 'spendsplit',
    'exportedAt': now.toIso8601String(),
    'settings': {
      'initialBalance': settings.initialBalance,
      'monthlyExpenseBudget': settings.monthlyExpenseBudget,
      'dollarAnnualLimit': settings.dollarAnnualLimit,
      'dollarLimitYear': settings.dollarLimitYear,
      'currentAccountId': settings.currentAccountId,
    },
    for (final MapEntry(key: table, value: fields) in _fields.entries)
      table: [
        for (final row in tables[table] as List)
          {for (final field in fields) field: (row as Map)[field]},
      ],
  });
}

final homeSyncProvider = ChangeNotifierProvider<HomeSync>(
  (ref) => HomeSync(
    ref.watch(sharedPreferencesProvider),
    'spendsplit',
    () => homeSyncPayload(
      ref.read(snapshotServiceProvider),
      ref.read(appSettingsProvider),
      DateTime.now(),
    ),
  ),
);

/// Sends on start, on every change and when the app is left. iOS only.
void attachHomeSync(ProviderContainer container) {
  if (!Platform.isIOS) return;
  final sync = container.read(homeSyncProvider);
  container
      .read(appDatabaseProvider)
      .tableUpdates()
      .listen((_) => sync.markChanged());
  container.listen(appSettingsProvider, (_, _) => sync.markChanged());
  followLifecycle(sync);
  sync.markChanged();
}
