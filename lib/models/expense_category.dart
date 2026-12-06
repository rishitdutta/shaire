/// The expense categories. The database stores [id]; the UI shows [label].
///
/// This is the one place that maps between the two, so adding a category
/// means adding one entry here.
enum ExpenseCategory {
  food(1, 'Food & Drinks'),
  transportation(2, 'Transportation'),
  entertainment(3, 'Entertainment'),
  shopping(4, 'Shopping'),
  utilities(5, 'Utilities'),
  rent(6, 'Rent'),
  other(7, 'Other');

  const ExpenseCategory(this.id, this.label);

  final int id;
  final String label;

  /// Labels in display order, for dropdowns.
  static List<String> get labels =>
      ExpenseCategory.values.map((c) => c.label).toList(growable: false);

  /// Unknown or missing ids fall back to [other].
  static ExpenseCategory fromId(int? id) => ExpenseCategory.values
      .firstWhere((c) => c.id == id, orElse: () => ExpenseCategory.other);

  /// Unknown labels fall back to [other]; null stays null.
  static ExpenseCategory? fromLabel(String? label) {
    if (label == null) return null;
    return ExpenseCategory.values
        .firstWhere((c) => c.label == label, orElse: () => ExpenseCategory.other);
  }
}
