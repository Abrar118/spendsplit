import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/models/accounts.dart';
import '../../../data/models/app_settings.dart';
import '../../../providers/providers.dart';
import '../reconciliation.dart';
import '../sms_gateway.dart';

final smsGatewayProvider = Provider<SmsGateway>((ref) => const SmsGateway());

final smsPermissionsProvider = FutureProvider.autoDispose<SmsPermissions>(
  (ref) => ref.watch(smsGatewayProvider).hasPermission(),
);

final needsReviewCountProvider = Provider<int>((ref) {
  final transactions = ref.watch(transactionsProvider).valueOrNull;
  return transactions?.where((t) => t.needsReview).length ?? 0;
});

/// Non-null when some account's latest bank message balance and the app
/// disagree by ≥ ৳1. The first such account; the next shows once it's fixed.
final bankReconciliationProvider = Provider<BankReconciliation?>((ref) {
  final settings = ref.watch(appSettingsProvider);
  final transactions = ref.watch(transactionsProvider).valueOrNull;
  if (!settings.smsImportEnabled || transactions == null) return null;
  final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];

  BankReconciliation? check(int accountId, double opening, BankBalance bank) {
    final result = BankReconciliation(
      accountId: accountId,
      accountName: accounts.length < 2
          ? null
          : accounts.where((a) => a.id == accountId).firstOrNull?.name,
      bank: bank.balance,
      app: appTotalAsOf(
        transactions,
        accountId: accountId,
        initialBalance: opening,
        asOf: bank.at,
      ),
    );
    return result.diff.abs() >= 1 ? result : null;
  }

  final main = settings.bankBalance;
  final mainAt = settings.bankBalanceAt;
  if (main != null && mainAt != null) {
    final result = check(mainAccountId, settings.initialBalance, (
      balance: main,
      at: mainAt,
    ));
    if (result != null) return result;
  }
  for (final account in accounts) {
    final bank = settings.accountBankBalances[account.id];
    if (account.id == mainAccountId || bank == null) continue;
    final result = check(account.id, account.openingBalance, bank);
    if (result != null) return result;
  }
  return null;
});
