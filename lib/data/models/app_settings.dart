import '../../features/sms_import/message_pattern.dart';
import 'accounts.dart';

/// The most unread bank messages kept for a later pattern.
const maxUnread = 50;

/// A bank message that no pattern could read.
class UnreadMessage {
  const UnreadMessage({required this.body, required this.receivedMillis});

  final String body;

  /// When the phone got it; 0 if not known.
  final int receivedMillis;

  String get ref => '$receivedMillis|$body';
}

typedef BankBalance = ({double balance, DateTime at});

class AppSettings {
  AppSettings({
    required this.biometricEnabled,
    required this.dollarAnnualLimit,
    required this.dollarLimitYear,
    required this.initialBalance,
    this.monthlyExpenseBudget = 0,
    this.recapDismissedMonth,
    this.smsImportSince,
    this.smsSeenRefs = const [],
    this.bankBalance,
    this.bankBalanceAt,
    this.unread = const [],
    this.messagePatterns = const [],
    this.accountBankBalances = const {},
    this.currentAccountId = mainAccountId,
    String? cardNumber,
  }) : cardNumber = _normalizeCardNumber(cardNumber);

  final bool biometricEnabled;
  final double dollarAnnualLimit;
  final int dollarLimitYear;
  final double initialBalance;
  final double monthlyExpenseBudget;

  /// Month key (`YYYY-MM`) of the last month-end recap the user dismissed.
  final String? recapDismissedMonth;
  final String cardNumber;

  /// SMS provider receive-time watermark (ms). Null = SMS import off.
  final int? smsImportSince;

  /// `sms_ref`s of SMS already processed that are still newer than
  /// [smsImportSince], so re-reading the lookback window skips them.
  final List<String> smsSeenRefs;

  /// Balance the main account's bank message with the latest transaction
  /// time showed, and that transaction's time.
  final double? bankBalance;
  final DateTime? bankBalanceAt;

  /// The same for the other accounts, by account id.
  final Map<int, BankBalance> accountBankBalances;

  /// The account for day-to-day spending; the others hold savings.
  final int currentAccountId;

  /// Bank messages that looked like transactions but didn't parse. A growing
  /// list means a bank changed its wording.
  final List<UnreadMessage> unread;

  /// Message formats the user added, tried before the built-in one.
  final List<MessagePattern> messagePatterns;

  int get smsUnparsedCount => unread.length;
  String? get smsUnparsedLatest => unread.isEmpty ? null : unread.last.body;

  bool get smsImportEnabled => smsImportSince != null;

  bool get needsDollarLimitRefresh => dollarLimitYear != DateTime.now().year;

  AppSettings copyWith({
    bool? biometricEnabled,
    double? dollarAnnualLimit,
    int? dollarLimitYear,
    double? initialBalance,
    double? monthlyExpenseBudget,
    String? recapDismissedMonth,
    String? cardNumber,
    int? Function()? smsImportSince,
    List<String>? smsSeenRefs,
    double? Function()? bankBalance,
    DateTime? Function()? bankBalanceAt,
    List<UnreadMessage>? unread,
    List<MessagePattern>? messagePatterns,
    Map<int, BankBalance>? accountBankBalances,
    int? currentAccountId,
  }) {
    return AppSettings(
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      dollarAnnualLimit: dollarAnnualLimit ?? this.dollarAnnualLimit,
      dollarLimitYear: dollarLimitYear ?? this.dollarLimitYear,
      initialBalance: initialBalance ?? this.initialBalance,
      monthlyExpenseBudget: monthlyExpenseBudget ?? this.monthlyExpenseBudget,
      recapDismissedMonth: recapDismissedMonth ?? this.recapDismissedMonth,
      cardNumber: cardNumber ?? this.cardNumber,
      smsImportSince: smsImportSince != null
          ? smsImportSince()
          : this.smsImportSince,
      smsSeenRefs: smsSeenRefs ?? this.smsSeenRefs,
      bankBalance: bankBalance != null ? bankBalance() : this.bankBalance,
      bankBalanceAt: bankBalanceAt != null
          ? bankBalanceAt()
          : this.bankBalanceAt,
      unread: unread ?? this.unread,
      messagePatterns: messagePatterns ?? this.messagePatterns,
      accountBankBalances: accountBankBalances ?? this.accountBankBalances,
      currentAccountId: currentAccountId ?? this.currentAccountId,
    );
  }

  static String _normalizeCardNumber(String? value) {
    final digits = value?.replaceAll(RegExp(r'\D'), '') ?? '';
    if (digits.length < 8) {
      return '4532756028418291';
    }
    return digits;
  }
}
