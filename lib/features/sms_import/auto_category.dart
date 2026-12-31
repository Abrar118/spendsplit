import 'package:drift/drift.dart';

import '../../core/constants/categories.dart';
import '../../data/database/app_database.dart';

/// Words that make the category plain before the user has ever chosen one.
const _words = {
  DefaultCategories.food: ['restaurant', 'cafe', 'coffee', 'pizza', 'burger'],
  DefaultCategories.transport: ['uber', 'pathao', 'fuel', 'filling station'],
  DefaultCategories.utilities: ['desco', 'dpdc', 'wasa', 'titas', 'broadband'],
  DefaultCategories.health: ['pharma', 'hospital', 'diagnostic', 'clinic'],
  DefaultCategories.shopping: ['daraz', 'fashion', 'clothing'],
};

/// A shop's name without branch numbers, references and punctuation.
String merchantKey(String merchant) =>
    merchant.toLowerCase().replaceAll(RegExp(r'[^a-z]+'), ' ').trim();

/// The category for a new imported expense at [merchant]: the one the user
/// last gave it, else a guess from its name, else null.
Future<int?> categoryFor(AppDatabase db, String? merchant) async {
  final key = merchant == null ? '' : merchantKey(merchant);
  if (key.isEmpty) return null;

  final categories = {
    for (final c in await (db.select(
      db.categoriesTable,
    )..where((c) => c.isDollarCategory.equals(false))).get())
      c.id: c,
  };
  final reviewed =
      await (db.select(db.transactionsTable)
            ..where(
              (t) =>
                  t.type.equals('expense') &
                  t.merchant.isNotNull() &
                  t.categoryId.isNotNull() &
                  t.needsReview.equals(false),
            )
            ..orderBy([(t) => OrderingTerm.desc(t.date)]))
          .get();
  for (final entry in reviewed) {
    if (merchantKey(entry.merchant!) == key &&
        categories.containsKey(entry.categoryId)) {
      return entry.categoryId;
    }
  }

  for (final MapEntry(key: name, value: words) in _words.entries) {
    if (words.any((word) => RegExp('\\b$word').hasMatch(key))) {
      return categories.values.where((c) => c.name == name).firstOrNull?.id;
    }
  }
  return null;
}
