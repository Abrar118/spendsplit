import 'package:flutter_test/flutter_test.dart';
import 'package:spendsplit/features/siri/quick_entry_parser.dart';

void main() {
  const categories = ['Food', 'Transport', 'Shopping', 'Other'];
  QuickEntry? parse(String text) =>
      parseQuickEntry(text, categories: categories);

  test('reads amount, category and note', () {
    final e = parse('spent 1,250 taka on shopping for shoes')!;
    expect(e.kind, QuickEntryKind.expense);
    expect(e.amount, 1250);
    expect(e.category, 'Shopping');
    expect(e.note, 'shoes');
  });

  test('reads income, savings and dollar entries', () {
    expect(parse('received 50,000 salary')!.incomeSource, 'salary');
    expect(parse('2k save')!.kind, QuickEntryKind.deposit);
    expect(parse('2k save')!.amount, 2000);
    expect(parse('withdraw 500')!.kind, QuickEntryKind.withdrawal);
    expect(parse(r'$12 netflix')!.kind, QuickEntryKind.dollar);
  });

  test('uses the number marked as money', () {
    expect(parse('2 coffees 360 tk')!.amount, 360);
  });

  test('refuses when the amount is unclear', () {
    expect(parse('coffee'), isNull);
    expect(parse('2 coffees 360'), isNull);
  });
}
