import '../sms_import/sms_parser.dart';

/// The only address Trust Bank's transaction alerts come from.
const trustAlertSender = 'noreply@tblbd.com';
const trustAlertSubject = 'Transaction Alert';

/// The alert emails are HTML tables. One line per table row or line break,
/// cells separated by a space.
String htmlToText(String html) => html
    .replaceAll(RegExp(r'<(style|script)[^>]*>[\s\S]*?</\1>'), ' ')
    .replaceAll(RegExp(r'\s*\n\s*'), ' ')
    .replaceAll(RegExp(r'<br\s*/?>|</(tr|p|div|table)>'), '\n')
    .replaceAll(RegExp(r'</td>'), ' ')
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&gt;', '>')
    .replaceAll('&lt;', '<')
    .replaceAll('&#39;', "'")
    .replaceAll('&quot;', '"')
    .replaceAll('&amp;', '&')
    .split('\n')
    .map((line) => line.replaceAll(RegExp(r'[ \t]+'), ' ').trim())
    .where((line) => line.isNotEmpty)
    .join('\n');

/// A row of the details table; the colon is there for some transaction types
/// and missing for others.
String? _field(String text, String name) => RegExp(
  '^$name ?:? +(.+)\$',
  multiLine: true,
  caseSensitive: false,
).firstMatch(text)?.group(1)?.trim();

const _months = [
  'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
  'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
];

/// Reads a Trust Bank "Transaction Alert" email. Null when it isn't one.
/// These carry no balance.
ParsedSms? parseTrustBankEmail(String text, DateTime receivedAt) {
  final money = RegExp(
    r'TK\s*([\d,]+(?:\.\d+)?)\s*\((Debit|Credit)\)',
    caseSensitive: false,
  ).firstMatch(_field(text, 'Amount') ?? '');
  if (money == null) return null;
  final amount = double.tryParse(money.group(1)!.replaceAll(',', ''));
  if (amount == null || amount <= 0) return null;

  final type = _field(text, 'Type');
  // "SHOP NAME >CITY / reference / …" or "RV / OTHER BANK / branch / …".
  final remarks = (_field(text, 'Remarks') ?? '')
      .split('>')
      .first
      .split('/')
      .map((part) => part.trim())
      .firstWhere((part) => part.length > 2, orElse: () => '');
  final account = _field(text, 'Account');

  return ParsedSms(
    label: remarks.isNotEmpty ? remarks : '${type ?? 'Bank'} Txn',
    amount: amount,
    isCredit: money.group(2)!.toLowerCase() == 'credit',
    dateTime: _approved(text) ?? receivedAt,
    merchant: remarks.isNotEmpty ? remarks : null,
    account: account == null
        ? null
        : RegExp(r'\d+$').firstMatch(account)?.group(0),
  );
}

/// "Approved: Sun, 27 Dec 2026, 5:27 pm"
DateTime? _approved(String text) {
  final match = RegExp(
    r'(\d{1,2}) ([A-Za-z]{3})[a-z]* (\d{4}),? +(\d{1,2}):(\d{2}) *([ap])\.?m',
    caseSensitive: false,
  ).firstMatch(_field(text, 'Approved') ?? '');
  if (match == null) return null;
  final month = _months.indexOf(match.group(2)!.toLowerCase()) + 1;
  final hour = int.parse(match.group(4)!);
  final minute = int.parse(match.group(5)!);
  if (month == 0 || hour < 1 || hour > 12 || minute > 59) return null;
  return DateTime(
    int.parse(match.group(3)!),
    month,
    int.parse(match.group(1)!),
    hour % 12 + (match.group(6)!.toLowerCase() == 'p' ? 12 : 0),
    minute,
  );
}
