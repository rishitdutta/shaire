import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../database/expense.dart';
import '../providers/currency_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../services/debt_simplification_service.dart';
import '../widgets/debt_graph_view.dart';
import '../widgets/loading_spinner.dart';
import '../theme/theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/notifications.dart' as app_notif;
import 'add_expense_screen.dart';
import 'expense_details_screen.dart';
import 'friend_details_screen.dart';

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
  DebtSimplificationResult _debtSummary = const DebtSimplificationResult(
    pairwiseDebts: [],
    simplifiedDebts: [],
    netBalances: {},
  );
  bool _showSimplifiedDebts = true;
  bool _selectionMode = false;
  final Set<int> _selectedExpenseIds = {};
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
      final details = await groupProvider.fetchGroupDetails(widget.groupId);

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
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddExpenseScreen(
          groupId: widget.groupId,
          groupName: _groupName ?? 'Group',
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
            SnackBar(content: Text('Failed to add members: $e')),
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
    final formatted = currencyProvider.format(edge.amount);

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
      final now = DateTime.now().toIso8601String();
      final client = Supabase.instance.client;
      final expRow = await client
          .from('expenses')
          .insert({
            'description': 'Settlement — $fromName paid $toName',
            'total_amount': edge.amount,
            'currency': currencyProvider.currencyCode,
            'date': now,
            'created_by': _currentUserId ?? edge.fromUserId,
            'group_id': widget.groupId,
            'split_type': 'settlement',
            'category_id': 7,
            'created_at': now,
            'updated_at': now,
          })
          .select('id')
          .single();
      final expId = expRow['id'] as int;
      await client.from('expense_participants').insert([
        {
          'expense_id': expId,
          'user_id': edge.fromUserId,
          'share_amount': 0.0,
          'paid_amount': edge.amount,
          'settled': true,
        },
        {
          'expense_id': expId,
          'user_id': edge.toUserId,
          'share_amount': edge.amount,
          'paid_amount': 0.0,
          'settled': true,
        },
      ]);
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
            '$actorName settled ${currencyProvider.format(edge.amount)} in ${_groupName ?? 'group'}',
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
          content: Text('Could not record settlement: $e'),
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
            SnackBar(content: Text('Error updating group: $e')),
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
          SnackBar(content: Text('Error leaving group: $e')),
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
          SnackBar(content: Text('Error removing member: $e')),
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
          SnackBar(content: Text('Error deleting group: $e')),
        );
      }
    }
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

    final activeEdges = _showSimplifiedDebts
        ? _debtSummary.simplifiedDebts
        : _debtSummary.pairwiseDebts;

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
          dividerColor: onPrimaryColor,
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
              ? Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      ElevatedButton.icon(
                        onPressed: _copyInvite,
                        icon: const Icon(Icons.copy, size: 18),
                        label: const Text('Copy Invite Code'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: primaryColor,
                          foregroundColor: onPrimaryColor,
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _addMembersDialog,
                        icon: const Icon(Icons.person_add_outlined, size: 18),
                        label: const Text('Add'),
                      ),
                    ],
                  ),
                )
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
                                  color: colorScheme.primary,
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

                            return Card(
                              margin: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: ListTile(
                                  onTap: isCurrentUser
                                      ? null
                                      : () {
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (_) =>
                                                  FriendDetailsScreen(
                                                      friendId: memberId),
                                            ),
                                          ).then((_) => _loadAll());
                                        },
                                  leading: CircleAvatar(
                                    backgroundImage: m['avatar_url'] != null
                                        ? NetworkImage(m['avatar_url'])
                                        : null,
                                    backgroundColor: colorScheme.primary
                                        .withValues(alpha: .2),
                                    child: m['avatar_url'] == null
                                        ? const Icon(Icons.person)
                                        : null,
                                  ),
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
                                      Text('@${m['username'] ?? ''}'),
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
                                                  'You owe: ${currencyProvider.format(youOwe)}',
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
                                                  'Owes you: ${currencyProvider.format(youAreOwed)}',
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
                                  trailing: (isAdmin && !isCurrentUser)
                                      ? IconButton(
                                          icon: Icon(
                                            Icons.person_remove_outlined,
                                            size: 20,
                                            color: colorScheme.onSurfaceVariant,
                                          ),
                                          tooltip: 'Remove member',
                                          onPressed: () => _confirmRemoveMember(
                                            memberId,
                                            (m['full_name'] ??
                                                    m['username'] ??
                                                    'member')
                                                .toString(),
                                            isCustom: m['is_custom'] == true,
                                          ),
                                        )
                                      : null,
                                  isThreeLine: !isCurrentUser,
                                ),
                              ),
                            );
                          },
                        ),
                ),

                // 2. Expenses Tab
                RefreshIndicator(
                  onRefresh: _loadAll,
                  child: _activities.isEmpty
                      ? ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          children: [
                            const SizedBox(height: 80),
                            Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.receipt_long,
                                    size: 64,
                                    color: colorScheme.outline,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'No expenses yet',
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  ElevatedButton.icon(
                                    onPressed: _navigateToAddExpense,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: primaryColor,
                                      foregroundColor: onPrimaryColor,
                                    ),
                                    icon: const Icon(Icons.add),
                                    label: const Text('Add an expense'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        )
                      : ListView.builder(
                          physics: const AlwaysScrollableScrollPhysics(),
                          itemCount: _activities.length,
                          itemBuilder: (ctx, i) {
                            final a = _activities[i];
                            final ts = a['when'] as DateTime;
                            final expense = a['expense'] as Expense?;
                            final rawAmt = a['amount'];
                            final amount = rawAmt is num ? rawAmt.toDouble() : (double.tryParse(rawAmt?.toString() ?? '') ?? 0.0);
                            return Card(
                              margin: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 4,
                              ),
                              child: ListTile(
                                onTap: expense == null
                                    ? null
                                    : () {
                                        if (_selectionMode) {
                                          setState(() {
                                            if (_selectedExpenseIds
                                                .contains(expense.id)) {
                                              _selectedExpenseIds
                                                  .remove(expense.id);
                                            } else {
                                              _selectedExpenseIds
                                                  .add(expense.id);
                                            }
                                          });
                                          return;
                                        }
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) =>
                                                ExpenseDetailsScreen(
                                                    expense: expense),
                                          ),
                                        ).then((_) => _loadAll());
                                      },
                                onLongPress: expense == null
                                    ? null
                                    : () {
                                        HapticFeedback.lightImpact();
                                        if (_selectionMode) {
                                          setState(() {
                                            if (_selectedExpenseIds
                                                .contains(expense.id)) {
                                              _selectedExpenseIds
                                                  .remove(expense.id);
                                            } else {
                                              _selectedExpenseIds
                                                  .add(expense.id);
                                            }
                                          });
                                        } else {
                                          _showExpenseContextMenu(expense);
                                        }
                                      },
                                leading: (_selectionMode && expense != null)
                                    ? Checkbox(
                                        value: _selectedExpenseIds
                                            .contains(expense.id),
                                        onChanged: (val) {
                                          setState(() {
                                            if (val == true) {
                                              _selectedExpenseIds
                                                  .add(expense.id);
                                            } else {
                                              _selectedExpenseIds
                                                  .remove(expense.id);
                                            }
                                          });
                                        },
                                      )
                                    : CircleAvatar(
                                  backgroundColor: colorScheme.primaryContainer,
                                  child: Icon(
                                    expense?.splitType == 'settlement'
                                        ? Icons.handshake
                                        : Icons.receipt_long,
                                    color: colorScheme.onPrimaryContainer,
                                  ),
                                ),
                                title: Row(
                                  children: [
                                    Text(
                                      currencyProvider.format(amount),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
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
                                    Text(
                                      DateFormat('MMM d, yyyy').format(ts),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                                isThreeLine: true,
                              ),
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
                            icon: Icon(Icons.auto_fix_high, size: 18),
                          ),
                          ButtonSegment<bool>(
                            value: false,
                            label: Text('All Debts'),
                            icon: Icon(Icons.compare_arrows, size: 18),
                          ),
                        ],
                        selected: {_showSimplifiedDebts},
                        onSelectionChanged: (sel) {
                          setState(() => _showSimplifiedDebts = sel.first);
                        },
                      ),
                      const SizedBox(height: 12),
                      if (_showSimplifiedDebts &&
                          _debtSummary.transactionsSaved > 0)
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: AppSemanticColors.positive(context)
                                .withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppSemanticColors.positive(context)
                                  .withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.compress,
                                size: 20,
                                color: AppSemanticColors.positive(context),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Simplified from ${_debtSummary.pairwiseDebts.length} to ${_debtSummary.simplifiedDebts.length} payments (saves ${_debtSummary.transactionsSaved}).',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurface,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(Icons.hub_outlined,
                                      size: 20, color: colorScheme.primary),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Debt Graph',
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              DebtGraphView(
                                members: _members,
                                edges: activeEdges,
                                netBalances: _debtSummary.netBalances,
                                currentUserId: _currentUserId,
                                formatAmount: currencyProvider.format,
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
                      Text(
                        _showSimplifiedDebts
                            ? 'Suggested Settlements'
                            : 'Pairwise Balances',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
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
                                  'Everyone is settled up!',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        for (final edge in activeEdges)
                          Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor:
                                    edge.fromUserId == _currentUserId
                                        ? AppSemanticColors.negative(context)
                                            .withValues(alpha: 0.14)
                                        : edge.toUserId == _currentUserId
                                            ? AppSemanticColors.positive(
                                                    context)
                                                .withValues(alpha: 0.14)
                                            : colorScheme.primaryContainer,
                                child: Icon(
                                  Icons.arrow_forward,
                                  color: edge.fromUserId == _currentUserId
                                      ? AppSemanticColors.negative(context)
                                      : edge.toUserId == _currentUserId
                                          ? AppSemanticColors.positive(context)
                                          : colorScheme.onPrimaryContainer,
                                ),
                              ),
                              title: Text(
                                '${_memberName(edge.fromUserId)} owes ${_memberName(edge.toUserId)}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600),
                              ),
                              subtitle: Text(
                                currencyProvider.format(edge.amount),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: edge.fromUserId == _currentUserId
                                      ? AppSemanticColors.negative(context)
                                      : edge.toUserId == _currentUserId
                                          ? AppSemanticColors.positive(context)
                                          : colorScheme.primary,
                                ),
                              ),
                              trailing: (edge.fromUserId == _currentUserId ||
                                      edge.toUserId == _currentUserId)
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (edge.toUserId == _currentUserId)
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
                                                    currencyProvider
                                                        .format(edge.amount),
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
                                                    .cooldownRemaining!.inHours;
                                                final mins = res
                                                    .cooldownRemaining!.inMinutes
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
                                    )
                                  : null,
                            ),
                          ),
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
}
