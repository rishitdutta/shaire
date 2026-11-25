import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/notifications.dart' as app_notif;
import '../database/payment.dart';
import '../services/data_cache.dart';
import '../services/logger_service.dart';
import '../services/realtime_service.dart';
import '../services/custom_friend_balance_service.dart';

class FriendProvider with ChangeNotifier {
  final SupabaseClient _supabase = Supabase.instance.client;

  List<Map<String, dynamic>> _friends = [];
  List<Map<String, dynamic>> _pendingReceived = [];
  List<Map<String, dynamic>> _pendingSent = [];
  final Map<String, Map<String, double>> _friendBalances = {};
  bool _isLoading = false;
  bool _hasFetched = false;
  String? _error;

  List<Map<String, dynamic>> get friends => _friends;
  List<Map<String, dynamic>> get pendingReceived => _pendingReceived;
  List<Map<String, dynamic>> get pendingSent => _pendingSent;
  Map<String, Map<String, double>> get friendBalances => _friendBalances;
  bool get isLoading => _isLoading || !_hasFetched;
  String? get error => _error;

  String? get currentUserId => _supabase.auth.currentUser?.id;

  static double _toDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString()) ?? 0.0;
  }





  Future<Map<String, double>> getFriendBalance(String friendId) async {
    if (currentUserId == null) return {'youOwe': 0.0, 'youAreOwed': 0.0};

    try {
      final expensesRes = await _supabase.rpc(
        'get_shared_expenses',
        params: {
          'p_current_user_id': currentUserId,
          'p_friend_id': friendId,
        },
      );

      final paymentsRes = await PaymentService()
          .fetchPaymentsBetweenUsers(currentUserId!, friendId);

      double expensesYouOwe = 0.0;
      double expensesYouAreOwed = 0.0;

      for (final e in expensesRes) {
        final amount = _toDouble(e['total_amount']);
        final yourShare = _toDouble(e['your_share']);
        final friendShare = e['friend_share'] != null
            ? _toDouble(e['friend_share'])
            : (amount > yourShare ? amount - yourShare : 0.0);
        final youPaid = _toDouble(e['you_paid']);
        final friendPaid = _toDouble(e['friend_paid']);

        if (youPaid > 0 && friendShare > 0) {
          final coverage =
              amount > 0 ? (youPaid / amount).clamp(0.0, 1.0) : 1.0;
          expensesYouAreOwed += friendShare * coverage;
        }
        if (friendPaid > 0 && yourShare > 0) {
          final coverage =
              amount > 0 ? (friendPaid / amount).clamp(0.0, 1.0) : 1.0;
          expensesYouOwe += yourShare * coverage;
        }
      }

      double paidToFriend = 0.0;
      double receivedFromFriend = 0.0;
      for (final p in paymentsRes) {
        final amt = p['amount'] is num ? (p['amount'] as num).toDouble() : (double.tryParse(p['amount'].toString()) ?? 0.0);
        if (p['from_user_id'] == currentUserId) {
          paidToFriend += amt;
        } else {
          receivedFromFriend += amt;
        }
      }

      final net = (expensesYouAreOwed - expensesYouOwe) +
          (paidToFriend - receivedFromFriend);
      final bal = {
        'youOwe': net < 0 ? net.abs() : 0.0,
        'youAreOwed': net > 0 ? net : 0.0,
      };
      _friendBalances[friendId] = bal;
      return bal;
    } catch (e) {
      LoggerService.error('Error getting friend balance', e);
      final fallback = {'youOwe': 0.0, 'youAreOwed': 0.0};
      _friendBalances[friendId] = fallback;
      return fallback;
    }
  }

  static const String _cacheKey = 'friends_and_requests';

  /// Cached list load — `force` only after real mutations/pull-to-refresh.
  Future<void> fetchFriendsAndRequests({bool force = false}) async {
    await DataCache.instance.fetch(
      _cacheKey,
      ttl: const Duration(seconds: 45),
      force: force,
      fetch: _fetchFriendsAndRequestsFromNetwork,
    );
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
        final customRes = await _supabase
            .from('custom_friends')
            .select('id, name, linked_user_id')
            .eq('user_id', currentUserId!);

        for (final c in (customRes as List)) {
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
          });
        }
      } catch (e) {
        LoggerService.warning('Custom friends table query: $e');
      }

      _friends = [...standardFriends, ...customFriends];

      // --- Batch Pre-fetch Balances (1 RPC instead of N+1 queries) ---
      if (friendIds.isNotEmpty) {
        bool batchLoaded = false;
        try {
          final rpcRows = await _supabase.rpc('get_all_friend_balances');
          if (rpcRows is List) {
            for (final id in friendIds) {
              _friendBalances[id] = {'youOwe': 0.0, 'youAreOwed': 0.0};
            }
            for (final row in rpcRows) {
              final map = Map<String, dynamic>.from(row as Map);
              final fid = map['friend_id']?.toString();
              if (fid == null) continue;
              final net = _toDouble(map['net_balance']);
              _friendBalances[fid] = {
                'youOwe': net < -0.01 ? -net : 0.0,
                'youAreOwed': net > 0.01 ? net : 0.0,
              };
            }
            batchLoaded = true;
          }
        } on PostgrestException catch (e) {
          if (!e.message.contains('get_all_friend_balances')) {
            LoggerService.warning('get_all_friend_balances RPC: ${e.message}');
          }
        } catch (e) {
          LoggerService.warning('get_all_friend_balances fallback: $e');
        }
        if (!batchLoaded) {
          await Future.wait(friendIds.map((id) => getFriendBalance(id)));
        }
      }
      for (final c in customFriends) {
        _friendBalances[c['id']] =
            await CustomFriendBalanceService.getBalance(c['id'].toString());
      }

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
      notifyListeners();
    } catch (e) {
      LoggerService.error("Error fetching friends/requests", e);
      _error = "Failed to load friends data: ${e.toString()}";
      _hasFetched = true;
      _isLoading = false;
      notifyListeners();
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

  Future<void> sendFriendRequest(String usernameOrEmail) async {
    if (currentUserId == null) throw Exception("Not logged in");
    if (usernameOrEmail.trim().isEmpty) {
      throw Exception("Username/Email cannot be empty");
    }

    _isLoading = true;
    notifyListeners();

    try {
      // 1. Find the target user's ID
      final targetUser = await _findUserByUsernameOrEmail(usernameOrEmail);
      if (targetUser == null) {
        throw Exception("User not found.");
      }
      final targetUserId = targetUser['id'] as String;

      if (targetUserId == currentUserId) {
        throw Exception("You cannot send a friend request to yourself.");
      }

      // 2. Check if friendship already exists (any status)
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
        // Potentially handle 'rejected' case if needed (e.g., allow resending after a while)
      }

      // 3. Insert new friendship request
      await _supabase.from('friendships').insert({
        'user_id_1': currentUserId,
        'user_id_2': targetUserId,
        'status': 'pending',
      });
      final senderName =
          app_notif.NotificationService.currentUserDisplayName(_supabase);
      await app_notif.NotificationService().notifyUsersBatch(
        recipientUserIds: [targetUserId],
        type: 'friend_request',
        relatedEntityType: 'friendship',
        contentBuilder: (_) => '$senderName sent you a friend request',
      );

      // 4. Refresh data
      await fetchFriendsAndRequests(
          force: true); // This handles loading state and notifyListeners
    } catch (e) {
      LoggerService.error("Error sending friend request", e);
      _isLoading = false; // Ensure loading is reset on error
      notifyListeners();
      rethrow; // Re-throw the exception to be caught in the UI
    }
  }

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
      await _supabase
          .from('friendships')
          .delete()
          .eq('id', friendshipId)
          .eq('user_id_1', currentUserId!);
      _pendingSent.removeWhere((r) => r['friendship_id'] == friendshipId);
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
      final localRecords =
          await CustomFriendBalanceService.getExpenses(customFriendId);

      for (final rec in localRecords) {
        final isSettlement = rec['is_settlement'] == true;
        final expId = (rec['expense_id'] as num?)?.toInt() ?? 0;
        final totalAmount = _toDouble(rec['total_amount']);
        final friendShare = _toDouble(rec['friend_share']);
        final yourShare = _toDouble(rec['your_share']);
        final paidByYou = rec['paid_by_you'] == true;
        final desc = (rec['description'] ?? 'Expense').toString();
        final dateStr =
            (rec['date'] ?? DateTime.now().toIso8601String()).toString();

        if (isSettlement && totalAmount > 0) {
          try {
            final fromId = paidByYou ? userId : targetUserId;
            final toId = paidByYou ? targetUserId : userId;
            final expRow = await _supabase
                .from('expenses')
                .insert({
                  'description': desc,
                  'total_amount': totalAmount,
                  'currency': 'INR',
                  'date': dateStr,
                  'created_by': userId,
                  'split_type': 'settlement',
                  'category_id': 7,
                  'created_at': dateStr,
                  'updated_at': dateStr,
                })
                .select('id')
                .single();
            final newExpId = (expRow['id'] as num).toInt();
            await _supabase.from('expense_participants').insert([
              {
                'expense_id': newExpId,
                'user_id': fromId,
                'share_amount': 0.0,
                'paid_amount': totalAmount,
                'settled': true,
              },
              {
                'expense_id': newExpId,
                'user_id': toId,
                'share_amount': totalAmount,
                'paid_amount': 0.0,
                'settled': true,
              },
            ]);
          } catch (e) {
            LoggerService.warning('Could not migrate local settlement: $e');
          }
        } else if (expId > 0 && totalAmount > 0) {
          try {
            final existingParts = await _supabase
                .from('expense_participants')
                .select('user_id')
                .eq('expense_id', expId);
            final existingUids =
                existingParts.map((p) => p['user_id'].toString()).toSet();

            final rowsToInsert = <Map<String, dynamic>>[];
            if (!existingUids.contains(userId)) {
              rowsToInsert.add({
                'expense_id': expId,
                'user_id': userId,
                'share_amount': yourShare,
                'paid_amount': paidByYou ? totalAmount : 0.0,
                'settled': false,
              });
            }
            if (!existingUids.contains(targetUserId)) {
              rowsToInsert.add({
                'expense_id': expId,
                'user_id': targetUserId,
                'share_amount': friendShare,
                'paid_amount': paidByYou ? 0.0 : totalAmount,
                'settled': false,
              });
            }
            if (rowsToInsert.isNotEmpty) {
              await _supabase
                  .from('expense_participants')
                  .insert(rowsToInsert);
            }
          } catch (e) {
            LoggerService.warning(
                'Could not migrate local expense $expId participants: $e');
          }
        }
      }

      // Migrate any DB rows pointing at customFriendId
      try {
        await _supabase
            .from('expense_participants')
            .update({'user_id': targetUserId})
            .eq('user_id', customFriendId);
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

  Future<void> deleteCustomFriend(String customFriendId) async {
    if (currentUserId == null) throw Exception("Not logged in");
    try {
      await _supabase.from('custom_friends').delete().eq('id', customFriendId);
      await CustomFriendBalanceService.clearFriendData(customFriendId);
      await fetchFriendsAndRequests(force: true);
    } catch (e) {
      LoggerService.error("Error deleting custom friend", e);
      rethrow;
    }
  }

  Future<void> deleteFriend(String friendId, {bool isCustom = false}) async {
    if (currentUserId == null) throw Exception("Not logged in");
    if (isCustom) {
      await deleteCustomFriend(friendId);
      return;
    }
    try {
      await _supabase.from('friendships').delete().or(
          'and(user_id_1.eq.$currentUserId,user_id_2.eq.$friendId),and(user_id_1.eq.$friendId,user_id_2.eq.$currentUserId)');
      await fetchFriendsAndRequests(force: true);
    } catch (e) {
      LoggerService.error("Error deleting friend", e);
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

    // 1. Fetch friend profile
    Map<String, dynamic>? profile;
    if (isUuid) {
      try {
        final profileRes = await _supabase
            .from('profiles')
            .select('full_name, username, avatar_url')
            .eq('id', friendId)
            .maybeSingle();

        if (profileRes != null) {
          profile = {
            'id': friendIdStr,
            'full_name': profileRes['full_name'],
            'username': profileRes['username'],
            'avatar_url': profileRes['avatar_url'],
            'is_custom': false,
            'linked_user_id': null,
          };
        }
      } catch (e) {
        LoggerService.warning('Error fetching profile for $friendId: $e');
      }
    }

    if (profile == null) {
      try {
        final customRes = await _supabase
            .from('custom_friends')
            .select('id, name, linked_user_id')
            .eq('id', friendId)
            .maybeSingle();
        if (customRes != null) {
          profile = {
            'id': customRes['id'].toString(),
            'full_name': customRes['name'],
            'username': null,
            'avatar_url': null,
            'is_custom': true,
            'linked_user_id': customRes['linked_user_id']?.toString(),
          };
        }
      } catch (e) {
        LoggerService.warning('Error fetching custom friend for $friendId: $e');
      }
    }

    // 2. Fetch shared expenses via RPC (only if not an unlinked custom friend)
    final List<Map<String, dynamic>> expenses = [];
    final List<Map<String, dynamic>> payments = [];
    double expensesYouOwe = 0.0;
    double expensesYouAreOwed = 0.0;
    double paidToFriend = 0.0;
    double receivedFromFriend = 0.0;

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

    if (!isCustomUnlinked) {
      final targetUserId = profile?['linked_user_id'] ?? friendId;
      try {
        final expensesRes = await _supabase.rpc(
          'get_shared_expenses',
          params: {
            'p_current_user_id': userId,
            'p_friend_id': targetUserId,
          },
        );

        if (expensesRes is List) {
          for (final e in expensesRes) {
            final amount = _toDouble(e['total_amount']);
            final yourShare = _toDouble(e['your_share']);
            final friendShare = e['friend_share'] != null
                ? _toDouble(e['friend_share'])
                : (amount > yourShare ? amount - yourShare : 0.0);
            final youPaid = _toDouble(e['you_paid']);
            final friendPaid = _toDouble(e['friend_paid']);
            final desc = (e['description'] ?? '').toString();
            final isSettlement = e['split_type'] == 'settlement' ||
                desc.startsWith('Settlement — ');

            if (youPaid > 0 && friendShare > 0) {
              final coverage =
                  amount > 0 ? (youPaid / amount).clamp(0.0, 1.0) : 1.0;
              expensesYouAreOwed += friendShare * coverage;
            }
            if (friendPaid > 0 && yourShare > 0) {
              final coverage =
                  amount > 0 ? (friendPaid / amount).clamp(0.0, 1.0) : 1.0;
              expensesYouOwe += yourShare * coverage;
            }

            if (isSettlement) {
              payments.add({
                'expense_id': e['id'],
                'from_user_id': youPaid > 0 ? userId : targetUserId.toString(),
                'to_user_id': youPaid > 0 ? targetUserId.toString() : userId,
                'amount': amount,
                'payment_date': e['date'],
                'notes': desc,
              });
            }

            expenses.add({
              'id': (e['id'] as num).toInt(),
              'description': desc,
              'amount': amount,
              'date': DateTime.parse(e['date'] as String),
              'creator_name': e['creator_name'],
              'your_share': yourShare,
              'you_paid': youPaid,
              'friend_paid': friendPaid,
              'is_settlement_expense': isSettlement,
            });
          }
        }
      } catch (e) {
        LoggerService.warning('Error fetching shared expenses via rpc: $e');
      }

      // 3. Fetch payments
      try {
        final paymentsRes = await PaymentService().fetchPaymentsBetweenUsers(
          userId,
          targetUserId.toString(),
        );
        for (final p in paymentsRes) {
          final pAmt = _toDouble(p['amount']);
          if (p['from_user_id'] == userId) {
            paidToFriend += pAmt;
          } else {
            receivedFromFriend += pAmt;
          }
          payments.add(Map<String, dynamic>.from(p));
        }
      } catch (e) {
        LoggerService.warning('Error fetching payments between users: $e');
      }
    }

    if (expenses.isEmpty) {
      final customExpenses =
          await CustomFriendBalanceService.getExpenses(friendIdStr);
      final customBal =
          await CustomFriendBalanceService.getBalance(friendIdStr);
      expensesYouAreOwed += customBal['youAreOwed'] ?? 0.0;
      expensesYouOwe += customBal['youOwe'] ?? 0.0;

      for (final ce in customExpenses) {
        expenses.add({
          'id': ce['expense_id'] ?? 0,
          'description': ce['description'] ?? 'Expense',
          'amount': (ce['total_amount'] as num?)?.toDouble() ?? 0.0,
          'date': ce['date'] != null
              ? DateTime.tryParse(ce['date'] as String) ?? DateTime.now()
              : DateTime.now(),
          'creator_name': ce['paid_by_you'] == true
              ? 'You'
              : (profile?['full_name'] ?? 'Friend'),
          'your_share': (ce['your_share'] as num?)?.toDouble() ?? 0.0,
          'you_paid': ce['paid_by_you'] == true
              ? (ce['total_amount'] as num?)?.toDouble() ?? 0.0
              : 0.0,
          'friend_paid': ce['paid_by_you'] != true
              ? (ce['total_amount'] as num?)?.toDouble() ?? 0.0
              : 0.0,
          'is_settlement': ce['is_settlement'] == true,
        });
      }
    }

    final net = (expensesYouAreOwed - expensesYouOwe) +
        (paidToFriend - receivedFromFriend);
    final youAreOwed = net > 0 ? net : 0.0;
    final youOwe = net < 0 ? net.abs() : 0.0;

    _friendBalances[friendId.toString()] = {
      'youOwe': youOwe,
      'youAreOwed': youAreOwed,
    };

    return {
      'profile': profile,
      'expenses': expenses,
      'payments': payments,
      'netBalance': net,
      'youAreOwed': youAreOwed,
      'youOwe': youOwe,
    };
  }

  // ── Realtime invalidation ────────────────────────────────────────────────

  StreamSubscription<String>? _realtimeSub;

  FriendProvider() {
    _realtimeSub = RealtimeService.instance.changes.listen((table) {
      if (const {
        'friendships',
        'custom_friends',
        'profiles',
        'balances',
        'payments',
        'expenses',
        'expense_participants',
      }.contains(table)) {
        fetchFriendsAndRequests(force: true);
      }
    });
  }

  @override
  void dispose() {
    _realtimeSub?.cancel();
    super.dispose();
  }
}
