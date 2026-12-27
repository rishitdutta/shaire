import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shaire/database/expense.dart';
import 'package:shaire/database/group_event.dart';
import 'package:shaire/providers/currency_provider.dart';
import 'package:shaire/providers/event_provider.dart';
import 'package:shaire/providers/expense_provider.dart';
import 'package:shaire/providers/friend_provider.dart';
import 'package:shaire/providers/group_provider.dart';
import 'package:shaire/providers/user_provider.dart';
import 'package:shaire/screens/friend_details_screen.dart';
import 'package:shaire/screens/groups_screen.dart';

class _FakeFriendProvider extends ChangeNotifier implements FriendProvider {
  _FakeFriendProvider({
    List<Map<String, dynamic>>? initialFriends,
    List<Map<String, dynamic>>? initialNonFriends,
    Map<String, Map<String, double>>? initialBalances,
    Map<String, Map<String, double>>? initialNets,
    this.detailsResponse,
  })  : _friends = List<Map<String, dynamic>>.from(initialFriends ?? const []),
        _nonFriends =
            List<Map<String, dynamic>>.from(initialNonFriends ?? const []),
        _balances = Map<String, Map<String, double>>.from(
            initialBalances ?? const {}),
        _nets = Map<String, Map<String, double>>.from(initialNets ?? const {});

  final List<Map<String, dynamic>> _friends;
  final List<Map<String, dynamic>> _nonFriends;
  final Map<String, Map<String, double>> _balances;
  final Map<String, Map<String, double>> _nets;
  final Map<String, dynamic>? detailsResponse;

  bool _selecting = false;
  final Set<String> _selectedIds = {};

  final List<List<Map<String, dynamic>>> deletedSelectedBatches = [];
  final List<({String id, bool isCustom})> deletedSingles = [];
  final List<String> adoptedCustomIds = [];
  final List<String> requestedUserIds = [];

  @override
  String? get currentUserId => 'user-me';

  @override
  bool get isLoading => false;

  @override
  String? get error => null;

  @override
  List<Map<String, dynamic>> get friends => _friends;

  @override
  List<Map<String, dynamic>> get nonFriendBalances => _nonFriends;

  @override
  List<Map<String, dynamic>> get pendingReceived => const [];

  @override
  List<Map<String, dynamic>> get pendingSent => const [];

  @override
  Map<String, Map<String, double>> get friendBalances => _balances;

  @override
  Map<String, Map<String, double>> get friendNets => _nets;

  @override
  String friendBalanceCurrency(String friendId) => 'INR';

  @override
  bool isMyFriend(String targetId) =>
      _friends.any((f) =>
          f['id']?.toString() == targetId ||
          f['linked_user_id']?.toString() == targetId ||
          f['shared_source_id']?.toString() == targetId);

  @override
  String resolveAdoptedFriendId(String targetId) => targetId;

  @override
  bool get selectingFriendsForExpense => _selecting;

  @override
  Set<String> get selectedFriendIdsForExpense => Set.unmodifiable(_selectedIds);

  @override
  bool get isSelfSelectedForExpense =>
      _selectedIds.contains(FriendProvider.selfSelectionId);

  @override
  List<Map<String, dynamic>> get selectedFriendsForExpense =>
      [..._friends, ..._nonFriends]
          .where((f) => _selectedIds.contains(f['id'].toString()))
          .toList();

  @override
  List<Map<String, dynamic>> get selectedRemovableFriends =>
      _friends.where((f) => _selectedIds.contains(f['id'].toString())).toList();

  @override
  Future<Map<String, dynamic>> adoptCustomFriend({
    required String customFriendId,
    required String name,
    int? groupId,
  }) async {
    adoptedCustomIds.add(customFriendId);
    _nonFriends.removeWhere((f) => f['id'].toString() == customFriendId);
    final created = {
      'id': 'adopted-$customFriendId',
      'full_name': name,
      'is_custom': true,
      'shared_source_id': customFriendId,
    };
    _friends.add(created);
    notifyListeners();
    return created;
  }

  @override
  Future<bool> sendFriendRequestToUser(String targetUserId) async {
    requestedUserIds.add(targetUserId);
    _nonFriends.removeWhere((f) => f['id'].toString() == targetUserId);
    _friends.add({'id': targetUserId, 'full_name': 'Mutual User'});
    notifyListeners();
    return true;
  }

  @override
  void setSelectingFriendsForExpense(bool active) {
    _selecting = active;
    if (!active) _selectedIds.clear();
    notifyListeners();
  }

  @override
  void toggleFriendForExpense(String friendId) {
    if (_selectedIds.contains(friendId)) {
      _selectedIds.remove(friendId);
    } else {
      _selectedIds.add(friendId);
    }
    notifyListeners();
  }

