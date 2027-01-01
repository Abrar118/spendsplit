import 'sms_parser.dart';

/// What a marked part of a sample message holds. [note] is kept as the
/// entry's note; [skip] is text that changes from message to message.
enum FieldRole { amount, balance, account, date, time, direction, note, skip }

class PatternMark {
  const PatternMark(this.start, this.end, this.role);

  factory PatternMark.fromJson(Map<String, dynamic> json) => PatternMark(
    json['start'] as int,
    json['end'] as int,
    FieldRole.values.byName(json['role'] as String),
  );

  final int start;
  final int end;
  final FieldRole role;

  Map<String, dynamic> toJson() => {
    'start': start,
    'end': end,
    'role': role.name,
  };
}

/// A bank message format the user taught the app: one pasted [sample] and the
/// parts of it they marked. Everything unmarked must read the same in a new
/// message, except numbers and spacing.
class MessagePattern {
  MessagePattern({
    required this.id,
    required this.name,
    required this.sample,
    required this.marks,
    this.isCredit,
    this.accountId,
  });

  factory MessagePattern.fromJson(Map<String, dynamic> json) => MessagePattern(
    id: json['id'] as String,
    name: json['name'] as String,
    sample: json['sample'] as String,
    marks: [
      for (final mark in json['marks'] as List)
        PatternMark.fromJson(mark as Map<String, dynamic>),
    ],
    isCredit: json['isCredit'] as bool?,
    accountId: json['accountId'] as int?,
  );

  final String id;
  final String name;

  /// Already passed through [normalizeMessage]; marks index into it.
  final String sample;
  final List<PatternMark> marks;

  /// Null reads money in or out from the marked [FieldRole.direction] word.
  final bool? isCredit;

  /// The account these messages belong to. Null matches by account digits.
  final int? accountId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'sample': sample,
    'marks': [for (final mark in marks) mark.toJson()],
    'isCredit': isCredit,
    'accountId': accountId,
  };

  late final (RegExp, List<FieldRole>) _compiled = _compile();

  (RegExp, List<FieldRole>) _compile() {
    final sorted = [...marks]..sort((a, b) => a.start.compareTo(b.start));
    final roles = <FieldRole>[];
    final source = StringBuffer(r'^[^\S\n]*');
    var position = 0;
    for (final mark in sorted) {
      source.write(_literal(sample.substring(position, mark.start)));
      source.write('(${_groups[mark.role]})');
      roles.add(mark.role);
      position = mark.end;
    }
    // Only the rest of the last marked line has to match, so a changing advert
    // on a later line doesn't break the pattern.
    source.write(_literal(sample.substring(position).split('\n').first));
    final last = sorted.isEmpty ? null : sorted.last.role;
    if (last == FieldRole.note || last == FieldRole.skip) {
      source.write(r'[^\S\n]*$');
    }
    return (
      RegExp(source.toString(), caseSensitive: false, multiLine: true),
      roles,
    );
  }

  /// Why this pattern can't be saved, or null when it reads its own sample.
  String? get problem {
    if (!marks.any((m) => m.role == FieldRole.amount)) {
      return 'Mark the amount.';
    }
    for (final mark in marks) {
      final text = sample.substring(mark.start, mark.end);
      if (!RegExp('^(?:${_groups[mark.role]})\$').hasMatch(text)) {
        return '"$text" can\'t be read as the ${_roleNames[mark.role]}. '
            'Mark just that part.';
      }
      if (isCredit == null &&
          mark.role == FieldRole.direction &&
          creditFromWord(text) == null) {
        return '"$text" doesn\'t say money in or out. Choose one below.';
      }
    }
    if (isCredit == null && !marks.any((m) => m.role == FieldRole.direction)) {
      return 'Mark the in or out word, or choose money in or out.';
    }
    if (parse(sample, DateTime.now()) == null) {
      return "This marking doesn't read the sample. Check the marked parts.";
    }
    return null;
  }

  /// Null when [body] isn't in this format.
  ParsedSms? parse(String body, DateTime receivedAt) {
    final (pattern, roles) = _compiled;
    final match = pattern.firstMatch(normalizeMessage(body));
    if (match == null) return null;

    final found = <FieldRole, String>{};
    for (var i = 0; i < roles.length; i++) {
      found[roles[i]] = match.group(i + 1)!.trim();
    }

    final amount = _money(found[FieldRole.amount])?.abs();
    if (amount == null || amount == 0) return null;
    final direction = found[FieldRole.direction];
    final credit =
        isCredit ?? (direction == null ? null : creditFromWord(direction));
    if (credit == null) return null;

    var day = receivedAt;
    final dateText = found[FieldRole.date];
    if (dateText != null) {
      final date = _date(dateText);
      if (date == null) return null;
      day = DateTime(
        date.year,
        date.month,
        date.day,
        receivedAt.hour,
        receivedAt.minute,
      );
    }
    final timeText = found[FieldRole.time];
    if (timeText != null) {
      final time = _time(timeText);
      if (time == null) return null;
      day = DateTime(day.year, day.month, day.day, time.$1, time.$2);
    }

    final note = found[FieldRole.note];
    return ParsedSms(
      label: note == null || note.isEmpty ? name : note,
      amount: amount,
      isCredit: credit,
      dateTime: day,
      balance: _money(found[FieldRole.balance]),
      account: accountDigits(found[FieldRole.account]),
      accountId: accountId,
      builtIn: false,
      merchant: note == null || note.isEmpty ? null : note,
    );
  }
}

