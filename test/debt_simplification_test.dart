import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/database/expense.dart';
import 'package:shaire/services/debt_simplification_service.dart';

void main() {
  group('DebtSimplificationService', () {
    test('simplifies circular/chain debts into minimum cash flow', () {
      // A pays 300 split equally among A, B, C -> B owes A 100, C owes A 100
      // B pays 300 split equally among B, C -> C owes B 100
      // Net: C owes 200, A is owed 200, B is 0 -> 1 simplified payment (C -> A 200)
      final expenses = [
        {'id': 1, 'total_amount': 300.0},
        {'id': 2, 'total_amount': 200.0},
      ];
      final participants = {
        1: [
          {'user_id': 'A', 'paid_amount': 300.0, 'share_amount': 100.0},
          {'user_id': 'B', 'paid_amount': 0.0, 'share_amount': 100.0},
          {'user_id': 'C', 'paid_amount': 0.0, 'share_amount': 100.0},
        ],
        2: [
          {'user_id': 'B', 'paid_amount': 200.0, 'share_amount': 100.0},
          {'user_id': 'C', 'paid_amount': 0.0, 'share_amount': 100.0},
        ],
      };

      final result = DebtSimplificationService.compute(
        expenses: expenses,
        expenseParticipants: participants,
      );

      expect(result.pairwiseDebts.length, 3);
      expect(result.simplifiedDebts.length, 1);
      expect(
        result.simplifiedDebts.first,
        const DebtEdge(fromUserId: 'C', toUserId: 'A', amount: 200.0),
      );
      expect(result.transactionsSaved, 2);
    });

    test('applies recorded group payments to reduce debts', () {
      final expenses = [
        {'id': 1, 'total_amount': 200.0},
      ];
      final participants = {
        1: [
          {'user_id': 'A', 'paid_amount': 200.0, 'share_amount': 100.0},
          {'user_id': 'B', 'paid_amount': 0.0, 'share_amount': 100.0},
        ],
      };
      final payments = [
        {'from_user_id': 'B', 'to_user_id': 'A', 'amount': 100.0},
      ];

      final result = DebtSimplificationService.compute(
        expenses: expenses,
        expenseParticipants: participants,
        groupPayments: payments,
      );

      expect(result.pairwiseDebts, isEmpty);
      expect(result.simplifiedDebts, isEmpty);
    });

    test('simplifyForMembers isolates and simplifies debts between selected members', () {
      final pairwise = [
        const DebtEdge(fromUserId: 'A', toUserId: 'B', amount: 100.0),
        const DebtEdge(fromUserId: 'B', toUserId: 'C', amount: 100.0),
        const DebtEdge(fromUserId: 'C', toUserId: 'D', amount: 50.0),
      ];

      final subset = DebtSimplificationService.simplifyForMembers(
        pairwiseDebts: pairwise,
        memberIds: {'A', 'B', 'C'},
      );

      expect(subset.pairwiseDebts.length, 2);
      expect(subset.simplifiedDebts.length, 1);
      expect(
        subset.simplifiedDebts.first,
        const DebtEdge(fromUserId: 'A', toUserId: 'C', amount: 100.0),
      );
      expect(subset.netBalances.containsKey('D'), isFalse);
    });

    test('Expense.isSettlement detects both exact-split settlements and legacy split_type', () {
      expect(
        Expense.isSettlementRecord({
          'split_type': 'exact',
          'description': 'Settlement — You paid Alex',
        }),
        isTrue,
      );
      expect(
        Expense.isSettlementRecord({
          'split_type': 'settlement',
          'description': 'Old settlement',
        }),
        isTrue,
      );
      expect(
        Expense.isSettlementRecord({
          'split_type': 'equal',
          'description': 'Dinner',
        }),
        isFalse,
      );
    });
  });
}
