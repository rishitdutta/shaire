import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/expense.dart';
import '../database/notifications.dart' as app_notif;
import '../services/custom_friend_balance_service.dart';
import '../providers/currency_provider.dart';
import '../services/data_cache.dart';
import '../services/expense_write_service.dart';
import '../services/money.dart';
import '../services/num_parse.dart';
import '../services/debt_simplification_service.dart';
import '../services/logger_service.dart';
import '../services/realtime_service.dart';
import '../services/session_service.dart';
import '../services/friendly_error.dart';

class GroupProvider with ChangeNotifier {
  final SupabaseClient _supabase = Supabase.instance.client;

  List<Map<String, dynamic>> _groups = [];
  bool _isLoading = false;
  bool _hasFetched = false;
  String? _error;

  List<Map<String, dynamic>> get groups => _groups;
  bool get isLoading => _isLoading || !_hasFetched;
  String? get error => _error;

  String? get currentUserId => _supabase.auth.currentUser?.id;

  static const String _cacheKey = 'groups';

  /// Cached list load — `force` only after real mutations/pull-to-refresh.
  Future<void> fetchGroups({bool force = false}) async {
    await DataCache.instance.fetch(
      _cacheKey,
      ttl: const Duration(seconds: 45),
      force: force,
      fetch: _fetchGroupsFromNetwork,
    ).catchError((Object _) => false);
  }

