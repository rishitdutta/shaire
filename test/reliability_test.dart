import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/database/expense.dart';
import 'package:shaire/services/expense_write_service.dart';
import 'package:shaire/services/supabase_batch.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class SocketException implements Exception {
  @override
  String toString() => 'SocketException: OS Error';
}

void main() {
  group('Settlement detection', () {
    test('kind decides when present', () {
      expect(Expense.isSettlementRecord({'kind': 'settlement'}), isTrue);
      // A user typing the old prefix no longer creates a settlement.
      expect(
          Expense.isSettlementRecord(
              {'kind': 'expense', 'description': 'Settlement — dinner'}),
          isFalse);
    });

    test('rows without kind fall back to the old markers', () {
      expect(Expense.isSettlementRecord({'description': 'Settlement — x'}),
          isTrue);
      expect(Expense.isSettlementRecord({'split_type': 'settlement'}), isTrue);
      expect(Expense.isSettlementRecord({'description': 'Dinner'}), isFalse);
    });

    test('Expense model reads kind', () {
      final e = Expense.fromJson({
        'id': 1,
        'description': 'Settlement — typed by hand',
        'total_amount': 10,
        'kind': 'expense',
      });
      expect(e.isSettlement, isFalse);
    });
  });

  group('SupabaseBatch.inChunks', () {
    test('splits, de-duplicates and concatenates', () async {
      final calls = <List<int>>[];
      final ids = [for (var i = 0; i < 320; i++) i, 5, 6];
      final rows = await SupabaseBatch.inChunks(ids, (chunk) async {
        calls.add(chunk);
        return [
          for (final id in chunk) {'id': id}
        ];
      });
      expect(calls.map((c) => c.length), [150, 150, 20]);
      expect(rows, hasLength(320));
    });

    test('no ids means no requests', () async {
      var called = false;
      expect(
          await SupabaseBatch.inChunks(<int>[], (_) async {
            called = true;
            return [];
          }),
          isEmpty);
      expect(called, isFalse);
    });
  });

  group('ExpenseWriteService.isNetworkError', () {
    test('server answers are never retried as network failures', () {
      expect(
          ExpenseWriteService.isNetworkError(
              const PostgrestException(message: 'connection limit reached')),
          isFalse);
      expect(
          ExpenseWriteService.isNetworkError(
              const AuthException('Invalid network credentials')),
          isFalse);
    });

    test('connectivity problems are', () {
      expect(ExpenseWriteService.isNetworkError(SocketException()), isTrue);
      expect(ExpenseWriteService.isNetworkError(TimeoutException('slow')),
          isTrue);
      expect(
          ExpenseWriteService.isNetworkError(
              Exception('Failed host lookup: example.supabase.co')),
          isTrue);
    });

    test('other errors are not', () {
      expect(ExpenseWriteService.isNetworkError(StateError('bad state')),
          isFalse);
    });
  });
}
