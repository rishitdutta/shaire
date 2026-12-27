import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../database/expense.dart';
import '../database/group_event.dart';
import '../database/notifications.dart' as app_notif;
import '../providers/currency_provider.dart';
import '../services/activity_log_service.dart';
import '../services/balance_service.dart';
import '../services/data_cache.dart';
import '../services/debt_simplification_service.dart';
import '../services/expense_write_service.dart';
import '../services/friendly_error.dart';
import '../services/logger_service.dart';
import '../services/num_parse.dart';
import '../services/realtime_service.dart';
import '../services/session_service.dart';
import '../services/widget_sync_service.dart';

class EventDetailsData {
  final GroupEvent event;
  final List<GroupEventMember> members;
  final List<Expense> expenses;
  final List<Map<String, dynamic>> rawExpenses;
  final Map<int, List<Map<String, dynamic>>> expenseParticipants;
  final Map<String, String> actorNamesByExpenseId;
  final DebtSimplificationResult debtSummary;
  final Map<String, double> paidByMember;
  final Map<String, double> totalsByCurrency;

  const EventDetailsData({
    required this.event,
    required this.members,
    required this.expenses,
    required this.rawExpenses,
    required this.expenseParticipants,
    required this.actorNamesByExpenseId,
    required this.debtSummary,
    required this.paidByMember,
    required this.totalsByCurrency,
  });
}

class EventProvider with ChangeNotifier {
  final SupabaseClient _supabase = Supabase.instance.client;

  final Map<int, List<GroupEvent>> _eventsByGroup = {};
  final Map<int, EventDetailsData> _detailsCache = {};
  final Map<int, bool> _loadingByGroup = {};
  final Map<int, String?> _errorByGroup = {};

  /// Groups whose screens are open (group or event details), with a count
  /// per open screen. Expense changes only refetch these.
  final Map<int, int> _watchedGroups = {};

  StreamSubscription<String>? _realtimeSub;
  StreamSubscription<String?>? _sessionSub;

  EventProvider() {
    _sessionSub =
        SessionService.instance.userChanged.listen((_) => _resetForNewUser());
    _realtimeSub = RealtimeService.instance.changes.listen(_onTableChanged);
  }

  void _onTableChanged(String table) {
    if (table == 'group_events' || table == 'group_event_members') {
      // Event rows changed somewhere: one batch call refreshes every group.
      invalidateAll();
      unawaited(fetchAllMyEvents(force: true));
    } else if (table == 'expenses' || table == 'expense_participants') {
      // Totals may have moved. Mark everything stale, but only refetch the
      // groups on screen; the rest reload when they are next opened.
      invalidateAll();
      for (final gid in _watchedGroups.keys.toList()) {
        unawaited(fetchEventsForGroup(gid, force: true)
            .catchError((Object _) => const <GroupEvent>[]));
      }
    }
  }

  /// Call when a screen showing [groupId]'s events opens; pair with
  /// [unwatchGroup] in dispose.
  void watchGroup(int groupId) {
    _watchedGroups[groupId] = (_watchedGroups[groupId] ?? 0) + 1;
  }

  void unwatchGroup(int groupId) {
    final n = (_watchedGroups[groupId] ?? 0) - 1;
    if (n <= 0) {
      _watchedGroups.remove(groupId);
    } else {
      _watchedGroups[groupId] = n;
    }
  }

  static const String _allEventsCacheKey = 'my_group_events';

