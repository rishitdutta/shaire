import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/models/expense_category.dart';
import 'package:shaire/services/num_parse.dart';
import 'package:shaire/services/offline_queue_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> item(String id, String type,
        {String? userId = 'me', Map<String, dynamic>? payload}) =>
    {
      'id': id,
      'type': type,
      'user_id': userId,
      'payload': payload ?? {'n': id},
    };

void main() {
  final fixedNow = DateTime.utc(2026, 1, 1);

  group('OfflineQueueService.replay', () {
    test('runs everything in order and reports the count', () async {
      final seen = <String>[];
      final r = await OfflineQueueService.replay(
        items: [item('1', 'a'), item('2', 'b'), item('3', 'c')],
        userId: 'me',
        execute: (type, payload) async => seen.add(payload['n'] as String),
      );
      expect(seen, ['1', '2', '3']);
      expect(r.synced, 3);
      expect(r.remaining, isEmpty);
      expect(r.rejected, isEmpty);
      expect(r.hitNetworkFailure, isFalse);
    });

    test('a network failure keeps that item and all later ones, in order',
        () async {
      final calls = <String>[];
      final r = await OfflineQueueService.replay(
        items: [item('1', 'a'), item('2', 'b'), item('3', 'c')],
        userId: 'me',
        execute: (type, payload) async {
          calls.add(payload['n'] as String);
          if (payload['n'] == '2') throw TimeoutException('offline');
        },
      );
      expect(calls, ['1', '2'], reason: 'must not try item 3 after a failure');
      expect(r.synced, 1);
      expect(r.remaining.map((i) => i['id']), ['2', '3']);
      expect(r.hitNetworkFailure, isTrue);
    });

    test('a server rejection moves only that item aside and carries on',
        () async {
      final r = await OfflineQueueService.replay(
        items: [item('1', 'a'), item('2', 'b'), item('3', 'c')],
        userId: 'me',
        now: () => fixedNow,
        execute: (type, payload) async {
          if (payload['n'] == '2') {
            throw const PostgrestException(message: 'shares must add up');
          }
        },
      );
      expect(r.synced, 2);
      expect(r.remaining, isEmpty);
      expect(r.rejected, hasLength(1));
      expect(r.rejected.single['id'], '2');
      expect(r.rejected.single['error'], 'shares must add up');
      expect(r.rejected.single['failed_at'], fixedNow.toIso8601String());
      expect(r.hitNetworkFailure, isFalse);
    });

    test("another account's items are left alone; unowned ones are ours",
        () async {
      final seen = <String>[];
      final r = await OfflineQueueService.replay(
        items: [
          item('1', 'a', userId: 'someone-else'),
          item('2', 'b', userId: null),
          item('3', 'c'),
        ],
        userId: 'me',
        execute: (type, payload) async => seen.add(payload['n'] as String),
      );
      expect(seen, ['2', '3']);
      expect(r.remaining.map((i) => i['id']), ['1']);
    });

    test('replaying a retried create twice hands the server the same client id',
        () async {
      final clientIds = <String?>[];
      final queued = [
        item('1', 'create_expense', payload: {'client_id': 'abc-123'})
      ];
      // First attempt: the request reached the server but the reply was lost.
      final first = await OfflineQueueService.replay(
        items: queued,
        userId: 'me',
        execute: (type, payload) async {
          clientIds.add(payload['client_id'] as String?);
          throw TimeoutException('reply lost');
        },
      );
      expect(first.remaining, hasLength(1));
      // Second attempt from what was kept.
      await OfflineQueueService.replay(
        items: first.remaining,
        userId: 'me',
        execute: (type, payload) async =>
            clientIds.add(payload['client_id'] as String?),
      );
      expect(clientIds, ['abc-123', 'abc-123']);
    });
  });

  group('ExpenseCategory', () {
    test('ids and labels round-trip', () {
      for (final c in ExpenseCategory.values) {
        expect(ExpenseCategory.fromId(c.id), c);
        expect(ExpenseCategory.fromLabel(c.label), c);
      }
    });

    test('keeps the ids already stored in the database', () {
      expect(ExpenseCategory.food.id, 1);
      expect(ExpenseCategory.other.id, 7);
      expect(ExpenseCategory.labels.length, 7);
    });

    test('unknown values fall back to Other; null label stays null', () {
      expect(ExpenseCategory.fromId(null), ExpenseCategory.other);
      expect(ExpenseCategory.fromId(99), ExpenseCategory.other);
      expect(ExpenseCategory.fromLabel('Nope'), ExpenseCategory.other);
      expect(ExpenseCategory.fromLabel(null), isNull);
    });
  });

  group('asDouble', () {
    test('reads loosely typed JSON numbers', () {
      expect(asDouble(null), 0.0);
      expect(asDouble(3), 3.0);
      expect(asDouble(2.5), 2.5);
      expect(asDouble('12.34'), 12.34);
      expect(asDouble('abc'), 0.0);
    });
  });
}
