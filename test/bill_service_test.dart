import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/database/expense.dart';
import 'package:shaire/models/expense_category.dart';
import 'package:shaire/services/bill_service.dart';
import 'package:shaire/services/expense_write_service.dart';

void main() {
  test(
      'BillService cleanJsonString extracts valid JSON from markdown code blocks',
      () {
    const raw =
        '```json\n{"merchant_name": "Test Store", "total_amount": 10.0}\n```';
    expect(
      BillService.cleanJsonString(raw),
      '{"merchant_name": "Test Store", "total_amount": 10.0}',
    );
  });

  group('BillService.parseCategory', () {
    test('matches exact and case-insensitive labels', () {
      expect(BillService.parseCategory('Food & Drinks'), ExpenseCategory.food);
      expect(BillService.parseCategory('transportation'),
          ExpenseCategory.transportation);
      expect(BillService.parseCategory('  Utilities  '),
          ExpenseCategory.utilities);
      expect(BillService.parseCategory('Rent'), ExpenseCategory.rent);
      expect(BillService.parseCategory('Other'), ExpenseCategory.other);
    });

    test('maps common OCR aliases to ExpenseCategory', () {
      expect(BillService.parseCategory('Restaurant'), ExpenseCategory.food);
      expect(BillService.parseCategory('Groceries'), ExpenseCategory.food);
      expect(BillService.parseCategory('Fuel / Gas'),
          ExpenseCategory.transportation);
      expect(BillService.parseCategory('Movie Tickets'),
          ExpenseCategory.entertainment);
      expect(BillService.parseCategory('Retail Electronics'),
          ExpenseCategory.shopping);
      expect(BillService.parseCategory('Internet Bill'),
          ExpenseCategory.utilities);
      expect(BillService.parseCategory('Apartment Lease'),
          ExpenseCategory.rent);
    });

    test('returns null for missing or unrecognized values', () {
      expect(BillService.parseCategory(null), isNull);
      expect(BillService.parseCategory(''), isNull);
      expect(BillService.parseCategory('   '), isNull);
      expect(BillService.parseCategory('xyzzy'), isNull);
    });
  });

  group('Date timezone normalization & receipt dates', () {
    test('parseReceiptDate preserves time-of-day for date-only strings', () {
      final current = DateTime(2026, 12, 27, 16, 45, 12);
      final parsed = BillService.parseReceiptDate('2026-12-20', current);
      expect(parsed, isNotNull);
      expect(parsed!.year, 2026);
      expect(parsed.month, 12);
      expect(parsed.day, 20);
      expect(parsed.hour, 16);
      expect(parsed.minute, 45);
      expect(parsed.second, 12);
    });

    test('parseReceiptDate uses fallbackNow when currentDate is midnight', () {
      final midnight = DateTime(2026, 12, 27, 0, 0, 0);
      final fallback = DateTime(2026, 12, 27, 14, 20, 5);
      final parsed = BillService.parseReceiptDate(
        '2026-12-20',
        midnight,
        fallbackNow: fallback,
      );
      expect(parsed, isNotNull);
      expect(parsed!.hour, 14);
      expect(parsed.minute, 20);
      expect(parsed.second, 5);
    });

    test('parseReceiptDate respects explicit timestamp and converts to local',
        () {
      final utcInput = '2026-12-27T10:30:00Z';
      final parsed = BillService.parseReceiptDate(
        utcInput,
        DateTime(2026, 12, 27, 18, 0),
      );
      expect(parsed, isNotNull);
      expect(parsed!.isUtc, isFalse);
      expect(parsed.toUtc(), DateTime.utc(2026, 12, 27, 10, 30, 0));
    });

    test('ExpenseWriteService.normalizeDateIso always outputs UTC with Z', () {
      final local = DateTime(2026, 12, 27, 16, 26, 48);
      final normalized = ExpenseWriteService.normalizeDateIso(local);
      expect(normalized.endsWith('Z'), isTrue);
      expect(DateTime.parse(normalized).toLocal(), local);

      final fromStr =
          ExpenseWriteService.normalizeDateIso('2026-12-27T16:26:48.000');
      expect(fromStr.endsWith('Z'), isTrue);
      expect(DateTime.parse(fromStr).toLocal(), local);

      final alreadyUtc = '2026-12-27T10:56:48.000Z';
      expect(ExpenseWriteService.normalizeDateIso(alreadyUtc), alreadyUtc);
    });

    test('Expense.fromJson converts timestamps to local and toJson writes UTC',
        () {
      final exp = Expense.fromJson({
        'id': 42,
        'description': 'Coffee',
        'total_amount': 120.0,
        'date': '2026-12-27T10:30:00Z',
        'created_at': '2026-12-27T10:30:00Z',
        'updated_at': '2026-12-27T10:30:00Z',
      });
      expect(exp.date.isUtc, isFalse);
      expect(exp.createdAt.isUtc, isFalse);
      expect(exp.updatedAt.isUtc, isFalse);
      expect(exp.toJson()['date'].toString().endsWith('Z'), isTrue);
    });
  });
}
