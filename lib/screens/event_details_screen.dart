import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../database/expense.dart';
import '../database/group_event.dart';
import '../database/notifications.dart' as app_notif;
import '../models/expense_category.dart';
import '../providers/currency_provider.dart';
import '../providers/event_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../providers/user_provider.dart';
import '../services/debt_simplification_service.dart';
import '../services/expense_write_service.dart';
import '../services/friendly_error.dart';
import '../services/pdf_service.dart';
import '../theme/theme.dart';
import '../widgets/add_group_friend_button.dart';
import '../widgets/category_breakdown_list.dart';
import '../widgets/create_event_sheet.dart';
import '../widgets/friend_quick_action_modal.dart';
import '../widgets/loading_spinner.dart';
import '../widgets/paid_breakdown_pie_card.dart';
import '../widgets/receipt_scanner_section.dart';
import 'add_expense_screen.dart';
import 'expense_details_screen.dart';

class EventDetailsScreen extends StatefulWidget {
  final int eventId;
  final int groupId;
  final String? groupName;

  const EventDetailsScreen({
    super.key,
    required this.eventId,
    required this.groupId,
    this.groupName,
  });

  /// Returns true when the pair `(edge.fromUserId, edge.toUserId)` has zero
  /// net debt in [groupDebts] for [edge.currency].
  static bool isSettledAtGroupLevel(
    DebtEdge edge,
    DebtSimplificationResult? groupDebts,
  ) {
    if (groupDebts == null) return false;
    // Simplified edges often pair people with no direct debt (A owes B and
    // B owes C becomes "A pays C"), so a missing group pair proves nothing.
    // The debt is settled at group level only when, across the whole group,
    // the debtor no longer owes anything and the creditor is no longer owed
    // anything in this currency.
    const eps = 0.01;
    final byCurrency = groupDebts.netBalancesByCurrency;
    final primary = groupDebts.primaryCurrency;
    final nets = byCurrency[edge.currency] ??
        // A single-currency result may carry only netBalances.
        ((byCurrency.isEmpty && (primary.isEmpty || primary == edge.currency))
            ? groupDebts.netBalances
            : const <String, double>{});
    final debtorNet = nets[edge.fromUserId] ?? 0.0;
    final creditorNet = nets[edge.toUserId] ?? 0.0;
    return debtorNet >= -eps && creditorNet <= eps;
  }

  @override
  State<EventDetailsScreen> createState() => _EventDetailsScreenState();
}

