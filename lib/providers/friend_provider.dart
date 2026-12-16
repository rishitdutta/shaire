import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/notifications.dart' as app_notif;
import '../database/expense.dart';
import '../database/payment.dart';
import '../providers/currency_provider.dart';
import '../services/balance_service.dart';
import '../services/data_cache.dart';
import '../services/expense_write_service.dart';
import '../services/money.dart';
import '../services/local_friend_data_upload.dart';
import '../services/logger_service.dart';
import '../services/realtime_service.dart';
import '../services/session_service.dart';
import '../services/supabase_batch.dart';
import '../services/custom_friend_balance_service.dart';
import '../services/num_parse.dart';
import '../services/friendly_error.dart';
import '../services/widget_sync_service.dart';

class FriendProvider with ChangeNotifier {
  final SupabaseClient _supabase = Supabase.instance.client;

  List<Map<String, dynamic>> _friends = [];
  List<Map<String, dynamic>> _nonFriendBalances = [];
  List<Map<String, dynamic>> _pendingReceived = [];
  List<Map<String, dynamic>> _pendingSent = [];
  final Map<String, Map<String, double>> _friendBalances = {};
  final Map<String, Map<String, double>> _friendNets = {};
  final Map<String, String> _friendBalanceCurrency = {};
  bool _isLoading = false;
  bool _hasFetched = false;
  String? _error;

  List<Map<String, dynamic>> get friends => _friends;
  /// Counterparties with a non-zero balance who are not currently in [friends]
  /// (e.g. group-mates not yet added, removed friends with pending balances,
  /// or another user's name-only friend from a shared split).
  List<Map<String, dynamic>> get nonFriendBalances => _nonFriendBalances;
  List<Map<String, dynamic>> get pendingReceived => _pendingReceived;
  List<Map<String, dynamic>> get pendingSent => _pendingSent;
  /// `{youOwe, youAreOwed}` per friend, in [friendBalanceCurrency] for that
  /// friend. Balances in other currencies are in [friendNets].
  Map<String, Map<String, double>> get friendBalances => _friendBalances;

  /// Every currency's net balance per friend (positive: they owe you).
  Map<String, Map<String, double>> get friendNets => _friendNets;

  /// The currency [friendBalances] is expressed in for [friendId].
  String friendBalanceCurrency(String friendId) =>
      _friendBalanceCurrency[friendId] ?? CurrencyProvider.homeCode;

  void _setFriendNets(String friendId, Map<String, double> nets) {
    final clean = CurrencyBalances.cleaned(nets);
    final primary = CurrencyBalances.primary(clean, CurrencyProvider.homeCode);
    _friendNets[friendId] = clean;
    _friendBalanceCurrency[friendId] = primary;
    _friendBalances[friendId] = CurrencyBalances.owePair(clean[primary] ?? 0.0);
  }
  static const String selfSelectionId = '__self__';

  bool _selectingFriendsForExpense = false;
  final Set<String> _selectedFriendIdsForExpense = {};

  bool get selectingFriendsForExpense => _selectingFriendsForExpense;
  Set<String> get selectedFriendIdsForExpense =>
      Set.unmodifiable(_selectedFriendIdsForExpense);
  bool get isSelfSelectedForExpense =>
      _selectedFriendIdsForExpense.contains(selfSelectionId);
  List<Map<String, dynamic>> get selectedFriendsForExpense =>
      [..._friends, ..._nonFriendBalances]
          .where((f) => _selectedFriendIdsForExpense.contains(f['id'].toString()))
          .toList();
  List<Map<String, dynamic>> get selectedRemovableFriends => _friends
      .where((f) => _selectedFriendIdsForExpense.contains(f['id'].toString()))
      .toList();

  /// Returns true if [targetId] is already in [friends] (either directly,
  /// via `linked_user_id`, or via an adopted `shared_source_id`).
  bool isMyFriend(String targetId) {
    if (targetId.isEmpty) return false;
    return _friends.any((f) {
      final fid = f['id']?.toString();
      final lid = f['linked_user_id']?.toString();
      final sid = f['shared_source_id']?.toString();
      return fid == targetId || lid == targetId || sid == targetId;
    });
  }

  /// Resolves a group/external custom friend id to the caller's own adopted
  /// `custom_friends.id` if one exists, otherwise returns [targetId].
  String resolveAdoptedFriendId(String targetId) {
    if (targetId.isEmpty) return targetId;
    for (final f in _friends) {
      if (f['id']?.toString() == targetId ||
          f['shared_source_id']?.toString() == targetId) {
        return f['id']?.toString() ?? targetId;
      }
    }
    return targetId;
  }

  void setSelectingFriendsForExpense(bool active) {
    _selectingFriendsForExpense = active;
    if (!active) {
      _selectedFriendIdsForExpense.clear();
    }
    notifyListeners();
  }

  void toggleFriendForExpense(String friendId) {
    if (_selectedFriendIdsForExpense.contains(friendId)) {
      _selectedFriendIdsForExpense.remove(friendId);
    } else {
      _selectedFriendIdsForExpense.add(friendId);
    }
    notifyListeners();
  }

  void clearSelectedFriendsForExpense() {
    if (!_selectingFriendsForExpense && _selectedFriendIdsForExpense.isEmpty) {
      return;
    }
    _selectingFriendsForExpense = false;
    _selectedFriendIdsForExpense.clear();
    notifyListeners();
  }

  bool get isLoading => _isLoading || !_hasFetched;
  String? get error => _error;

  String? get currentUserId => _supabase.auth.currentUser?.id;






  static const String _cacheKey = 'friends_and_requests';

  /// Cached list load — `force` only after real mutations/pull-to-refresh.
  Future<void> fetchFriendsAndRequests({bool force = false}) async {
    await DataCache.instance.fetch(
      _cacheKey,
      ttl: const Duration(seconds: 45),
      force: force,
      fetch: _fetchFriendsAndRequestsFromNetwork,
    ).catchError((Object _) => false);
  }