  Future<void> _fetchGroupsFromNetwork() async {
    if (currentUserId == null) return;

    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      // Fetch group IDs the user is a member of
      final memberRes = await _supabase
          .from('group_members')
          .select('group_id, role')
          .eq('user_id', currentUserId!);

      final Map<int, String?> roleByGroup = {
        for (final m in memberRes) m['group_id'] as int: m['role'] as String?,
      };
      final List<int> groupIds = roleByGroup.keys.toList();

      if (groupIds.isNotEmpty) {
        final groupsRes = await _supabase
            .from('groups')
            .select(
                'id, name, description, created_at, created_by, group_members(count)')
            .inFilter('id', groupIds);

        _groups = groupsRes.map((group) {
          final gid = group['id'] as int;
          final memberCount =
              (group['group_members'] as List?)?.isNotEmpty ?? false
                  ? group['group_members'][0]['count']
                  : 0;
          final isAdmin = group['created_by'] == currentUserId ||
              roleByGroup[gid] == 'admin';
          return {
            'id': gid,
            'name': group['name'],
            'description': group['description'],
            'created_at': group['created_at'],
            'created_by': group['created_by'],
            'is_admin': isAdmin,
            'member_count': memberCount,
          };
        }).toList();
      } else {
        _groups = [];
      }
      _hasFetched = true;
      _isLoading = false;
      notifyListeners();
    } catch (e) {
      LoggerService.error("Error fetching groups: $e");
      _error = friendlyError(e, fallback: "Couldn't load your groups. Please try again.");
      _hasFetched = true;
      _isLoading = false;
      notifyListeners();
      rethrow; // Not marked fresh, so the next visit retries.
    }
  }

  Future<int> createGroup(String name, String? description) async {
    if (currentUserId == null) throw Exception("Not logged in");
    if (name.trim().isEmpty) throw Exception("Group name cannot be empty");

    _isLoading = true;
    _error = null;
    notifyListeners();

    LoggerService.info("Creating group: $name");
    LoggerService.debug("Description: ${description ?? '<none>'}");

    try {
      final insertRes = await _supabase
          .from('groups')
          .insert({
            'name': name.trim(),
            'description': description?.trim(),
            'created_by': currentUserId!,
          })
          .select('id')
          .single();
      final newGroupId = insertRes['id'] as int;

      LoggerService.info("Created group with ID: $newGroupId");

      // add creator as admin
      await _supabase.from('group_members').insert({
        'group_id': newGroupId,
        'user_id': currentUserId!,
        'role': 'admin',
      });
      LoggerService.info(
          "Added creator $currentUserId as admin to $newGroupId");

      await fetchGroups(force: true);
      return newGroupId;
    } catch (e, st) {
      LoggerService.error("Failed to create group", e, st);
      _error = friendlyError(e);
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> ensureCustomFriendProfile(
      String customFriendId, String name) async {
    try {
      final existing = await _supabase
          .from('profiles')
          .select('id')
          .eq('id', customFriendId)
          .maybeSingle();
      if (existing != null) return;

      final safeName = name.replaceAll(' ', '').toLowerCase();
      final prefix = customFriendId.replaceAll('-', '');
      final shortId = prefix.length >= 4 ? prefix.substring(0, 4) : prefix;
      await _supabase.from('profiles').insert({
        'id': customFriendId,
        'username': 'custom_${safeName}_$shortId',
        'full_name': name,
        'updated_at': DateTime.now().toIso8601String(),
        'currency': 'INR',
      });
    } catch (e) {
      LoggerService.warning(
          'Could not ensure shadow profile for custom friend: $e');
    }
  }

  Future<void> addMembersToGroup(
    int groupId,
    List<String> userIds, {
    Set<String> customFriendIds = const {},
  }) async {
    if (currentUserId == null) throw Exception('Not logged in');

    if (userIds.isEmpty) return;

    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      final now = DateTime.now().toIso8601String();

      final membersToAdd = userIds.map((id) {
        if (customFriendIds.contains(id)) {
          return {
            'group_id': groupId,
            'custom_friend_id': id,
            'role': 'member',
            'joined_at': now,
          };
        }
        return {
          'group_id': groupId,
          'user_id': id,
          'role': 'member',
          'joined_at': now,
        };
      }).toList();

      LoggerService.debug(
          'Adding ${membersToAdd.length} members to group $groupId');

      await _supabase.from('group_members').insert(membersToAdd);
      LoggerService.info('Successfully added members to group $groupId');

      final registeredTargets = userIds
          .where((id) => !customFriendIds.contains(id))
          .toList();
      if (registeredTargets.isNotEmpty) {
        final actorName =
            app_notif.NotificationService.currentUserDisplayName(_supabase);
        final gName = _groups
                .where((g) => g['id'] == groupId)
                .map((g) => g['name']?.toString())
                .firstOrNull ??
            'a group';
        await app_notif.NotificationService().notifyUsersBatch(
          recipientUserIds: registeredTargets,
          type: 'group_added',
          relatedEntityId: groupId,
          relatedEntityType: 'group',
          contentBuilder: (_) => '$actorName added you to "$gName"',
        );
      }

      await fetchGroups(force: true);
    } catch (e) {
      _error = friendlyError(e);
      LoggerService.error('Error adding members: $_error', e);
      notifyListeners();
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> joinGroup(String inviteCode) async {
    final userId = currentUserId; // Store in local variable
    if (userId == null) throw Exception('Not logged in');

    _isLoading = true;
    _error = null;
    notifyListeners();

    try {
      LoggerService.debug('Joining group with code: "${inviteCode.trim()}"');

      final trimmedCode = inviteCode.trim();
      try {
        await _supabase.rpc(
          'join_group_by_invite_code',
          params: {'p_invite_code': trimmedCode},
        );
        LoggerService.info('Successfully joined group via RPC');
        await fetchGroups(force: true);
        return;
      } on PostgrestException catch (rpcErr) {
        // Only fall back to direct lookup if the RPC function doesn't exist yet
        if (!rpcErr.message.contains('join_group_by_invite_code')) {
          throw Exception(rpcErr.message);
        }
      }

      final results = await _supabase
          .from('groups')
          .select('id')
          .ilike('invite_code', trimmedCode);

      if (results.isEmpty) {
        throw Exception('Invalid invite code. Please check and try again.');
      }

      final groupId = results[0]['id'];
      final existingCheck = await _supabase
          .from('group_members')
          .select('id')
          .eq('group_id', groupId)
          .eq('user_id', userId);

      if (existingCheck.isNotEmpty) {
        throw Exception('You are already a member of this group.');
      }

      await _supabase.from('group_members').insert({
        'group_id': groupId,
        'user_id': userId,
        'role': 'member',
      });

      LoggerService.info('Successfully joined group with ID: $groupId');
      await fetchGroups(force: true);
    } catch (e) {
      _error = friendlyError(e);
      LoggerService.error('Error joining group: $_error', e);
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Fetch full details for a group: info, members with profiles, activities, and pairwise balances
  Future<Map<String, dynamic>> fetchGroupDetails(int groupId) async {
    final userId = currentUserId;

    // 1. Fetch group info
    final groupRes = await _supabase
        .from('groups')
        .select('name, invite_code, created_by')
        .eq('id', groupId)
        .single();

    final groupName = groupRes['name'] as String?;
    final inviteCode = groupRes['invite_code'] as String?;
    final createdById = groupRes['created_by'] as String?;

    // 2. Fetch members with resolved names (via SECURITY DEFINER RPC first
    // so shadow-profile and other users' name-only friends resolve properly).
    final List<Map<String, dynamic>> members = [];
    bool loadedMembersViaRpc = false;
    try {
      final rpcMembers = await _supabase.rpc(
        'get_group_members_with_names',
        params: {'p_group_id': groupId},
      );
      if (rpcMembers is List) {
        for (final row in rpcMembers.whereType<Map>()) {
          final m = Map<String, dynamic>.from(row);
          final uid = m['user_id']?.toString();
          if (uid == null || uid.isEmpty) continue;
          members.add({
            'user_id': uid,
            'is_custom': m['is_custom'] == true,
            'role': m['role'],
            'joined_at': m['joined_at'],
            'username': m['username'],
            'full_name': m['full_name'] ?? 'Member',
            'avatar_url': m['avatar_url'],
            'linked_user_id': m['linked_user_id']?.toString(),
          });
        }
        loadedMembersViaRpc = true;
      }
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'get_group_members_with_names')) {
        rethrow;
      }
    }

    if (!loadedMembersViaRpc) {
      List<dynamic> membersRes;
      try {
        membersRes = await _supabase
            .from('group_members')
            .select(
                'user_id, custom_friend_id, role, joined_at, profiles:user_id(username, full_name, avatar_url), custom_friends:custom_friend_id(id, name, linked_user_id)')
            .eq('group_id', groupId);
      } catch (_) {
        membersRes = await _supabase
            .from('group_members')
            .select(
                'user_id, role, joined_at, profiles:user_id(username, full_name, avatar_url)')
            .eq('group_id', groupId);
      }

      for (final m in membersRes) {
        final cf = m['custom_friends'] as Map<String, dynamic>?;
        final profile = m['profiles'] as Map<String, dynamic>? ?? {};
        final String? uid = m['user_id']?.toString();
        final String? cfId = m['custom_friend_id']?.toString();
        final effectiveId = uid ?? cfId;
        if (effectiveId == null || effectiveId.isEmpty) continue;
        final uname = profile['username']?.toString();
        final isCustom =
            (uid == null && cfId != null) ||
                (uname != null && uname.startsWith('custom_'));
        members.add({
          'user_id': effectiveId,
          'is_custom': isCustom,
          'role': m['role'],
          'joined_at': m['joined_at'],
          'username': isCustom ? null : uname,
          'full_name':
              isCustom ? (cf?['name'] ?? profile['full_name'] ?? 'Friend') : profile['full_name'],
          'avatar_url': isCustom ? null : profile['avatar_url'],
          'linked_user_id': cf?['linked_user_id']?.toString(),
        });
      }
    }

    // 3. Fetch group-tagged expenses PLUS direct (group_id IS NULL) expenses
    // shared exclusively between members of this group (including expenses the
    // current user is not a participant in).
    List<Map<String, dynamic>> expensesRes = [];
    List<dynamic>? rpcParticipantsRes;
    bool loadedViaRpc = false;

    try {
      final rpcRes = await _supabase.rpc(
        'get_group_expenses_for_member',
        params: {'p_group_id': groupId},
      );
      if (rpcRes is Map) {
        final rawExps = rpcRes['expenses'];
        final rawParts = rpcRes['participants'];
        if (rawExps is List) {
          expensesRes = rawExps
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          rpcParticipantsRes = rawParts is List ? rawParts : const [];
          loadedViaRpc = true;
        }
      }
    } catch (e) {
      LoggerService.debug(
          'get_group_expenses_for_member RPC unavailable, falling back: $e');
    }

    final List<String> memberIdList =
        members.map((m) => m['user_id'] as String).toList();
    final Set<String> memberIdSet = memberIdList.toSet();

    if (!loadedViaRpc) {
      final groupExpensesRes = await _supabase.from('expenses').select('''
          *,
          creator:created_by(username, full_name)
        ''').eq('group_id', groupId).order('date', ascending: false).limit(100);

      expensesRes = List<Map<String, dynamic>>.from(groupExpensesRes);
      final Set<int> existingExpIds =
          expensesRes.map((e) => e['id'] as int).toSet();

      if (memberIdList.length >= 2) {
        try {
          List<dynamic> sharedPartRows;
          try {
            final regIds = members
                .where((m) => m['is_custom'] != true)
                .map((m) => m['user_id'] as String)
                .toList();
            final cfIds = members
                .where((m) => m['is_custom'] == true)
                .map((m) => m['user_id'] as String)
                .toList();
            final List<dynamic> combined = [];
            if (regIds.isNotEmpty) {
              combined.addAll(await _supabase
                  .from('expense_participants')
                  .select('expense_id, user_id, custom_friend_id')
                  .inFilter('user_id', regIds));
            }
            if (cfIds.isNotEmpty) {
              combined.addAll(await _supabase
                  .from('expense_participants')
                  .select('expense_id, user_id, custom_friend_id')
                  .inFilter('custom_friend_id', cfIds));
            }
            sharedPartRows = combined;
          } catch (_) {
            sharedPartRows = await _supabase
                .from('expense_participants')
                .select('expense_id, user_id')
                .inFilter('user_id', memberIdList);
          }

          final Map<int, Set<String>> memberHitsPerExp = {};
          for (final r in sharedPartRows) {
            final eid = r['expense_id'] as int;
            if (existingExpIds.contains(eid)) continue;
            final uid = r['user_id']?.toString();
            final cfId = r['custom_friend_id']?.toString();
            final effectiveId =
                (uid != null && uid.isNotEmpty) ? uid : cfId;
            if (effectiveId != null && memberIdSet.contains(effectiveId)) {
              memberHitsPerExp.putIfAbsent(eid, () => {}).add(effectiveId);
            }
          }
          final candidateIds = memberHitsPerExp.entries
              .where((e) => e.value.length >= 2)
              .map((e) => e.key)
              .toList();

          if (candidateIds.isNotEmpty) {
            final sharedRes = await _supabase
                .from('expenses')
                .select('*, creator:created_by(username, full_name)')
                .inFilter('id', candidateIds)
                .isFilter('group_id', null)
                .order('date', ascending: false)
                .limit(100);

            for (final exp in sharedRes) {
              final eid = exp['id'] as int;
              if (existingExpIds.add(eid)) {
                expensesRes.add(Map<String, dynamic>.from(exp));
              }
            }
            expensesRes.sort((a, b) {
              final da = DateTime.tryParse(
                      (a['date'] ?? a['created_at']).toString()) ??
                  DateTime(2000);
              final db = DateTime.tryParse(
                      (b['date'] ?? b['created_at']).toString()) ??
                  DateTime(2000);
              return db.compareTo(da);
            });
          }
        } catch (e) {
          LoggerService.warning(
              'Could not include shared group-member expenses: $e');
        }
      }
    }

    final List<Map<String, dynamic>> activities = [];
    for (final e in expensesRes) {
      final creator = e['creator'] ?? {};
      activities.add({
        'id': e['id'],
        'desc': e['description'],
        'amount': e['total_amount'],
        'when': e['date'] != null
            ? DateTime.parse(e['date']).toLocal()
            : DateTime.parse(e['created_at']).toLocal(),
        'actor': creator['full_name'] ?? creator['username'] ?? 'Unknown',
        'expense': Expense.fromJson(e),
      });
    }

    // 4. Fetch participants + group-tagged settlements and compute pairwise + simplified debts
    final Map<String, Map<String, double>> memberBalances = {};
    final expenseIds = expensesRes.map((e) => e['id'] as int).toList();
    final memberIds = members.map((m) => m['user_id'] as String).toList();
    final Map<int, List<Map<String, dynamic>>> expenseParticipants = {};
    DebtSimplificationResult debtSummary = const DebtSimplificationResult(
      pairwiseDebts: [],
      simplifiedDebts: [],
      netBalances: {},
    );

    final bool hasCustomMembers = members.any((m) => m['is_custom'] == true);
    if (expenseIds.isNotEmpty) {
      List<dynamic> participantsRes;
      if (rpcParticipantsRes != null) {
        participantsRes = rpcParticipantsRes;
      } else {
        try {
          participantsRes = await _supabase
              .from('expense_participants')
              .select(
                  'expense_id, user_id, custom_friend_id, share_amount, paid_amount, settled')
              .inFilter('expense_id', expenseIds);
        } catch (_) {
          participantsRes = await _supabase
              .from('expense_participants')
              .select('expense_id, user_id, share_amount, paid_amount, settled')
              .inFilter('expense_id', expenseIds);
        }
      }

      for (final p in participantsRes) {
        final row = Map<String, dynamic>.from(p as Map);
        final uid = row['user_id']?.toString();
        final cfId = row['custom_friend_id']?.toString();
        if ((uid == null || uid.isEmpty) && cfId != null && cfId.isNotEmpty) {
          row['user_id'] = cfId;
        }
        final effectiveId = row['user_id']?.toString();
        if (effectiveId == null || !memberIdSet.contains(effectiveId)) {
          continue;
        }
        final expId = row['expense_id'] as int;
        expenseParticipants.putIfAbsent(expId, () => []).add(row);
      }

      // Rewrite settlement descriptions from the current viewer's perspective
      // using actual participant payer/recipient names (fixes legacy "you" /
      // "friend" strings when viewed by another group member).
      final memberNameById = <String, String>{
        for (final m in members)
          m['user_id'].toString():
              (m['full_name'] ?? m['username'] ?? 'Member').toString(),
      };
      for (final a in activities) {
        final exp = a['expense'] as Expense?;
        if (exp == null || !exp.isSettlement) continue;
        final parts = expenseParticipants[exp.id];
        if (parts == null || parts.length < 2) continue;
        String? payerId;
        String? recipientId;
        for (final p in parts) {
          final pid = p['user_id']?.toString();
          if (pid == null) continue;
          final paid = (p['paid_amount'] as num?)?.toDouble() ?? 0.0;
          final share = (p['share_amount'] as num?)?.toDouble() ?? 0.0;
          if (paid > 0.01 && payerId == null) payerId = pid;
          if (share > 0.01 && recipientId == null) recipientId = pid;
        }
        if (payerId == null || recipientId == null) continue;
        final payerLabel =
            payerId == userId ? 'You' : (memberNameById[payerId] ?? 'Member');
        final recLabel = recipientId == userId
            ? 'you'
            : (memberNameById[recipientId] ?? 'Member');
        final orig = (a['desc'] ?? '').toString();
        final noteMatch = RegExp(r'\s*\([^)]+\)\s*$').firstMatch(orig);
        final noteSuffix = noteMatch?.group(0) ?? '';
        a['desc'] = 'Settlement — $payerLabel paid $recLabel$noteSuffix';
      }

      // Include locally-tracked custom-friend participations when custom_friend_id
      // rows aren't present online in expense_participants.
      if (hasCustomMembers) {
        final expIdSet = expenseIds.toSet();
        for (final m in members) {
          if (m['is_custom'] != true) continue;
          final cfId = m['user_id'] as String;
          final localExps = await CustomFriendBalanceService.getExpenses(cfId);
          for (final le in localExps) {
            final eid = (le['expense_id'] as num?)?.toInt();
            if (eid == null || !expIdSet.contains(eid)) continue;
            final list = expenseParticipants.putIfAbsent(eid, () => []);
            if (list.any((p) => p['user_id']?.toString() == cfId)) continue;
            final share = (le['friend_share'] as num?)?.toDouble() ?? 0.0;
            final paid = (le['paid_amount'] as num?)?.toDouble() ?? 0.0;
            list.add({
              'expense_id': eid,
              'user_id': cfId,
              'share_amount': share,
              'paid_amount': paid,
              'settled': false,
            });
          }
        }
      }

      List<Map<String, dynamic>> groupPayments = [];
      if (memberIds.length >= 2) {
        try {
          final paymentsRes = await _supabase
              .from('payments')
              .select('from_user_id, to_user_id, amount, currency, notes')
              .inFilter('from_user_id', memberIds)
              .inFilter('to_user_id', memberIds);
          groupPayments = List<Map<String, dynamic>>.from(paymentsRes);
        } catch (e) {
          LoggerService.warning('Could not fetch group settlements: $e');
        }
      }

      debtSummary = DebtSimplificationService.compute(
        expenses: List<Map<String, dynamic>>.from(expensesRes),
        expenseParticipants: expenseParticipants,
        groupPayments: groupPayments,
        preferredCurrency: CurrencyProvider.homeCode,
      );
    }

    // Per member: every currency's net with you, plus the legacy
    // {youOwe, youAreOwed} pair in that member's headline currency.
    final Map<String, Map<String, double>> memberNets = {};
    final Map<String, String> memberBalanceCurrency = {};
    if (userId != null) {
      for (final m in members) {
        final memberId = m['user_id'] as String;
        if (memberId == userId) continue;

        final nets = <String, double>{};
        for (final edge in debtSummary.pairwiseDebts) {
          if (edge.fromUserId == userId && edge.toUserId == memberId) {
            CurrencyBalances.add(nets, edge.currency, -edge.amount);
          } else if (edge.fromUserId == memberId && edge.toUserId == userId) {
            CurrencyBalances.add(nets, edge.currency, edge.amount);
          }
        }
        final clean = CurrencyBalances.cleaned(nets);
        final primary =
            CurrencyBalances.primary(clean, CurrencyProvider.homeCode);
        memberNets[memberId] = clean;
        memberBalanceCurrency[memberId] = primary;
        memberBalances[memberId] = CurrencyBalances.owePair(clean[primary] ?? 0.0);
      }
    }

    // Only the headline currency: amounts in different currencies
    // cannot be added into one breakdown. Reuse the SECURITY DEFINER RPC
    // participants map rather than re-querying `expense_participants` under RLS,
    // which would hide payments on expenses created by other members.
    final chartCurrency = debtSummary.primaryCurrency.isNotEmpty
        ? debtSummary.primaryCurrency
        : CurrencyProvider.homeCode;
    final Map<String, double> paidByMember = computePaidByMember(
      expenses: expensesRes,
      expenseParticipants: expenseParticipants,
      chartCurrency: chartCurrency,
    );

    return {
      'groupName': groupName,
      'inviteCode': inviteCode,
      'createdById': createdById,
      'members': members,
      'activities': activities,
      'memberBalances': memberBalances,
      'memberNets': memberNets,
      'memberBalanceCurrency': memberBalanceCurrency,
      'debtSummary': debtSummary,
      'paidByMember': paidByMember,
    };
  }

  /// Sums each member's `paid_amount` across non-settlement [expenses] in
  /// [chartCurrency] using the pre-resolved [expenseParticipants] map.
  static Map<String, double> computePaidByMember({
    required List<Map<String, dynamic>> expenses,
    required Map<int, List<Map<String, dynamic>>> expenseParticipants,
    required String chartCurrency,
  }) {
    final paidByMember = <String, double>{};
    for (final e in expenses) {
      if (Expense.isSettlementRecord(e)) continue;
      final rawCur = e['currency']?.toString() ?? '';
      final cur = rawCur.isEmpty ? chartCurrency : rawCur;
      if (cur != chartCurrency) continue;
      final expId = (e['id'] as num?)?.toInt();
      if (expId == null) continue;
      for (final p in expenseParticipants[expId] ?? const []) {
        final uid = (p['user_id']?.toString().isNotEmpty == true)
            ? p['user_id'].toString()
            : p['custom_friend_id']?.toString();
        if (uid == null || uid.isEmpty) continue;
        final paid = asDouble(p['paid_amount']);
        if (paid > 0) {
          paidByMember[uid] = (paidByMember[uid] ?? 0.0) + paid;
        }
      }
    }
    return paidByMember;
  }

  Future<void> updateGroupName(int groupId, String newName) async {
    final updated = await _supabase
        .from('groups')
        .update({'name': newName.trim()})
        .eq('id', groupId)
        .select('id');
    if (updated.isEmpty) {
      throw Exception('Only group admins can rename this group.');
    }
    LoggerService.info('Updated group $groupId name to $newName');
    await fetchGroups(force: true);
  }

  Future<void> leaveGroup(int groupId) async {
    if (currentUserId == null) throw Exception('Not logged in');
    await _supabase
        .from('group_members')
        .delete()
        .eq('group_id', groupId)
        .eq('user_id', currentUserId!);
    _groups.removeWhere((g) => g['id'] == groupId);
    DataCache.instance.invalidate(_cacheKey);
    notifyListeners();
    await fetchGroups(force: true);
  }

  Future<void> removeMemberFromGroup(int groupId, String memberId,
      {bool isCustom = false}) async {
    final query = _supabase
        .from('group_members')
        .delete()
        .eq('group_id', groupId);
    if (isCustom) {
      await query.eq('custom_friend_id', memberId);
    } else {
      await query.eq('user_id', memberId);
    }
    DataCache.instance.invalidate(_cacheKey);
    await fetchGroups(force: true);
  }

  Future<void> deleteGroup(int groupId) async {
    // Events go first: deleting them unlinks their expenses (event_id is
    // ON DELETE SET NULL). Otherwise the event trigger keeps those expenses
    // in this group and the member-removal guard blocks the delete.
    try {
      await _supabase.from('group_events').delete().eq('group_id', groupId);
    } on PostgrestException catch (e) {
      // 42P01 / PGRST205: events migration not deployed, nothing to remove.
      if (e.code != '42P01' && e.code != 'PGRST205') rethrow;
    }
    try {
      await _supabase
          .from('expenses')
          .update({'group_id': null}).eq('group_id', groupId);
    } catch (e) {
      LoggerService.warning('Could not unlink expenses before group delete: $e');
    }
    try {
      await _supabase.from('group_members').delete().eq('group_id', groupId);
    } catch (e) {
      LoggerService.warning('Could not clear group_members before group delete: $e');
    }

    final deleted = await _supabase
        .from('groups')
        .delete()
        .eq('id', groupId)
        .select('id');
    if (deleted.isEmpty) {
      throw Exception(
          'Could not delete group (permission denied or group not found).');
    }

    LoggerService.info('Deleted group $groupId');
    _groups.removeWhere((g) => g['id'] == groupId);
    DataCache.instance.invalidate(_cacheKey);
    notifyListeners();
    await fetchGroups(force: true);
  }

  // ── Realtime invalidation ────────────────────────────────────────────────

  StreamSubscription<String>? _realtimeSub;

  StreamSubscription<String?>? _sessionSub;

  /// Drops everything belonging to the previous account.
  void _resetForNewUser() {
    _groups = [];
    _hasFetched = false;
    _error = null;
    notifyListeners();
  }

  GroupProvider() {
    _sessionSub =
        SessionService.instance.userChanged.listen((_) => _resetForNewUser());
    _realtimeSub = RealtimeService.instance.changes.listen((table) {
      if (const {'groups', 'group_members', 'expenses'}.contains(table)) {
        fetchGroups(force: true);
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
