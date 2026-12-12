import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/database/expense.dart';
import 'package:shaire/models/ledger_rows.dart';
import 'package:shaire/services/balance_service.dart';
import 'package:shaire/services/data_cache.dart';
import 'package:shaire/services/feedback_service.dart';
import 'package:shaire/services/offline_queue_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('Expense.updatedBy serialization', () {
    test('round-trips updated_by when present and omits when null', () {
      final withEditor = Expense.fromJson({
        'id': 42,
        'description': 'Goa dinner',
        'total_amount': 1200,
        'currency': 'INR',
        'date': '2026-12-12T10:00:00.000Z',
        'created_by': 'user-a',
        'updated_by': 'user-b',
        'split_type': 'equal',
        'created_at': '2026-12-12T10:00:00.000Z',
        'updated_at': '2026-12-12T11:00:00.000Z',
      });
      expect(withEditor.updatedBy, 'user-b');
      expect(withEditor.toJson()['updated_by'], 'user-b');

      final withoutEditor = Expense.fromJson({
        'id': 43,
        'description': 'Coffee',
        'total_amount': 200,
        'currency': 'INR',
        'date': '2026-12-12T10:00:00.000Z',
        'created_by': 'user-a',
        'split_type': 'equal',
      });
      expect(withoutEditor.updatedBy, isNull);
      expect(withoutEditor.toJson().containsKey('updated_by'), isFalse);
    });
  });

  group('FeedbackService payload & offline replay', () {
    test('normalizes categories and rejects blank messages', () {
      expect(FeedbackService.normalizeCategory('BUG'), 'bug');
      expect(FeedbackService.normalizeCategory(' Feature '), 'feature');
      expect(FeedbackService.normalizeCategory('unknown'), 'other');

      expect(
        () => FeedbackService.buildPayload(category: 'bug', message: '   '),
        throwsArgumentError,
      );
    });

    test('bounds long messages and tail-truncates oversized logs', () {
      final longMsg = 'x' * 4500;
      final longLogs =
          List.generate(1200, (i) => 'line-$i: log entry text here').join('\n');
      final payload = FeedbackService.buildPayload(
        category: 'bug',
        message: '  $longMsg  ',
        includeLogs: true,
        logsOverride: longLogs,
        clientId: 'cid-fixed-1',
      );

      expect((payload['message'] as String).length,
          FeedbackService.maxMessageLength);
      final logs = payload['logs'] as String;
      expect(logs, contains('truncated earlier logs'));
      expect(logs, endsWith('line-1199: log entry text here'));
      expect(payload['client_id'], 'cid-fixed-1');
    });

    test('omits logs cleanly when includeLogs is false', () {
      final payload = FeedbackService.buildPayload(
        category: 'feature',
        message: 'Add dark mode toggle',
        includeLogs: false,
        logsOverride: 'should not appear',
        clientId: 'cid-2',
      );
      expect(payload['logs'], isNull);
      expect(payload['category'], 'feature');
    });

    test('OfflineQueueService.replay retries submit_feedback with same client_id',
        () async {
      final seenClientIds = <String?>[];
      final queued = [
        {
          'id': 'q-fb-1',
          'type': 'submit_feedback',
          'user_id': 'user-1',
          'payload': FeedbackService.buildPayload(
            category: 'bug',
            message: 'Crash on save',
            includeLogs: false,
            clientId: 'fb-client-uuid',
          ),
        },
      ];

      final first = await OfflineQueueService.replay(
        items: queued,
        userId: 'user-1',
        execute: (type, payload) async {
          expect(type, 'submit_feedback');
          seenClientIds.add(payload['client_id']?.toString());
          throw TimeoutException('offline');
        },
      );
      expect(first.hitNetworkFailure, isTrue);
      expect(first.remaining, hasLength(1));

      final second = await OfflineQueueService.replay(
        items: first.remaining,
        userId: 'user-1',
        execute: (type, payload) async {
          expect(type, 'submit_feedback');
          seenClientIds.add(payload['client_id']?.toString());
        },
      );
      expect(second.synced, 1);
      expect(second.remaining, isEmpty);
      expect(seenClientIds, ['fb-client-uuid', 'fb-client-uuid']);
    });

    test('OfflineQueueService.replay quarantines permanently rejected feedback',
        () async {
      final queued = [
        {
          'id': 'q-fb-bad',
          'type': 'submit_feedback',
          'user_id': 'user-1',
          'payload': {'category': 'bug', 'message': 'ok'},
        },
      ];
      final res = await OfflineQueueService.replay(
        items: queued,
        userId: 'user-1',
        execute: (_, __) async =>
            throw const PostgrestException(message: 'check violation'),
      );
      expect(res.synced, 0);
      expect(res.remaining, isEmpty);
      expect(res.rejected, hasLength(1));
    });
  });

  group('BalanceService invalidation & shadow custom friend parity', () {
    test('invalidate clears DataCache entry immediately', () async {
      var fetches = 0;
      await DataCache.instance.fetch(
        BalanceService.cacheKey,
        ttl: const Duration(minutes: 5),
        fetch: () async => fetches++,
      );
      await DataCache.instance.fetch(
        BalanceService.cacheKey,
        ttl: const Duration(minutes: 5),
        fetch: () async => fetches++,
      );
      expect(fetches, 1);

      BalanceService.instance.invalidate();
      await DataCache.instance.fetch(
        BalanceService.cacheKey,
        ttl: const Duration(minutes: 5),
        fetch: () async => fetches++,
      );
      expect(fetches, 2);
    });

    test('shadow profile custom friend user_id balances match custom_friend_id',
        () {
      const me = 'user-me';
      const cfShadowId = 'cf-uuid-123';
      final expense = [ExpenseAmount(id: 10, totalAmount: 300, currency: 'INR')];
      final myRows = [
        ParticipantRow(
          expenseId: 10,
          userId: me,
          customFriendId: null,
          shareAmount: 150,
          paidAmount: 300,
        ),
      ];

      final shadowNets = BalanceService.computeNets(
        currentUserId: me,
        myRows: myRows,
        allParticipants: [
          ...myRows,
          ParticipantRow(
            expenseId: 10,
            userId: cfShadowId,
            customFriendId: null,
            shareAmount: 150,
            paidAmount: 0,
          ),
        ],
        expenses: expense,
        payments: const [],
        fallbackCurrency: 'INR',
      );

      final directCfNets = BalanceService.computeNets(
        currentUserId: me,
        myRows: myRows,
        allParticipants: [
          ...myRows,
          ParticipantRow(
            expenseId: 10,
            userId: null,
            customFriendId: cfShadowId,
            shareAmount: 150,
            paidAmount: 0,
          ),
        ],
        expenses: expense,
        payments: const [],
        fallbackCurrency: 'INR',
      );

      expect(shadowNets[cfShadowId], {'INR': 150.0});
      expect(directCfNets[cfShadowId], {'INR': 150.0});
    });
  });

  group('Phase A SQL migration contracts', () {
    test('20261212_collab_edit_and_feedback.sql defines required objects & RLS',
        () {
      final sql = File(
        'database/migrations/20261212_collab_edit_and_feedback.sql',
      ).readAsStringSync();

      for (final expected in [
        'ADD COLUMN IF NOT EXISTS updated_by uuid',
        'ADD COLUMN IF NOT EXISTS shared_source_id uuid',
        'CREATE OR REPLACE FUNCTION public.can_user_edit_expense',
        'CREATE POLICY expenses_update_involved',
        'CREATE OR REPLACE FUNCTION public.save_expense_with_participants',
        'CREATE OR REPLACE FUNCTION public.move_expense_to_event',
        'CREATE OR REPLACE FUNCTION public.get_counterparty_balances',
        'CREATE OR REPLACE FUNCTION public.get_expense_participants_with_names',
        'CREATE OR REPLACE FUNCTION public.get_group_members_with_names',
        'CREATE OR REPLACE FUNCTION public.get_event_details',
        'CREATE OR REPLACE FUNCTION public.adopt_group_custom_friend',
        'CREATE TABLE IF NOT EXISTS public.app_feedback',
        'CREATE POLICY app_feedback_insert_own',
        'CREATE OR REPLACE FUNCTION public.submit_app_feedback',
      ]) {
        expect(sql, contains(expected));
      }
    });
  });
}