  @override
  void clearSelectedFriendsForExpense() {
    _selecting = false;
    _selectedIds.clear();
    notifyListeners();
  }

  @override
  Future<void> fetchFriendsAndRequests({bool force = false}) async {}

  @override
  Future<int> deleteSelectedFriends(List<Map<String, dynamic>> targets) async {
    deletedSelectedBatches.add(List<Map<String, dynamic>>.from(targets));
    for (final t in targets) {
      _friends.removeWhere((f) => f['id'].toString() == t['id'].toString());
    }
    _selecting = false;
    _selectedIds.clear();
    notifyListeners();
    return targets.length;
  }

  @override
  Future<void> deleteFriend(String friendId, {bool isCustom = false}) async {
    deletedSingles.add((id: friendId, isCustom: isCustom));
    _friends.removeWhere((f) => f['id'].toString() == friendId);
    notifyListeners();
  }

  @override
  Future<Map<String, dynamic>> fetchFriendDetailsAndSharedData(
      dynamic friendId) async {
    return detailsResponse ??
        {
          'profile': {
            'id': friendId.toString(),
            'full_name': 'Alice',
            'username': 'alice',
            'avatar_url': null,
            'is_custom': false,
            'linked_user_id': null,
          },
          'expenses': <Map<String, dynamic>>[],
          'payments': <Map<String, dynamic>>[],
          'netBalance': 0.0,
          'youAreOwed': 0.0,
          'youOwe': 0.0,
          'currency': 'INR',
          'nets': <String, double>{},
        };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUserProvider extends ChangeNotifier implements UserProvider {
  _FakeUserProvider(this._data);
  final Map<String, dynamic>? _data;

  @override
  Map<String, dynamic>? get userData => _data;

  @override
  bool get isLoading => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeExpenseProvider extends ChangeNotifier implements ExpenseProvider {
  _FakeExpenseProvider({
    this.monthPersonal = 0,
    this.items = const [],
    this.personalIds = const {},
  });
  final double monthPersonal;
  final List<Expense> items;
  final Set<int> personalIds;

  @override
  List<Expense> get expenses => items;

  @override
  bool isPersonalExpense(Expense expense) => personalIds.contains(expense.id);

  @override
  double personalSpendThisMonth({DateTime? now}) => monthPersonal;

  @override
  Future<Map<String, double>> fetchUserOverallBalances(
          {bool force = false}) async =>
      const {};

  @override
  Future<void> fetchExpenses({bool force = false}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeGroupProvider extends ChangeNotifier implements GroupProvider {
  @override
  bool get isLoading => false;

  @override
  String? get error => null;

  @override
  List<Map<String, dynamic>> get groups => const [];

  @override
  Future<void> fetchGroups({bool force = false}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeEventProvider extends ChangeNotifier implements EventProvider {
  @override
  Future<void> fetchAllMyEvents(
      {bool force = false, List<int>? fallbackGroupIds}) async {}

  @override
  List<GroupEvent> eventsForGroup(int groupId) => const [];

  @override
  List<GroupEvent> eventsForQuickExpense({
    String? userId,
    Set<String>? friendIds,
    DateTime? now,
  }) =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapWithProviders(
  Widget child, {
  required _FakeFriendProvider friendProvider,
  _FakeUserProvider? userProvider,
  _FakeExpenseProvider? expenseProvider,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<CurrencyProvider>(
        create: (_) => CurrencyProvider(),
      ),
      ChangeNotifierProvider<FriendProvider>.value(value: friendProvider),
      ChangeNotifierProvider<UserProvider>.value(
        value: userProvider ??
            _FakeUserProvider({
              'id': 'user-me',
              'full_name': 'Rishi',
              'username': 'rishi',
            }),
      ),
      ChangeNotifierProvider<ExpenseProvider>.value(
        value: expenseProvider ?? _FakeExpenseProvider(monthPersonal: 425),
      ),
      ChangeNotifierProvider<GroupProvider>(create: (_) => _FakeGroupProvider()),
      ChangeNotifierProvider<EventProvider>(create: (_) => _FakeEventProvider()),
    ],
    child: MaterialApp(home: child),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('GroupsScreen self entry & friend removal', () {
    testWidgets('shows self first, opens personal quick expense on hold, and removes selected friends with confirmation',
        (WidgetTester tester) async {
      final friendProvider = _FakeFriendProvider(
        initialFriends: const [
          {'id': 'u-alice', 'full_name': 'Alice Smith', 'is_custom': false},
          {'id': 'u-bob', 'full_name': 'Bob Patel', 'is_custom': false},
        ],
      );

      await tester.pumpWidget(
        _wrapWithProviders(const GroupsScreen(), friendProvider: friendProvider),
      );
      await tester.pumpAndSettle();

      // Self appears above friends, marked with "You" and monthly personal spend.
      expect(find.text('Rishi'), findsOneWidget);
      expect(find.text('You'), findsOneWidget);
      expect(find.textContaining('₹425.00 this month'), findsOneWidget);

      final rishiTop = tester.getTopLeft(find.text('Rishi')).dy;
      final aliceTop = tester.getTopLeft(find.text('Alice Smith')).dy;
      expect(rishiTop, lessThan(aliceTop));

      // Long-pressing self opens Personal Expense quick modal.
      await tester.longPress(find.text('Rishi'));
      await tester.pumpAndSettle();
      expect(find.text('Personal Expense'), findsOneWidget);
      expect(find.text('Add Personal Expense'), findsOneWidget);

      // Dismiss bottom sheet cleanly.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Enter Select mode.
      await tester.tap(find.text('Select'));
      await tester.pump();

      // Selecting only self keeps selectedFriendsForExpense empty and hides Remove.
      await tester.tap(find.text('Rishi'));
      await tester.pump();
      expect(friendProvider.isSelfSelectedForExpense, isTrue);
      expect(friendProvider.selectedFriendsForExpense, isEmpty);
      expect(find.textContaining('Remove ('), findsNothing);

      // Selecting Alice alongside self reveals Remove (1) (self excluded).
      await tester.tap(find.text('Alice Smith'));
      await tester.pump();
      expect(friendProvider.selectedFriendsForExpense.length, 1);
      expect(find.text('Remove (1)'), findsOneWidget);

      // Confirm deletion dialog removes only Alice.
      await tester.tap(find.text('Remove (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Friend'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();

      expect(friendProvider.deletedSelectedBatches.length, 1);
      expect(
        friendProvider.deletedSelectedBatches.single
            .map((e) => e['id'])
            .toList(),
        ['u-alice'],
      );
      expect(find.text('Alice Smith'), findsNothing);
    });
  });

  group('FriendDetailsScreen top-right remove action', () {
    testWidgets('shows remove button for registered friends and confirms before deleting',
        (WidgetTester tester) async {
      final friendProvider = _FakeFriendProvider(
        initialFriends: const [
          {'id': 'u-alice', 'full_name': 'Alice Smith', 'is_custom': false},
        ],
        detailsResponse: {
          'profile': {
            'id': 'u-alice',
            'full_name': 'Alice Smith',
            'username': 'alice',
            'avatar_url': null,
            'is_custom': false,
            'linked_user_id': null,
          },
          'expenses': <Map<String, dynamic>>[],
          'payments': <Map<String, dynamic>>[],
          'netBalance': 0.0,
          'youAreOwed': 0.0,
          'youOwe': 0.0,
          'currency': 'INR',
          'nets': <String, double>{},
        },
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          const FriendDetailsScreen(friendId: 'u-alice'),
          friendProvider: friendProvider,
        ),
      );
      await tester.pumpAndSettle();

      final removeBtn = find.byTooltip('Remove Friend');
      expect(removeBtn, findsOneWidget);

      await tester.tap(removeBtn);
      await tester.pumpAndSettle();
      expect(find.text('Remove Friend'), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Remove'));
      await tester.pumpAndSettle();

      expect(friendProvider.deletedSingles, [(id: 'u-alice', isCustom: false)]);
    });

    testWidgets('shows Add Friend button for non-friend counterparty and adopts custom friend cleanly',
        (WidgetTester tester) async {
      final friendProvider = _FakeFriendProvider(
        initialFriends: const [],
        detailsResponse: {
          'profile': {
            'id': 'cf-anuj',
            'full_name': 'Anuj',
            'username': null,
            'avatar_url': null,
            'is_custom': true,
            'linked_user_id': null,
            'source_group_id': 13,
          },
          'expenses': <Map<String, dynamic>>[],
          'payments': <Map<String, dynamic>>[],
          'netBalance': 383.83,
          'youAreOwed': 383.83,
          'youOwe': 0.0,
          'currency': 'INR',
          'nets': <String, double>{'INR': 383.83},
        },
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          const FriendDetailsScreen(friendId: 'cf-anuj'),
          friendProvider: friendProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Anuj'), findsOneWidget);
      expect(find.byTooltip('Remove Friend'), findsNothing);
      final addBtn = find.byTooltip('Add Friend');
      expect(addBtn, findsOneWidget);

      await tester.tap(addBtn);
      await tester.pumpAndSettle();
      expect(friendProvider.adoptedCustomIds, ['cf-anuj']);
    });
  });

  group('GroupsScreen non-friend balance entries', () {
    testWidgets('shows non-friend with balance and lets user add them directly',
        (WidgetTester tester) async {
      final friendProvider = _FakeFriendProvider(
        initialFriends: const [],
        initialNonFriends: const [
          {
            'id': 'cf-anuj',
            'full_name': 'Anuj',
            'is_custom': true,
            'is_non_friend': true,
            'source_group_id': 13,
          },
        ],
        initialBalances: const {
          'cf-anuj': {'youAreOwed': 383.83, 'youOwe': 0.0},
        },
        initialNets: const {
          'cf-anuj': {'INR': 383.83},
        },
      );

      await tester.pumpWidget(
        _wrapWithProviders(const GroupsScreen(), friendProvider: friendProvider),
      );
      await tester.pumpAndSettle();

      expect(find.text('Anuj'), findsOneWidget);
      expect(find.text('Not a friend'), findsOneWidget);
      expect(find.textContaining('383.83'), findsOneWidget);
      expect(find.text('Add'), findsOneWidget);

      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(friendProvider.adoptedCustomIds, ['cf-anuj']);
      expect(find.text('Not a friend'), findsNothing);
    });
  });

  group('PersonalExpensesScreen & GroupsScreen mobile FABs', () {
    testWidgets('omits Hold to quick add, opens personal-only detail screen on tap, and clears mobile navbar',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.now();
      final soloExp = Expense(
        id: 1,
        description: 'Solo Coffee',
        totalAmount: 120,
        currency: 'INR',
        date: now,
        createdBy: 'user-me',
        splitType: 'equal',
        kind: 'expense',
        createdAt: now,
        updatedAt: now,
      );
      final sharedExp = Expense(
        id: 2,
        description: 'Shared Dinner',
        totalAmount: 500,
        currency: 'INR',
        date: now,
        createdBy: 'user-me',
        splitType: 'equal',
        kind: 'expense',
        createdAt: now,
        updatedAt: now,
      );
      final settlementExp = Expense(
        id: 3,
        description: 'Settlement — Alice paid you',
        totalAmount: 250,
        currency: 'INR',
        date: now,
        createdBy: 'user-me',
        splitType: 'exact',
        kind: 'settlement',
        createdAt: now,
        updatedAt: now,
      );

      final friendProvider = _FakeFriendProvider(initialFriends: const []);
      final expenseProvider = _FakeExpenseProvider(
        monthPersonal: 0,
        items: [soloExp, sharedExp, settlementExp],
        personalIds: {1},
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          const GroupsScreen(),
          friendProvider: friendProvider,
          expenseProvider: expenseProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Hold to quick add'), findsNothing);
      expect(find.text('Personal expenses'), findsOneWidget);

      // FAB must sit 12dp above MediaQuery.padding.bottom (which includes the
      // bottom navbar height when Scaffold.extendBody is true).
      final fabBottom = tester.getBottomRight(find.byType(FloatingActionButton)).dy;
      expect(915 - fabBottom, closeTo(12.0, 1.0));

      // Tapping self card opens PersonalExpensesScreen listing only solo personal expenses.
      await tester.tap(find.text('Rishi'));
      await tester.pumpAndSettle();

      expect(find.text('Add personal expense'), findsOneWidget);
      expect(find.text('Solo Coffee'), findsOneWidget);
      expect(find.text('Shared Dinner'), findsNothing);
      expect(find.text('Settlement — Alice paid you'), findsNothing);
      expect(find.text('Settle up'), findsNothing);
    });

    testWidgets('activates horizontal rainbow stripe header when friend name contains chirag and is tapped 5 times in 5s',
        (WidgetTester tester) async {
      final friendProvider = _FakeFriendProvider(
        initialFriends: const [
          {'id': 'u-chirag', 'full_name': 'Chirag Verma', 'is_custom': false},
        ],
        detailsResponse: {
          'profile': {
            'id': 'u-chirag',
            'full_name': 'Chirag Verma',
            'username': 'chirag',
            'avatar_url': null,
            'is_custom': false,
            'linked_user_id': null,
          },
          'expenses': <Map<String, dynamic>>[],
          'payments': <Map<String, dynamic>>[],
          'netBalance': 0.0,
          'youAreOwed': 0.0,
          'youOwe': 0.0,
          'currency': 'INR',
          'nets': <String, double>{},
        },
      );

      await tester.pumpWidget(
        _wrapWithProviders(
          const FriendDetailsScreen(friendId: 'u-chirag'),
          friendProvider: friendProvider,
        ),
      );
      await tester.pumpAndSettle();

      expect(
        tester.widget<AppBar>(find.byType(AppBar)).flexibleSpace,
        isNull,
      );

      for (int i = 0; i < 5; i++) {
        await tester.tap(find.text('Chirag Verma'));
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        tester.widget<AppBar>(find.byType(AppBar)).flexibleSpace,
        isNotNull,
      );
    });
  });
}
