import '../models/ledger_rows.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../providers/currency_provider.dart';
import 'custom_friend_balance_service.dart';
import 'data_cache.dart';
import 'expense_write_service.dart';
import 'logger_service.dart';
import 'money.dart';
import 'supabase_batch.dart';
import 'num_parse.dart';

/// Per-currency balances between the signed-in user and everyone they share
/// expenses with.
///
/// This is the single source of pairwise balances: the friends list, each
/// friend's page and the home screen totals all read it, so the home total is
/// always the sum of the per-person balances. The database computes them
/// (`get_counterparty_balances`); [computeNets] is the same model on the
/// device, used until that function is deployed. Nothing is ever added
/// across currencies.
class BalanceService {
  BalanceService._();

  static final BalanceService instance = BalanceService._();

  static const String cacheKey = 'counterparty_balances';
  static const Duration _ttl = Duration(seconds: 30);

  /// counterparty id (user id or name-only friend id) -> currency -> net.
  /// Positive means they owe you.
  Map<String, Map<String, double>> _nets = {};

  Map<String, Map<String, double>> get nets => _nets;

  Map<String, double> netsFor(String counterpartyId) =>
      _nets[counterpartyId] ?? const {};

  DateTime? _fetchStartedAt;

  Future<Map<String, Map<String, double>>> fetch({bool force = false}) async {
    // The friends list and the home totals both refresh on the same change;
    // a forced request joins one that started a moment ago instead of
    // downloading everything twice.
    final started = _fetchStartedAt;
    final joinRecent = started != null &&
        DateTime.now().difference(started) < const Duration(milliseconds: 750);
    await DataCache.instance.fetch(
      cacheKey,
      ttl: _ttl,
      force: force && !joinRecent,
      fetch: () async {
        _fetchStartedAt = DateTime.now();
        // On failure _nets keeps the last good balances and the key stays
        // stale; the error reaches the caller.
        _nets = await _fetchFromNetwork();
      },
    );
    return _nets;
  }

  /// Clears any cached or in-flight balance coalescing window so the next
  /// `fetch(force: true)` immediately queries the latest balances after a write.
  void invalidate() {
    _fetchStartedAt = null;
    DataCache.instance.invalidate(cacheKey);
  }

  void reset() {
    _nets = {};
    _rpcAvailable = true;
    invalidate();
  }

  /// False once the database says `get_counterparty_balances` is missing,
  /// so later fetches go straight to the on-device calculation.
  bool _rpcAvailable = true;

  Future<Map<String, Map<String, double>>> _fetchFromNetwork() async {
    final supabase = Supabase.instance.client;
    final uid = supabase.auth.currentUser?.id;
    if (uid == null) return {};

    final nets = await _fetchFromRpc(supabase) ??
        await _computeOnDevice(supabase, uid);

    // Name-only friend data older versions kept on this device and that has
    // not been uploaded yet (see LocalFriendDataUpload). No currency was
    // recorded there, so it is shown in the user's currency.
    try {
      for (final cid
          in await CustomFriendBalanceService.friendIdsWithLocalData()) {
        if (nets.containsKey(cid)) continue;
        final local = await CustomFriendBalanceService.getBalance(cid);
        final net = (local['youAreOwed'] ?? 0.0) - (local['youOwe'] ?? 0.0);
        if (net.abs() >= 0.01) {
          nets[cid] = {CurrencyProvider.homeCode: net};
        }
      }
    } catch (e) {
      LoggerService.warning('Local name-only friend balances skipped: $e');
    }

    return nets;
  }

