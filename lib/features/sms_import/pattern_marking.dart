import 'message_pattern.dart';

/// A tappable piece of a sample message.
class MessageToken {
  const MessageToken(this.start, this.end, this.text);

  final int start;
  final int end;
  final String text;
}

final _token = RegExp(
  r'\d{1,4}[-/.](?:\d{1,2}|[A-Za-z]{3,9})[-/.]\d{2,4}'
  r'|\d{1,2}:\d{2}(?::\d{2})?(?:\s*[AaPp]\.?[Mm]\.?(?![A-Za-z]))?'
  r'|\d*[Xx*#]{2,}[\d-]*'
  r'|\d[\d,]*(?:\.\d+)?'
  r'|[A-Za-z]+'
  r'|[^\s]',
);

List<MessageToken> tokenize(String sample) => [
  for (final m in _token.allMatches(sample))
    MessageToken(m.start, m.end, m.group(0)!),
];

/// Turns per-token choices into marks, joining neighbours with the same role
/// so "12 Dec 2026" is one date.
List<PatternMark> marksFromRoles(
  List<MessageToken> tokens,
  Map<int, FieldRole> roles,
) {
  final marks = <PatternMark>[];
  int? previous;
  for (final index in roles.keys.toList()..sort()) {
    final token = tokens[index];
    final role = roles[index]!;
    if (previous == index - 1 && marks.last.role == role) {
      marks.last = PatternMark(marks.last.start, token.end, role);
    } else {
      marks.add(PatternMark(token.start, token.end, role));
    }
    previous = index;
  }
  return marks;
}

Map<int, FieldRole> rolesFromMarks(
  List<MessageToken> tokens,
  List<PatternMark> marks,
) => {
  for (var i = 0; i < tokens.length; i++)
    for (final mark in marks)
      if (tokens[i].start >= mark.start && tokens[i].end <= mark.end)
        i: mark.role,
};

/// A first guess at the parts of a pasted message; the user corrects it.
Map<int, FieldRole> suggestRoles(List<MessageToken> tokens) {
  final roles = <int, FieldRole>{};
  bool has(FieldRole role) => roles.containsValue(role);
  bool isNumber(String text) => RegExp(r'^\d[\d,]*(\.\d+)?$').hasMatch(text);
  bool after(int i, RegExp label) => [
    for (var back = 1; back <= 4 && i - back >= 0; back++)
      tokens[i - back].text,
  ].any(label.hasMatch);

  for (var i = 0; i < tokens.length; i++) {
    final text = tokens[i].text;
    if (RegExp(r'^\d{1,4}[-/.]').hasMatch(text) && !has(FieldRole.date)) {
      roles[i] = FieldRole.date;
    } else if (RegExp(r'^\d{1,2}:').hasMatch(text) && !has(FieldRole.time)) {
      roles[i] = FieldRole.time;
    } else if (RegExp(r'[Xx*#]{2,}').hasMatch(text) &&
        !has(FieldRole.account)) {
      roles[i] = FieldRole.account;
    } else if (creditFromWord(text) != null && !has(FieldRole.direction)) {
      roles[i] = FieldRole.direction;
    } else if (isNumber(text)) {
      if (!has(FieldRole.balance) &&
          after(i, RegExp(r'^bal(ance)?$', caseSensitive: false))) {
        roles[i] = FieldRole.balance;
      } else if (!has(FieldRole.account) &&
          after(i, RegExp(r'^(ac|acc|acct|account)$', caseSensitive: false))) {
        roles[i] = FieldRole.account;
      } else if (!has(FieldRole.amount) &&
          after(
            i,
            RegExp(r'^(tk|bdt|taka|amount|amt|৳)$', caseSensitive: false),
          )) {
        roles[i] = FieldRole.amount;
      }
    }
  }
  return roles;
}
