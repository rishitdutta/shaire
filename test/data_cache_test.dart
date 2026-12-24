import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shaire/services/custom_friend_balance_service.dart';
import 'package:shaire/services/data_cache.dart';

void main() {
  group('DataCache (stale-while-revalidate layer)', () {
    setUp(() => DataCache.instance.reset());

    test('serves a fresh key without hitting the network', () async {
      var calls = 0;
      Future<void> fetch() async => calls++;

      expect(await DataCache.instance.fetch('k', fetch: fetch), isTrue);
      expect(await DataCache.instance.fetch('k', fetch: fetch), isFalse);
      expect(calls, 1);
    });

    test('force: true bypasses freshness', () async {
      var calls = 0;
      Future<void> fetch() async => calls++;

      await DataCache.instance.fetch('k', fetch: fetch);
      expect(await DataCache.instance.fetch('k', fetch: fetch, force: true),
          isTrue);
      expect(calls, 2);
    });

    test('coalesces concurrent fetches of the same key into one', () async {
      var calls = 0;
      Future<void> slowFetch() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        calls++;
      }

      final results = await Future.wait([
        DataCache.instance.fetch('k', fetch: slowFetch),
        DataCache.instance.fetch('k', fetch: slowFetch),
      ]);

      expect(calls, 1);
      expect(results, [true, false]);
    });

    test('invalidate() makes the next fetch hit the network', () async {
      var calls = 0;
      Future<void> fetch() async => calls++;

      await DataCache.instance.fetch('k', fetch: fetch);
      DataCache.instance.invalidate('k');
      await DataCache.instance.fetch('k', fetch: fetch);
      expect(calls, 2);
    });

    test('failed fetch does not mark the key fresh', () async {
      Future<void> boom() async => throw StateError('network down');
      await expectLater(
        DataCache.instance.fetch('k', fetch: boom),
        throwsStateError,
      );

      var ok = 0;
      expect(
          await DataCache.instance.fetch('k', fetch: () async => ok++), isTrue);
      expect(ok, 1);
    });

    test('expired entries refetch; different keys are independent', () async {
      var calls = 0;
      Future<void> fetch() async => calls++;

      await DataCache.instance.fetch('a', fetch: fetch, ttl: Duration.zero);
      expect(
          await DataCache.instance.fetch('a', fetch: fetch, ttl: Duration.zero),
          isTrue);
      expect(await DataCache.instance.fetch('b', fetch: fetch), isTrue);
      expect(calls, 3);
    });
  });

  group('Leftover on-device name-only friend data', () {
    const date = '2026-01-02T10:00:00.000';
    setUp(() => SharedPreferences.setMockInitialValues({
          'custom_friend_balance_cf2': '{"youOwe":0.0,"youAreOwed":0.0}',
          'custom_friend_expenses_cf2':
              '[{"expense_id":0,"description":"Settlement — UPI","total_amount":200.0,'
                  '"friend_share":0.0,"your_share":0.0,"paid_by_you":true,'
                  '"is_settlement":true,"date":"$date"}]',
          'custom_friend_balance_cf3': '{"youOwe":5.0,"youAreOwed":0.0}',
          'unrelated_key': 'x',
        }));

    test('lists every friend with data still on the device', () async {
      expect(await CustomFriendBalanceService.friendIdsWithLocalData(),
          {'cf2', 'cf3'});
    });

    test('removeSettlement deletes the entry and reverses balance', () async {
      final removed = await CustomFriendBalanceService.removeSettlement(
        customFriendId: 'cf2',
        dateIso: date,
        amount: 200.0,
        paidByYou: true,
      );
      expect(removed, isTrue);
      final bal = await CustomFriendBalanceService.getBalance('cf2');
      expect(bal['youOwe'], 200.0);
      expect(
          (await CustomFriendBalanceService.getExpenses('cf2')).isEmpty, isTrue);
    });

    test('clearFriendData removes only that friend', () async {
      await CustomFriendBalanceService.clearFriendData('cf2');
      expect(await CustomFriendBalanceService.friendIdsWithLocalData(), {'cf3'});
    });

    test('archiveFriendData stops counting the data but keeps a copy', () async {
      await CustomFriendBalanceService.archiveFriendData('cf3');
      expect(await CustomFriendBalanceService.friendIdsWithLocalData(), {'cf2'});
      expect((await CustomFriendBalanceService.getBalance('cf3'))['youOwe'], 0.0);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('uploaded_custom_friend_balance_cf3'),
          '{"youOwe":5.0,"youAreOwed":0.0}');
    });
  });
}
