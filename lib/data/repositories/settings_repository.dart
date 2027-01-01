import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/constants/enums.dart';
import '../../features/sms_import/message_pattern.dart';
import '../models/accounts.dart';
import '../models/app_settings.dart';

class SettingsRepository {
  const SettingsRepository(this._preferences);

  final SharedPreferences _preferences;

  AppSettings loadSettings() {
    return AppSettings(
      monthlyExpenseBudget:
          _preferences.getDouble('monthly_expense_budget') ?? 0,
      biometricEnabled:
          _preferences.getBool(AppSettingsKey.biometricEnabled.value) ?? false,
      dollarAnnualLimit:
          _preferences.getDouble(AppSettingsKey.dollarAnnualLimit.value) ??
          12000.0,
      dollarLimitYear:
          _preferences.getInt(AppSettingsKey.dollarLimitYear.value) ??
          DateTime.now().year,
      initialBalance:
          _preferences.getDouble(AppSettingsKey.initialBalance.value) ?? 0.0,
      recapDismissedMonth: _preferences.getString('recap_dismissed_month'),
      smsImportSince: _preferences.getInt(_smsImportSinceKey),
      smsSeenRefs: _preferences.getStringList(_smsSeenRefsKey) ?? const [],
      unread: _loadUnread(),
      messagePatterns: _loadPatterns(),
      accountBankBalances: _loadAccountBankBalances(),
      currentAccountId:
          _preferences.getInt(_currentAccountKey) ?? mainAccountId,
      bankBalance: _preferences.getDouble(_bankBalanceKey),
      bankBalanceAt: DateTime.tryParse(
        _preferences.getString(_bankBalanceAtKey) ?? '',
      ),
      cardNumber:
          _preferences.getString(AppSettingsKey.cardNumber.value) ??
          '4532756028418291',
    );
  }

  Future<void> setRecapDismissedMonth(String monthKey) {
    return _preferences.setString('recap_dismissed_month', monthKey);
  }

  Future<void> setBiometricEnabled(bool value) {
    return _preferences.setBool(AppSettingsKey.biometricEnabled.value, value);
  }

  Future<void> setDollarAnnualLimit(double value) {
    return _preferences.setDouble(
      AppSettingsKey.dollarAnnualLimit.value,
      value,
    );
  }

  Future<void> setDollarLimitYear(int value) {
    return _preferences.setInt(AppSettingsKey.dollarLimitYear.value, value);
  }

  Future<void> setMonthlyExpenseBudget(double value) async {
    if (!value.isFinite || value < 0) {
      throw ArgumentError.value(value, 'budget');
    }
    final saved = await _preferences.setDouble('monthly_expense_budget', value);
    if (!saved) throw StateError('Could not save the monthly budget');
  }

  static const _smsImportSinceKey = 'sms_import_since';
  static const _smsSeenRefsKey = 'sms_seen_refs';
  static const _bankBalanceKey = 'bank_balance';
  static const _bankBalanceAtKey = 'bank_balance_at';
  static const _accountBankBalancesKey = 'bank_balances';
  static const _currentAccountKey = 'current_account';

  Future<void> setCurrentAccountId(int id) =>
      _preferences.setInt(_currentAccountKey, id);
  static const _unreadKey = 'sms_unread';
  static const _patternsKey = 'message_patterns';
  // Written by earlier versions: only the count and the latest body.
  static const _smsUnparsedCountKey = 'sms_unparsed_count';
  static const _smsUnparsedLatestKey = 'sms_unparsed_latest';

  /// A damaged value is read as nothing rather than stopping the app.
  T _decode<T>(String? raw, T Function(Object? json) read, T fallback) {
    if (raw == null) return fallback;
    try {
      return read(jsonDecode(raw));
    } catch (_) {
      return fallback;
    }
  }

  List<UnreadMessage> _loadUnread() {
    final old = _preferences.getString(_smsUnparsedLatestKey);
    return _decode(
      _preferences.getString(_unreadKey),
      (json) => [
        for (final m in json! as List)
          UnreadMessage(
            body: (m as Map)['body'] as String,
            receivedMillis: m['at'] as int,
          ),
      ],
      [if (old != null) UnreadMessage(body: old, receivedMillis: 0)],
    );
  }

  Future<void> setUnread(List<UnreadMessage> messages) async {
    await _preferences.remove(_smsUnparsedCountKey);
    await _preferences.remove(_smsUnparsedLatestKey);
    await _preferences.setString(
      _unreadKey,
      jsonEncode([
        for (final m in messages) {'body': m.body, 'at': m.receivedMillis},
      ]),
    );
  }

  List<MessagePattern> _loadPatterns() => _decode(
    _preferences.getString(_patternsKey),
    (json) => [
      for (final p in json! as List)
        MessagePattern.fromJson(p as Map<String, dynamic>),
    ],
    const [],
  );

  Future<void> setMessagePatterns(List<MessagePattern> patterns) async {
    await _preferences.setString(
      _patternsKey,
      jsonEncode([for (final p in patterns) p.toJson()]),
    );
  }

  Map<int, BankBalance> _loadAccountBankBalances() => _decode(
    _preferences.getString(_accountBankBalancesKey),
    (json) => {
      for (final MapEntry(:key, :value) in (json! as Map).entries)
        int.parse(key as String): (
          balance: ((value as Map)['balance'] as num).toDouble(),
          at: DateTime.parse(value['at'] as String),
        ),
    },
    const {},
  );

  Future<void> setAccountBankBalances(Map<int, BankBalance> balances) async {
    await _preferences.setString(
      _accountBankBalancesKey,
      jsonEncode({
        for (final MapEntry(:key, :value) in balances.entries)
          '$key': {'balance': value.balance, 'at': value.at.toIso8601String()},
      }),
    );
  }

  Future<void> setSmsImportSince(int? millis) async {
    if (millis == null) {
      await _preferences.remove(_smsImportSinceKey);
    } else {
      await _preferences.setInt(_smsImportSinceKey, millis);
    }
  }

  Future<void> setSmsSeenRefs(List<String> refs) async {
    await _preferences.setStringList(_smsSeenRefsKey, refs);
  }

  Future<void> setBankBalance(double? balance, DateTime? at) async {
    if (balance == null || at == null) {
      await _preferences.remove(_bankBalanceKey);
      await _preferences.remove(_bankBalanceAtKey);
      return;
    }
    await _preferences.setDouble(_bankBalanceKey, balance);
    await _preferences.setString(_bankBalanceAtKey, at.toIso8601String());
  }
}
