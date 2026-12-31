/// Turns a short sentence ("250 lunch food", "received 50,000 salary",
/// "$12 netflix") into an entry. It is what "Quick Add" in Siri and Shortcuts
/// reads, so an on-device model only has to produce one plain line.
///
/// Pure Dart. It refuses rather than guesses when the amount is unclear.
library;

enum QuickEntryKind { expense, income, deposit, withdrawal, dollar }

class QuickEntry {
  const QuickEntry({
    required this.kind,
    required this.amount,
    required this.note,
    this.category,
    this.incomeSource,
  });

  final QuickEntryKind kind;
  final double amount;
  final String note;

  /// One of the category names passed to the parser, when the text names it.
  final String? category;

  /// `salary`, `freelance` or `other`; only for income.
  final String? incomeSource;
}

final _amount = RegExp(
  r'(?<before>\$|৳)?\s*'
  r'(?<![\w.])(?<number>\d{1,3}(?:,\d{2,3})+(?:\.\d+)?|\d+(?:\.\d+)?)'
  r'(?<k>k(?![a-z]))?'
  r'\s*(?<after>\$|৳|taka\b|tk\b|bdt\b|usd\b|dollars?\b)?',
  caseSensitive: false,
);

final _income = RegExp(
  r'\b(income|received|earned|salary|freelance)\b',
  caseSensitive: false,
);
final _withdrawal = RegExp(
  r'\b(withdraw|withdrew|withdrawal)\b',
  caseSensitive: false,
);
final _deposit = RegExp(
  r'\b(save|saved|savings|deposit)\b',
  caseSensitive: false,
);

const _filler = {
  'add', 'spent', 'spend', 'paid', 'pay', 'on', 'for', 'to', 'of', 'from', //
  'i', 'a', 'an', 'the', 'my', 'expense', 'income', 'received', 'earned',
  'save', 'saved', 'savings', 'deposit', 'withdraw', 'withdrew',
  'withdrawal',
};

/// Null when there is no amount, or several numbers and none is marked with a
/// currency.
QuickEntry? parseQuickEntry(
  String input, {
  List<String> categories = const [],
}) {
  final matches = _amount.allMatches(input).toList();
  if (matches.isEmpty) return null;
  final marked = matches
      .where(
        (m) => m.namedGroup('before') != null || m.namedGroup('after') != null,
      )
      .toList();
  final RegExpMatch match;
  if (marked.length == 1) {
    match = marked.single;
  } else if (marked.isEmpty && matches.length == 1) {
    match = matches.single;
  } else {
    return null;
  }

  var amount = double.parse(match.namedGroup('number')!.replaceAll(',', ''));
  if (match.namedGroup('k') != null) amount *= 1000;
  if (!amount.isFinite || amount <= 0) return null;

  final currency =
      '${match.namedGroup('before') ?? ''}${match.namedGroup('after') ?? ''}'
          .toLowerCase();
  var rest = input.replaceRange(match.start, match.end, ' ');

  final QuickEntryKind kind;
  if (currency.contains(r'$') ||
      currency.contains('usd') ||
      currency.contains('dollar')) {
    kind = QuickEntryKind.dollar;
  } else if (_withdrawal.hasMatch(rest)) {
    kind = QuickEntryKind.withdrawal;
  } else if (_deposit.hasMatch(rest)) {
    kind = QuickEntryKind.deposit;
  } else if (_income.hasMatch(rest)) {
    kind = QuickEntryKind.income;
  } else {
    kind = QuickEntryKind.expense;
  }

  String? category;
  if (kind == QuickEntryKind.expense || kind == QuickEntryKind.dollar) {
    for (final name in categories) {
      final pattern = RegExp(
        '(?<![\\w])${RegExp.escape(name)}(?![\\w])',
        caseSensitive: false,
      );
      if (pattern.hasMatch(rest)) {
        category = name;
        rest = rest.replaceFirst(pattern, ' ');
        break;
      }
    }
  }

  String? source;
  if (kind == QuickEntryKind.income) {
    final lower = rest.toLowerCase();
    source = lower.contains('salary')
        ? 'salary'
        : lower.contains('freelance')
        ? 'freelance'
        : 'other';
  }

  // Trim command words from both ends only, so "tea for two" survives.
  final words = rest.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  bool isFiller(String word) =>
      _filler.contains(word.toLowerCase().replaceAll(RegExp(r'[.,!]'), ''));
  while (words.isNotEmpty && isFiller(words.first)) {
    words.removeAt(0);
  }
  while (words.isNotEmpty && isFiller(words.last)) {
    words.removeLast();
  }

  return QuickEntry(
    kind: kind,
    amount: amount,
    note: words.join(' ').replaceAll(RegExp(r'[.!]+$'), ''),
    category: category,
    incomeSource: source,
  );
}