  Future<void> _fetchFriendsAndRequestsFromNetwork() async {
    if (currentUserId == null) return;

    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      // --- Fetch Accepted Standard Friends ---
      final friendshipsRes = await _supabase
          .from('friendships')
          .select('id, user_id_1, user_id_2')
          .or('user_id_1.eq.$currentUserId,user_id_2.eq.$currentUserId')
          .eq('status', 'accepted');

      final List<String> friendIds = friendshipsRes.map<String>((friendship) {
        return friendship['user_id_1'] == currentUserId
            ? friendship['user_id_2']
            : friendship['user_id_1'];
      }).toList();

      List<Map<String, dynamic>> standardFriends = [];
      if (friendIds.isNotEmpty) {
        final friendsRes = await _supabase
            .from('profiles')
            .select('id, username, full_name, avatar_url')
            .inFilter('id', friendIds);
        standardFriends = List<Map<String, dynamic>>.from(friendsRes);
      }

      // --- Fetch Custom (Name-Only) Friends & auto-finalize accepted links ---
      final Set<String> acceptedFriendIdSet = friendIds.toSet();
      List<Map<String, dynamic>> customFriends = [];
      try {
        List<dynamic> customRes;
        try {
          customRes = await _supabase
              .from('custom_friends')
              .select('id, name, linked_user_id, shared_source_id')
              .eq('user_id', currentUserId!);
        } on PostgrestException catch (_) {
          customRes = await _supabase
              .from('custom_friends')
              .select('id, name, linked_user_id')
              .eq('user_id', currentUserId!);
        }

        for (final c in customRes) {
          final cfId = c['id'].toString();
          final linkedId = c['linked_user_id']?.toString();

          if (linkedId != null &&
              linkedId.isNotEmpty &&
              acceptedFriendIdSet.contains(linkedId)) {
            // Friend accepted! Migrate all local expenses/settlements/groups
            // into the real user and remove the duplicate name-only entry.
            await _finalizeCustomFriendMerge(cfId, linkedId);
            continue;
          }

          final bool isPendingLink = linkedId != null && linkedId.isNotEmpty;
          customFriends.add({
            'id': cfId,
            'username': null,
            'full_name': c['name'],
            'avatar_url': null,
            'is_custom': true,
            // Keep linked_user_id null until accepted so local expenses &
            // balances stay intact while waiting for the invite to be accepted.
            'linked_user_id': null,
            'pending_link_user_id': isPendingLink ? linkedId : null,
            'link_pending': isPendingLink,
            'shared_source_id': c['shared_source_id']?.toString(),
          });
        }
      } catch (e) {
        LoggerService.warning('Custom friends table query: $e');
      }

      _friends = [...standardFriends, ...customFriends];

      // --- Balances: one shared per-currency calculation (BalanceService)
      // so this list, the friend screen and the home totals always agree.
      // If balances fail to load, keep the last known ones rather than
      // failing the whole list.
      Map<String, Map<String, double>> nets;
      try {
        nets = await BalanceService.instance.fetch(force: true);
      } catch (e) {
        LoggerService.warning('Balances not refreshed: $e');
        nets = BalanceService.instance.nets;
      }
      for (final f in _friends) {
        final id = f['id'].toString();
        _setFriendNets(id, nets[id] ?? const {});
      }

      // Surface every counterparty with a non-zero balance who isn't already in
      // `_friends` so the Friends tab sum always reconciles with Home totals.
      final Set<String> coveredIds = {};
      for (final f in _friends) {
        final fid = f['id']?.toString();
        if (fid != null && fid.isNotEmpty) coveredIds.add(fid);
        final lid = f['linked_user_id']?.toString();
        if (lid != null && lid.isNotEmpty) coveredIds.add(lid);
        final sid = f['shared_source_id']?.toString();
        if (sid != null && sid.isNotEmpty) coveredIds.add(sid);
      }

      final List<String> missingCpIds = [];
      for (final entry in nets.entries) {
        final cpId = entry.key;
        if (cpId.isEmpty || cpId == currentUserId || coveredIds.contains(cpId)) {
          continue;
        }
        if (CurrencyBalances.cleaned(entry.value).isEmpty) continue;
        missingCpIds.add(cpId);
      }

      final List<Map<String, dynamic>> nonFriends = [];
      if (missingCpIds.isNotEmpty) {
        final resolvedProfiles = await _resolveCounterpartyProfiles(missingCpIds);
        for (final cpId in missingCpIds) {
          final cpNets = nets[cpId] ?? const {};
          final prof = resolvedProfiles[cpId];
          final resolvedFriendId = prof?['resolved_friend_id']?.toString();
          if (resolvedFriendId != null &&
              resolvedFriendId.isNotEmpty &&
              _friends.any((f) => f['id'].toString() == resolvedFriendId)) {
            final merged = Map<String, double>.from(
                _friendNets[resolvedFriendId] ?? const {});
            cpNets.forEach((cur, val) => CurrencyBalances.add(merged, cur, val));
            _setFriendNets(resolvedFriendId, merged);
            continue;
          }
          _setFriendNets(cpId, cpNets);
          nonFriends.add({
            'id': cpId,
            'full_name': prof?['full_name'] ?? 'User',
            'username': prof?['username'],
            'avatar_url': prof?['avatar_url'],
            'is_custom': prof?['is_custom'] == true,
            'is_non_friend': true,
            'linked_user_id': prof?['linked_user_id'],
            'shared_source_id': prof?['shared_source_id'],
            'source_group_id': prof?['source_group_id'],
          });
        }
      }
      _nonFriendBalances = nonFriends;

      // --- Fetch Pending Received Requests ---
      final pendingReceivedRes = await _supabase
          .from('friendships')
          .select(
              'id, user_id_1, user_id_2, profiles!user_id_1(id, username, full_name, avatar_url)')
          .eq('user_id_2', currentUserId!)
          .eq('status', 'pending');
      _pendingReceived = pendingReceivedRes.map((req) {
        return {
          'friendship_id': req['id'],
          'sender_profile': req['profiles'],
        };
      }).toList();

      // --- Fetch Pending Sent Requests ---
      final pendingSentRes = await _supabase
          .from('friendships')
          .select(
              'id, user_id_1, user_id_2, profiles!user_id_2(id, username, full_name, avatar_url)')
          .eq('user_id_1', currentUserId!)
          .eq('status', 'pending');
      _pendingSent = pendingSentRes.map((req) {
        return {
          'friendship_id': req['id'],
          'receiver_profile': req['profiles'],
        };
      }).toList();

      _hasFetched = true;
      _isLoading = false;
      final widgetFriends = _friends.map((f) {
        final fid = f['id'].toString();
        final bal = _friendBalances[fid];
        final net = (bal?['youAreOwed'] ?? 0.0) - (bal?['youOwe'] ?? 0.0);
        return {
          ...f,
          'net_balance': net,
          'balance_currency': friendBalanceCurrency(fid),
        };
      }).toList();
      unawaited(WidgetSyncService.instance
          .syncFriends(widgetFriends, CurrencyProvider.homeCode));
      notifyListeners();
    } catch (e) {
      LoggerService.error("Error fetching friends/requests", e);
      _error = friendlyError(e, fallback: "Couldn't load your friends. Please try again.");
      _hasFetched = true;
      _isLoading = false;
      final widgetFriends = _friends.map((f) {
        final fid = f['id'].toString();
        final bal = _friendBalances[fid];
        final net = (bal?['youAreOwed'] ?? 0.0) - (bal?['youOwe'] ?? 0.0);
        return {
          ...f,
          'net_balance': net,
          'balance_currency': friendBalanceCurrency(fid),
        };
      }).toList();
      unawaited(WidgetSyncService.instance
          .syncFriends(widgetFriends, CurrencyProvider.homeCode));
      notifyListeners();
      rethrow; // Not marked fresh, so the next visit retries.
    }
  }

  /// Extracts a username/email from raw text or a friend invite link
  /// (e.g. `io.supabase.shaire://add-friend/ZapLucky` or `@ZapLucky`).
  static String normalizeFriendQuery(String rawInput) {
    var input = rawInput.trim();
    if (input.isEmpty) return '';
    final lower = input.toLowerCase();
    if (lower.startsWith('io.supabase.shaire://add-friend/') ||
        lower.contains('/add-friend/')) {
      final idx = lower.indexOf('/add-friend/');
      input = input.substring(idx + '/add-friend/'.length).trim();
      input = input.split('?').first.split('/').first.trim();
      input = Uri.decodeComponent(input);
    }
    if (input.startsWith('@')) {
      input = input.substring(1).trim();
    }
    return input;
  }

  /// Resolves a user by username or email via SECURITY DEFINER RPC (which can
  /// search both `profiles.username` and `auth.users.email` case-insensitively),
  /// falling back to direct `profiles` lookup if the RPC is not deployed yet.
  Future<Map<String, dynamic>?> _findUserByUsernameOrEmail(String rawInput) async {
    final input = normalizeFriendQuery(rawInput);
    if (input.isEmpty) return null;

    try {
      final rpcRes = await _supabase.rpc(
        'find_user_by_username_or_email',
        params: {'p_query': input},
      );
      if (rpcRes is List && rpcRes.isNotEmpty) {
        return Map<String, dynamic>.from(rpcRes.first as Map);
      } else if (rpcRes is Map && rpcRes.isNotEmpty) {
        return Map<String, dynamic>.from(rpcRes);
      }
      return null;
    } on PostgrestException catch (e) {
      if (!e.message.contains('find_user_by_username_or_email')) {
        LoggerService.warning('find_user RPC error: ${e.message}');
      }
    } catch (e) {
      LoggerService.warning('find_user RPC fallback: $e');
    }

    // Fallback 1: case-insensitive username lookup on profiles
    try {
      final byUsername = await _supabase
          .from('profiles')
          .select('id, username, full_name')
          .ilike('username', input)
          .limit(1);
      if (byUsername.isNotEmpty) {
        return Map<String, dynamic>.from(byUsername.first);
      }
    } catch (_) {}

    // Fallback 2: case-insensitive email lookup on profiles (if column exists)
    try {
      final byEmail = await _supabase
          .from('profiles')
          .select('id, username, full_name')
          .ilike('email', input)
          .limit(1);
      if (byEmail.isNotEmpty) {
        return Map<String, dynamic>.from(byEmail.first);
      }
    } catch (_) {}

    return null;
  }

  static final _uuidRegex = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

  Future<Map<String, Map<String, dynamic>>> _resolveCounterpartyProfiles(
      List<String> ids) async {
    final Map<String, Map<String, dynamic>> out = {};
    final uuidIds = ids.where((id) => _uuidRegex.hasMatch(id)).toSet().toList();
    if (uuidIds.isEmpty) return out;

    try {
      final rpcRes = await _supabase.rpc(
        'get_counterparty_profiles',
        params: {'p_ids': uuidIds},
      );
      if (rpcRes is List) {
        for (final item in rpcRes.whereType<Map>()) {
          final m = Map<String, dynamic>.from(item);
          final id = m['id']?.toString();
          if (id != null && id.isNotEmpty) out[id] = m;
        }
        return out;
      }
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'get_counterparty_profiles')) {
        LoggerService.warning('get_counterparty_profiles failed: ${e.message}');
      }
    } catch (e) {
      LoggerService.warning('get_counterparty_profiles fallback: $e');
    }

    // Fallback when RPC is not deployed: direct queries (subject to RLS).
    try {
      final profs = await _supabase
          .from('profiles')
          .select('id, full_name, username, avatar_url')
          .inFilter('id', uuidIds);
      for (final p in profs) {
        final id = p['id'].toString();
        final uname = p['username']?.toString();
        out[id] = {
          'id': id,
          'full_name': p['full_name'] ?? uname ?? 'User',
          'username': uname,
          'avatar_url': p['avatar_url'],
          'is_custom': uname != null && uname.startsWith('custom_'),
          'linked_user_id': null,
          'shared_source_id': null,
        };
      }
    } catch (_) {}

    final remaining = uuidIds.where((id) => !out.containsKey(id)).toList();
    if (remaining.isNotEmpty) {
      try {
        final cfs = await _supabase
            .from('custom_friends')
            .select('id, name, linked_user_id, shared_source_id')
            .inFilter('id', remaining);
        for (final c in cfs) {
          final id = c['id'].toString();
          out[id] = {
            'id': id,
            'full_name': c['name'] ?? 'Friend',
            'username': null,
            'avatar_url': null,
            'is_custom': true,
            'linked_user_id': c['linked_user_id']?.toString(),
            'shared_source_id': c['shared_source_id']?.toString(),
          };
        }
      } catch (_) {}
    }

    return out;
  }

  /// Connects with [targetUserId]. If both users share a group, mutual accepted
  /// friend, or shared expense (or [targetUserId] already sent a pending
  /// request), connects directly (`status = 'accepted'`) and returns `true`.
  /// Otherwise creates a `'pending'` friend request and returns `false`.
  Future<bool> _sendFriendRequestById(String targetUserId) async {
    if (targetUserId == currentUserId) {
      throw Exception("You cannot send a friend request to yourself.");
    }

    bool connectedDirectly = false;
    bool usedRpc = false;

    try {
      final rpcRes = await _supabase.rpc(
        'connect_with_user',
        params: {'p_target_user_id': targetUserId},
      );
      if (rpcRes is Map) {
        final map = Map<String, dynamic>.from(rpcRes);
        if (map['already_friends'] == true) {
          throw Exception("You are already friends with this user.");
        }
        connectedDirectly = map['direct'] == true || map['status'] == 'accepted';
        usedRpc = true;
      }
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'connect_with_user')) {
        rethrow;
      }
    }

    if (!usedRpc) {
      final existingList = await _supabase
          .from('friendships')
          .select('id, status')
          .or('and(user_id_1.eq.$currentUserId,user_id_2.eq.$targetUserId),and(user_id_1.eq.$targetUserId,user_id_2.eq.$currentUserId)')
          .limit(1);
      final existingFriendship =
          existingList.isNotEmpty ? existingList.first : null;

      if (existingFriendship != null) {
        if (existingFriendship['status'] == 'accepted') {
          throw Exception("You are already friends with this user.");
        } else if (existingFriendship['status'] == 'pending') {
          throw Exception("A friend request already exists with this user.");
        }
      }

      await _supabase.from('friendships').insert({
        'user_id_1': currentUserId,
        'user_id_2': targetUserId,
        'status': 'pending',
      });
    }

    final senderName =
        app_notif.NotificationService.currentUserDisplayName(_supabase);
    await app_notif.NotificationService().notifyUsersBatch(
      recipientUserIds: [targetUserId],
      type: connectedDirectly ? 'friend_accepted' : 'friend_request',
      relatedEntityType: 'friendship',
      contentBuilder: (_) => connectedDirectly
          ? '$senderName added you as a friend'
          : '$senderName sent you a friend request',
    );

    DataCache.instance.invalidate(_cacheKey);
    BalanceService.instance.invalidate();
    await fetchFriendsAndRequests(force: true);
    return connectedDirectly;
  }

  /// Sends a request or connects directly if a mutual connection exists.
  /// Returns `true` when connected immediately without needing acceptance.
  Future<bool> sendFriendRequest(String usernameOrEmail) async {
    if (currentUserId == null) throw Exception("Not logged in");
    if (usernameOrEmail.trim().isEmpty) {
      throw Exception("Username/Email cannot be empty");
    }

    _isLoading = true;
    notifyListeners();

    try {
      final targetUser = await _findUserByUsernameOrEmail(usernameOrEmail);
      if (targetUser == null) {
        throw Exception("User not found.");
      }
      return await _sendFriendRequestById(targetUser['id'] as String);
    } catch (e) {
      LoggerService.error("Error sending friend request", e);
      _isLoading = false;
      notifyListeners();
      rethrow;
    }
  }

  /// Connects directly if a mutual connection exists, otherwise sends a
  /// request to [targetUserId]. Returns `true` when connected immediately.
  Future<bool> sendFriendRequestToUser(String targetUserId) async {
    if (currentUserId == null) throw Exception("Not logged in");
    if (targetUserId.trim().isEmpty) {
      throw Exception("Invalid user ID.");
    }

    _isLoading = true;
    notifyListeners();

    try {
      return await _sendFriendRequestById(targetUserId.trim());
    } catch (e) {
      LoggerService.error("Error sending friend request by ID", e);
      _isLoading = false;
      notifyListeners();
      rethrow;
    }
  }

  /// Adopts a name-only friend from any shared group, event, or expense into
  /// the signed-in user's own friends list (`custom_friends.shared_source_id`).
  Future<Map<String, dynamic>> adoptCustomFriend({
    required String customFriendId,
    required String name,
    int? groupId,
  }) async {
    final uid = currentUserId;
    if (uid == null) throw Exception("Not logged in");

    Map<String, dynamic>? created;
    try {
      final rpcRes = await _supabase.rpc(
        'adopt_custom_friend',
        params: {'p_custom_friend_id': customFriendId},
      );
      created = Map<String, dynamic>.from(rpcRes as Map);
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'adopt_custom_friend')) {
        rethrow;
      }
    }

    if (created == null && groupId != null) {
      try {
        final rpcRes = await _supabase.rpc(
          'adopt_group_custom_friend',
          params: {
            'p_group_id': groupId,
            'p_custom_friend_id': customFriendId,
          },
        );
        created = Map<String, dynamic>.from(rpcRes as Map);
      } on PostgrestException catch (e) {
        if (!ExpenseWriteService.isMissingRpc(e, 'adopt_group_custom_friend')) {
          rethrow;
        }
      }
    }

    if (created == null) {
      final trimmed = name.trim().isEmpty ? 'Friend' : name.trim();
      try {
        final existing = await _supabase
            .from('custom_friends')
            .select()
            .eq('user_id', uid)
            .eq('shared_source_id', customFriendId)
            .maybeSingle();
        if (existing != null) {
          created = Map<String, dynamic>.from(existing);
        } else {
          final inserted = await _supabase
              .from('custom_friends')
              .insert({
                'user_id': uid,
                'name': trimmed,
                'shared_source_id': customFriendId,
              })
              .select()
              .single();
          created = Map<String, dynamic>.from(inserted);
        }
      } on PostgrestException catch (_) {
        final inserted = await _supabase
            .from('custom_friends')
            .insert({'user_id': uid, 'name': trimmed})
            .select()
            .single();
        created = Map<String, dynamic>.from(inserted);
      }
    }

    BalanceService.instance.invalidate();
    DataCache.instance.invalidate('overall_balances');
    DataCache.instance.invalidate(_cacheKey);
    await fetchFriendsAndRequests(force: true);
    return created;
  }

  /// Adopts a name-only friend from a shared group/event into the signed-in
  /// user's own friends list (`custom_friends.shared_source_id`), preserving
  /// history/balances across both views.
  Future<Map<String, dynamic>> adoptGroupCustomFriend({
    required int groupId,
    required String customFriendId,
    required String name,
  }) =>
      adoptCustomFriend(
        customFriendId: customFriendId,
        name: name,
        groupId: groupId,
      );

  Future<void> respondToFriendRequest(int friendshipId, bool accept) async {
    if (currentUserId == null) throw Exception("Not logged in");

    try {
      LoggerService.info("Responding to $friendshipId (accept=$accept)");
      // find the pending request
      final idx = _pendingReceived
          .indexWhere((r) => r['friendship_id'] == friendshipId);
      if (idx < 0) throw Exception("Request not found");
      final req = _pendingReceived[idx];
      final newStatus = accept ? 'accepted' : 'rejected';
      await _supabase.from('friendships').update({'status': newStatus}).eq(
          'id', friendshipId); // use int directly

      _pendingReceived.removeAt(idx);
      if (accept && req['sender_profile'] != null) {
        final senderId = req['sender_profile']['id']?.toString();
        _friends.add({
          'id': senderId,
          'username': req['sender_profile']['username'],
          'full_name': req['sender_profile']['full_name'],
          'avatar_url': req['sender_profile']['avatar_url'],
        });
        if (senderId != null) {
          final myName =
              app_notif.NotificationService.currentUserDisplayName(_supabase);
          app_notif.NotificationService().notifyUsersBatch(
            recipientUserIds: [senderId],
            type: 'friend_accepted',
            relatedEntityType: 'friendship',
            contentBuilder: (_) => '$myName accepted your friend request',
          );
        }
      }

      notifyListeners();
      LoggerService.debug("Notified listeners");

      await Future.delayed(const Duration(milliseconds: 300));
      fetchFriendsAndRequests(force: true);
    } catch (e, st) {
      LoggerService.error("Failed to respond", e, st);
      rethrow;
    }
  }

  Future<void> cancelFriendRequest(int friendshipId) async {
    if (currentUserId == null) throw Exception("Not logged in");
    try {
      String? targetUserId;
      try {
        final existing = await _supabase
            .from('friendships')
            .select('user_id_2')
            .eq('id', friendshipId)
            .maybeSingle();
        targetUserId = existing?['user_id_2']?.toString();
      } catch (_) {}

      final deleted = await _supabase
          .from('friendships')
          .delete()
          .eq('id', friendshipId)
          .eq('user_id_1', currentUserId!)
          .select('id');

      if (deleted.isEmpty) {
        throw Exception(
            'Could not cancel invite (0 rows deleted; check DELETE RLS policy on friendships).');
      }

      if (targetUserId != null && targetUserId.isNotEmpty) {
        try {
          await _supabase
              .from('custom_friends')
              .update({'linked_user_id': null})
              .eq('user_id', currentUserId!)
              .eq('linked_user_id', targetUserId);
        } catch (_) {}
      }

      _pendingSent.removeWhere((r) => r['friendship_id'] == friendshipId);
      DataCache.instance.invalidate(_cacheKey);
      notifyListeners();
      await fetchFriendsAndRequests(force: true);
    } catch (e, st) {
      LoggerService.error("Failed to cancel friend request", e, st);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> addCustomFriend(String name) async {
    if (currentUserId == null) throw Exception("Not logged in");
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw Exception("Please enter a name");

    _isLoading = true;
    notifyListeners();

    try {
      final res = await _supabase
          .from('custom_friends')
          .insert({
            'user_id': currentUserId,
            'name': trimmed,
          })
          .select()
          .single();

      final newFriend = {
        'id': res['id'].toString(),
        'name': trimmed,
        'username': null,
        'avatar_url': null,
        'is_custom': true,
        'linked_user_id': null,
        'isGroup': false,
      };

      await fetchFriendsAndRequests(force: true);
      return newFriend;
    } catch (e) {
      LoggerService.error("Error adding custom friend", e);
      _isLoading = false;
      notifyListeners();
      rethrow;
    }
  }

  /// Migrates all local name-only expenses, settlements, and group memberships
  /// to [targetUserId], then removes the redundant `custom_friends` row.
  Future<void> _finalizeCustomFriendMerge(
      String customFriendId, String targetUserId) async {
    final userId = currentUserId;
    if (userId == null) return;

    try {
      // Anything still kept on this device goes online first, so the
      // reassignment below carries it over with everything else. If that
      // fails, stop: merging now would lose those records.
      if (!await LocalFriendDataUpload.uploadFriend(customFriendId)) {
        LoggerService.warning(
            'Merge of $customFriendId postponed: local records not uploaded yet.');
        return;
      }

      // Migrate any DB rows pointing at customFriendId (both user_id and custom_friend_id)
      try {
        await _supabase
            .from('expense_participants')
            .update({'user_id': targetUserId})
            .eq('user_id', customFriendId);
      } catch (_) {}
      try {
        final cfParts = await _supabase
            .from('expense_participants')
            .select('id, expense_id')
            .eq('custom_friend_id', customFriendId);
        for (final row in cfParts) {
          final rowId = row['id'];
          final eid = row['expense_id'];
          final existingTarget = await _supabase
              .from('expense_participants')
              .select('id')
              .eq('expense_id', eid)
              .eq('user_id', targetUserId)
              .limit(1);
          if (existingTarget.isEmpty) {
            await _supabase
                .from('expense_participants')
                .update({'user_id': targetUserId, 'custom_friend_id': null})
                .eq('id', rowId);
          } else {
            await _supabase
                .from('expense_participants')
                .delete()
                .eq('id', rowId);
          }
        }
      } catch (_) {}
      try {
        await _supabase
            .from('group_members')
            .update({'user_id': targetUserId, 'custom_friend_id': null})
            .eq('custom_friend_id', customFriendId);
      } catch (_) {}
      try {
        await _supabase
            .from('payments')
            .update({'from_user_id': targetUserId})
            .eq('from_user_id', customFriendId);
        await _supabase
            .from('payments')
            .update({'to_user_id': targetUserId})
            .eq('to_user_id', customFriendId);
      } catch (_) {}

      // Remove the now-merged custom_friends row and clear local cache
      await _supabase.from('custom_friends').delete().eq('id', customFriendId);
      await CustomFriendBalanceService.clearFriendData(customFriendId);
      DataCache.instance.invalidate('expenses');
      DataCache.instance.invalidate('overall_balances');
      DataCache.instance.invalidate('groups');
    } catch (e) {
      LoggerService.warning('Error finalizing custom friend merge: $e');
    }
  }

  /// Links a name-only friend to a real Shaire account.
  ///
  /// If you are already accepted friends, merges immediately and returns `true`.
  /// Otherwise sends a pending friend request, keeps local expenses intact, and
  /// returns `false` (auto-merges as soon as they accept).
  Future<bool> linkCustomFriend(
      String customFriendId, String usernameOrEmail) async {
    if (currentUserId == null) throw Exception("Not logged in");
    final input = normalizeFriendQuery(usernameOrEmail);
    if (input.isEmpty) throw Exception("Please enter username, email, or link");

    _isLoading = true;
    notifyListeners();

    try {
      final targetUser = await _findUserByUsernameOrEmail(input);
      if (targetUser == null) {
        throw Exception("No user found with username or email: $input");
      }

      final targetUserId = targetUser['id'] as String;
      if (targetUserId == currentUserId) {
        throw Exception("You cannot link your own account");
      }

      // Check existing friendship status
      final existingList = await _supabase
          .from('friendships')
          .select('id, status')
          .or('and(user_id_1.eq.$currentUserId,user_id_2.eq.$targetUserId),and(user_id_1.eq.$targetUserId,user_id_2.eq.$currentUserId)')
          .limit(1);
      final existingFriendship =
          existingList.isNotEmpty ? existingList.first : null;

      final bool alreadyAccepted =
          existingFriendship != null && existingFriendship['status'] == 'accepted';

      if (alreadyAccepted) {
        await _finalizeCustomFriendMerge(customFriendId, targetUserId);
        await fetchFriendsAndRequests(force: true);
        return true;
      }

      // Not accepted yet: send pending invite (if not already pending) and
      // mark custom_friends.linked_user_id so it auto-merges on acceptance.
      if (existingFriendship == null) {
        await _supabase.from('friendships').insert({
          'user_id_1': currentUserId,
          'user_id_2': targetUserId,
          'status': 'pending',
        });
      } else if (existingFriendship['status'] == 'rejected') {
        await _supabase.from('friendships').update({
          'user_id_1': currentUserId,
          'user_id_2': targetUserId,
          'status': 'pending',
        }).eq('id', existingFriendship['id']);
      }

      await _supabase.from('custom_friends').update({
        'linked_user_id': targetUserId,
      }).eq('id', customFriendId);

      await fetchFriendsAndRequests(force: true);
      return false;
    } catch (e) {
      LoggerService.error("Error linking custom friend", e);
      _isLoading = false;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> _deleteSingleFriendRecord(
    String friendId, {
    bool isCustom = false,
  }) async {
    final uid = currentUserId;
    if (uid == null) throw Exception("Not logged in");

    if (isCustom) {
      await _supabase
          .from('custom_friends')
          .delete()
          .eq('id', friendId)
          .eq('user_id', uid);
      await CustomFriendBalanceService.clearFriendData(friendId);
    } else {
      final deleted = await _supabase
          .from('friendships')
          .delete()
          .or('and(user_id_1.eq.$uid,user_id_2.eq.$friendId),and(user_id_1.eq.$friendId,user_id_2.eq.$uid)')
          .select('id');
      if (deleted.isEmpty) {
        throw Exception(
          'Could not remove friend (0 rows deleted; check DELETE RLS policy on friendships).',
        );
      }
    }
    _friends.removeWhere((f) => f['id'].toString() == friendId);
    _selectedFriendIdsForExpense.remove(friendId);
  }

  Future<void> deleteCustomFriend(String customFriendId) async {
    await deleteFriend(customFriendId, isCustom: true);
  }

  Future<void> deleteFriend(String friendId, {bool isCustom = false}) async {
    if (currentUserId == null) throw Exception("Not logged in");
    try {
      await _deleteSingleFriendRecord(friendId, isCustom: isCustom);
      DataCache.instance.invalidate(_cacheKey);
      BalanceService.instance.invalidate();
      notifyListeners();
      await fetchFriendsAndRequests(force: true);
    } catch (e) {
      LoggerService.error("Error deleting friend", e);
      rethrow;
    }
  }

  Future<int> deleteSelectedFriends(List<Map<String, dynamic>> targets) async {
    if (currentUserId == null) throw Exception("Not logged in");
    if (targets.isEmpty) return 0;

    int removed = 0;
    try {
      for (final f in targets) {
        final fid = f['id'].toString();
        if (fid.isEmpty || fid == selfSelectionId) continue;
        await _deleteSingleFriendRecord(
          fid,
          isCustom: f['is_custom'] == true,
        );
        removed++;
      }
      _selectingFriendsForExpense = false;
      _selectedFriendIdsForExpense.clear();
      DataCache.instance.invalidate(_cacheKey);
      BalanceService.instance.invalidate();
      notifyListeners();
      await fetchFriendsAndRequests(force: true);
      return removed;
    } catch (e) {
      LoggerService.error("Error deleting selected friends", e);
      DataCache.instance.invalidate(_cacheKey);
      BalanceService.instance.invalidate();
      notifyListeners();
      await fetchFriendsAndRequests(force: true);
      rethrow;
    }
  }

  Future<void> renameCustomFriend(String customFriendId, String newName) async {
    if (currentUserId == null) throw Exception("Not logged in");
    try {
      await _supabase
          .from('custom_friends')
          .update({'name': newName.trim()}).eq('id', customFriendId);
      await fetchFriendsAndRequests(force: true);
    } catch (e) {
      LoggerService.error("Error renaming custom friend", e);
      rethrow;
    }
  }

  /// Fetch full friend profile, shared expenses, payments, and pairwise balances
  Future<Map<String, dynamic>> fetchFriendDetailsAndSharedData(
      dynamic friendId) async {
    final userId = currentUserId;
    if (userId == null) throw Exception("Not logged in");

    final friendIdStr = friendId.toString();
    final isUuid = RegExp(
            r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$')
        .hasMatch(friendIdStr);

    // 1. Fetch counterparty profile via SECURITY DEFINER RPC first so shared
    //    group/expense custom friends resolve their real name & aliases cleanly.
    Map<String, dynamic>? profile;
    if (isUuid) {
      final resolved = await _resolveCounterpartyProfiles([friendIdStr]);
      final candidate = resolved[friendIdStr];
      if (candidate != null) {
        profile = Map<String, dynamic>.from(candidate);
      }
    }
    if (profile == null) {
      for (final f in [..._friends, ..._nonFriendBalances]) {
        if (f['id']?.toString() == friendIdStr ||
            f['shared_source_id']?.toString() == friendIdStr) {
          profile = Map<String, dynamic>.from(f);
          break;
        }
      }
    }

    // 2. Fetch shared expenses & settlements (unified via SECURITY DEFINER RPC)
    final List<Map<String, dynamic>> expenses = [];
    final List<Map<String, dynamic>> payments = [];
    // currency -> net (positive: the friend owes you). Never summed across
    // currencies.
    final Map<String, double> netByCurrency = {};
    final String home = CurrencyProvider.homeCode;

    bool isCustomUnlinked = false;
    if (profile?['is_custom'] == true) {
      final candidateLinkedId = profile?['linked_user_id']?.toString();
      if (candidateLinkedId != null && candidateLinkedId.isNotEmpty) {
        final acceptedCheck = await _supabase
            .from('friendships')
            .select('id')
            .or('and(user_id_1.eq.$userId,user_id_2.eq.$candidateLinkedId),and(user_id_1.eq.$candidateLinkedId,user_id_2.eq.$userId)')
            .eq('status', 'accepted')
            .limit(1);
        isCustomUnlinked = acceptedCheck.isEmpty;
      } else {
        isCustomUnlinked = true;
      }
    }

    final friendDisplayName =
        (profile?['full_name'] as String?)?.trim().isNotEmpty == true
            ? profile!['full_name'].toString().trim()
            : (profile?['username']?.toString() ?? 'Friend');
    final targetUserId = isCustomUnlinked
        ? friendIdStr
        : (profile?['linked_user_id'] ?? friendIdStr).toString();
    final Set<int> seenExpenseIds = {};

    void addExpenseRow({
      required int expId,
      required String desc,
      required double amount,
      required double yourShare,
      required double friendShare,
      required double youPaid,
      required double friendPaid,
      required DateTime date,
      required String? creatorName,
      String? explicitPayerName,
      required bool isSettlement,
      required String currency,
      int? groupId,
      String? groupName,
    }) {
      if (expId > 0 && !seenExpenseIds.add(expId)) return;

      double netImpact = 0.0;
      if (youPaid > 0 && friendShare > 0) {
        final coverage =
            amount > 0 ? (youPaid / amount).clamp(0.0, 1.0) : 1.0;
        netImpact += friendShare * coverage;
      }
      if (friendPaid > 0 && yourShare > 0) {
        final coverage =
            amount > 0 ? (friendPaid / amount).clamp(0.0, 1.0) : 1.0;
        netImpact -= yourShare * coverage;
      }
      CurrencyBalances.add(netByCurrency, currency, netImpact);

      if (isSettlement) {
        payments.add({
          'expense_id': expId,
          'from_user_id': youPaid > 0 ? userId : targetUserId,
          'to_user_id': youPaid > 0 ? targetUserId : userId,
          'amount': amount,
          'currency': currency,
          'payment_date': date.toIso8601String(),
          'notes': desc,
        });
      }

      final String payerName;
      if (youPaid > 0.01 && friendPaid > 0.01) {
        payerName = 'You & $friendDisplayName';
      } else if (friendPaid > 0.01) {
        payerName = friendDisplayName;
      } else if (youPaid > 0.01) {
        payerName = 'You';
      } else if (explicitPayerName != null &&
          explicitPayerName.trim().isNotEmpty) {
        payerName = explicitPayerName.trim();
      } else {
        payerName = creatorName ?? 'Unknown';
      }

      String displayDesc = desc;
      if (isSettlement) {
        final noteMatch = RegExp(r'\s*\([^)]+\)\s*$').firstMatch(desc);
        final noteSuffix = noteMatch?.group(0) ?? '';
        if (youPaid > 0.01) {
          displayDesc = 'Settlement — You paid $friendDisplayName$noteSuffix';
        } else if (friendPaid > 0.01) {
          displayDesc = 'Settlement — $friendDisplayName paid you$noteSuffix';
        }
      }

      expenses.add({
        'id': expId,
        'description': displayDesc,
        'amount': amount,
        'date': date,
        'date_iso': date.toIso8601String(),
        'creator_name': creatorName,
        'payer_name': payerName,
        'your_share': yourShare,
        'friend_share': friendShare,
        'you_paid': youPaid,
        'friend_paid': friendPaid,
        'net_impact': netImpact,
        'currency': currency,
        'is_settlement_expense': isSettlement,
        'is_settlement': isSettlement,
        'group_id': groupId,
        'group_name': groupName,
      });
    }

    bool loadedV2 = false;
    if (isUuid) {
      try {
        final v2Res = await _supabase.rpc(
          'get_shared_expenses_v2',
          params: {'p_target_id': targetUserId},
        );
        if (v2Res is List) {
          for (final e in v2Res) {
            final row = Map<String, dynamic>.from(e as Map);
            final expId = (row['id'] as num).toInt();
            final amount = asDouble(row['total_amount']);
            final yourShare = asDouble(row['your_share']);
            final friendShare = asDouble(row['friend_share']);
            final youPaid = asDouble(row['you_paid']);
            final friendPaid = asDouble(row['friend_paid']);
            final isSettlement = Expense.isSettlementRecord(row);
            addExpenseRow(
              expId: expId,
              desc: (row['description'] ?? 'Expense').toString(),
              amount: amount,
              yourShare: yourShare,
              friendShare: friendShare,
              youPaid: youPaid,
              friendPaid: friendPaid,
              date: DateTime.tryParse(row['date']?.toString() ?? '') ??
                  DateTime.now(),
              creatorName: row['creator_name']?.toString(),
              explicitPayerName: row['payer_name']?.toString(),
              isSettlement: isSettlement,
              currency: (row['currency']?.toString() ?? '').isNotEmpty
                  ? row['currency'].toString()
                  : home,
              groupId: (row['group_id'] as num?)?.toInt(),
              groupName: row['group_name']?.toString(),
            );
          }
          loadedV2 = true;
        }
      } on PostgrestException catch (e) {
        if (!ExpenseWriteService.isMissingRpc(e, 'get_shared_expenses_v2')) {
          LoggerService.warning('get_shared_expenses_v2 failed: ${e.message}');
        }
      } catch (e) {
        LoggerService.warning('get_shared_expenses_v2 error: $e');
      }
    }

    if (!isCustomUnlinked) {
      if (!loadedV2) {
      try {
        final expensesRes = await _supabase.rpc(
          'get_shared_expenses',
          params: {
            'p_current_user_id': userId,
            'p_friend_id': targetUserId,
          },
        );

        if (expensesRes is List) {
          // The RPC returns neither kind nor (always) currency; look them
          // up rather than guessing from the description.
          final Map<int, String> currencyById = {};
          final Map<int, String?> kindById = {};
          final rpcIds = <int>[
            for (final e in expensesRes) (e['id'] as num).toInt(),
          ];
          if (rpcIds.isNotEmpty) {
            List<Map<String, dynamic>> rows;
            try {
              rows = await SupabaseBatch.inChunks(
                  rpcIds,
                  (c) => _supabase
                      .from('expenses')
                      .select('id, currency, kind')
                      .inFilter('id', c));
            } on PostgrestException {
              // Database without the kind column yet.
              rows = await SupabaseBatch.inChunks(
                  rpcIds,
                  (c) => _supabase
                      .from('expenses')
                      .select('id, currency')
                      .inFilter('id', c));
            }
            for (final r in rows) {
              final id = (r['id'] as num).toInt();
              currencyById[id] = (r['currency'] ?? home).toString();
              kindById[id] = r['kind']?.toString();
            }
          }
          for (final e in expensesRes) {
            final amount = asDouble(e['total_amount']);
            final yourShare = asDouble(e['your_share']);
            final friendShare = e['friend_share'] != null
                ? asDouble(e['friend_share'])
                : (amount > yourShare ? amount - yourShare : 0.0);
            final youPaid = asDouble(e['you_paid']);
            final friendPaid = asDouble(e['friend_paid']);
            final desc = (e['description'] ?? '').toString();
            final isSettlement = Expense.isSettlementRecord({
              ...Map<String, dynamic>.from(e as Map),
              'kind': kindById[(e['id'] as num).toInt()],
            });
            addExpenseRow(
              expId: (e['id'] as num).toInt(),
              desc: desc,
              amount: amount,
              yourShare: yourShare,
              friendShare: friendShare,
              youPaid: youPaid,
              friendPaid: friendPaid,
              date: DateTime.parse(e['date'] as String),
              creatorName: e['creator_name']?.toString(),
              isSettlement: isSettlement,
              currency: (e['currency']?.toString() ?? '').isNotEmpty
                  ? e['currency'].toString()
                  : (currencyById[(e['id'] as num).toInt()] ?? home),
              groupId: (e['group_id'] as num?)?.toInt(),
              groupName: e['group_name']?.toString(),
            );
          }
        }
      } catch (e) {
        LoggerService.warning('Error fetching shared expenses via rpc: $e');
      }

      // Supplement with any shared expenses (including group expenses or
      // un-migrated custom_friend_id rows) missed by get_shared_expenses.
      try {
        final myPartRows = await _supabase
            .from('expense_participants')
            .select('expense_id, share_amount, paid_amount')
            .eq('user_id', userId);
        final myByExp = <int, Map<String, dynamic>>{
          for (final r in myPartRows)
            (r['expense_id'] as num).toInt(): Map<String, dynamic>.from(r),
        };

        if (myByExp.isNotEmpty) {
          final myExpIds = myByExp.keys.toList();
          final friendPartRows = await _supabase
              .from('expense_participants')
              .select('expense_id, user_id, custom_friend_id, share_amount, paid_amount')
              .inFilter('expense_id', myExpIds)
              .or('user_id.eq.$targetUserId,custom_friend_id.eq.$friendIdStr');

          final Map<int, Map<String, dynamic>> friendByExp = {};
          for (final r in friendPartRows) {
            friendByExp[(r['expense_id'] as num).toInt()] =
                Map<String, dynamic>.from(r);
          }

          final missingExpIds = friendByExp.keys
              .where((id) => !seenExpenseIds.contains(id))
              .toList();

          if (missingExpIds.isNotEmpty) {
            final extraExps = await _supabase
                .from('expenses')
                .select(
                    '*, groups(name), creator:created_by(full_name, username)')
                .inFilter('id', missingExpIds);

            for (final exp in extraExps) {
              final eid = (exp['id'] as num).toInt();
              final myP = myByExp[eid]!;
              final frP = friendByExp[eid]!;
              final amount = asDouble(exp['total_amount']);
              final yourShare = asDouble(myP['share_amount']);
              final friendShare = asDouble(frP['share_amount']);
              final youPaid = asDouble(myP['paid_amount']);
              final friendPaid = asDouble(frP['paid_amount']);
              final desc = (exp['description'] ?? 'Expense').toString();
              final isSettlement = Expense.isSettlementRecord(exp);
              final grp = exp['groups'] as Map<String, dynamic>?;
              final creator = exp['creator'] as Map<String, dynamic>?;
              final cName = (creator?['full_name'] as String?)?.isNotEmpty == true
                  ? creator!['full_name'].toString()
                  : creator?['username']?.toString();

              addExpenseRow(
                expId: eid,
                desc: desc,
                amount: amount,
                yourShare: yourShare,
                friendShare: friendShare,
                youPaid: youPaid,
                friendPaid: friendPaid,
                date: DateTime.tryParse(exp['date']?.toString() ?? '') ??
                    DateTime.now(),
                creatorName: cName,
                isSettlement: isSettlement,
                currency: (exp['currency'] ?? home).toString(),
                groupId: (exp['group_id'] as num?)?.toInt(),
                groupName: grp?['name']?.toString(),
              );
            }
          }
        }
      } catch (e) {
        LoggerService.warning('Direct shared expense supplement skipped: $e');
      }

      // Enrich group_name for RPC-returned expenses that have group_id but no group_name
      }
      final groupIdsToLookup = expenses
          .where((e) => e['group_id'] != null && e['group_name'] == null)
          .map((e) => e['group_id'] as int)
          .toSet()
          .toList();
      if (groupIdsToLookup.isNotEmpty) {
        try {
          final grpRows = await _supabase
              .from('groups')
              .select('id, name')
              .inFilter('id', groupIdsToLookup);
          final grpNames = <int, String>{
            for (final g in grpRows)
              (g['id'] as num).toInt(): (g['name'] ?? 'Group').toString(),
          };
          for (final e in expenses) {
            final gid = e['group_id'] as int?;
            if (gid != null && e['group_name'] == null) {
              e['group_name'] = grpNames[gid];
            }
          }
        } catch (_) {}
      }

      await _hydrateThirdPartyPayers(expenses, userId);

      // 3. Fetch payments & include them in the unified timeline
      try {
        final paymentsRes = await PaymentService().fetchPaymentsBetweenUsers(
          userId,
          targetUserId,
        );
        for (final p in paymentsRes) {
          final pAmt = asDouble(p['amount']);
          final fromMe = p['from_user_id'] == userId;
          final pCurrency = (p['currency']?.toString() ?? '').isNotEmpty
              ? p['currency'].toString()
              : home;
          CurrencyBalances.add(netByCurrency, pCurrency, fromMe ? pAmt : -pAmt);
          payments.add(Map<String, dynamic>.from(p));

          final pDate =
              DateTime.tryParse(p['payment_date']?.toString() ?? '') ??
                  DateTime.now();
          final note = p['notes']?.toString().trim();
          final desc = (note != null && note.isNotEmpty)
              ? 'Settlement — $note'
              : (fromMe
                  ? 'Settlement — You paid $friendDisplayName'
                  : 'Settlement — $friendDisplayName paid you');
          expenses.add({
            'id': 0,
            'payment_id': p['id'],
            'description': desc,
            'amount': pAmt,
            'date': pDate,
            'date_iso': pDate.toIso8601String(),
            'creator_name': fromMe ? 'You' : friendDisplayName,
            'payer_name': fromMe ? 'You' : friendDisplayName,
            'your_share': 0.0,
            'friend_share': 0.0,
            'you_paid': fromMe ? pAmt : 0.0,
            'friend_paid': fromMe ? 0.0 : pAmt,
            'net_impact': fromMe ? pAmt : -pAmt,
            'currency': pCurrency,
            'is_settlement': true,
            'is_payment_record': true,
          });
        }
      } catch (e) {
        LoggerService.warning('Error fetching payments between users: $e');
      }
    } else {
      // Unlinked custom friend: online rows come from get_shared_expenses_v2 above
      // when available; otherwise fall back to direct participant lookup, then
      // overlay any un-uploaded local offline entries.
      final Set<int> seenOnlineIds = {...seenExpenseIds};
      if (!loadedV2) {
      final String? sharedSourceId = profile?['shared_source_id']?.toString();
      final List<String> customTargetIds = {
        friendIdStr,
        if (sharedSourceId != null && sharedSourceId.isNotEmpty)
          sharedSourceId,
      }.toList();
      final String orFilter = customTargetIds
          .expand((id) => ['custom_friend_id.eq.$id', 'user_id.eq.$id'])
          .join(',');
      try {
        final cfPartRows = await _supabase
            .from('expense_participants')
            .select('expense_id, share_amount, paid_amount')
            .or(orFilter);
        final cfByExp = <int, Map<String, dynamic>>{};
        for (final r in cfPartRows) {
          final eid = (r['expense_id'] as num).toInt();
          // Avoid double counting if both rows somehow exist on the same expense.
          cfByExp.putIfAbsent(eid, () => Map<String, dynamic>.from(r));
        }
        if (cfByExp.isNotEmpty) {
          final expIds = cfByExp.keys.toList();
          final myPartRows = await _supabase
              .from('expense_participants')
              .select('expense_id, share_amount, paid_amount')
              .eq('user_id', userId)
              .inFilter('expense_id', expIds);
          final myByExp = <int, Map<String, dynamic>>{
            for (final r in myPartRows)
              (r['expense_id'] as num).toInt(): Map<String, dynamic>.from(r),
          };
          final expRows = await _supabase
              .from('expenses')
              .select('*, groups(name)')
              .inFilter('id', expIds);
          for (final exp in expRows) {
            final eid = (exp['id'] as num).toInt();
            seenOnlineIds.add(eid);
            final frP = cfByExp[eid]!;
            final myP = myByExp[eid];
            final amount = asDouble(exp['total_amount']);
            final friendShare = asDouble(frP['share_amount']);
            final friendPaid = asDouble(frP['paid_amount']);
            final yourShare = myP != null ? asDouble(myP['share_amount']) : 0.0;
            final youPaid = myP != null ? asDouble(myP['paid_amount']) : 0.0;

            double netImpact = 0.0;
            if (youPaid > 0 && friendShare > 0) {
              final cov = amount > 0 ? (youPaid / amount).clamp(0.0, 1.0) : 1.0;
              netImpact += friendShare * cov;
            }
            if (friendPaid > 0 && yourShare > 0) {
              final cov = amount > 0 ? (friendPaid / amount).clamp(0.0, 1.0) : 1.0;
              netImpact -= yourShare * cov;
            }
            final expCurrency = (exp['currency'] ?? home).toString();
            CurrencyBalances.add(netByCurrency, expCurrency, netImpact);

            final grp = exp['groups'] as Map<String, dynamic>?;
            final dt = DateTime.tryParse(exp['date']?.toString() ?? '') ??
                DateTime.now();
            final payerName = (youPaid > 0.01 && friendPaid > 0.01)
                ? 'You & $friendDisplayName'
                : (friendPaid > 0.01
                    ? friendDisplayName
                    : (youPaid > 0.01 ? 'You' : 'Unknown'));

            expenses.add({
              'id': eid,
              'description': (exp['description'] ?? 'Expense').toString(),
              'amount': amount,
              'date': dt,
              'date_iso': dt.toIso8601String(),
              'creator_name': payerName,
              'payer_name': payerName,
              'your_share': yourShare,
              'friend_share': friendShare,
              'you_paid': youPaid,
              'friend_paid': friendPaid,
              'net_impact': netImpact,
              'currency': expCurrency,
              'is_settlement': Expense.isSettlementRecord(exp),
              'group_id': (exp['group_id'] as num?)?.toInt(),
              'group_name': grp?['name']?.toString(),
            });
          }
          await _hydrateThirdPartyPayers(expenses, userId);
        }
      } catch (e) {
        LoggerService.warning('Online custom friend expenses skipped: $e');
      }
      }

      final customExpenses =
          await CustomFriendBalanceService.getExpenses(friendIdStr);
      if (seenOnlineIds.isEmpty) {
        final customBal =
            await CustomFriendBalanceService.getBalance(friendIdStr);
        CurrencyBalances.add(netByCurrency, home,
            (customBal['youAreOwed'] ?? 0.0) - (customBal['youOwe'] ?? 0.0));
      }

      for (final ce in customExpenses) {
        final eid = (ce['expense_id'] as num?)?.toInt() ?? 0;
        if (eid > 0 && seenOnlineIds.contains(eid)) continue;
        final totalAmt = (ce['total_amount'] as num?)?.toDouble() ?? 0.0;
        final paidByYou = ce['paid_by_you'] == true;
        final isSettlement = ce['is_settlement'] == true;
        final friendShare = (ce['friend_share'] as num?)?.toDouble() ?? 0.0;
        final yourShare = (ce['your_share'] as num?)?.toDouble() ?? 0.0;
        final netImpact = isSettlement
            ? (paidByYou ? totalAmt : -totalAmt)
            : (paidByYou ? friendShare : -yourShare);
        if (seenOnlineIds.isNotEmpty) {
          CurrencyBalances.add(netByCurrency, home, netImpact);
        }
        final dateIso = ce['date']?.toString() ?? DateTime.now().toIso8601String();
        final dt = DateTime.tryParse(dateIso) ?? DateTime.now();
        expenses.add({
          'id': eid,
          'description': ce['description'] ?? 'Expense',
          'amount': totalAmt,
          'date': dt,
          'date_iso': dateIso,
          'creator_name': paidByYou ? 'You' : friendDisplayName,
          'payer_name': paidByYou ? 'You' : friendDisplayName,
          'your_share': yourShare,
          'friend_share': friendShare,
          'you_paid': paidByYou ? totalAmt : 0.0,
          'friend_paid': !paidByYou ? totalAmt : 0.0,
          'net_impact': netImpact,
          'currency': home,
          'is_settlement': isSettlement,
        });
      }
    }

    expenses.sort((a, b) => (b['date'] as DateTime).compareTo(a['date'] as DateTime));

    // The headline comes from the same per-person balances as the friends
    // list and home totals, so all three always agree; the rows above
    // explain it.
    try {
      final allBalances = await BalanceService.instance.fetch(force: true);
      final candidates = <String>[
        if (profile?['resolved_friend_id'] != null)
          profile!['resolved_friend_id'].toString(),
        targetUserId,
        friendIdStr,
        if (profile?['shared_source_id'] != null)
          profile!['shared_source_id'].toString(),
      ];
      Map<String, double>? shared;
      for (final k in candidates) {
        if (k.isEmpty) continue;
        final match = allBalances[k];
        if (match != null) {
          shared = match;
          break;
        }
      }
      if (shared != null) {
        netByCurrency
          ..clear()
          ..addAll(shared);
      }
    } catch (e) {
      LoggerService.warning('Shared balance unavailable, using rows: $e');
    }

    _setFriendNets(friendId.toString(), netByCurrency);
    final nets = _friendNets[friendId.toString()]!;
    final currency = _friendBalanceCurrency[friendId.toString()]!;
    final net = nets[currency] ?? 0.0;

    return {
      'profile': profile,
      'expenses': expenses,
      'payments': payments,
      // Headline balance, in `currency`; `nets` has every currency.
      'currency': currency,
      'nets': nets,
      'netBalance': net,
      'youAreOwed': net > 0 ? net : 0.0,
      'youOwe': net < 0 ? -net : 0.0,
    };
  }

  // ── Realtime invalidation ────────────────────────────────────────────────

  /// Resolves actual payer names for expenses paid by a 3rd party
  /// (where neither `you_paid` nor `friend_paid` > 0).
  Future<void> _hydrateThirdPartyPayers(
    List<Map<String, dynamic>> expenses,
    String userId,
  ) async {
    final thirdPartyExpIds = expenses
        .where((e) =>
            (e['id'] as int) > 0 &&
            e['is_settlement'] != true &&
            ((e['you_paid'] as num?)?.toDouble() ?? 0.0) <= 0.01 &&
            ((e['friend_paid'] as num?)?.toDouble() ?? 0.0) <= 0.01)
        .map((e) => e['id'] as int)
        .toList();
    if (thirdPartyExpIds.isEmpty) return;

    try {
      final payerRows = await _supabase
          .from('expense_participants')
          .select('expense_id, user_id, custom_friend_id, paid_amount')
          .inFilter('expense_id', thirdPartyExpIds)
          .gt('paid_amount', 0.01);
      final uids = payerRows
          .map((r) => r['user_id']?.toString())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final cfIds = payerRows
          .map((r) => r['custom_friend_id']?.toString())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      final Map<String, String> pNames = {};
      if (uids.isNotEmpty) {
        final profs = await _supabase
            .from('profiles')
            .select('id, full_name, username')
            .inFilter('id', uids);
        for (final p in profs) {
          final fn = (p['full_name'] as String?)?.trim();
          final un = (p['username'] as String?)?.trim();
          pNames[p['id'].toString()] = (fn != null && fn.isNotEmpty)
              ? fn
              : (un != null && un.isNotEmpty ? un : 'Someone');
        }
      }
      if (cfIds.isNotEmpty) {
        final cfs = await _supabase
            .from('custom_friends')
            .select('id, name')
            .inFilter('id', cfIds);
        for (final c in cfs) {
          pNames['cf:${c['id']}'] = (c['name'] ?? 'Someone').toString().trim();
        }
      }
      final Map<int, List<String>> resolvedByExp = {};
      for (final r in payerRows) {
        final eid = (r['expense_id'] as num).toInt();
        final uid = r['user_id']?.toString();
        final cfId = r['custom_friend_id']?.toString();
        final label = uid != null && uid.isNotEmpty
            ? (uid == userId ? 'You' : (pNames[uid] ?? 'Someone'))
            : (cfId != null && cfId.isNotEmpty
                ? (pNames['cf:$cfId'] ?? 'Someone')
                : 'Someone');
        final list = resolvedByExp.putIfAbsent(eid, () => []);
        if (!list.contains(label)) list.add(label);
      }
      for (final e in expenses) {
        final names = resolvedByExp[e['id']];
        if (names != null && names.isNotEmpty) {
          e['payer_name'] = names.length == 1
              ? names.first
              : (names.length == 2
                  ? '${names[0]} & ${names[1]}'
                  : '${names.length} people');
        }
      }
    } catch (e) {
      LoggerService.warning('Third-party payer lookup skipped: $e');
    }
  }

  StreamSubscription<String>? _realtimeSub;

  StreamSubscription<String?>? _sessionSub;

  /// Drops everything belonging to the previous account.
  void _resetForNewUser() {
    _friends = [];
    _nonFriendBalances = [];
    _pendingReceived = [];
    _pendingSent = [];
    _friendBalances.clear();
    _friendNets.clear();
    _friendBalanceCurrency.clear();
    _hasFetched = false;
    _error = null;
    _selectingFriendsForExpense = false;
    _selectedFriendIdsForExpense.clear();
    notifyListeners();
  }

  FriendProvider() {
    _sessionSub =
        SessionService.instance.userChanged.listen((_) => _resetForNewUser());
    _realtimeSub = RealtimeService.instance.changes.listen((table) {
      if (const {
        'friendships',
        'custom_friends',
        'profiles',
        'payments',
        'expenses',
        'expense_participants',
      }.contains(table)) {
        BalanceService.instance.invalidate();
        fetchFriendsAndRequests(force: true);
      }
    });
  }

  @override
  void dispose() {
    _realtimeSub?.cancel();
    _sessionSub?.cancel();
    super.dispose();
  }
}
