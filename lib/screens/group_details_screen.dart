import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../database/expense.dart';
import '../database/group_event.dart';
import '../providers/currency_provider.dart';
import '../providers/event_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../services/debt_simplification_service.dart';
import '../widgets/add_group_friend_button.dart';
import '../widgets/create_event_sheet.dart';
import '../widgets/debt_graph_view.dart';
import '../widgets/paid_breakdown_pie_card.dart';
import '../widgets/loading_spinner.dart';
import '../theme/theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/notifications.dart' as app_notif;
import '../services/expense_write_service.dart';
import 'package:uuid/uuid.dart';
import 'add_expense_screen.dart';
import 'event_details_screen.dart';
import 'expense_details_screen.dart';
import 'friend_details_screen.dart';
import '../services/friendly_error.dart';

class GroupDetailsScreen extends StatefulWidget {
  final int groupId;
  const GroupDetailsScreen({super.key, required this.groupId});

  @override
  State<GroupDetailsScreen> createState() => _GroupDetailsScreenState();
}

class _GroupDetailsScreenState extends State<GroupDetailsScreen>
    with SingleTickerProviderStateMixin {
  bool _loading = true, _error = false;
  String? _errorMsg;
  String? _groupName, _inviteCode;
  final List<Map<String, dynamic>> _members = [];
  final List<Map<String, dynamic>> _activities = [];
  final Map<String, Map<String, double>> _memberBalances = {};
  final Map<String, String> _memberBalanceCurrency = {};
  final Map<String, double> _paidByMember = {};
  DebtSimplificationResult _debtSummary = const DebtSimplificationResult(
    pairwiseDebts: [],
    simplifiedDebts: [],
    netBalances: {},
  );
  bool _showSimplifiedDebts = true;
  final Set<String> _selectedDebtMemberIds = {};
  bool _selectionMode = false;
  final Set<int> _selectedExpenseIds = {};
  int? _selectedEventFilter; // null = All, -1 = No event, >0 = eventId
  late final EventProvider _eventProvider;
  late TabController _tabController;
  int _lastTabIndex = 0;
  String? _currentUserId;
  String? _createdById;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    final groupProvider = Provider.of<GroupProvider>(context, listen: false);
    _currentUserId = groupProvider.currentUserId;
    _eventProvider = Provider.of<EventProvider>(context, listen: false)
      ..watchGroup(widget.groupId);
    _loadAll();

    // Only rebuild when the active tab index actually changes (avoids 60fps
    // jank while swiping between tabs).
    _tabController.addListener(() {
      if (_tabController.index != _lastTabIndex) {
        setState(() => _lastTabIndex = _tabController.index);
      }
    });
  }

  @override
  void dispose() {
    _eventProvider.unwatchGroup(widget.groupId);
    _tabController.dispose();
    super.dispose();
  }

  bool get isAdmin {
    if (_currentUserId == null) return false;
    if (_currentUserId == _createdById) return true;

    final adminMember = _members.firstWhere(
      (m) => m['user_id'] == _currentUserId && m['role'] == 'admin',
      orElse: () => {},
    );
    return adminMember.isNotEmpty;
  }

  Future<void> _loadAll() async {
    if (_groupName == null) {
      setState(() => _loading = true);
    }
    try {
      final groupProvider = Provider.of<GroupProvider>(context, listen: false);
      final eventProvider = Provider.of<EventProvider>(context, listen: false);
      final results = await Future.wait([
        groupProvider.fetchGroupDetails(widget.groupId),
        eventProvider.fetchEventsForGroup(widget.groupId, force: true),
      ]);
      final details = results[0] as Map<String, dynamic>;

      if (!mounted) return;
      setState(() {
        _groupName = details['groupName'];
        _inviteCode = details['inviteCode'];
        _createdById = details['createdById'];
        _members.clear();
        _members.addAll(List<Map<String, dynamic>>.from(details['members']));
        _activities.clear();
        _activities
            .addAll(List<Map<String, dynamic>>.from(details['activities']));
        _memberBalances.clear();
        _memberBalances.addAll(
            Map<String, Map<String, double>>.from(details['memberBalances']));
        _memberBalanceCurrency
          ..clear()
          ..addAll(Map<String, String>.from(
              details['memberBalanceCurrency'] ?? const {}));
        _paidByMember.clear();
        if (details['paidByMember'] is Map) {
          _paidByMember.addAll(
              Map<String, double>.from(details['paidByMember'] as Map));
        }
        _debtSummary = details['debtSummary'] as DebtSimplificationResult? ??
            const DebtSimplificationResult(
              pairwiseDebts: [],
              simplifiedDebts: [],
              netBalances: {},
            );
        _error = false;
        _errorMsg = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = true;
          _errorMsg = e.toString();
        });
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  void _copyInvite() {
    final code = _inviteCode ?? '';
    if (code.isEmpty) return;

    Clipboard.setData(ClipboardData(text: code));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Invite code copied to clipboard!')),
    );
  }

  void _navigateToAddExpense() {
    // With an event filter on, the new expense goes into that event.
    final filterId = _selectedEventFilter;
    final filteredEvent = (filterId != null && filterId > 0)
        ? _eventProvider
            .eventsForGroup(widget.groupId)
            .where((e) => e.id == filterId && !e.isArchived)
            .firstOrNull
        : null;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddExpenseScreen(
          groupId: widget.groupId,
          groupName: _groupName ?? 'Group',
          eventId: filteredEvent?.id,
          eventName: filteredEvent?.displayLabel,
          eventCurrency: filteredEvent?.currency,
        ),
      ),
    ).then((_) => _loadAll());
  }

  String _memberName(String userId) {
    if (userId == _currentUserId) return 'You';
    final match = _members.where((m) => m['user_id'] == userId).firstOrNull;
    if (match == null) return 'Member';
    final full = (match['full_name'] as String?)?.trim();
    if (full != null && full.isNotEmpty) return full;
    return (match['username'] as String?) ?? 'Member';
  }

  Future<void> _addMembersDialog() async {
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    if (friendProvider.friends.isEmpty) {
      await friendProvider.fetchFriendsAndRequests();
    }
    if (!mounted) return;

    final existingIds = _members.map((m) => m['user_id'] as String).toSet();
    final eligibleFriends = friendProvider.friends.where((f) {
      final targetId = (f['linked_user_id'] ?? f['id'])?.toString();
      return targetId != null && !existingIds.contains(targetId);
    }).toList();

    if (eligibleFriends.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'All your friends are already in this group. Share the invite code for others!'),
        ),
      );
      return;
    }

    final Set<String> selectedIds = {};
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add Members'),
          contentPadding: const EdgeInsets.fromLTRB(12, 16, 12, 0),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: eligibleFriends.length,
              itemBuilder: (_, idx) {
                final f = eligibleFriends[idx];
                final id = (f['linked_user_id'] ?? f['id']).toString();
                final isNameOnly =
                    f['is_custom'] == true && f['linked_user_id'] == null;
                final name = (f['full_name'] as String?)?.trim().isNotEmpty == true
                    ? f['full_name']
                    : (f['username'] ?? 'Friend');
                final checked = selectedIds.contains(id);
                return CheckboxListTile(
                  value: checked,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  visualDensity: VisualDensity.compact,
                  title: Text(name),
                  subtitle: isNameOnly
                      ? const Text('Name only')
                      : (f['username'] != null ? Text('@${f['username']}') : null),
                  onChanged: (val) {
                    setDialogState(() {
                      if (val == true) {
                        selectedIds.add(id);
                      } else {
                        selectedIds.remove(id);
                      }
                    });
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              onPressed: selectedIds.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text('ADD (${selectedIds.length})'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == true && selectedIds.isNotEmpty && mounted) {
      setState(() => _loading = true);
      try {
        final gp = Provider.of<GroupProvider>(context, listen: false);
        final customIds = <String>{};
        for (final id in selectedIds) {
          final match = eligibleFriends
              .where((f) =>
                  (f['linked_user_id'] ?? f['id']).toString() == id)
              .firstOrNull;
          if (match != null &&
              match['is_custom'] == true &&
              match['linked_user_id'] == null) {
            customIds.add(id);
          }
        }
        await gp.addMembersToGroup(
          widget.groupId,
          selectedIds.toList(),
          customFriendIds: customIds,
        );
        await _loadAll();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: AppSemanticColors.positiveFill,
              content: Text(
                'Added ${selectedIds.length} member${selectedIds.length == 1 ? '' : 's'} to group',
                style:
                    const TextStyle(color: AppSemanticColors.onPositiveFill),
              ),
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          setState(() => _loading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed to add members: ${friendlyError(e)}')),
          );
        }
      }
    }
  }

  Future<void> _confirmDeleteExpense(Expense expense) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Expense'),
        content: Text(
            'Delete "${expense.description}"? This will remove it from all balances.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppSemanticColors.negativeFill,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _loading = true);
    final expProvider = Provider.of<ExpenseProvider>(context, listen: false);
    final ok = await expProvider.deleteExpense(expense.id);
    if (ok && mounted) {
      await expProvider.fetchUserOverallBalances(force: true);
      if (mounted) {
        await Provider.of<FriendProvider>(context, listen: false)
            .fetchFriendsAndRequests(force: true);
      }
      await _loadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Expense deleted')),
        );
      }
    } else if (mounted) {
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not delete expense')),
      );
    }
  }

  void _enterSelectionMode(int initialId) {
    setState(() {
      _selectionMode = true;
      _selectedExpenseIds.add(initialId);
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _selectionMode = false;
      _selectedExpenseIds.clear();
    });
  }

  void _toggleSelectAll() {
    final allIds = _activities
        .map((a) => (a['expense'] as Expense?)?.id)
        .whereType<int>()
        .toSet();
    setState(() {
      if (allIds.isNotEmpty && allIds.every(_selectedExpenseIds.contains)) {
        _selectedExpenseIds.removeAll(allIds);
      } else {
        _selectedExpenseIds.addAll(allIds);
      }
    });
  }

  Future<void> _confirmDeleteSelected() async {
    if (_selectedExpenseIds.isEmpty) return;
    final count = _selectedExpenseIds.length;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete $count Expense${count == 1 ? '' : 's'}'),
        content: Text(
            'Delete $count selected expense${count == 1 ? '' : 's'}? This will remove them from all balances.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppSemanticColors.negativeFill,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _loading = true);
    final expProvider = Provider.of<ExpenseProvider>(context, listen: false);
    final deletedCount =
        await expProvider.deleteExpenses(_selectedExpenseIds.toList());
    if (!mounted) return;
    _exitSelectionMode();
    if (deletedCount > 0) {
      await expProvider.fetchUserOverallBalances(force: true);
      if (mounted) {
        await Provider.of<FriendProvider>(context, listen: false)
            .fetchFriendsAndRequests(force: true);
      }
      await _loadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text(
                  'Deleted $deletedCount expense${deletedCount == 1 ? '' : 's'}')),
        );
      }
    } else {
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Could not delete selected expenses (permission denied or RLS blocked).'),
        ),
      );
    }
  }

  void _showExpenseContextMenu(Expense expense) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                expense.description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.check_box_outlined),
              title: const Text('Select'),
              onTap: () {
                Navigator.pop(ctx);
                _enterSelectionMode(expense.id);
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline,
                  color: AppSemanticColors.negative(context)),
              title: Text(
                'Delete',
                style: TextStyle(color: AppSemanticColors.negative(context)),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDeleteExpense(expense);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _settleDebtEdge(DebtEdge edge) async {
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final fromName = _memberName(edge.fromUserId);
    final toName = _memberName(edge.toUserId);
    final formatted = currencyProvider.formatIn(edge.amount, edge.currency);

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Record Settlement'),
        content: Text(
          'Mark $fromName → $toName ($formatted) as settled for this group?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('SETTLE'),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;
    setState(() => _loading = true);

    try {
      final now = DateTime.now().toUtc().toIso8601String();
      final client = Supabase.instance.client;
      // Expense + both participant rows in one transaction.
      final expId = await ExpenseWriteService.save(
        expense: {
          'description': 'Settlement — $fromName paid $toName',
          'total_amount': edge.amount,
          // Settle in the currency the debt is in.
          'currency': edge.currency.isNotEmpty
              ? edge.currency
              : currencyProvider.currencyCode,
          'date': now,
          'group_id': widget.groupId,
          'split_type': 'exact',
          'kind': 'settlement',
          'category_id': 7,
        },
        participants: [
          {
            'user_id': edge.fromUserId,
            'share_amount': 0.0,
            'paid_amount': edge.amount,
            'settled': true,
          },
          {
            'user_id': edge.toUserId,
            'share_amount': edge.amount,
            'paid_amount': 0.0,
            'settled': true,
          },
        ],
        clientId: const Uuid().v4(),
      );
      final actorName =
          app_notif.NotificationService.currentUserDisplayName(client);
      final otherId =
          edge.fromUserId == _currentUserId ? edge.toUserId : edge.fromUserId;
      await app_notif.NotificationService().notifyUsersBatch(
        recipientUserIds: [otherId],
        type: 'payment_recorded',
        relatedEntityId: expId,
        relatedEntityType: 'expense',
        contentBuilder: (_) =>
            '$actorName settled ${currencyProvider.formatIn(edge.amount, edge.currency)} in ${_groupName ?? 'group'}',
      );



      if (mounted) {
        try {
          await Provider.of<FriendProvider>(context, listen: false)
              .fetchFriendsAndRequests(force: true);
        } catch (_) {}
      }
      if (mounted) {
        try {
          await Provider.of<ExpenseProvider>(context, listen: false)
              .fetchUserOverallBalances(force: true);
        } catch (_) {}
      }

      HapticFeedback.mediumImpact();
      await _loadAll();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppSemanticColors.positiveFill,
          content: Text(
            'Settled: $fromName paid $toName $formatted',
            style: const TextStyle(color: AppSemanticColors.onPositiveFill),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppSemanticColors.negativeFill,
          content: Text('Could not record settlement: ${friendlyError(e)}'),
        ),
      );
    }
  }

  Future<void> _editGroupInfo() async {
    final TextEditingController nameController =
        TextEditingController(text: _groupName);

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Group Name'),
        content: TextField(
          controller: nameController,
          decoration: const InputDecoration(labelText: 'Group Name'),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('SAVE'),
          ),
        ],
      ),
    );

    if (!mounted) return;

    if (result == true) {
      final newName = nameController.text.trim();

      if (newName.isNotEmpty) {
        setState(() => _loading = true);
        try {
          final groupProvider =
              Provider.of<GroupProvider>(context, listen: false);
          await groupProvider.updateGroupName(widget.groupId, newName);

          if (!mounted) return;
          setState(() {
            _groupName = newName;
          });

          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Group name updated successfully')),
          );
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Error updating group: ${friendlyError(e)}')),
          );
        } finally {
          if (mounted) setState(() => _loading = false);
        }
      }
    }

    nameController.dispose();
  }

  Future<void> _confirmLeave() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave Group'),
        content: const Text('Are you sure you want to leave this group?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppSemanticColors.negativeFill,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('LEAVE'),
          ),
        ],
      ),
    );
    if (result == true && mounted) {
      setState(() => _loading = true);
      try {
        await Provider.of<GroupProvider>(context, listen: false)
            .leaveGroup(widget.groupId);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Left group')),
        );
        Navigator.pop(context);
      } catch (e) {
        if (!mounted) return;
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error leaving group: ${friendlyError(e)}')),
        );
      }
    }
  }

  Future<void> _confirmRemoveMember(String memberId, String memberName, {bool isCustom = false}) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Member'),
        content: Text('Remove $memberName from this group?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppSemanticColors.negativeFill,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('REMOVE'),
          ),
        ],
      ),
    );
    if (result == true && mounted) {
      setState(() => _loading = true);
      try {
        await Provider.of<GroupProvider>(context, listen: false)
            .removeMemberFromGroup(widget.groupId, memberId, isCustom: isCustom);
        await _loadAll();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Removed $memberName')),
        );
      } catch (e) {
        if (!mounted) return;
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error removing member: ${friendlyError(e)}')),
        );
      }
    }
  }

  Future<void> _confirmDelete() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Group'),
        content: const Text(
            'Are you sure you want to delete this group? This action cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppSemanticColors.negativeFill,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('DELETE'),
          ),
        ],
      ),
    );

    if (!mounted) return;

    if (result == true) {
      setState(() => _loading = true);
      try {
        final groupProvider =
            Provider.of<GroupProvider>(context, listen: false);
        await groupProvider.deleteGroup(widget.groupId);

        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Group deleted')),
        );

        Navigator.pop(context);
      } catch (e) {
        if (!mounted) return;
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error deleting group: ${friendlyError(e)}')),
        );
      }
    }
  }

  String _formatDateHeader(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final d = DateTime(date.year, date.month, date.day);
    if (d == today) return 'Today';
    if (d == yesterday) return 'Yesterday';
    return DateFormat('MMM d, yyyy').format(date);
  }

  Future<void> _openCreateEventSheet() async {
    final res = await CreateEventSheet.show(
      context,
      groupId: widget.groupId,
      groupMembers: _members,
    );
    if (res != null && mounted) {
      await _loadAll();
    }
  }

  void _openEventDetails(GroupEvent event) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => EventDetailsScreen(
          eventId: event.id,
          groupId: widget.groupId,
          groupName: _groupName,
        ),
      ),
    ).then((_) => _loadAll());
  }

  void _showAllEventsSheet(
    List<GroupEvent> events,
    CurrencyProvider currencyProvider,
  ) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('All Events', style: Theme.of(ctx).textTheme.titleLarge),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _openCreateEventSheet();
                    },
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('New event'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: events.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (_, idx) {
                    final ev = events[idx];
                    final primary = ev.primaryTotal(currencyProvider.currencyCode);
                    final totalText = primary != null
                        ? currencyProvider.formatIn(primary.value, primary.key)
                        : currencyProvider.formatIn(0, ev.currency ?? currencyProvider.currencyCode);
                    return Card(
                      margin: EdgeInsets.zero,
                      child: ListTile(
                        leading: CircleAvatar(
                          child: Text(
                            ev.emoji?.isNotEmpty == true ? ev.emoji! : '📅',
                          ),
                        ),
                        title: Text(ev.name),
                        subtitle: Text(
                          '${ev.members.length} people · $totalText · ${ev.isLive ? 'Live' : (ev.isArchived ? 'Archived' : (ev.isEnded ? 'Ended' : 'Active'))}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () {
                          Navigator.pop(ctx);
                          _openEventDetails(ev);
                        },
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEventsStripAndFilters(
    BuildContext context,
    List<GroupEvent> allEvents,
    CurrencyProvider currencyProvider,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final visibleEvents = allEvents.where((e) => !e.isArchived).toList();
    final hasArchived = allEvents.any((e) => e.isArchived);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Events',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (hasArchived || visibleEvents.length > 2)
                TextButton(
                  onPressed: () =>
                      _showAllEventsSheet(allEvents, currencyProvider),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: Text(hasArchived ? 'See all (${allEvents.length})' : 'See all'),
                ),
            ],
          ),
        ),
        SizedBox(
          height: 92,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              for (final ev in visibleEvents)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Opacity(
                    opacity: ev.isEnded ? 0.65 : 1.0,
                    child: Card(
                      margin: EdgeInsets.zero,
                      elevation: 1,
                      surfaceTintColor: Colors.transparent,
                      color: colorScheme.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _openEventDetails(ev),
                        child: Container(
                          width: 176,
                          padding: const EdgeInsets.all(10),
                          child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    ev.displayLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (ev.isLive)
                                  Container(
                                    margin: const EdgeInsets.only(left: 4),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppSemanticColors.positive(context)
                                          .withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'Live',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color:
                                            AppSemanticColors.positive(context),
                                      ),
                                    ),
                                  )
                                else if (ev.isEnded)
                                  Container(
                                    margin: const EdgeInsets.only(left: 4),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: colorScheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'Ended',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            Text(
                              '${ev.members.length} ${ev.members.length == 1 ? 'person' : 'people'}',
                              style: theme.textTheme.bodySmall,
                            ),
                            Builder(builder: (context) {
                              final primary = ev.primaryTotal(
                                  currencyProvider.currencyCode);
                              final totalText = primary != null
                                  ? currencyProvider.formatIn(
                                      primary.value, primary.key)
                                  : currencyProvider.formatIn(
                                      0,
                                      ev.currency ??
                                          currencyProvider.currencyCode);
                              return Text(
                                totalText,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                surfaceTintColor: Colors.transparent,
                color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _openCreateEventSheet,
                  child: SizedBox(
                    width: 120,
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_circle_outline,
                              color: AppSemanticColors.positive(context)),
                          const SizedBox(height: 6),
                          Text(
                            '+ New event',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: AppSemanticColors.positive(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (visibleEvents.isNotEmpty) ...[
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: const Text('All'),
                    selected: _selectedEventFilter == null,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) =>
                        setState(() => _selectedEventFilter = null),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: FilterChip(
                    label: const Text('No event'),
                    selected: _selectedEventFilter == -1,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() =>
                        _selectedEventFilter =
                            _selectedEventFilter == -1 ? null : -1),
                  ),
                ),
                for (final ev in visibleEvents)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      label: Text(ev.displayLabel),
                      selected: _selectedEventFilter == ev.id,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() =>
                          _selectedEventFilter =
                              _selectedEventFilter == ev.id ? null : ev.id),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildGroupedGroupExpensesList(
    BuildContext context,
    CurrencyProvider currencyProvider,
    List<GroupEvent> allEvents,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final eventById = {for (final e in allEvents) e.id: e};

    final filteredActivities = _activities.where((a) {
      final exp = a['expense'] as Expense?;
      final eid = exp?.eventId;
      if (_selectedEventFilter == null) return true;
      if (_selectedEventFilter == -1) return eid == null;
      return eid == _selectedEventFilter;
    }).toList();

    final List<Widget> children = [
      _buildEventsStripAndFilters(context, allEvents, currencyProvider),
    ];

    if (filteredActivities.isEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
          child: Center(
            child: Column(
              children: [
                Icon(Icons.receipt_long, size: 52, color: colorScheme.outline),
                const SizedBox(height: 12),
                Text(
                  _activities.isEmpty
                      ? 'No expenses yet'
                      : 'No expenses in this filter',
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                ElevatedButton.icon(
                  onPressed: _navigateToAddExpense,
                  icon: const Icon(Icons.add),
                  label: const Text('Add an expense'),
                ),
              ],
            ),
          ),
        ),
      );
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 96),
        children: children,
      );
    }

    String? currentHeader;

    for (final a in filteredActivities) {
      final ts = (a['when'] as DateTime).toLocal();
      final header = _formatDateHeader(ts);
      if (header != currentHeader) {
        currentHeader = header;
        children.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Text(
              header,
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.bold,
                color: colorScheme.primary,
              ),
            ),
          ),
        );
      }

      final expense = a['expense'] as Expense?;
      final isSettlement = expense?.isSettlement ?? false;
      final ev = expense?.eventId != null ? eventById[expense!.eventId!] : null;
      final rawAmt = a['amount'];
      final amount = rawAmt is num
          ? rawAmt.toDouble()
          : (double.tryParse(rawAmt?.toString() ?? '') ?? 0.0);

      children.add(
        Card(
          color: isSettlement
              ? colorScheme.tertiaryContainer.withValues(alpha: 0.32)
              : null,
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: ListTile(
            onTap: expense == null
                ? null
                : () {
                    if (_selectionMode) {
                      setState(() {
                        if (_selectedExpenseIds.contains(expense.id)) {
                          _selectedExpenseIds.remove(expense.id);
                        } else {
                          _selectedExpenseIds.add(expense.id);
                        }
                      });
                      return;
                    }
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ExpenseDetailsScreen(expense: expense),
                      ),
                    ).then((_) => _loadAll());
                  },
            onLongPress: expense == null
                ? null
                : () {
                    HapticFeedback.lightImpact();
                    if (_selectionMode) {
                      setState(() {
                        if (_selectedExpenseIds.contains(expense.id)) {
                          _selectedExpenseIds.remove(expense.id);
                        } else {
                          _selectedExpenseIds.add(expense.id);
                        }
                      });
                    } else {
                      _showExpenseContextMenu(expense);
                    }
                  },
            leading: (_selectionMode && expense != null)
                ? Checkbox(
                    value: _selectedExpenseIds.contains(expense.id),
                    onChanged: (val) {
                      setState(() {
                        if (val == true) {
                          _selectedExpenseIds.add(expense.id);
                        } else {
                          _selectedExpenseIds.remove(expense.id);
                        }
                      });
                    },
                  )
                : Builder(builder: (context) {
                    final badge = AppPalette.categoryColors(
                      context,
                      expense?.categoryName ?? 'Other',
                      isSettlement: isSettlement,
                    );
                    return CircleAvatar(
                      backgroundColor: badge.background,
                      child: Icon(
                        isSettlement ? Icons.handshake : Icons.receipt_long,
                        color: badge.foreground,
                      ),
                    );
                  }),
            title: Row(
              children: [
                Text(
                  currencyProvider.formatIn(amount, expense?.currency),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '• ${a['actor']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ),
              ],
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a['desc']),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      DateFormat('h:mm a').format(ts),
                      style: TextStyle(
                        fontSize: 12,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (ev != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: colorScheme.secondaryContainer
                              .withValues(alpha: 0.7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          ev.displayLabel,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
            isThreeLine: true,
          ),
        ),
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 96),
      children: children,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currencyProvider = Provider.of<CurrencyProvider>(context);
    final bool hasMultipleMembers = _members.length > 1;
    final primaryColor = colorScheme.primary;
    final onPrimaryColor = colorScheme.onPrimary;
    final textColor = colorScheme.onSurface;

    if (_loading && _groupName == null) {
      return const Scaffold(
        body: LoadingSpinner(
          initialMessage: 'Loading group details...',
          wakeUpMessage: 'Please wait as the backend wakes up...',
        ),
      );
    }
    if (_error) {
      return Scaffold(
        appBar: AppBar(title: const Text('Group Details')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Error: $_errorMsg', textAlign: TextAlign.center),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: _loadAll,
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final bool isSubsetFiltered = _selectedDebtMemberIds.length >= 2;
    final bool isSingleMemberFiltered = _selectedDebtMemberIds.length == 1;

    final DebtSimplificationResult effectiveDebtSummary;
    final List<Map<String, dynamic>> graphMembers;
    if (isSubsetFiltered) {
      effectiveDebtSummary = DebtSimplificationService.simplifyForMembers(
        pairwiseDebts: _debtSummary.pairwiseDebts,
        memberIds: _selectedDebtMemberIds,
      );
      graphMembers = _members
          .where((m) => _selectedDebtMemberIds.contains(m['user_id']))
          .toList();
    } else if (isSingleMemberFiltered) {
      final onlyId = _selectedDebtMemberIds.first;
      effectiveDebtSummary = DebtSimplificationResult(
        pairwiseDebts: _debtSummary.pairwiseDebts
            .where((e) => e.fromUserId == onlyId || e.toUserId == onlyId)
            .toList(),
        simplifiedDebts: _debtSummary.simplifiedDebts
            .where((e) => e.fromUserId == onlyId || e.toUserId == onlyId)
            .toList(),
        netBalances: _debtSummary.netBalances,
      );
      graphMembers = _members;
    } else {
      effectiveDebtSummary = _debtSummary;
      graphMembers = _members;
    }

    final activeEdges = _showSimplifiedDebts
        ? effectiveDebtSummary.simplifiedDebts
        : effectiveDebtSummary.pairwiseDebts;

    return PopScope(
      canPop: !_selectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectionMode) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
      appBar: _selectionMode
          ? AppBar(
              backgroundColor: primaryColor,
              foregroundColor: onPrimaryColor,
              iconTheme: IconThemeData(color: onPrimaryColor),
              actionsIconTheme: IconThemeData(color: onPrimaryColor),
              titleTextStyle: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: onPrimaryColor,
                  ),
              leading: IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Cancel selection',
                onPressed: _exitSelectionMode,
              ),
              title: Text('${_selectedExpenseIds.length} selected'),
              actions: [
                IconButton(
                  icon: const Icon(Icons.select_all),
                  tooltip: 'Select all',
                  onPressed: _toggleSelectAll,
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Delete selected',
                  onPressed: _selectedExpenseIds.isEmpty
                      ? null
                      : _confirmDeleteSelected,
                ),
              ],
            )
          : AppBar(
              backgroundColor: primaryColor,
              foregroundColor: onPrimaryColor,
              iconTheme: IconThemeData(color: onPrimaryColor),
              actionsIconTheme: IconThemeData(color: onPrimaryColor),
              titleTextStyle: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: onPrimaryColor,
                  ),
              title: Text(_groupName ?? 'Group Details'),
              actions: [
          IconButton(
            icon: const Icon(Icons.person_add_outlined),
            tooltip: 'Add Members',
            onPressed: _addMembersDialog,
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'edit') {
                _editGroupInfo();
              } else if (value == 'delete') {
                _confirmDelete();
              } else if (value == 'leave') {
                _confirmLeave();
              }
            },
            icon: Icon(Icons.more_vert, color: onPrimaryColor),
            itemBuilder: (context) => [
              if (isAdmin) ...[
                PopupMenuItem<String>(
                  value: 'edit',
                  child: Row(
                    children: [
                      Icon(Icons.edit, color: textColor),
                      const SizedBox(width: 8),
                      const Text('Edit Group Name'),
                    ],
                  ),
                ),
                PopupMenuItem<String>(
                  value: 'delete',
                  child: Row(
                    children: [
                      Icon(Icons.delete_forever,
                          color: AppSemanticColors.negative(context)),
                      const SizedBox(width: 8),
                      Text('Delete Group',
                          style: TextStyle(
                              color: AppSemanticColors.negative(context))),
                    ],
                  ),
                ),
              ] else
                PopupMenuItem<String>(
                  value: 'leave',
                  child: Row(
                    children: [
                      Icon(Icons.exit_to_app,
                          color: AppSemanticColors.negative(context)),
                      const SizedBox(width: 8),
                      Text('Leave Group',
                          style: TextStyle(
                              color: AppSemanticColors.negative(context))),
                    ],
                  ),
                ),
            ],
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: onPrimaryColor,
          dividerColor: Colors.transparent,
          labelColor: onPrimaryColor,
          unselectedLabelColor: onPrimaryColor.withAlpha((0.7 * 255).round()),
          tabs: const [
            Tab(text: 'MEMBERS'),
            Tab(text: 'EXPENSES'),
            Tab(text: 'DEBTS'),
          ],
        ),
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          hasMultipleMembers
              // Invite / add actions only make sense on the Members tab.
              ? AnimatedBuilder(
                  animation: _tabController,
                  builder: (context, child) => _tabController.index == 0
                      ? child!
                      : const SizedBox.shrink(),
                  child: Padding(
                  padding:
                      const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: SizedBox(
                    height: 44,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: _addMembersDialog,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              fixedSize: const Size.fromHeight(44),
                              visualDensity: VisualDensity.standard,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: const Icon(Icons.person_add_outlined, size: 18),
                            label: const Text('Add members'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: IconButton.filledTonal(
                            onPressed: _copyInvite,
                            tooltip: 'Copy invite code',
                            style: IconButton.styleFrom(
                              minimumSize: const Size(44, 44),
                              fixedSize: const Size(44, 44),
                              visualDensity: VisualDensity.standard,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              backgroundColor: colorScheme.secondaryContainer,
                              foregroundColor: colorScheme.onSecondaryContainer,
                            ),
                            icon: const Icon(Icons.copy, size: 18),
                          ),
                        ),
                      ],
                    ),
                  ),
                ))
              : Card(
                  margin: const EdgeInsets.all(16),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.people_alt),
                            const SizedBox(width: 8),
                            Text(
                              'Invite Friends',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Share this code with friends so they can join this group:',
                          style: theme.textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 8),
                        InkWell(
                          onTap: _copyInvite,
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 16,
                            ),
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _inviteCode ?? '',
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      fontFamily: 'monospace',
                                      letterSpacing: 1.5,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Icon(
                                  Icons.copy,
                                  color: AppSemanticColors.positive(context),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                // 1. Members Tab
                RefreshIndicator(
                  onRefresh: _loadAll,
                  child: _members.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: const [
                            SizedBox(height: 80),
                            Center(child: Text('No members found')),
                          ],
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: _members.length,
                          itemBuilder: (context, i) {
                            final m = _members[i];
                            final isCurrentUser = m['user_id'] == _currentUserId;
                            final isMemberAdmin = m['role'] == 'admin';

                            final memberId = m['user_id'] as String;
                            final balances = _memberBalances[memberId] ??
                                {'youOwe': 0.0, 'youAreOwed': 0.0};
                            final double youOwe = isCurrentUser
                                ? 0.0
                                : (balances['youOwe'] ?? 0.0);
                            final double youAreOwed = isCurrentUser
                                ? 0.0
                                : (balances['youAreOwed'] ?? 0.0);
                            final memberCurrency =
                                _memberBalanceCurrency[memberId] ??
                                    currencyProvider.currencyCode;

                            return Card(
                              margin: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 4,
                                ),
                                onTap: isCurrentUser
                                      ? null
                                      : () {
                                          final targetId = context
                                              .read<FriendProvider>()
                                              .resolveAdoptedFriendId(memberId);
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  FriendDetailsScreen(
                                                      friendId: targetId),
                                            ),
                                          ).then((_) => _loadAll());
                                        },
                                  leading: Builder(builder: (context) {
                                    final avatarColors =
                                        AppPalette.avatarColors(context, memberId);
                                    final memberName = (m['full_name'] ??
                                            m['username'] ??
                                            'M')
                                        .toString();
                                    return CircleAvatar(
                                      backgroundImage: m['avatar_url'] != null
                                          ? NetworkImage(m['avatar_url'])
                                          : null,
                                      backgroundColor: avatarColors.background,
                                      child: m['avatar_url'] == null
                                          ? Text(
                                              memberName.isNotEmpty
                                                  ? memberName[0].toUpperCase()
                                                  : '?',
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                color: avatarColors.foreground,
                                              ),
                                            )
                                          : null,
                                    );
                                  }),
                                  title: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          m['full_name'] ??
                                              m['username'] ??
                                              'Unknown',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      if (isCurrentUser)
                                        Container(
                                          margin:
                                              const EdgeInsets.only(left: 4),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colorScheme.primaryContainer,
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: Text(
                                            'YOU',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: colorScheme
                                                  .onPrimaryContainer,
                                            ),
                                          ),
                                        ),
                                      if (isMemberAdmin)
                                        Container(
                                          margin:
                                              const EdgeInsets.only(left: 4),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: Colors.amber,
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: const Text(
                                            'ADMIN',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.black,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        (m['is_custom'] == true ||
                                                m['username'] == null ||
                                                m['username']
                                                    .toString()
                                                    .trim()
                                                    .isEmpty)
                                            ? 'Name-only friend'
                                            : '@${m['username']}',
                                      ),
                                      if (!isCurrentUser) ...[
                                        const SizedBox(height: 4),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 4,
                                          children: [
                                            if (youOwe > 0)
                                              Chip(
                                                materialTapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                backgroundColor:
                                                    AppSemanticColors.negative(
                                                            context)
                                                        .withValues(
                                                            alpha: 0.12),
                                                label: Text(
                                                  'You owe: ${currencyProvider.formatIn(youOwe, memberCurrency)}',
                                                  style: TextStyle(
                                                    color: AppSemanticColors
                                                        .negative(context),
                                                    fontWeight: FontWeight.w500,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                            if (youAreOwed > 0)
                                              Chip(
                                                materialTapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                backgroundColor:
                                                    AppSemanticColors.positive(
                                                            context)
                                                        .withValues(
                                                            alpha: 0.12),
                                                label: Text(
                                                  'Owes you: ${currencyProvider.formatIn(youAreOwed, memberCurrency)}',
                                                  style: TextStyle(
                                                    color: AppSemanticColors
                                                        .positive(context),
                                                    fontWeight: FontWeight.w500,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                            if (youOwe == 0 && youAreOwed == 0)
                                              Chip(
                                                materialTapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                                visualDensity:
                                                    VisualDensity.compact,
                                                backgroundColor: colorScheme
                                                    .surfaceContainerHighest,
                                                label: Text(
                                                  'Settled up',
                                                  style: TextStyle(
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                    fontWeight: FontWeight.w500,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                  trailing: isCurrentUser
                                      ? null
                                      : Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            AddGroupFriendButton(
                                              groupId: widget.groupId,
                                              memberId: memberId,
                                              memberName: (m['full_name'] ??
                                                      m['username'] ??
                                                      'Friend')
                                                  .toString(),
                                              isCustom: m['is_custom'] == true,
                                              linkedUserId:
                                                  m['linked_user_id']?.toString(),
                                              compact: isAdmin,
                                            ),
                                            if (isAdmin)
                                              IconButton(
                                                icon: Icon(
                                                  Icons.person_remove_outlined,
                                                  size: 20,
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                                visualDensity:
                                                    VisualDensity.compact,
                                                constraints:
                                                    const BoxConstraints(
                                                  minWidth: 34,
                                                  minHeight: 34,
                                                ),
                                                padding: EdgeInsets.zero,
                                                tooltip: 'Remove member',
                                                onPressed: () =>
                                                    _confirmRemoveMember(
                                                  memberId,
                                                  (m['full_name'] ??
                                                          m['username'] ??
                                                          'member')
                                                      .toString(),
                                                  isCustom:
                                                      m['is_custom'] == true,
                                                ),
                                              ),
                                          ],
                                        ),
                                  isThreeLine: !isCurrentUser,
                              ),
                            );
                          },
                        ),
                ),

                // 2. Expenses Tab
                RefreshIndicator(
                  onRefresh: _loadAll,
                  child: Consumer<EventProvider>(
                    builder: (context, eventProvider, _) {
                      final allEvents =
                          eventProvider.eventsForGroup(widget.groupId);
                      return _buildGroupedGroupExpensesList(
                        context,
                        currencyProvider,
                        allEvents,
                      );
                    },
                  ),
                ),

                // 3. Debts & Graph Tab
                RefreshIndicator(
                  onRefresh: _loadAll,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                    children: [
                      SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment<bool>(
                            value: true,
                            label: Text('Simplified'),
                          ),
                          ButtonSegment<bool>(
                            value: false,
                            label: Text('All debts'),
                          ),
                        ],
                        selected: {_showSimplifiedDebts},
                        showSelectedIcon: false,
                        onSelectionChanged: (sel) {
                          setState(() => _showSimplifiedDebts = sel.first);
                        },
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _showSimplifiedDebts
                                  ? 'Payments to settle (${activeEdges.length})'
                                  : 'All debts (${activeEdges.length})',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (_members.length >= 3)
                            IconButton(
                              tooltip: 'Filter members',
                              visualDensity: VisualDensity.compact,
                              onPressed: _showDebtMemberFilter,
                              icon: Badge(
                                isLabelVisible:
                                    _selectedDebtMemberIds.isNotEmpty,
                                smallSize: 8,
                                child: const Icon(Icons.filter_list),
                              ),
                            ),
                        ],
                      ),
                      if (isSingleMemberFiltered)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            'Select at least 2 members to compare debts between them.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      if (activeEdges.isEmpty)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              children: [
                                Icon(
                                  Icons.check_circle_outline,
                                  size: 44,
                                  color: AppSemanticColors.positive(context),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  isSubsetFiltered
                                      ? 'No debts between selected members!'
                                      : 'Everyone is settled up!',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        for (int idx = 0; idx < activeEdges.length; idx++)
                          Builder(builder: (context) {
                            final edge = activeEdges[idx];
                            final isMyDebt = edge.fromUserId == _currentUserId;
                            final isOwedToMe = edge.toUserId == _currentUserId;
                            // Colour only means something when it is about
                            // you: red = you pay, green = you receive.
                            // Everyone else's debts stay neutral.
                            final accent = isMyDebt
                                ? AppSemanticColors.negative(context)
                                : isOwedToMe
                                    ? AppSemanticColors.positive(context)
                                    : colorScheme.onSurface;
                            final fromName = _memberName(edge.fromUserId);
                            final verb = isMyDebt ? 'pay' : 'pays';
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: Padding(
                                padding:
                                    const EdgeInsets.fromLTRB(14, 12, 8, 12),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: accent.withValues(
                                          alpha: (isMyDebt || isOwedToMe)
                                              ? 0.16
                                              : 0.08),
                                      child: Icon(
                                        isMyDebt
                                            ? Icons.north_east
                                            : isOwedToMe
                                                ? Icons.south_west
                                                : Icons.sync_alt,
                                        size: 18,
                                        color: accent,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '$fromName $verb ${_memberName(edge.toUserId)}',
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.textTheme.bodyMedium
                                                ?.copyWith(
                                                    fontWeight:
                                                        FontWeight.w500),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            currencyProvider.formatIn(
                                                edge.amount, edge.currency),
                                            style: theme.textTheme.titleMedium
                                                ?.copyWith(
                                              fontWeight: FontWeight.bold,
                                              color: accent,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (isMyDebt || isOwedToMe)
                                      _debtActions(
                                          edge, isOwedToMe, currencyProvider),
                                  ],
                                ),
                              ),
                            );
                          }),
                      const SizedBox(height: 16),
                      const SizedBox(height: 16),
                      Card(
                        child: Theme(
                          data: theme.copyWith(dividerColor: Colors.transparent),
                          child: ExpansionTile(
                            tilePadding:
                                const EdgeInsets.symmetric(horizontal: 16),
                            childrenPadding:
                                const EdgeInsets.fromLTRB(12, 0, 12, 12),
                            leading: Icon(Icons.hub_outlined,
                                size: 20, color: colorScheme.primary),
                            title: Text(
                              isSubsetFiltered
                                  ? 'Debt graph (${graphMembers.length} selected)'
                                  : 'Debt graph',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            children: [
                              // The graph shows one currency (the group's
                              // headline one); the list above shows all.
                              DebtGraphView(
                                members: graphMembers,
                                edges: activeEdges
                                    .where((e) =>
                                        e.currency ==
                                        effectiveDebtSummary.primaryCurrency)
                                    .toList(),
                                netBalances: effectiveDebtSummary.netBalances,
                                currentUserId: _currentUserId,
                                formatAmount: (v) => currencyProvider.formatIn(
                                    v, effectiveDebtSummary.primaryCurrency),
                                onEdgeTap: (edge) {
                                  if (edge.fromUserId == _currentUserId ||
                                      edge.toUserId == _currentUserId) {
                                    _settleDebtEdge(edge);
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                            'Only members involved in a payment can record it.'),
                                      ),
                                    );
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Builder(
                        builder: (context) {
                          final statsCurrency =
                              _debtSummary.primaryCurrency.isNotEmpty
                                  ? _debtSummary.primaryCurrency
                                  : currencyProvider.currencyCode;
                          // One currency only, matching paidByMember.
                          final nonSettlementActivities = _activities
                              .where((a) =>
                                  !((a['expense'] as Expense?)?.isSettlement ??
                                      false))
                              .where((a) =>
                                  ((a['expense'] as Expense?)?.currency ??
                                      statsCurrency) ==
                                  statsCurrency)
                              .toList();
                          final totalGroupAmount =
                              nonSettlementActivities.fold<double>(
                            0.0,
                            (sum, a) =>
                                sum +
                                ((a['amount'] as num?)?.toDouble() ?? 0.0),
                          );
                          const palette = [
                            Color(0xFF2E7D32),
                            Color(0xFF1565C0),
                            Color(0xFF6A1B9A),
                            Color(0xFFEF6C00),
                            Color(0xFF00838F),
                            Color(0xFFC62828),
                          ];
                          final slices = <PaidSlice>[];
                          int colorIdx = 0;
                          for (final m in _members) {
                            final mid = m['user_id']?.toString() ?? '';
                            final paid = _paidByMember[mid] ?? 0.0;
                            if (paid <= 0.01) continue;
                            final isMe = mid == _currentUserId;
                            final label = isMe
                                ? 'You'
                                : ((m['full_name'] as String?)?.isNotEmpty ==
                                        true
                                    ? m['full_name'].toString()
                                    : (m['username']?.toString() ?? 'Member'));
                            slices.add(PaidSlice(
                              label: label,
                              amount: paid,
                              color: palette[colorIdx % palette.length],
                            ));
                            colorIdx++;
                          }

                          return PaidBreakdownPieCard(
                            title: 'Group Statistics',
                            totalExpensesCount: nonSettlementActivities.length,
                            totalAmount: totalGroupAmount,
                            slices: slices,
                            formatAmount: (v) =>
                                currencyProvider.formatIn(v, statsCurrency),
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      floatingActionButton: _tabController.index == 1
          ? FloatingActionButton(
              onPressed: _navigateToAddExpense,
              backgroundColor: primaryColor,
              foregroundColor: onPrimaryColor,
              child: const Icon(Icons.add),
            )
          : null,
    ),
    );
  }

  Future<void> _showDebtMemberFilter() {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('Show debts between',
                            style: Theme.of(ctx).textTheme.titleMedium),
                      ),
                      TextButton(
                        onPressed: _selectedDebtMemberIds.isEmpty
                            ? null
                            : () {
                                setState(() => _selectedDebtMemberIds.clear());
                                setSheet(() {});
                              },
                        child: const Text('Clear'),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final m in _members)
                        CheckboxListTile(
                          dense: true,
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 12),
                          controlAffinity: ListTileControlAffinity.trailing,
                          title: Text(_memberName(m['user_id'] as String)),
                          value: _selectedDebtMemberIds
                              .contains(m['user_id'] as String),
                          onChanged: (v) {
                            final uid = m['user_id'] as String;
                            setState(() {
                              if (v == true) {
                                _selectedDebtMemberIds.add(uid);
                              } else {
                                _selectedDebtMemberIds.remove(uid);
                              }
                            });
                            setSheet(() {});
                          },
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _debtActions(DebtEdge edge, bool isOwedToMe, CurrencyProvider currencyProvider) {
    return Builder(builder: (context) {

                                    return Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (isOwedToMe)
                                            IconButton(
                                              icon: const Icon(
                                                  Icons
                                                      .notifications_active_outlined,
                                                  size: 20),
                                              tooltip: 'Send reminder',
                                              onPressed: () async {
                                                final res = await app_notif
                                                        .NotificationService()
                                                    .sendSettlementReminder(
                                                  toUserId: edge.fromUserId,
                                                  amountOwed: edge.amount,
                                                  formattedAmount:
                                                      currencyProvider.formatIn(
                                                          edge.amount,
                                                          edge.currency),
                                                );
                                                if (!context.mounted) return;
                                                if (res.sent) {
                                                  HapticFeedback.mediumImpact();
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                          'Reminder sent to ${_memberName(edge.fromUserId)}'),
                                                    ),
                                                  );
                                                } else if (res
                                                        .cooldownRemaining !=
                                                    null) {
                                                  final hrs = res
                                                      .cooldownRemaining!
                                                      .inHours;
                                                  final mins = res
                                                      .cooldownRemaining!
                                                      .inMinutes
                                                      .remainder(60);
                                                  final waitText = hrs > 0
                                                      ? '${hrs}h ${mins}m'
                                                      : '${mins}m';
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                          'Already reminded today — retry in $waitText'),
                                                    ),
                                                  );
                                                }
                                              },
                                            ),
                                          FilledButton.tonal(
                                            onPressed: () =>
                                                _settleDebtEdge(edge),
                                            child: const Text('Settle'),
                                          ),
                                        ],
                                      );
    });
  }
}