class _EventDetailsScreenState extends State<EventDetailsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  int _lastTabIndex = 0;

  bool _loading = true;
  bool _error = false;
  String? _errorMsg;
  bool _isExportingPdf = false;
  late final EventProvider _eventProvider;

  EventDetailsData? _data;
  List<Map<String, dynamic>> _groupMembers = [];
  String? _groupName;
  String? _groupCreatedBy;
  DebtSimplificationResult? _groupDebtSummary;
  bool _showSimplifiedDebts = true;

  String? get _currentUserId => Supabase.instance.client.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    _groupName = widget.groupName;
    _eventProvider = Provider.of<EventProvider>(context, listen: false)
      ..watchGroup(widget.groupId);
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index != _lastTabIndex) {
        setState(() => _lastTabIndex = _tabController.index);
      }
    });
    _loadAll();
  }

  @override
  void dispose() {
    _eventProvider.unwatchGroup(widget.groupId);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadAll({bool force = false}) async {
    if (_data == null) {
      setState(() => _loading = true);
    }
    try {
      final eventProvider = Provider.of<EventProvider>(context, listen: false);
      final groupProvider = Provider.of<GroupProvider>(context, listen: false);

      final results = await Future.wait([
        eventProvider.fetchEventDetails(widget.eventId, force: force),
        groupProvider.fetchGroupDetails(widget.groupId),
      ]);

      if (!mounted) return;
      final eventData = results[0] as EventDetailsData;
      final groupDetails = results[1] as Map<String, dynamic>;

      setState(() {
        _data = eventData;
        _groupName = groupDetails['groupName']?.toString() ?? _groupName;
        _groupCreatedBy = groupDetails['createdById']?.toString();
        _groupMembers =
            List<Map<String, dynamic>>.from(groupDetails['members'] ?? const []);
        _groupDebtSummary =
            groupDetails['debtSummary'] as DebtSimplificationResult?;
        _error = false;
        _errorMsg = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = true;
        _errorMsg = friendlyError(e);
      });
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  bool get _canManageEvent {
    final ev = _data?.event;
    final uid = _currentUserId;
    if (ev == null || uid == null) return false;
    if (ev.createdBy == uid || _groupCreatedBy == uid) return true;
    return _groupMembers.any(
      (m) => m['user_id']?.toString() == uid && m['role'] == 'admin',
    );
  }

  String _memberName(String userId) {
    if (userId == _currentUserId) return 'You';
    final evMatch =
        _data?.members.where((m) => m.userId == userId).firstOrNull;
    if (evMatch != null) return evMatch.displayName;
    final grpMatch = _groupMembers
        .where((m) => m['user_id']?.toString() == userId)
        .firstOrNull;
    if (grpMatch != null) {
      final fn = (grpMatch['full_name'] as String?)?.trim();
      if (fn != null && fn.isNotEmpty) return fn;
      return (grpMatch['username'] as String?) ?? 'Member';
    }
    final partMap = _data?.expenseParticipants;
    if (partMap != null) {
      for (final rows in partMap.values) {
        for (final r in rows) {
          final uid = r['user_id']?.toString();
          final cfId = r['custom_friend_id']?.toString();
          if (uid == userId || cfId == userId) {
            final d = r['display_name']?.toString().trim();
            if (d != null && d.isNotEmpty) return d;
          }
        }
      }
    }
    try {
      final fp = Provider.of<FriendProvider>(context, listen: false);
      for (final f in fp.friends) {
        if (f['id']?.toString() == userId ||
            f['linked_user_id']?.toString() == userId ||
            f['shared_source_id']?.toString() == userId) {
          final fn = f['full_name']?.toString().trim();
          final un = f['username']?.toString().trim();
          if (fn != null && fn.isNotEmpty) return fn;
          if (un != null && un.isNotEmpty) return un;
        }
      }
    } catch (_) {}
    return 'Member';
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  String _formatDateRange(GroupEvent ev) {
    if (ev.startDate == null && ev.endDate == null) return 'No dates set';
    final s = ev.startDate;
    final e = ev.endDate;
    if (s != null && e != null) {
      if (s.year == e.year && s.month == e.month && s.day == e.day) {
        return DateFormat('MMM d, yyyy').format(s);
      }
      if (s.year == e.year && s.month == e.month) {
        return '${DateFormat('MMM d').format(s)}–${e.day}, ${s.year}';
      }
      return '${DateFormat('MMM d').format(s)} – ${DateFormat('MMM d, yyyy').format(e)}';
    }
    if (s != null) return 'From ${DateFormat('MMM d, yyyy').format(s)}';
    return 'Until ${DateFormat('MMM d, yyyy').format(e!)}';
  }

  void _openQuickExpenseForMember(
    EventDetailsData data,
    GroupEventMember member,
  ) {
    final evWithMembers = data.event.copyWith(members: data.members);
    if (member.userId == _currentUserId) {
      FriendQuickActionModal.showPersonal(
        context,
        initialEvent: evWithMembers,
        onExpenseAdded: () {
          if (mounted) _loadAll(force: true);
        },
      );
      return;
    }

    FriendQuickActionModal.show(
      context,
      friend: {
        'id': member.userId,
        'full_name': member.displayName,
        if (!member.isCustom) 'username': member.username ?? 'member',
        'is_custom': member.isCustom,
      },
      initialEvent: evWithMembers,
      onExpenseAdded: () {
        if (mounted) _loadAll(force: true);
      },
    );
  }

  void _showMembersSheet(EventDetailsData data) {
    final theme = Theme.of(context);
    final ev = data.event;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${ev.displayLabel} · ${data.members.length} Going',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Hold anyone to add a quick expense',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: data.members.length,
                  itemBuilder: (_, i) {
                    final m = data.members[i];
                    final isMe = m.userId == _currentUserId;
                    final colors = AppPalette.avatarColors(context, m.userId);
                    return ListTile(
                      onLongPress: () {
                        HapticFeedback.lightImpact();
                        Navigator.pop(ctx);
                        if (!mounted) return;
                        _openQuickExpenseForMember(data, m);
                      },
                      leading: CircleAvatar(
                        backgroundColor: colors.background,
                        backgroundImage:
                            (m.avatarUrl != null && m.avatarUrl!.isNotEmpty)
                                ? NetworkImage(m.avatarUrl!)
                                : null,
                        child: (m.avatarUrl == null || m.avatarUrl!.isEmpty)
                            ? Text(
                                _initials(m.displayName),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: colors.foreground,
                                ),
                              )
                            : null,
                      ),
                      title: Text(isMe ? '${m.displayName} (You)' : m.displayName),
                      subtitle: Text(
                        m.isCustom
                            ? 'Name-only friend'
                            : (m.username?.isNotEmpty == true
                                ? '@${m.username}'
                                : 'Member'),
                      ),
                      trailing: isMe
                          ? null
                          : AddGroupFriendButton(
                              groupId: ev.groupId,
                              memberId: m.userId,
                              memberName: m.displayName,
                              isCustom: m.isCustom,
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

  void _navigateToAddExpense() {
    final ev = _data?.event;
    if (ev == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddExpenseScreen(
          groupId: ev.groupId,
          groupName: _groupName ?? 'Group',
          eventId: ev.id,
          eventName: ev.displayLabel,
          eventCurrency: ev.currency,
        ),
      ),
    ).then((_) => _loadAll(force: true));
  }

  Future<void> _editEvent() async {
    final ev = _data?.event;
    if (ev == null) return;
    final res = await CreateEventSheet.show(
      context,
      groupId: ev.groupId,
      groupMembers: _groupMembers,
      editingEvent: ev,
    );
    if (res != null && mounted) {
      await _loadAll(force: true);
    }
  }

  Future<void> _confirmEndEvent() async {
    final ev = _data?.event;
    if (ev == null) return;
    setState(() => _loading = true);
    try {
      await Provider.of<EventProvider>(context, listen: false).endEvent(ev);
      await _loadAll(force: true);
      if (!mounted) return;
      _tabController.animateTo(1);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not end event: ${friendlyError(e)}')),
      );
    }
  }

  Future<void> _toggleArchive() async {
    final ev = _data?.event;
    if (ev == null) return;
    setState(() => _loading = true);
    try {
      final provider = Provider.of<EventProvider>(context, listen: false);
      if (ev.isArchived) {
        await provider.reopenEvent(ev);
      } else {
        await provider.archiveEvent(ev);
      }
      await _loadAll(force: true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update event: ${friendlyError(e)}')),
      );
    }
  }

  Future<void> _confirmDeleteEvent() async {
    final ev = _data?.event;
    if (ev == null) return;
    bool keepExpenses = true;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text('Delete "${ev.name}"?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('What should happen to the expenses in this event?'),
              const SizedBox(height: 12),
              RadioGroup<bool>(
                groupValue: keepExpenses,
                onChanged: (v) =>
                    setDialogState(() => keepExpenses = v ?? true),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    RadioListTile<bool>(
                      contentPadding: EdgeInsets.zero,
                      value: true,
                      title: Text('Keep expenses in group'),
                      subtitle: Text(
                          'Expenses stay in the group with no event tag'),
                    ),
                    RadioListTile<bool>(
                      contentPadding: EdgeInsets.zero,
                      value: false,
                      title: Text('Delete them too'),
                      subtitle: Text(
                          'Permanently deletes all expenses tagged to this event'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppSemanticColors.negativeFill,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete'),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() => _loading = true);
    try {
      await Provider.of<EventProvider>(context, listen: false)
          .deleteEvent(ev, keepExpenses: keepExpenses);
      if (!mounted) return;
      if (!keepExpenses) {
        Provider.of<ExpenseProvider>(context, listen: false)
          ..fetchExpenses(force: true)
          ..fetchUserOverallBalances(force: true);
        Provider.of<FriendProvider>(context, listen: false)
            .fetchFriendsAndRequests(force: true);
      }
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete event: ${friendlyError(e)}')),
      );
    }
  }

  Future<void> _settleDebtEdge(DebtEdge edge) async {
    final ev = _data?.event;
    if (ev == null) return;
    final currencyProvider =
        Provider.of<CurrencyProvider>(context, listen: false);
    final fromName = _memberName(edge.fromUserId);
    final toName = _memberName(edge.toUserId);
    final formatted = currencyProvider.formatIn(edge.amount, edge.currency);
    final isMyDebt = edge.fromUserId == _currentUserId;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Record Settlement'),
        content: Text(
          isMyDebt
              ? 'Record that you paid $toName $formatted for ${ev.name}?'
              : 'Record that $fromName paid you $formatted for ${ev.name}?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Record payment'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;

    setState(() => _loading = true);
    try {
      final client = Supabase.instance.client;
      final expId = await ExpenseWriteService.save(
        expense: {
          'description': 'Settlement — $fromName → $toName (${ev.name})',
          'total_amount': edge.amount,
          'currency': edge.currency,
          'date': DateTime.now().toIso8601String(),
          'group_id': ev.groupId,
          'event_id': ev.id,
          'category_id': 7,
          'split_type': 'exact',
          'kind': Expense.kindSettlement,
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
            '$actorName settled $formatted in ${ev.displayLabel}',
      );

      if (mounted) {
        Provider.of<EventProvider>(context, listen: false)
            .invalidateEvent(ev.id, groupId: ev.groupId);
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
      await _loadAll(force: true);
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

  Future<void> _shareSummaryPdf() async {
    final data = _data;
    if (data == null || _isExportingPdf) return;
    setState(() => _isExportingPdf = true);

    try {
      final ev = data.event;
      final currencyCode = data.debtSummary.primaryCurrency.isNotEmpty
          ? data.debtSummary.primaryCurrency
          : (ev.currency?.isNotEmpty == true
              ? ev.currency!
              : Provider.of<CurrencyProvider>(context, listen: false)
                  .currencyCode);
      final currencySymbol = CurrencyProvider.symbolFor(currencyCode);

      String currentUserName = 'You';
      try {
        final ud = Provider.of<UserProvider>(context, listen: false).userData;
        final fn = ud?['full_name']?.toString().trim();
        final un = ud?['username']?.toString().trim();
        if (fn != null && fn.isNotEmpty) {
          currentUserName = fn;
        } else if (un != null && un.isNotEmpty) {
          currentUserName = un;
        }
      } catch (_) {}

      final nonSettlement = data.expenses
          .where((e) => !e.isSettlement && e.currency == currencyCode)
          .toList();
      final totalAmount =
          nonSettlement.fold<double>(0.0, (s, e) => s + e.totalAmount);

      final Map<String, double> shareByMember = {};
      final Map<String, double> paidByMember = {};
      for (final e in nonSettlement) {
        for (final p in data.expenseParticipants[e.id] ?? const []) {
          final uid = (p['user_id']?.toString().isNotEmpty == true)
              ? p['user_id'].toString()
              : p['custom_friend_id']?.toString();
          if (uid == null || uid.isEmpty) continue;
          shareByMember[uid] = (shareByMember[uid] ?? 0.0) +
              ((p['share_amount'] as num?)?.toDouble() ?? 0.0);
          paidByMember[uid] = (paidByMember[uid] ?? 0.0) +
              ((p['paid_amount'] as num?)?.toDouble() ?? 0.0);
        }
      }

      final participantShares = data.members.map((m) {
        final name =
            m.userId == _currentUserId ? currentUserName : m.displayName;
        return {
          'name': name,
          'share': shareByMember[m.userId] ?? 0.0,
          'paid': paidByMember[m.userId] ?? 0.0,
        };
      }).toList();

      final entries = nonSettlement.map((e) {
        final parts = data.expenseParticipants[e.id] ?? const [];
        final assignedNames = parts.map((p) {
          final uid = (p['user_id']?.toString().isNotEmpty == true)
              ? p['user_id'].toString()
              : p['custom_friend_id']?.toString();
          if (uid == null) return 'Member';
          return uid == _currentUserId ? currentUserName : _memberName(uid);
        }).toList();
        return BillEntry(
          description: e.description.isNotEmpty ? e.description : 'Expense',
          amount: e.totalAmount,
          assignedTo: assignedNames,
        );
      }).toList();

      await PdfService.downloadOrPrintPdf(
        title: '${ev.name} — Event Summary',
        merchantName: _groupName ?? 'Group Event',
        date: ev.startDate ?? ev.createdAt,
        totalAmount: totalAmount,
        currencySymbol: currencySymbol,
        splitType: 'event summary',
        billEntries: entries,
        participantShares: participantShares,
        payerName: '${data.members.length} members',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not export PDF: ${friendlyError(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingPdf = false);
    }
  }

  Map<String, double> _myEventSpendAndShare(EventDetailsData data) {
    final uid = _currentUserId;
    if (uid == null) return {'paid': 0.0, 'share': 0.0};
    final headlineCur = data.totalsByCurrency.isNotEmpty
        ? data.event.primaryTotal(
                Provider.of<CurrencyProvider>(context, listen: false)
                    .currencyCode)
            ?.key
        : null;
    double paid = 0.0;
    double share = 0.0;
    for (final exp in data.expenses) {
      if (exp.isSettlement) continue;
      if (headlineCur != null && exp.currency != headlineCur) continue;
      for (final p in data.expenseParticipants[exp.id] ?? const []) {
        final pid = (p['user_id']?.toString().isNotEmpty == true)
            ? p['user_id'].toString()
            : p['custom_friend_id']?.toString();
        if (pid == uid) {
          paid += (p['paid_amount'] as num?)?.toDouble() ?? 0.0;
          share += (p['share_amount'] as num?)?.toDouble() ?? 0.0;
        }
      }
    }
    return {'paid': paid, 'share': share};
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currencyProvider = Provider.of<CurrencyProvider>(context);

    if (_loading && _data == null) {
      return const Scaffold(
        body: LoadingSpinner(
          initialMessage: 'Loading event...',
          wakeUpMessage: 'Please wait as the backend wakes up...',
        ),
      );
    }

    if (_error && _data == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Event')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_errorMsg ?? 'Could not load event',
                    textAlign: TextAlign.center),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => _loadAll(force: true),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final data = _data!;
    final ev = data.event;
    final primaryColor = colorScheme.primary;
    final onPrimaryColor = colorScheme.onPrimary;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: primaryColor,
        foregroundColor: onPrimaryColor,
        iconTheme: IconThemeData(color: onPrimaryColor),
        actionsIconTheme: IconThemeData(color: onPrimaryColor),
        titleTextStyle: theme.textTheme.titleLarge?.copyWith(
          color: onPrimaryColor,
        ),
        title: Text(ev.displayLabel, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: _isExportingPdf
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: onPrimaryColor),
                  )
                : const Icon(Icons.picture_as_pdf_outlined),
            tooltip: 'Share summary PDF',
            onPressed: _isExportingPdf ? null : _shareSummaryPdf,
          ),
          if (_canManageEvent)
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, color: onPrimaryColor),
              onSelected: (val) {
                if (val == 'edit') _editEvent();
                if (val == 'end') _confirmEndEvent();
                if (val == 'reopen') {
                  Provider.of<EventProvider>(context, listen: false)
                      .reopenEvent(ev)
                      .then((_) => _loadAll(force: true));
                }
                if (val == 'archive') _toggleArchive();
                if (val == 'delete') _confirmDeleteEvent();
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'edit',
                  child: Row(
                    children: [
                      Icon(Icons.edit_outlined,
                          size: 18, color: colorScheme.onSurface),
                      const SizedBox(width: 8),
                      const Text('Edit event'),
                    ],
                  ),
                ),
                if (ev.isActive)
                  PopupMenuItem(
                    value: 'end',
                    child: Row(
                      children: [
                        Icon(Icons.flag_outlined,
                            size: 18, color: colorScheme.onSurface),
                        const SizedBox(width: 8),
                        const Text('End event'),
                      ],
                    ),
                  )
                else if (ev.isEnded)
                  PopupMenuItem(
                    value: 'reopen',
                    child: Row(
                      children: [
                        Icon(Icons.play_arrow_outlined,
                            size: 18, color: colorScheme.onSurface),
                        const SizedBox(width: 8),
                        const Text('Reopen event'),
                      ],
                    ),
                  ),
                PopupMenuItem(
                  value: 'archive',
                  child: Row(
                    children: [
                      Icon(
                        ev.isArchived
                            ? Icons.unarchive_outlined
                            : Icons.archive_outlined,
                        size: 18,
                        color: colorScheme.onSurface,
                      ),
                      const SizedBox(width: 8),
                      Text(ev.isArchived ? 'Unarchive' : 'Archive'),
                    ],
                  ),
                ),
                PopupMenuItem(
                  value: 'delete',
                  child: Row(
                    children: [
                      Icon(Icons.delete_outline,
                          size: 18, color: AppSemanticColors.negative(context)),
                      const SizedBox(width: 8),
                      Text(
                        'Delete event',
                        style: TextStyle(
                            color: AppSemanticColors.negative(context)),
                      ),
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
            Tab(text: 'EXPENSES'),
            Tab(text: 'BALANCES'),
            Tab(text: 'SUMMARY'),
          ],
        ),
      ),
      body: Column(
        children: [
          _buildHeaderCard(context, data, currencyProvider),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildExpensesTab(context, data, currencyProvider),
                _buildBalancesTab(context, data, currencyProvider),
                _buildSummaryTab(context, data, currencyProvider),
              ],
            ),
          ),
        ],
      ),
      floatingActionButton: _lastTabIndex == 0
          ? FloatingActionButton(
              onPressed: _navigateToAddExpense,
              backgroundColor: primaryColor,
              foregroundColor: onPrimaryColor,
              tooltip: 'Add expense to ${ev.name}',
              child: const Icon(Icons.add),
            )
          : null,
    );
  }

  Widget _buildHeaderCard(
    BuildContext context,
    EventDetailsData data,
    CurrencyProvider currencyProvider,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final ev = data.event;
    final primaryTotal = ev.primaryTotal(currencyProvider.currencyCode);
    final myStats = _myEventSpendAndShare(data);
    final headlineCur = primaryTotal?.key ??
        (ev.currency?.isNotEmpty == true
            ? ev.currency!
            : currencyProvider.currencyCode);

    return Material(
      color: colorScheme.surface,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.dividerColor)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _formatDateRange(ev),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (ev.isLive)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppSemanticColors.positive(context)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Live',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppSemanticColors.positive(context),
                      ),
                    ),
                  )
                else if (ev.isEnded || ev.isArchived)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      ev.isArchived ? 'Archived' : 'Ended',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                InkWell(
                  onTap: () => _showMembersSheet(data),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Avatar stack
                        SizedBox(
                          height: 28,
                          width: (data.members.length.clamp(1, 5) * 18.0) + 12,
                          child: Stack(
                            children: [
                              for (int i = 0;
                                  i < data.members.take(5).length;
                                  i++)
                                Positioned(
                                  left: i * 18.0,
                                  child: Builder(builder: (context) {
                                    final m = data.members[i];
                                    final colors = AppPalette.avatarColors(
                                        context, m.userId);
                                    return CircleAvatar(
                                      radius: 14,
                                      backgroundColor: colors.background,
                                      child: Text(
                                        _initials(m.displayName),
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          color: colors.foreground,
                                        ),
                                      ),
                                    );
                                  }),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${data.members.length} going',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.chevron_right,
                          size: 16,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      primaryTotal != null
                          ? currencyProvider.formatIn(
                              primaryTotal.value, primaryTotal.key)
                          : currencyProvider.formatIn(0, headlineCur),
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    Text(
                      'You paid ${currencyProvider.formatIn(myStats['paid']!, headlineCur)} · share ${currencyProvider.formatIn(myStats['share']!, headlineCur)}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            if (ev.isOver) ...[
              const SizedBox(height: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: colorScheme.primary.withValues(alpha: 0.25)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            data.debtSummary.simplifiedDebts.isEmpty
                                ? '${ev.name} is over: Everyone is settled!'
                                : '${ev.name} is over: ${data.debtSummary.simplifiedDebts.length} payment${data.debtSummary.simplifiedDebts.length == 1 ? '' : 's'} settle everyone',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (ev.isEnded)
                            Text(
                              'This event has ended — edits are still allowed.',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => _tabController.animateTo(1),
                      child: const Text('Balances'),
                    ),
                    TextButton(
                      onPressed: _isExportingPdf ? null : _shareSummaryPdf,
                      child: const Text('Share'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatDateHeader(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final d = DateTime(date.year, date.month, date.day);
    if (d == today) return 'Today';
    if (d == yesterday) return 'Yesterday';
    return DateFormat('MMM d, yyyy').format(date);
  }

  Widget _buildExpensesTab(
    BuildContext context,
    EventDetailsData data,
    CurrencyProvider currencyProvider,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final ev = data.event;

    if (data.expenses.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _loadAll(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            const SizedBox(height: 80),
            Center(
              child: Column(
                children: [
                  Text(
                    ev.emoji?.isNotEmpty == true ? ev.emoji! : '🧾',
                    style: const TextStyle(fontSize: 48),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No expenses in ${ev.name} yet',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: _navigateToAddExpense,
                    icon: const Icon(Icons.add),
                    label: const Text('Add an expense'),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final children = <Widget>[];
    String? currentHeader;
    for (final exp in data.expenses) {
      final ts = exp.date.toLocal();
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

      final actor = data.actorNamesByExpenseId['${exp.id}'] ?? 'Member';
      final badge = AppPalette.categoryColors(
        context,
        exp.categoryName,
        isSettlement: exp.isSettlement,
      );

      children.add(
        Card(
          color: exp.isSettlement
              ? colorScheme.tertiaryContainer.withValues(alpha: 0.32)
              : null,
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: ListTile(
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ExpenseDetailsScreen(expense: exp),
                ),
              ).then((_) => _loadAll(force: true));
            },
            leading: CircleAvatar(
              backgroundColor: badge.background,
              child: Icon(
                exp.isSettlement ? Icons.handshake : _categoryIcon(exp.categoryName),
                color: badge.foreground,
              ),
            ),
            title: Row(
              children: [
                Text(
                  currencyProvider.formatIn(exp.totalAmount, exp.currency),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '· $actor',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            subtitle: Text(exp.description),
            trailing: Text(
              DateFormat('h:mm a').format(ts),
              style: theme.textTheme.labelSmall,
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadAll(force: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 96),
        children: children,
      ),
    );
  }

  Widget _buildBalancesTab(
    BuildContext context,
    EventDetailsData data,
    CurrencyProvider currencyProvider,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final activeEdges = _showSimplifiedDebts
        ? data.debtSummary.simplifiedDebts
        : data.debtSummary.pairwiseDebts;

    return RefreshIndicator(
      onRefresh: () => _loadAll(force: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment<bool>(value: true, label: Text('Simplified')),
              ButtonSegment<bool>(value: false, label: Text('All debts')),
            ],
            selected: {_showSimplifiedDebts},
            showSelectedIcon: false,
            onSelectionChanged: (s) =>
                setState(() => _showSimplifiedDebts = s.first),
          ),
          const SizedBox(height: 14),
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
                      'Everyone is settled up for ${data.event.name}!',
                      textAlign: TextAlign.center,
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
              Builder(builder: (context) {
                final isMyDebt = edge.fromUserId == _currentUserId;
                final isOwedToMe = edge.toUserId == _currentUserId;
                final settledAtGroup = EventDetailsScreen.isSettledAtGroupLevel(
                    edge, _groupDebtSummary);
                final accent = settledAtGroup
                    ? colorScheme.onSurfaceVariant
                    : (isMyDebt
                        ? AppSemanticColors.negative(context)
                        : (isOwedToMe
                            ? AppSemanticColors.positive(context)
                            : colorScheme.onSurface));
                final fromName = _memberName(edge.fromUserId);
                final toName = _memberName(edge.toUserId);
                final verb = isMyDebt ? 'pay' : 'pays';

                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 18,
                          backgroundColor: accent.withValues(alpha: 0.14),
                          child: Icon(
                            settledAtGroup
                                ? Icons.done_all
                                : (isMyDebt
                                    ? Icons.north_east
                                    : (isOwedToMe
                                        ? Icons.south_west
                                        : Icons.sync_alt)),
                            size: 18,
                            color: accent,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '$fromName $verb $toName',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                currencyProvider.formatIn(
                                    edge.amount, edge.currency),
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.bold,
                                  color: accent,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (settledAtGroup)
                          Chip(
                            label: const Text(
                              'Settled at group level',
                              style: TextStyle(fontSize: 11),
                            ),
                            visualDensity: VisualDensity.compact,
                            backgroundColor: colorScheme.surfaceContainerHighest,
                          )
                        else if (isMyDebt || isOwedToMe)
                          FilledButton.tonal(
                            onPressed: () => _settleDebtEdge(edge),
                            child: const Text('Settle'),
                          ),
                      ],
                    ),
                  ),
                );
              }),
        ],
      ),
    );
  }

  Widget _buildSummaryTab(
    BuildContext context,
    EventDetailsData data,
    CurrencyProvider currencyProvider,
  ) {
    final theme = Theme.of(context);
    final ev = data.event;
    final statsCurrency = data.debtSummary.primaryCurrency.isNotEmpty
        ? data.debtSummary.primaryCurrency
        : (ev.currency?.isNotEmpty == true
            ? ev.currency!
            : currencyProvider.currencyCode);

    final nonSettlement = data.expenses
        .where((e) => !e.isSettlement && e.currency == statsCurrency)
        .toList();
    final totalEventAmount =
        nonSettlement.fold<double>(0.0, (s, e) => s + e.totalAmount);

    // 1. Who paid pie chart — collect every payer (including past members)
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
    final sortedPayers = data.paidByMember.entries
        .where((e) => e.value > 0.01)
        .toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    for (final entry in sortedPayers) {
      slices.add(PaidSlice(
        label: _memberName(entry.key),
        amount: entry.value,
        color: palette[colorIdx % palette.length],
      ));
      colorIdx++;
    }

    // 1b. Per-person share / paid / net breakdown across ALL involved users
    final Map<String, double> paidByPerson = {};
    final Map<String, double> shareByPerson = {};
    final Set<String> allParticipantIds = {
      for (final m in data.members) m.userId,
    };
    for (final e in nonSettlement) {
      for (final p in data.expenseParticipants[e.id] ?? const []) {
        final uid = (p['user_id']?.toString().isNotEmpty == true)
            ? p['user_id'].toString()
            : p['custom_friend_id']?.toString();
        if (uid == null || uid.isEmpty) continue;
        allParticipantIds.add(uid);
        paidByPerson[uid] =
            (paidByPerson[uid] ?? 0.0) + ((p['paid_amount'] as num?)?.toDouble() ?? 0.0);
        shareByPerson[uid] =
            (shareByPerson[uid] ?? 0.0) + ((p['share_amount'] as num?)?.toDouble() ?? 0.0);
      }
    }
    final orderedParticipants = allParticipantIds.toList()
      ..sort((a, b) {
        if (a == _currentUserId) return -1;
        if (b == _currentUserId) return 1;
        return _memberName(a).toLowerCase().compareTo(_memberName(b).toLowerCase());
      });

    // 2. Category breakdown
    final Map<String, double> categoryTotals = {};
    for (final e in nonSettlement) {
      final cat = e.categoryName;
      categoryTotals[cat] = (categoryTotals[cat] ?? 0.0) + e.totalAmount;
    }
    final categories = categoryTotals.entries.map((entry) {
      final pct = totalEventAmount > 0
          ? ((entry.value / totalEventAmount) * 100).round()
          : 0;
      return {
        'name': entry.key,
        'amount': entry.value,
        'percent': pct,
        'icon': _categoryIcon(entry.key),
      };
    }).toList()
      ..sort((a, b) => (b['amount'] as num).compareTo(a['amount'] as num));

    // 3. Daily breakdown
    final Map<DateTime, double> dailyTotals = {};
    for (final e in nonSettlement) {
      final d = e.date.toLocal();
      final day = DateTime(d.year, d.month, d.day);
      dailyTotals[day] = (dailyTotals[day] ?? 0.0) + e.totalAmount;
    }
    final dailyEntries = dailyTotals.entries.toList()
      ..sort((a, b) => b.key.compareTo(a.key));

    return RefreshIndicator(
      onRefresh: () => _loadAll(force: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          PaidBreakdownPieCard(
            title: 'Event Statistics',
            totalExpensesCount: nonSettlement.length,
            totalAmount: totalEventAmount,
            slices: slices,
            formatAmount: (v) => currencyProvider.formatIn(v, statsCurrency),
          ),
          if (orderedParticipants.isNotEmpty) ...[
            const SizedBox(height: 14),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'People Breakdown',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    for (final uid in orderedParticipants)
                      Builder(builder: (context) {
                        final name = _memberName(uid);
                        final paid = paidByPerson[uid] ?? 0.0;
                        final share = shareByPerson[uid] ?? 0.0;
                        final net = paid - share;
                        final colors = AppPalette.avatarColors(context, uid);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              CircleAvatar(
                                radius: 16,
                                backgroundColor: colors.background,
                                child: Text(
                                  _initials(name),
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: colors.foreground,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      'Paid ${currencyProvider.formatIn(paid, statsCurrency)} · Share ${currencyProvider.formatIn(share, statsCurrency)}',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                net.abs() < 0.01
                                    ? 'Settled'
                                    : (net > 0
                                        ? '+${currencyProvider.formatIn(net, statsCurrency)}'
                                        : '-${currencyProvider.formatIn(net.abs(), statsCurrency)}'),
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: net.abs() < 0.01
                                      ? theme.colorScheme.onSurfaceVariant
                                      : (net > 0
                                          ? AppSemanticColors.positive(context)
                                          : AppSemanticColors.negative(context)),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          CategoryBreakdownList(
            categories: categories,
            currencyProvider: currencyProvider,
          ),
          const SizedBox(height: 14),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Spending by Day',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (dailyEntries.isEmpty)
                    const Center(child: Text('No expenses yet'))
                  else
                    for (final entry in dailyEntries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(DateFormat('EEE, MMM d').format(entry.key)),
                            Text(
                              currencyProvider.formatIn(
                                  entry.value, statsCurrency),
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  IconData _categoryIcon(String category) {
    switch (ExpenseCategory.fromLabel(category)) {
      case ExpenseCategory.food:
        return Icons.restaurant;
      case ExpenseCategory.transportation:
        return Icons.directions_car;
      case ExpenseCategory.entertainment:
        return Icons.movie;
      case ExpenseCategory.shopping:
        return Icons.shopping_cart;
      case ExpenseCategory.utilities:
        return Icons.power;
      case ExpenseCategory.rent:
        return Icons.home;
      case ExpenseCategory.other:
      case null:
        return Icons.more_horiz;
    }
  }
}
