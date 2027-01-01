import 'package:flutter_test/flutter_test.dart';
import 'package:spendsplit/features/sms_import/message_pattern.dart';
import 'package:spendsplit/features/sms_import/pattern_marking.dart';

// Made-up bank wording throughout.
const card =
    'Dear Customer, BDT 1,250.00 debited from A/C 1234***789 at DEMO MART '
    'on 05-Jan-27 14:05. Available Balance BDT 20,000.50';
const transfer =
    'You have received Tk 500.00\nFrom a demo sender\nRef 99881\n'
    'Thank you for banking with us';

/// Marks each of [parts] where it first appears in [sample].
MessagePattern pattern(
  String sample,
  Map<String, FieldRole> parts, {
  bool? isCredit,
  int? accountId,
}) => MessagePattern(
  id: 'p',
  name: 'Demo bank',
  sample: sample,
  marks: [
    for (final MapEntry(:key, :value) in parts.entries)
      PatternMark(sample.indexOf(key), sample.indexOf(key) + key.length, value),
  ],
  isCredit: isCredit,
  accountId: accountId,
);

void main() {
  final received = DateTime(2027, 3, 4, 9, 30);
  final cardPattern = pattern(card, {
    '1,250.00': FieldRole.amount,
    'debited': FieldRole.direction,
    '1234***789': FieldRole.account,
    'DEMO MART': FieldRole.note,
    '05-Jan-27': FieldRole.date,
    '14:05': FieldRole.time,
    '20,000.50': FieldRole.balance,
  });

  test('reads its own sample', () {
    expect(cardPattern.problem, isNull);
    final p = cardPattern.parse(card, received)!;
    expect(
      (p.amount, p.isCredit, p.balance, p.account, p.label),
      (1250.0, false, 20000.5, '789', 'DEMO MART'),
    );
    expect(p.dateTime, DateTime(2027, 1, 5, 14, 5));
  });

  test('reads a new message in the same wording', () {
    final p = cardPattern.parse(
      'Dear Customer, BDT 80 credited from A/C 1234***789 at OTHER SHOP '
      'on 17-Feb-27 08:40. Available Balance BDT 20,080.50',
      received,
    )!;
    expect((p.amount, p.isCredit, p.label), (80.0, true, 'OTHER SHOP'));
    expect(p.dateTime, DateTime(2027, 2, 17, 8, 40));
  });

  test('ignores a message in other wording', () {
    expect(cardPattern.parse(transfer, received), isNull);
    expect(cardPattern.parse('Your code is 123456', received), isNull);
  });

  test('a fixed direction keeps the word, and later lines may change', () {
    final into = pattern(transfer, {
      '500.00': FieldRole.amount,
    }, isCredit: true);
    expect(into.problem, isNull);
    final p = into.parse(
      'You have received Tk 75\nsomething else entirely',
      received,
    )!;
    expect((p.amount, p.isCredit, p.label), (75.0, true, 'Demo bank'));
    expect(p.dateTime, received);
    expect(into.parse('You have spent Tk 75', received), isNull);
  });

  test('says what is wrong with a marking', () {
    expect(pattern(card, {}).problem, 'Mark the amount.');
    expect(
      pattern(card, {'BDT 1,250.00': FieldRole.amount}).problem,
      contains("can't be read as the amount"),
    );
    expect(
      pattern(card, {'1,250.00': FieldRole.amount}).problem,
      contains('in or out'),
    );
  });

  test('round-trips through JSON', () {
    final copy = MessagePattern.fromJson(cardPattern.toJson());
    expect(copy.parse(card, received)!.amount, 1250);
  });

  test('suggests the parts of a pasted message', () {
    final tokens = tokenize(card);
    final roles = suggestRoles(tokens);
    final found = {
      for (final MapEntry(:key, :value) in roles.entries)
        value: tokens[key].text,
    };
    expect(found[FieldRole.amount], '1,250.00');
    expect(found[FieldRole.direction], 'debited');
    expect(found[FieldRole.account], '1234***789');
    expect(found[FieldRole.date], '05-Jan-27');
    expect(found[FieldRole.time], '14:05');
    expect(found[FieldRole.balance], '20,000.50');
  });

  test('marks join neighbouring words with one role', () {
    final tokens = tokenize('on 5 Jan 2027 at');
    final marks = marksFromRoles(tokens, {
      1: FieldRole.date,
      2: FieldRole.date,
      3: FieldRole.date,
    });
    expect((marks.single.start, marks.single.end), (3, 13));
    expect(rolesFromMarks(tokens, marks).keys, [1, 2, 3]);
  });
}