  /// The balances computed by the database (one small response instead of
  /// every participant row). Null when the function is not deployed.
  Future<Map<String, Map<String, double>>?> _fetchFromRpc(
      SupabaseClient supabase) async {
    if (!_rpcAvailable) return null;
    try {
      final rows = await supabase.rpc('get_counterparty_balances') as List;
      final nets = <String, Map<String, double>>{};
      for (final r in rows) {
        final id = r['counterparty_id']?.toString();
        if (id == null || id.isEmpty) continue;
        final perCurrency = nets.putIfAbsent(id, () => {});
        final c = r['currency']?.toString();
        CurrencyBalances.add(
            perCurrency,
            (c == null || c.isEmpty) ? CurrencyProvider.homeCode : c,
            asDouble(r['net']));
      }
      return nets;
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'get_counterparty_balances')) {
        rethrow;
      }
      _rpcAvailable = false;
      LoggerService.warning('get_counterparty_balances is not deployed; '
          'computing balances on the device. Run '
          'database/migrations/20261209_settlement_kind_and_balances.sql.');
      return null;
    }
  }

  Future<Map<String, Map<String, double>>> _computeOnDevice(
      SupabaseClient supabase, String uid) async {
    final myRows = await supabase
        .from('expense_participants')
        .select('expense_id, share_amount, paid_amount')
        .eq('user_id', uid);

    List<Map<String, dynamic>> allParts = const [];
    List<Map<String, dynamic>> expRows = const [];
    final myExpIds =
        myRows.map<int>((r) => (r['expense_id'] as num).toInt()).toList();
    if (myExpIds.isNotEmpty) {
      final results = await Future.wait([
        SupabaseBatch.inChunks(
            myExpIds,
            (c) => supabase
                .from('expense_participants')
                .select(
                    'expense_id, user_id, custom_friend_id, share_amount, paid_amount')
                .inFilter('expense_id', c)),
        SupabaseBatch.inChunks(
            myExpIds,
            (c) => supabase
                .from('expenses')
                .select('id, total_amount, currency')
                .inFilter('id', c)),
      ]);
      allParts = results[0];
      expRows = results[1];
    }

    final payments = await supabase
        .from('payments')
        .select('from_user_id, to_user_id, amount, currency')
        .or('from_user_id.eq.$uid,to_user_id.eq.$uid');

    return computeNets(
      currentUserId: uid,
      myRows: [for (final r in myRows) ParticipantRow.fromJson(r)],
      allParticipants: [for (final r in allParts) ParticipantRow.fromJson(r)],
      expenses: [for (final r in expRows) ExpenseAmount.fromJson(r)],
      payments: [
        for (final r in payments)
          PaymentRow.fromJson(Map<String, dynamic>.from(r))
      ],
      fallbackCurrency: CurrencyProvider.homeCode,
    );
  }

  /// Pure pairwise calculation (see `test/balance_service_test.dart`).
  ///
  /// For each shared expense, a counterparty owes you their share times the
  /// fraction of the bill you paid, and you owe them your share times the
  /// fraction they paid. Payments move the balance directly. Everything is
  /// bucketed by the expense's (or payment's) own currency.
  static Map<String, Map<String, double>> computeNets({
    required String currentUserId,
    required List<ParticipantRow> myRows,
    required List<ParticipantRow> allParticipants,
    required List<ExpenseAmount> expenses,
    required List<PaymentRow> payments,
    required String fallbackCurrency,
  }) {
    final myByExp = <int, ParticipantRow>{
      for (final r in myRows) r.expenseId: r,
    };
    final totalByExp = <int, double>{};
    final currencyByExp = <int, String>{};
    for (final e in expenses) {
      totalByExp[e.id] = e.totalAmount;
      final c = e.currency;
      currencyByExp[e.id] = (c == null || c.isEmpty) ? fallbackCurrency : c;
    }

    final nets = <String, Map<String, double>>{};
    void add(String other, String currency, double delta) {
      CurrencyBalances.add(nets.putIfAbsent(other, () => {}), currency, delta);
    }

    for (final p in allParticipants) {
      final other = p.personId;
      if (other == null || other == currentUserId) continue;
      final mine = myByExp[p.expenseId];
      if (mine == null) continue;

      final total = totalByExp[p.expenseId] ?? 0.0;
      final currency = currencyByExp[p.expenseId] ?? fallbackCurrency;
      final yourShare = mine.shareAmount;
      final youPaid = mine.paidAmount;
      final theirShare = p.shareAmount;
      final theyPaid = p.paidAmount;

      // Seen online, even when the pair is currently square.
      nets.putIfAbsent(other, () => {});
      if (youPaid > 0 && theirShare > 0) {
        final cov = total > 0 ? (youPaid / total).clamp(0.0, 1.0) : 1.0;
        add(other, currency, theirShare * cov);
      }
      if (theyPaid > 0 && yourShare > 0) {
        final cov = total > 0 ? (theyPaid / total).clamp(0.0, 1.0) : 1.0;
        add(other, currency, -yourShare * cov);
      }
    }

    for (final p in payments) {
      final c = p.currency;
      final currency = (c == null || c.isEmpty) ? fallbackCurrency : c;
      final from = p.fromUserId;
      final to = p.toUserId;
      if (from == currentUserId && to != null) {
        add(to, currency, p.amount);
      } else if (to == currentUserId && from != null) {
        add(from, currency, -p.amount);
      }
    }

    return nets;
  }

  /// Totals across everyone, per currency: currency -> (youGet, youOwe).
  static Map<String, ({double youGet, double youOwe})> totalsByCurrency(
      Map<String, Map<String, double>> nets) {
    final get = <String, double>{};
    final owe = <String, double>{};
    for (final perCurrency in nets.values) {
      CurrencyBalances.cleaned(perCurrency).forEach((code, net) {
        if (net > 0) {
          get[code] = (get[code] ?? 0) + net;
        } else {
          owe[code] = (owe[code] ?? 0) - net;
        }
      });
    }
    return {
      for (final code in {...get.keys, ...owe.keys})
        code: (
          youGet: Money.round2(get[code] ?? 0),
          youOwe: Money.round2(owe[code] ?? 0),
        ),
    };
  }

}