/// The user's patterns in order, then the built-in Trust Bank one.
ParsedSms? parseBankMessage(
  String body, {
  required List<MessagePattern> patterns,
  required DateTime receivedAt,
}) {
  for (final pattern in patterns) {
    final parsed = pattern.parse(body, receivedAt);
    if (parsed != null) return parsed;
  }
  return parseTrustBankSms(body);
}

/// One newline style and no outer blank space, so a sample and a new message
/// line up.
String normalizeMessage(String text) =>
    text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();

/// Trailing digits of a printed account number: `031***492` gives `492`.
String? accountDigits(String? printed) =>
    printed == null ? null : RegExp(r'\d+$').firstMatch(printed)?.group(0);

const _creditWords = {
  'credit',
  'credited',
  'cr',
  'deposit',
  'deposited',
  'received',
  'refund',
  'refunded',
};
const _debitWords = {
  'debit',
  'debited',
  'dr',
  'withdraw',
  'withdrawn',
  'withdrawal',
  'purchase',
  'paid',
  'payment',
  'spent',
  'sent',
  'deducted',
  'charged',
};

/// True for money in, false for money out, null for any other word.
bool? creditFromWord(String word) {
  final key = word.trim().toLowerCase();
  if (_creditWords.contains(key)) return true;
  if (_debitWords.contains(key)) return false;
  return null;
}

const _groups = {
  FieldRole.amount: r'[+-]?\d[\d,]*(?:\.\d+)?',
  FieldRole.balance: r'[+-]?\d[\d,]*(?:\.\d+)?',
  FieldRole.account: r'[0-9Xx*#-]*\d',
  FieldRole.date:
      r'\d{1,4}[-/.](?:\d{1,2}|[A-Za-z]{3,9})[-/.]\d{2,4}'
      r'|\d{1,2}[ -][A-Za-z]{3,9}[ ,-]+\d{2,4}'
      r'|[A-Za-z]{3,9} \d{1,2},? \d{4}',
  FieldRole.time: r'\d{1,2}:\d{2}(?::\d{2})?(?:\s*[AaPp]\.?[Mm]\.?)?',
  FieldRole.direction: r'[A-Za-z]+',
  FieldRole.note: r'.+?',
  FieldRole.skip: r'[\s\S]+?',
};

const _roleNames = {
  FieldRole.amount: 'amount',
  FieldRole.balance: 'balance',
  FieldRole.account: 'account number',
  FieldRole.date: 'date',
  FieldRole.time: 'time',
  FieldRole.direction: 'in or out word',
  FieldRole.note: 'details',
  FieldRole.skip: 'changing text',
};

String _literal(String text) =>
    RegExp(r'\s+|\d+(?:[.,]\d+)*|[^\s\d]+').allMatches(text).map((m) {
      final part = m.group(0)!;
      if (part.trim().isEmpty) return r'\s*';
      if (RegExp(r'^\d').hasMatch(part)) return r'\d+(?:[.,]\d+)*';
      return RegExp.escape(part);
    }).join();

double? _money(String? raw) =>
    raw == null ? null : double.tryParse(raw.replaceAll(',', ''));

const _months = [
  'jan', 'feb', 'mar', 'apr', 'may', 'jun', //
  'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
];

/// Day first (as Bangladeshi banks write it), or year first when the first
/// part has four digits.
DateTime? _date(String text) {
  final parts = text
      .split(RegExp(r'[-/., ]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length != 3) return null;

  int? month(String part) {
    final number = int.tryParse(part);
    if (number != null) return number;
    if (part.length < 3) return null;
    final index = _months.indexOf(part.substring(0, 3).toLowerCase());
    return index < 0 ? null : index + 1;
  }

  final int? day;
  final int? monthNumber;
  var year = int.tryParse(parts[2]);
  if (int.tryParse(parts[0]) == null) {
    monthNumber = month(parts[0]);
    day = int.tryParse(parts[1]);
  } else if (parts[0].length == 4) {
    year = int.tryParse(parts[0]);
    monthNumber = month(parts[1]);
    day = int.tryParse(parts[2]);
  } else {
    day = int.tryParse(parts[0]);
    monthNumber = month(parts[1]);
  }
  if (day == null || monthNumber == null || year == null) return null;
  if (year < 100) year += 2000;
  final result = DateTime(year, monthNumber, day);
  // DateTime rolls 31/02 over into March; reject instead.
  return result.month == monthNumber && result.day == day ? result : null;
}

(int, int)? _time(String text) {
  final match = RegExp(
    r'^(\d{1,2}):(\d{2})(?::\d{2})?\s*(?:([AaPp])\.?[Mm]\.?)?$',
  ).firstMatch(text);
  if (match == null) return null;
  var hour = int.parse(match.group(1)!);
  final minute = int.parse(match.group(2)!);
  final half = match.group(3)?.toLowerCase();
  if (minute > 59) return null;
  if (half != null) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (half == 'p' ? 12 : 0);
  } else if (hour > 23) {
    return null;
  }
  return (hour, minute);
}