  /// Loads the events of every group the user belongs to in one request
  /// (Groups list badges). Falls back to one request per group in
  /// [fallbackGroupIds] when the batch RPC isn't deployed.
  Future<void> fetchAllMyEvents({
    bool force = false,
    List<int> fallbackGroupIds = const [],
  }) async {
    if (currentUserId == null) return;
    try {
      await DataCache.instance.fetch(
        _allEventsCacheKey,
        ttl: const Duration(seconds: 45),
        force: force,
        fetch: () async {
          final raw = await _supabase.rpc('get_my_group_events');
          final grouped = groupEventsByGroup(raw as List? ?? const []);
          // Groups the user is in but with no events come back empty too.
          for (final gid in {..._eventsByGroup.keys, ...fallbackGroupIds}) {
            grouped.putIfAbsent(gid, () => []);
          }
          grouped.forEach((gid, list) {
            _eventsByGroup[gid] = list;
            DataCache.instance.markFresh(_cacheKeyForGroup(gid));
          });
          notifyListeners();
          _syncLiveEventToWidget();
        },
      );
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'get_my_group_events')) {
        LoggerService.warning('Could not load events: $e');
        return;
      }
      for (final gid in fallbackGroupIds) {
        unawaited(fetchEventsForGroup(gid, force: force)
            .catchError((Object _) => const <GroupEvent>[]));
      }
    } catch (e) {
      LoggerService.warning('Could not load events: $e');
    }
  }

  /// Parses `get_my_group_events` rows into events per group id.
  static Map<int, List<GroupEvent>> groupEventsByGroup(List<dynamic> rows) {
    final out = <int, List<GroupEvent>>{};
    for (final row in rows.whereType<Map>()) {
      final ev = GroupEvent.fromJson(Map<String, dynamic>.from(row));
      if (ev.groupId == 0) continue;
      out.putIfAbsent(ev.groupId, () => []).add(ev);
    }
    return out;
  }

  String? get currentUserId => _supabase.auth.currentUser?.id;

  List<GroupEvent> eventsForGroup(int groupId) =>
      _eventsByGroup[groupId] ?? const [];

  bool isLoadingGroup(int groupId) => _loadingByGroup[groupId] ?? false;

  String? errorForGroup(int groupId) => _errorByGroup[groupId];

  GroupEvent? findEvent(int eventId) {
    for (final list in _eventsByGroup.values) {
      for (final ev in list) {
        if (ev.id == eventId) return ev;
      }
    }
    return null;
  }

  /// Live events in [groupId] (for badges on the Groups list).
  List<GroupEvent> liveEventsForGroup(int groupId, {DateTime? now}) {
    final ref = now ?? DateTime.now();
    return eventsForGroup(groupId).where((e) => e.isLiveAt(ref)).toList();
  }

  /// All loaded events across every group the user belongs to.
  List<GroupEvent> get allLoadedEvents => [
        for (final list in _eventsByGroup.values) ...list,
      ];

  /// Returns non-archived events eligible for a quick expense involving
  /// [currentUserId] and optionally [friendIds].
  ///
  /// Sorted with live events first, then active events, then ended events,
  /// ordered by most recently updated within each group.
  static List<GroupEvent> filterEventsForQuickExpense(
    Iterable<GroupEvent> events, {
    String? currentUserId,
    Set<String>? friendIds,
    DateTime? now,
  }) {
    final ref = now ?? DateTime.now();
    final normalizedFriends = friendIds
        ?.map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet();
    final seen = <int>{};
    final result = <GroupEvent>[];

    for (final ev in events) {
      if (ev.isArchived) continue;
      if (!seen.add(ev.id)) continue;

      if (ev.members.isNotEmpty) {
        if (currentUserId != null &&
            currentUserId.isNotEmpty &&
            !ev.hasMember(currentUserId)) {
          continue;
        }
        if (normalizedFriends != null && normalizedFriends.isNotEmpty) {
          if (!normalizedFriends.any(ev.hasMember)) continue;
        }
      }
      result.add(ev);
    }

    int bucket(GroupEvent e) {
      if (e.isLiveAt(ref)) return 0;
      if (e.isActive && !e.isOver) return 1;
      return 2;
    }

    result.sort((a, b) {
      final byBucket = bucket(a).compareTo(bucket(b));
      if (byBucket != 0) return byBucket;
      final byUpdated = b.updatedAt.compareTo(a.updatedAt);
      if (byUpdated != 0) return byUpdated;
      return b.id.compareTo(a.id);
    });
    return result;
  }

  /// Loaded non-archived events eligible for a quick expense.
  List<GroupEvent> eventsForQuickExpense({
    String? userId,
    Set<String>? friendIds,
    DateTime? now,
  }) =>
      filterEventsForQuickExpense(
        allLoadedEvents,
        currentUserId: userId ?? currentUserId,
        friendIds: friendIds,
        now: now,
      );

  /// Live events in [groupId] that [userId] belongs to (for Add Expense auto-tag).
  List<GroupEvent> liveEventsForUserInGroup(int groupId, String? userId,
      {DateTime? now}) {
    final ref = now ?? DateTime.now();
    return eventsForGroup(groupId).where((e) {
      if (!e.isLiveAt(ref)) return false;
      if (userId == null) return true;
      return e.members.isEmpty || e.hasMember(userId);
    }).toList();
  }

  static String _cacheKeyForGroup(int groupId) => 'group_events_$groupId';
  static String _cacheKeyForEvent(int eventId) => 'event_details_$eventId';

  void invalidateGroup(int groupId) {
    DataCache.instance.invalidate(_cacheKeyForGroup(groupId));
  }

  void invalidateEvent(int eventId, {int? groupId}) {
    DataCache.instance.invalidate(_cacheKeyForEvent(eventId));
    if (groupId != null) {
      DataCache.instance.invalidate(_cacheKeyForGroup(groupId));
      DataCache.instance.invalidate(_allEventsCacheKey);
    }
  }

  void invalidateAll() {
    _detailsCache.clear();
    DataCache.instance.invalidate(_allEventsCacheKey);
    for (final gid in _eventsByGroup.keys) {
      DataCache.instance.invalidate(_cacheKeyForGroup(gid));
    }
  }

  Future<List<GroupEvent>> fetchEventsForGroup(
    int groupId, {
    bool force = false,
  }) async {
    await DataCache.instance.fetch(
      _cacheKeyForGroup(groupId),
      ttl: const Duration(seconds: 45),
      force: force,
      fetch: () => _fetchGroupEventsFromNetwork(groupId),
    ).catchError((Object _) => false);
    return eventsForGroup(groupId);
  }

  Future<void> _fetchGroupEventsFromNetwork(int groupId) async {
    if (currentUserId == null) return;
    _loadingByGroup[groupId] = true;
    _errorByGroup[groupId] = null;
    notifyListeners();

    try {
      dynamic raw;
      try {
        raw = await _supabase.rpc(
          'get_group_events_with_totals',
          params: {'p_group_id': groupId},
        );
      } on PostgrestException catch (e) {
        if (!ExpenseWriteService.isMissingRpc(
            e, 'get_group_events_with_totals')) {
          rethrow;
        }
        raw = await _fetchGroupEventsFallback(groupId);
      }

      final list = (raw as List? ?? const [])
          .whereType<Map>()
          .map((m) => GroupEvent.fromJson(Map<String, dynamic>.from(m)))
          .toList();

      _eventsByGroup[groupId] = list;
      _loadingByGroup[groupId] = false;
      notifyListeners();
      _syncLiveEventToWidget();
    } catch (e) {
      LoggerService.error('Error fetching events for group $groupId: $e');
      _errorByGroup[groupId] =
          friendlyError(e, fallback: 'Could not load group events.');
      _loadingByGroup[groupId] = false;
      notifyListeners();
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> _fetchGroupEventsFallback(
      int groupId) async {
    try {
      final rows = await _supabase
          .from('group_events')
          .select('*')
          .eq('group_id', groupId)
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(rows);
    } on PostgrestException catch (e) {
      // Table not deployed yet before migration runs — degrade gracefully.
      if (e.code == '42P01' || e.code == 'PGRST205') {
        return const [];
      }
      rethrow;
    }
  }

  Future<int> createEvent({
    required int groupId,
    required String name,
    String? emoji,
    String? description,
    DateTime? startDate,
    DateTime? endDate,
    String? currency,
    required List<GroupEventMember> members,
    String? clientId,
  }) async {
    final uid = currentUserId;
    if (uid == null) throw Exception('Not authenticated');

    final event = GroupEvent(
      id: 0,
      groupId: groupId,
      name: name.trim(),
      emoji: emoji,
      description: description,
      startDate: startDate,
      endDate: endDate,
      currency: currency,
      status: GroupEvent.statusActive,
      createdBy: uid,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      members: members,
    );

    final eventId = await _saveEventRpc(
      event: event,
      members: members,
      clientId: clientId ?? const Uuid().v4(),
    );

    await fetchEventsForGroup(groupId, force: true);

    // Best-effort notifications & activity log.
    try {
      final actorName =
          app_notif.NotificationService.currentUserDisplayName(_supabase);
      final targets = members
          .where((m) => !m.isCustom && m.userId != uid)
          .map((m) => m.userId)
          .toList();
      if (targets.isNotEmpty) {
        await app_notif.NotificationService().notifyUsersBatch(
          recipientUserIds: targets,
          type: 'event_added',
          relatedEntityId: groupId,
          relatedEntityType: 'group',
          contentBuilder: (_) => '$actorName added you to ${event.displayLabel}',
        );
      }
      await ActivityLogService.log(
        entityType: 'event',
        entityId: eventId,
        action: 'create',
        summary: 'Created event "${event.displayLabel}"',
      );
    } catch (e) {
      LoggerService.warning('Event notification/log failed: $e');
    }

    return eventId;
  }

  Future<void> updateEvent({
    required GroupEvent event,
    required List<GroupEventMember> members,
  }) async {
    await _saveEventRpc(
      event: event,
      members: members,
      eventId: event.id,
    );
    invalidateEvent(event.id, groupId: event.groupId);
    await fetchEventsForGroup(event.groupId, force: true);
    try {
      await ActivityLogService.log(
        entityType: 'event',
        entityId: event.id,
        action: 'edit',
        summary: 'Updated event "${event.displayLabel}"',
      );
    } catch (_) {}
  }

  Future<void> endEvent(GroupEvent event) async {
    await _updateStatus(event, GroupEvent.statusEnded, 'Ended');
  }

  Future<void> reopenEvent(GroupEvent event) async {
    await _updateStatus(event, GroupEvent.statusActive, 'Reopened');
  }

  Future<void> archiveEvent(GroupEvent event) async {
    await _updateStatus(event, GroupEvent.statusArchived, 'Archived');
  }

  Future<void> _updateStatus(
    GroupEvent event,
    String newStatus,
    String verb,
  ) async {
    try {
      await _supabase.rpc('set_group_event_status', params: {
        'p_event_id': event.id,
        'p_status': newStatus,
      });
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'set_group_event_status')) {
        rethrow;
      }
      // RLS turns a forbidden update into "0 rows", not an error.
      final updated = await _supabase
          .from('group_events')
          .update({
            'status': newStatus,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', event.id)
          .select('id');
      if (updated.isEmpty) {
        throw Exception(
            'Only the event creator or a group admin can change this event.');
      }
    }

    invalidateEvent(event.id, groupId: event.groupId);
    await fetchEventsForGroup(event.groupId, force: true);
    try {
      await ActivityLogService.log(
        entityType: 'event',
        entityId: event.id,
        action: 'edit',
        summary: '$verb event "${event.displayLabel}"',
      );
    } catch (_) {}
  }

  Future<void> deleteEvent(
    GroupEvent event, {
    bool keepExpenses = true,
  }) async {
    try {
      await _supabase.rpc('delete_group_event', params: {
        'p_event_id': event.id,
        'p_delete_expenses': !keepExpenses,
      });
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'delete_group_event')) rethrow;
      if (keepExpenses) {
        await _supabase
            .from('expenses')
            .update({'event_id': null}).eq('event_id', event.id);
      } else {
        await _supabase.from('expenses').delete().eq('event_id', event.id);
      }
      await _supabase
          .from('group_event_members')
          .delete()
          .eq('event_id', event.id);
      await _supabase.from('group_events').delete().eq('id', event.id);
    }

    invalidateEvent(event.id, groupId: event.groupId);
    DataCache.instance.invalidate('expenses');
    DataCache.instance.invalidate('overall_balances');
    BalanceService.instance.invalidate();
    await fetchEventsForGroup(event.groupId, force: true);
    try {
      await ActivityLogService.log(
        entityType: 'event',
        entityId: event.id,
        action: 'delete',
        summary: 'Deleted event "${event.displayLabel}"',
      );
    } catch (_) {}
  }

  Future<void> addMemberToEvent({
    required int eventId,
    required int groupId,
    required String memberId,
    bool isCustom = false,
  }) async {
    try {
      await _supabase.rpc('add_event_member', params: {
        'p_event_id': eventId,
        'p_user_id': isCustom ? null : memberId,
        'p_custom_friend_id': isCustom ? memberId : null,
      });
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'add_event_member')) rethrow;
      await _supabase.from('group_event_members').insert({
        'event_id': eventId,
        if (isCustom) 'custom_friend_id': memberId else 'user_id': memberId,
      });
    }
    invalidateEvent(eventId, groupId: groupId);
    await fetchEventsForGroup(groupId, force: true);
  }

  /// Moves an expense to [targetEventId] (or null to unlink from events).
  Future<void> moveExpenseToEvent({
    required Expense expense,
    required int? targetEventId,
  }) async {
    try {
      await _supabase.rpc('move_expense_to_event', params: {
        'p_expense_id': expense.id,
        'p_event_id': targetEventId,
      });
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'move_expense_to_event')) {
        rethrow;
      }
      final updated = await _supabase
          .from('expenses')
          .update({
            'event_id': targetEventId,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', expense.id)
          .select('id');
      if (updated.isEmpty) {
        throw Exception("You can't edit this expense.");
      }
    }

    if (expense.eventId != null) {
      invalidateEvent(expense.eventId!, groupId: expense.groupId);
    }
    if (targetEventId != null) {
      invalidateEvent(targetEventId, groupId: expense.groupId);
    }
    DataCache.instance.invalidate('expenses');
    DataCache.instance.invalidate('overall_balances');
    BalanceService.instance.invalidate();
    if (expense.groupId != null) {
      await fetchEventsForGroup(expense.groupId!, force: true);
    }
    notifyListeners();
  }

  Future<int> _saveEventRpc({
    required GroupEvent event,
    required List<GroupEventMember> members,
    int? eventId,
    String? clientId,
  }) async {
    final res = await _supabase.rpc('save_group_event', params: {
      'p_event': event.toRpcJson(),
      'p_members': [for (final m in members) m.toRpcJson()],
      'p_event_id': eventId,
      'p_client_id': clientId,
    });
    return (res as num).toInt();
  }

  Future<EventDetailsData> fetchEventDetails(
    int eventId, {
    bool force = false,
  }) async {
    await DataCache.instance.fetch(
      _cacheKeyForEvent(eventId),
      ttl: const Duration(seconds: 30),
      force: force,
      fetch: () async {
        final rawPayload = await _fetchEventDetailsPayload(eventId);
        _detailsCache[eventId] = _buildEventDetailsData(rawPayload);
      },
    );
    final cached = _detailsCache[eventId];
    if (cached != null) return cached;
    final rawPayload = await _fetchEventDetailsPayload(eventId);
    final data = _buildEventDetailsData(rawPayload);
    _detailsCache[eventId] = data;
    return data;
  }

  Future<Map<String, dynamic>> _fetchEventDetailsPayload(int eventId) async {
    try {
      final raw = await _supabase.rpc(
        'get_event_details',
        params: {'p_event_id': eventId},
      );
      return Map<String, dynamic>.from(raw as Map);
    } on PostgrestException catch (e) {
      if (!ExpenseWriteService.isMissingRpc(e, 'get_event_details')) rethrow;
      return _fetchEventDetailsFallback(eventId);
    }
  }

  Future<Map<String, dynamic>> _fetchEventDetailsFallback(int eventId) async {
    final eventRow = await _supabase
        .from('group_events')
        .select('*')
        .eq('id', eventId)
        .single();
    final membersRes = await _supabase
        .from('group_event_members')
        .select(
            'user_id, custom_friend_id, profiles:user_id(username, full_name, avatar_url), custom_friends:custom_friend_id(name)')
        .eq('event_id', eventId);

    final members = <Map<String, dynamic>>[];
    for (final row in membersRes) {
      final uid = row['user_id']?.toString();
      final cfId = row['custom_friend_id']?.toString();
      final p = row['profiles'] as Map?;
      final cf = row['custom_friends'] as Map?;
      members.add({
        'user_id': uid ?? cfId,
        'is_custom': cfId != null,
        'username': p?['username'] ?? 'custom_friend',
        'full_name': p?['full_name'] ?? cf?['name'] ?? p?['username'] ?? 'Member',
        'avatar_url': p?['avatar_url'],
      });
    }

    final expRows = await _supabase
        .from('expenses')
        .select('*, creator:created_by(username, full_name)')
        .eq('event_id', eventId)
        .order('date', ascending: false);
    final expList = List<Map<String, dynamic>>.from(expRows);
    final expIds = expList.map((e) => e['id'] as int).toList();
    List<dynamic> parts = const [];
    if (expIds.isNotEmpty) {
      parts = await _supabase
          .from('expense_participants')
          .select(
              'expense_id, user_id, custom_friend_id, share_amount, paid_amount, settled')
          .inFilter('expense_id', expIds);
    }

    return {
      'event': eventRow,
      'members': members,
      'expenses': expList,
      'participants': parts,
    };
  }

  EventDetailsData _buildEventDetailsData(Map<String, dynamic> payload) {
    final eventJson = Map<String, dynamic>.from(payload['event'] as Map);
    final rawMembers = (payload['members'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => GroupEventMember.fromJson(Map<String, dynamic>.from(m)))
        .toList();

    final rawExpenses = (payload['expenses'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    final rawParticipants = (payload['participants'] as List? ?? const [])
        .whereType<Map>()
        .map((p) => Map<String, dynamic>.from(p))
        .toList();

    final memberNamesById = <String, String>{
      for (final m in rawMembers) m.userId: m.displayName,
    };

    final expenseParticipants = <int, List<Map<String, dynamic>>>{};
    for (final p in rawParticipants) {
      final row = Map<String, dynamic>.from(p);
      final uid = row['user_id']?.toString();
      final cfId = row['custom_friend_id']?.toString();
      if ((uid == null || uid.isEmpty) && cfId != null && cfId.isNotEmpty) {
        row['user_id'] = cfId;
      }
      final effectiveId = row['user_id']?.toString();
      if (effectiveId == null || effectiveId.isEmpty) continue;
      final existingName = row['display_name']?.toString().trim();
      if (existingName == null || existingName.isEmpty) {
        final fallbackName = memberNamesById[effectiveId];
        if (fallbackName != null && fallbackName.isNotEmpty) {
          row['display_name'] = fallbackName;
        }
      }
      // Participants who later left the event stay in: every expense's
      // shares must add up for the balances to be right.
      final expId = (row['expense_id'] as num).toInt();
      expenseParticipants.putIfAbsent(expId, () => []).add(row);
    }

    final actorNamesByExpenseId = <String, String>{};
    final expenses = <Expense>[];
    final totalsByCurrency = <String, double>{};

    for (final e in rawExpenses) {
      final exp = Expense.fromJson(e);
      expenses.add(exp);
      final creator = e['creator'] as Map?;
      actorNamesByExpenseId['${exp.id}'] = (creator?['full_name'] ??
              creator?['username'] ??
              'Unknown')
          .toString();
      if (!exp.isSettlement) {
        final cur = exp.currency.isNotEmpty
            ? exp.currency
            : (eventJson['currency']?.toString() ?? CurrencyProvider.homeCode);
        totalsByCurrency[cur] = (totalsByCurrency[cur] ?? 0.0) + exp.totalAmount;
      }
    }

    final preferredCur = (eventJson['currency']?.toString().isNotEmpty == true)
        ? eventJson['currency'].toString()
        : CurrencyProvider.homeCode;

    final debtSummary = computeEventDebts(
      rawExpenses: rawExpenses,
      expenseParticipants: expenseParticipants,
      preferredCurrency: preferredCur,
    );

    final chartCurrency = debtSummary.primaryCurrency.isNotEmpty
        ? debtSummary.primaryCurrency
        : preferredCur;

    final paidByMember = <String, double>{};
    for (final e in rawExpenses) {
      if (Expense.isSettlementRecord(e)) continue;
      final cur = (e['currency']?.toString().isNotEmpty == true)
          ? e['currency'].toString()
          : chartCurrency;
      if (cur != chartCurrency) continue;
      final expId = (e['id'] as num).toInt();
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

    final event = GroupEvent.fromJson(eventJson).copyWith(
      members: rawMembers,
      expenseCount: expenses.where((e) => !e.isSettlement).length,
      totalsByCurrency: totalsByCurrency,
    );

    return EventDetailsData(
      event: event,
      members: rawMembers,
      expenses: expenses,
      rawExpenses: rawExpenses,
      expenseParticipants: expenseParticipants,
      actorNamesByExpenseId: actorNamesByExpenseId,
      debtSummary: debtSummary,
      paidByMember: paidByMember,
      totalsByCurrency: totalsByCurrency,
    );
  }

  /// Pure computation of event-scoped simplified debts.
  ///
  /// Uses only the event's expenses (including `kind = 'settlement'` expenses
  /// tagged with `event_id`). Standalone `payments` rows are excluded because
  /// they are not tied to an event.
  static DebtSimplificationResult computeEventDebts({
    required List<Map<String, dynamic>> rawExpenses,
    required Map<int, List<Map<String, dynamic>>> expenseParticipants,
    String preferredCurrency = 'INR',
  }) {
    return DebtSimplificationService.compute(
      expenses: rawExpenses,
      expenseParticipants: expenseParticipants,
      groupPayments: const [],
      preferredCurrency: preferredCurrency,
    );
  }

  void _syncLiveEventToWidget() {
    final uid = currentUserId;
    final now = DateTime.now();
    GroupEvent? picked;
    for (final list in _eventsByGroup.values) {
      for (final ev in list) {
        if (!ev.isLiveAt(now)) continue;
        if (uid != null && !ev.hasMember(uid)) continue;
        if (picked == null || ev.updatedAt.isAfter(picked.updatedAt)) {
          picked = ev;
        }
      }
    }
    unawaited(WidgetSyncService.instance.syncLiveEvent(
      eventId: picked?.id,
      groupId: picked?.groupId,
      eventLabel: picked?.displayLabel,
      currency: picked?.currency,
    ));
  }

  void _resetForNewUser() {
    _eventsByGroup.clear();
    _detailsCache.clear();
    _loadingByGroup.clear();
    _errorByGroup.clear();
    _watchedGroups.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _realtimeSub?.cancel();
    _sessionSub?.cancel();
    super.dispose();
  }
}
