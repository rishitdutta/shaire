import 'package:flutter_test/flutter_test.dart';
import 'package:shaire/models/ledger_rows.dart';
import 'package:shaire/services/balance_service.dart';
import 'package:shaire/services/debt_simplification_service.dart';

List<ParticipantRow> parts(List<Map<String, dynamic>> rows) =>
    [for (final r in rows) ParticipantRow.fromJson(r)];
List<ExpenseAmount> exps(List<Map<String, dynamic>> rows) =>
    [for (final r in rows) ExpenseAmount.fromJson(r)];
List<PaymentRow> pays(List<Map<String, dynamic>> rows) =>
    [for (final r in rows) PaymentRow.fromJson(r)];

void main() {
  const me = 'me';

  group('BalanceService.computeNets', () {
    test('keeps currencies apart and applies payments in their currency', () {
      final nets = BalanceService.computeNets(
        currentUserId: me,
        myRows: parts([
          {'expense_id': 1, 'share_amount': 50, 'paid_amount': 100},
          {'expense_id': 2, 'share_amount': 30, 'paid_amount': 0},
        ]),
        allParticipants: parts([
          {'expense_id': 1, 'user_id': me, 'share_amount': 50, 'paid_amount': 100},
          {'expense_id': 1, 'user_id': 'a', 'share_amount': 50, 'paid_amount': 0},
          {'expense_id': 2, 'user_id': me, 'share_amount': 30, 'paid_amount': 0},
          {'expense_id': 2, 'user_id': 'a', 'share_amount': 30, 'paid_amount': 60},
        ]),
        expenses: exps([
          {'id': 1, 'total_amount': 100, 'currency': 'INR'},
          {'id': 2, 'total_amount': 60, 'currency': 'USD'},
        ]),
        payments: pays([
          {'from_user_id': 'a', 'to_user_id': me, 'amount': 20, 'currency': 'INR'},
        ]),
        fallbackCurrency: 'INR',
      );
      expect(nets['a'], {'INR': 30.0, 'USD': -30.0});
    });

    test('home totals equal the sum of per-person balances', () {
      final nets = {
        'a': {'INR': 30.0, 'USD': -30.0},
        'b': {'INR': -10.0},
        'c': {'INR': 5.0},
      };
      final totals = BalanceService.totalsByCurrency(nets);
      expect(totals['INR']!.youGet, 35.0);
      expect(totals['INR']!.youOwe, 10.0);
      expect(totals['USD']!.youOwe, 30.0);
      expect(totals['USD']!.youGet, 0.0);
    });
  });

  group('DebtSimplificationService with several currencies', () {
    test('never nets USD against INR', () {
      final result = DebtSimplificationService.compute(
        expenses: [
          {'id': 1, 'total_amount': 100, 'currency': 'INR'},
          {'id': 2, 'total_amount': 100, 'currency': 'USD'},
        ],
        expenseParticipants: {
          // A paid 100 INR, split with B.
          1: [
            {'user_id': 'A', 'share_amount': 50, 'paid_amount': 100},
            {'user_id': 'B', 'share_amount': 50, 'paid_amount': 0},
          ],
          // B paid 100 USD, split with A.
          2: [
            {'user_id': 'A', 'share_amount': 50, 'paid_amount': 0},
            {'user_id': 'B', 'share_amount': 50, 'paid_amount': 100},
          ],
        },
        preferredCurrency: 'INR',
      );
      expect(result.pairwiseDebts, hasLength(2));
      expect(
        result.pairwiseDebts,
        containsAll(const [
          DebtEdge(fromUserId: 'B', toUserId: 'A', amount: 50, currency: 'INR'),
          DebtEdge(fromUserId: 'A', toUserId: 'B', amount: 50, currency: 'USD'),
        ]),
      );
      expect(result.primaryCurrency, 'INR');
      expect(result.netBalances, {'A': 50.0, 'B': -50.0});
      expect(result.netBalancesByCurrency['USD'], {'A': -50.0, 'B': 50.0});
    });
  });

  group('BalanceService pair consistency', () {
    // Dinner 90 for a, b, c (30 each) paid by a; taxi 60 split a/b (30 each)
    // paid by b; b pays a 10 back.
    final participants = [
      {'expense_id': 1, 'user_id': 'a', 'share_amount': 30, 'paid_amount': 90},
      {'expense_id': 1, 'user_id': 'b', 'share_amount': 30, 'paid_amount': 0},
      {'expense_id': 1, 'user_id': 'c', 'share_amount': 30, 'paid_amount': 0},
      {'expense_id': 2, 'user_id': 'a', 'share_amount': 30, 'paid_amount': 0},
      {'expense_id': 2, 'user_id': 'b', 'share_amount': 30, 'paid_amount': 60},
    ];
    final expenses = [
      {'id': 1, 'total_amount': 90, 'currency': 'INR'},
      {'id': 2, 'total_amount': 60, 'currency': 'INR'},
    ];
    final payments = [
      {'from_user_id': 'b', 'to_user_id': 'a', 'amount': 10, 'currency': 'INR'},
    ];

    Map<String, Map<String, double>> viewFrom(String who) =>
        BalanceService.computeNets(
          currentUserId: who,
          myRows: parts(participants.where((p) => p['user_id'] == who).toList()),
          allParticipants: parts(participants),
          expenses: exps(expenses),
          payments: pays(payments),
          fallbackCurrency: 'INR',
        );

    // A pair that never shared a payer has an empty entry, i.e. square.
    double pair(Map<String, Map<String, double>> v, String o) =>
        v[o]?['INR'] ?? 0.0;

    test('what a is owed by b is exactly what b owes a', () {
      final a = viewFrom('a');
      final b = viewFrom('b');
      final c = viewFrom('c');
      expect(pair(a, 'b') + pair(b, 'a'), closeTo(0, 1e-9));
      expect(pair(a, 'c') + pair(c, 'a'), closeTo(0, 1e-9));
      expect(pair(b, 'c') + pair(c, 'b'), closeTo(0, 1e-9));
    });

    test('each person total equals the sum of their pair balances', () {
      for (final who in ['a', 'b', 'c']) {
        final nets = viewFrom(who);
        final totals = BalanceService.totalsByCurrency(nets)['INR']!;
        final sum = nets.values.fold<double>(0, (s, m) => s + (m['INR'] ?? 0));
        expect(totals.youGet - totals.youOwe, closeTo(sum, 1e-9));
      }
    });

    test('everyone nets to zero across the group', () {
      var grand = 0.0;
      for (final who in ['a', 'b', 'c']) {
        for (final m in viewFrom(who).values) {
          grand += m['INR'] ?? 0;
        }
      }
      expect(grand, closeTo(0, 1e-9));
    });
  });
}
