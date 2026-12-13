import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/expense.dart';
import '../database/group_event.dart';
import 'package:provider/provider.dart';
import '../providers/currency_provider.dart';
import '../providers/event_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../providers/user_provider.dart';
import '../services/activity_log_service.dart';
import '../services/custom_friend_balance_service.dart';
import 'add_expense_screen.dart';
import '../services/logger_service.dart';
import '../services/pdf_service.dart';
import '../theme/theme.dart';
import '../widgets/receipt_scanner_section.dart';
import '../services/num_parse.dart';
import '../services/friendly_error.dart';

class _ParticipantItem {
  final String id;
  final String name;
  final double shareAmount;
  final double paidAmount;
  final bool isYou;
  final bool isCustom;

  _ParticipantItem({
    required this.id,
    required this.name,
    required this.shareAmount,
    required this.paidAmount,
    this.isYou = false,
    this.isCustom = false,
  });
}

class ExpenseDetailsScreen extends StatefulWidget {
  final Expense expense;

  const ExpenseDetailsScreen({super.key, required this.expense});

  @override
  State<ExpenseDetailsScreen> createState() => _ExpenseDetailsScreenState();
}

class _ExpenseDetailsScreenState extends State<ExpenseDetailsScreen> {
  bool _loading = true;
  bool _isDownloadingPdf = false;
  bool _isDeleting = false;
  bool _isMovingEvent = false;
  int? _currentEventId;
  List<_ParticipantItem> _participants = [];
  List<Map<String, dynamic>> _editLogs = [];
  String _payerName = 'You';
  String? _lastEditorName;

  @override
  void initState() {
    super.initState();
    _currentEventId = widget.expense.eventId;
    _loadExpenseDetails();
    final gid = widget.expense.groupId;
    if (gid != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          context
              .read<EventProvider>()
              .fetchEventsForGroup(gid)
              .catchError((_) => const <GroupEvent>[]),
        );
      });
    }
  }

  Future<void> _loadExpenseDetails() async {
    setState(() => _loading = true);
    try {
      ExpenseProvider? expenseProvider;
      FriendProvider? friendProvider;
      EventProvider? eventProvider;
      GroupProvider? groupProvider;
      try {
        expenseProvider = Provider.of<ExpenseProvider>(context, listen: false);
      } catch (_) {}
      try {
        friendProvider = Provider.of<FriendProvider>(context, listen: false);
      } catch (_) {}
      try {
        eventProvider = Provider.of<EventProvider>(context, listen: false);
      } catch (_) {}
      try {
        groupProvider = Provider.of<GroupProvider>(context, listen: false);
      } catch (_) {}
      SupabaseClient? supabase;
      try {
        supabase = Supabase.instance.client;
      } catch (_) {}

      final currentUserId = supabase?.auth.currentUser?.id;
      final List<_ParticipantItem> list = [];

      // 1. Fetch participants via ExpenseProvider (SECURITY DEFINER RPC with
      // fixed .inFilter fallback so collaborators see all participant names).
      if (supabase != null && expenseProvider != null) {
        try {
          final rows =
              await expenseProvider.fetchExpenseParticipants(widget.expense.id);
          final Map<String, String> fallbackNames = {};
          final bool needsNameFallback = rows.any((p) {
            final uid = p['user_id']?.toString();
            final d = p['display_name']?.toString().trim() ?? '';
            return uid != currentUserId &&
                (d.isEmpty || d == 'Friend' || d == 'Member');
          });

          if (needsNameFallback) {
            if (friendProvider != null) {
              for (final f in friendProvider.friends) {
                final fn = (f['full_name'] ?? f['username'])?.toString().trim();
                if (fn == null || fn.isEmpty) continue;
                for (final key in [
                  f['id']?.toString(),
                  f['linked_user_id']?.toString(),
                  f['shared_source_id']?.toString(),
                ]) {
                  if (key != null && key.isNotEmpty) fallbackNames[key] = fn;
                }
              }
            }

            final eid = widget.expense.eventId;
            if (eid != null && eventProvider != null) {
              try {
                final cachedEv = eventProvider.findEvent(eid);
                if (cachedEv != null) {
                  for (final m in cachedEv.members) {
                    fallbackNames.putIfAbsent(m.userId, () => m.displayName);
                  }
                }
                final details = await eventProvider.fetchEventDetails(eid);
                for (final m in details.members) {
                  fallbackNames[m.userId] = m.displayName;
                }
              } catch (_) {}
            }

            final gid = widget.expense.groupId;
            if (gid != null && groupProvider != null) {
              try {
                final gData = await groupProvider.fetchGroupDetails(gid);
                for (final m in (gData['members'] as List? ?? const [])) {
                  if (m is Map) {
                    final uid = m['user_id']?.toString();
                    final fn =
                        (m['full_name'] ?? m['username'])?.toString().trim();
                    if (uid != null &&
                        uid.isNotEmpty &&
                        fn != null &&
                        fn.isNotEmpty) {
                      fallbackNames.putIfAbsent(uid, () => fn);
                    }
                  }
                }
              } catch (_) {}
            }
          }

          for (final p in rows) {
            final uid = p['user_id']?.toString();
            final cfId = p['custom_friend_id']?.toString();
            final effectiveId = (uid != null && uid.isNotEmpty) ? uid : cfId;
            if (effectiveId == null || effectiveId.isEmpty) continue;
            final isYou = uid != null && uid == currentUserId;
            final isCustom = p['is_custom'] == true ||
                (uid == null && cfId != null && cfId.isNotEmpty);
            final display = p['display_name']?.toString().trim();
            final resolvedName = (display != null &&
                    display.isNotEmpty &&
                    display != 'Friend' &&
                    display != 'Member')
                ? display
                : (fallbackNames[effectiveId] ??
                    fallbackNames[cfId] ??
                    fallbackNames[uid] ??
                    display);
            final name = isYou
                ? 'You'
                : (resolvedName != null && resolvedName.isNotEmpty
                    ? resolvedName
                    : 'Friend');
            list.add(_ParticipantItem(
              id: effectiveId,
              name: name,
              shareAmount: asDouble(p['share_amount']),
              paidAmount: asDouble(p['paid_amount']),
              isYou: isYou,
              isCustom: isCustom,
            ));
          }
        } catch (e) {
          LoggerService.warning('Error fetching expense_participants: $e');
        }

        // 2. Fetch local offline custom friend participants (pre-sync fallback)
        try {
          if (currentUserId != null) {
            final customFriends = await supabase
                .from('custom_friends')
                .select('id, name')
                .eq('user_id', currentUserId);

            bool hasPayer = list.any((p) => p.paidAmount > 0.01);

            for (var cf in (customFriends as List<dynamic>)) {
              final cfId = cf['id'].toString();
              if (list.any((p) => p.id == cfId)) continue;

              final expenses =
                  await CustomFriendBalanceService.getExpenses(cfId);
              final match = expenses.firstWhere(
                (e) => (e['expense_id'] as num?)?.toInt() == widget.expense.id,
                orElse: () => {},
              );
              if (match.isNotEmpty) {
                final share = asDouble(match['friend_share']);
                final paidByYou = match['paid_by_you'] == true;

                double paidAmount = 0.0;
                if (match['paid_amount'] != null) {
                  paidAmount = asDouble(match['paid_amount']);
                } else if (match['payer_id'] != null) {
                  paidAmount = (match['payer_id'].toString() == cfId)
                      ? widget.expense.totalAmount
                      : 0.0;
                } else {
                  if (paidByYou || hasPayer) {
                    paidAmount = 0.0;
                  } else {
                    paidAmount = widget.expense.totalAmount;
                    hasPayer = true;
                  }
                }

                if (paidAmount > 0.01) {
                  hasPayer = true;
                }

                list.add(_ParticipantItem(
                  id: cfId,
                  name: cf['name'] ?? 'Friend',
                  shareAmount: share,
                  paidAmount: paidAmount,
                  isYou: false,
                  isCustom: true,
                ));
              }
            }
          }
        } catch (e) {
          LoggerService.warning(
              'Error fetching custom friend participants: $e');
        }
      }

      // Fallback if no participant rows recorded
      if (list.isEmpty) {
        final isCreator = widget.expense.createdBy == currentUserId;
        list.add(_ParticipantItem(
          id: widget.expense.createdBy,
          name: isCreator ? 'You' : 'Creator',
          shareAmount: widget.expense.totalAmount,
          paidAmount: widget.expense.totalAmount,
          isYou: isCreator,
        ));
      }

      // Determine payer(s)
      final payers = list.where((p) => p.paidAmount > 0.01).toList();
      String computedPayerName;
      if (payers.isEmpty) {
        computedPayerName =
            widget.expense.createdBy == currentUserId ? 'You' : 'Creator';
      } else if (payers.length == 1) {
        computedPayerName = payers.first.name;
      } else if (payers.length == 2) {
        computedPayerName = '${payers[0].name} & ${payers[1].name}';
      } else {
        computedPayerName = '${payers.length} people';
      }

      List<Map<String, dynamic>> logs = const [];
      String? lastEditorName;
      try {
        logs = expenseProvider != null
            ? await expenseProvider
                .fetchExpenseEditLogsWithActors(widget.expense.id)
            : await ActivityLogService.fetchLogsForExpense(widget.expense.id);
        final editorId = widget.expense.updatedBy;
        if (expenseProvider != null &&
            editorId != null &&
            editorId.isNotEmpty &&
            (editorId != widget.expense.createdBy ||
                widget.expense.updatedAt
                        .difference(widget.expense.createdAt)
                        .inSeconds
                        .abs() >
                    5)) {
          lastEditorName =
              await expenseProvider.resolveProfileDisplayName(editorId);
        }
      } catch (e) {
        LoggerService.warning('Error resolving expense edit logs: $e');
      }

      if (mounted) {
        setState(() {
          _editLogs = logs;
          _lastEditorName = lastEditorName;
          _participants = list;
          _payerName = computedPayerName;
          _loading = false;
        });
      }
    } catch (e) {
      LoggerService.error('Error loading expense details: $e');
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  String _getCurrentUserName() {
    try {
      final userProvider = Provider.of<UserProvider>(context, listen: false);
      final fullName = userProvider.userData?['full_name'] as String?;
      if (fullName != null && fullName.trim().isNotEmpty) {
        return fullName.trim();
      }
      final username = userProvider.userData?['username'] as String?;
      if (username != null && username.trim().isNotEmpty) {
        return username.trim();
      }
    } catch (_) {}

    final user = Supabase.instance.client.auth.currentUser;
    final metaName = user?.userMetadata?['full_name'] as String? ??
        user?.userMetadata?['name'] as String?;
    if (metaName != null && metaName.trim().isNotEmpty) {
      return metaName.trim();
    }
    if (user?.email != null && user!.email!.isNotEmpty) {
      return user.email!.split('@').first;
    }
    return 'User';
  }


  Future<void> _deleteExpense() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Expense'),
        content: Text(
            'Delete "${widget.expense.description}"? This will remove it from all balances.'),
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
    setState(() => _isDeleting = true);
    final expProvider = Provider.of<ExpenseProvider>(context, listen: false);
    final ok = await expProvider.deleteExpense(widget.expense.id);
    if (!mounted) return;
    if (ok) {
      await Future.wait([
        expProvider.fetchExpenses(force: true),
        expProvider.fetchUserOverallBalances(force: true),
        Provider.of<FriendProvider>(context, listen: false)
            .fetchFriendsAndRequests(force: true),
      ]);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Expense deleted')),
        );
        Navigator.pop(context, true);
      }
    } else {
      setState(() => _isDeleting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            expProvider.lastDeleteError ??
                'Could not delete expense (permission denied or RLS blocked).',
          ),
        ),
      );
    }
  }

  Future<void> _downloadPdf() async {
    setState(() => _isDownloadingPdf = true);
    try {
      final currentUserName = _getCurrentUserName();
      final payers = _participants.where((p) => p.paidAmount > 0.01).toList();
      String effectivePayerName;
      if (payers.isEmpty) {
        effectivePayerName = currentUserName;
      } else if (payers.length == 1) {
        effectivePayerName =
            (payers[0].isYou || payers[0].name.toLowerCase() == 'you')
                ? currentUserName
                : payers[0].name;
      } else if (payers.length == 2) {
        final n1 = (payers[0].isYou || payers[0].name.toLowerCase() == 'you')
            ? currentUserName
            : payers[0].name;
        final n2 = (payers[1].isYou || payers[1].name.toLowerCase() == 'you')
            ? currentUserName
            : payers[1].name;
        effectivePayerName = '$n1 & $n2';
      } else {
        effectivePayerName = '${payers.length} people';
      }

      Uint8List? receiptBytes;
      if (widget.expense.receiptImageUrl != null &&
          widget.expense.receiptImageUrl!.isNotEmpty) {
        try {
          final res =
              await http.get(Uri.parse(widget.expense.receiptImageUrl!));
          if (res.statusCode == 200) receiptBytes = res.bodyBytes;
        } catch (e) {
          LoggerService.warning(
              'Failed to load receipt image bytes for PDF: $e');
        }
      }

      final participantNames = _participants.map((p) {
        return p.isYou || p.name.toLowerCase() == 'you'
            ? currentUserName
            : p.name;
      }).toList();

      final participantShares = _participants.map((p) {
        final displayName =
            p.isYou || p.name.toLowerCase() == 'you' ? currentUserName : p.name;
        return {
          'name': displayName,
          'share': p.shareAmount,
          'paid': p.paidAmount,
        };
      }).toList();

      final entries = [
        BillEntry(
          description: widget.expense.description.isNotEmpty
              ? widget.expense.description
              : 'Expense Total',
          amount: widget.expense.totalAmount,
          assignedTo: participantNames,
        ),
      ];

      await PdfService.downloadOrPrintPdf(
        title: widget.expense.description.isNotEmpty
            ? widget.expense.description
            : 'Expense Split',
        merchantName: widget.expense.categoryName,
        date: widget.expense.date,
        totalAmount: widget.expense.totalAmount,
        currencySymbol: CurrencyProvider.symbolFor(widget.expense.currency),
        splitType: widget.expense.splitType,
        billEntries: entries,
        participantShares: participantShares,
        receiptImageBytes: receiptBytes,
        payerName: effectivePayerName,
      );
    } catch (e) {
      LoggerService.error('Error generating PDF from expense details: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to generate PDF: ${friendlyError(e)}'),
            backgroundColor: AppSemanticColors.negativeFill,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isDownloadingPdf = false);
      }
    }
  }

  IconData _getCategoryIcon(String category) {
    switch (category) {
      case 'Food & Drinks':
        return Icons.restaurant;
      case 'Transportation':
        return Icons.directions_bus;
      case 'Entertainment':
        return Icons.movie;
      case 'Shopping':
        return Icons.shopping_bag;
      case 'Utilities':
        return Icons.lightbulb;
      case 'Rent':
        return Icons.home;
      default:
        return Icons.category;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currencyProvider = Provider.of<CurrencyProvider>(context);

    final title = widget.expense.description.isNotEmpty
        ? widget.expense.description
        : 'Untitled Expense';
    final formattedDate =
        DateFormat('EEEE, MMM d, yyyy · hh:mm a').format(widget.expense.date);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Expense Details'),
        actions: [
          IconButton(
            icon: _isDownloadingPdf
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.picture_as_pdf_outlined),
            tooltip: 'Download / Print PDF',
            onPressed: _isDownloadingPdf ? null : _downloadPdf,
          ),
          if (!widget.expense.isSettlement)
            IconButton(
              icon: const Icon(Icons.edit_outlined),
              tooltip: 'Edit Expense',
              onPressed: () async {
                final initialParts = _participants
                    .map((p) => {
                          'id': p.id,
                          'name': p.name,
                          'is_you': p.isYou,
                          'is_custom': p.isCustom,
                          'isGroup': false,
                          'share_amount': p.shareAmount,
                          'paid_amount': p.paidAmount,
                        })
                    .toList();
                final eventProvider = context.read<EventProvider>();
                final activeEvent = _currentEventId != null
                    ? eventProvider.findEvent(_currentEventId!)
                    : null;
                final navigator = Navigator.of(context);
                final changed = await navigator.push<bool>(
                  MaterialPageRoute(
                    builder: (_) => AddExpenseScreen(
                      editingExpense: widget.expense,
                      initialParticipants: initialParts,
                      groupId: widget.expense.groupId,
                      eventId: _currentEventId,
                      eventName: activeEvent?.displayLabel,
                    ),
                  ),
                );
                if (changed == true && mounted) {
                  navigator.pop(true);
                }
              },
            ),
          IconButton(
            icon: _isDeleting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.delete_outline),
            tooltip: 'Delete Expense',
            onPressed: _isDeleting ? null : _deleteExpense,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Overview Card
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(20.0),
                child: Column(
                  children: [
                    Builder(builder: (context) {
                      final catColors = AppPalette.categoryColors(
                        context,
                        widget.expense.categoryName,
                        isSettlement: widget.expense.isSettlement,
                      );
                      return CircleAvatar(
                        radius: 30,
                        backgroundColor: catColors.background,
                        child: Icon(
                          widget.expense.isSettlement
                              ? Icons.handshake
                              : _getCategoryIcon(widget.expense.categoryName),
                          size: 32,
                          color: catColors.foreground,
                        ),
                      );
                    }),
                    const SizedBox(height: 12),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      currencyProvider.formatIn(widget.expense.totalAmount, widget.expense.currency),
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.calendar_today_outlined,
                          size: 14,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          formattedDate,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.center,
                      children: [
                        Chip(
                          avatar: const Icon(Icons.category_outlined, size: 16),
                          label: Text(widget.expense.categoryName),
                          visualDensity: VisualDensity.compact,
                        ),
                        Chip(
                          avatar: Icon(
                            _participants.length == 1 &&
                                    !widget.expense.isSettlement
                                ? Icons.person_outline
                                : Icons.pie_chart_outline,
                            size: 16,
                          ),
                          label: Text(widget.expense.isSettlement
                              ? 'SETTLEMENT'
                              : (_participants.length == 1
                                  ? 'PERSONAL'
                                  : '${widget.expense.splitType.toUpperCase()} SPLIT')),
                          visualDensity: VisualDensity.compact,
                        ),
                        Chip(
                          avatar: const Icon(Icons.person_pin_circle_outlined,
                              size: 16),
                          label: Text('Paid by $_payerName'),
                          visualDensity: VisualDensity.compact,
                        ),
                        if (widget.expense.groupId != null &&
                            !widget.expense.isSettlement)
                          _buildEventActionChip(context),
                        if (_lastEditorName != null)
                          Chip(
                            avatar: const Icon(Icons.edit_note, size: 16),
                            label: Text('Edited by $_lastEditorName'),
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Split Breakdown Card
            Card(
              elevation: 1,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.people_outline,
                            size: 20, color: colorScheme.primary),
                        const SizedBox(width: 8),
                        Text(
                          'Split Breakdown',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    Divider(height: 24, color: theme.dividerColor),
                    if (_loading)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(20.0),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    else ...[
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: _participants.length,
                        separatorBuilder: (_, __) =>
                            Divider(height: 16, color: theme.dividerColor),
                        itemBuilder: (context, index) {
                          final p = _participants[index];
                          final isPayer = p.paidAmount > 0;

                          return Row(
                            children: [
                              Builder(builder: (context) {
                                final avatar = AppPalette.avatarColors(
                                  context,
                                  p.isYou ? 'you' : p.id,
                                );
                                return CircleAvatar(
                                  radius: 18,
                                  backgroundColor: isPayer
                                      ? colorScheme.primaryContainer
                                      : avatar.background,
                                  child: Text(
                                    p.name.isNotEmpty
                                        ? p.name[0].toUpperCase()
                                        : '?',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: isPayer
                                          ? colorScheme.onPrimaryContainer
                                          : avatar.foreground,
                                    ),
                                  ),
                                );
                              }),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Text(
                                          p.name,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        if (isPayer) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color:
                                                  colorScheme.primaryContainer,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'paid',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                color: colorScheme
                                                    .onPrimaryContainer,
                                              ),
                                            ),
                                          ),
                                        ],
                                        if (p.isCustom) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: colorScheme
                                                  .surfaceContainerHighest,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'custom',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w500,
                                                color: colorScheme
                                                    .onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    Text(
                                      isPayer
                                          ? 'Paid ${currencyProvider.formatIn(p.paidAmount, widget.expense.currency)} · Share: ${currencyProvider.formatIn(p.shareAmount, widget.expense.currency)}'
                                          : 'Share: ${currencyProvider.formatIn(p.shareAmount, widget.expense.currency)}',
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                currencyProvider.formatIn(p.shareAmount, widget.expense.currency),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15,
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // Receipt Section (if available)
            if (widget.expense.receiptImageUrl != null &&
                widget.expense.receiptImageUrl!.isNotEmpty) ...[
              Card(
                elevation: 1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.receipt_long_outlined,
                              size: 20, color: colorScheme.primary),
                          const SizedBox(width: 8),
                          Text(
                            'Receipt Image',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      Divider(height: 24, color: theme.dividerColor),
                      GestureDetector(
                        onTap: () {
                          showDialog(
                            context: context,
                            builder: (_) => Dialog(
                              child: InteractiveViewer(
                                child: Image.network(
                                  widget.expense.receiptImageUrl!,
                                  fit: BoxFit.contain,
                                ),
                              ),
                            ),
                          );
                        },
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Image.network(
                                widget.expense.receiptImageUrl!,
                                height: 200,
                                width: double.infinity,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  height: 120,
                                  color: colorScheme.surfaceContainerHighest,
                                  alignment: Alignment.center,
                                  child: const Text('Could not load image'),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 6),
                                decoration: BoxDecoration(
                                  color: Colors.black54,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.zoom_in,
                                        size: 16, color: Colors.white),
                                    SizedBox(width: 4),
                                    Text(
                                      'Tap to view',
                                      style: TextStyle(
                                          color: Colors.white, fontSize: 12),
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
                ),
              ),
              const SizedBox(height: 20),
            ],

            // Action Button: Download Split PDF
            FilledButton.tonalIcon(
              icon: _isDownloadingPdf
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.picture_as_pdf_outlined),
              label: Text(_isDownloadingPdf
                  ? 'Generating PDF...'
                  : 'Download Split PDF'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: _isDownloadingPdf ? null : _downloadPdf,
            ),
            if (_editLogs.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(
                'Edit History',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Card(
                elevation: 1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  children: [
                    for (final log in _editLogs)
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.history, size: 18),
                        title: Text(log['summary']?.toString() ?? 'Updated'),
                        subtitle: Text(
                          '${(log['actor_name']?.toString().isNotEmpty == true) ? '${log['actor_name']} · ' : ''}${DateFormat('MMM d, yyyy · h:mm a').format(
                            (DateTime.tryParse(
                                        log['created_at']?.toString() ?? '') ??
                                    DateTime.now())
                                .toLocal(),
                          )}',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildEventActionChip(BuildContext context) {
    final eventProvider = context.watch<EventProvider>();
    final GroupEvent? activeEvent =
        _currentEventId != null ? eventProvider.findEvent(_currentEventId!) : null;
    final label = _isMovingEvent
        ? 'Moving...'
        : activeEvent != null
            ? '${activeEvent.displayLabel} ▾'
            : _currentEventId != null
                ? 'Event #$_currentEventId ▾'
                : 'No event · Move';

    return ActionChip(
      avatar: _isMovingEvent
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              _currentEventId != null
                  ? Icons.event_available_outlined
                  : Icons.event_note_outlined,
              size: 16,
            ),
      label: Text(label),
      visualDensity: VisualDensity.compact,
      onPressed: _isMovingEvent ? null : _showMoveToEventSheet,
    );
  }

  Future<void> _showMoveToEventSheet() async {
    final groupId = widget.expense.groupId;
    if (groupId == null) return;

    final eventProvider = context.read<EventProvider>();
    try {
      await eventProvider.fetchEventsForGroup(groupId);
    } catch (_) {}
    if (!mounted) return;

    final events = eventProvider
        .eventsForGroup(groupId)
        .where((e) => !e.isArchived || e.id == _currentEventId)
        .toList();

    final picked = await showModalBottomSheet<_MoveEventSelection>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                child: Text(
                  'Move expense to event',
                  style: Theme.of(ctx)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.layers_clear_outlined),
                title: const Text('No event'),
                subtitle: const Text('Keep as a regular group expense'),
                trailing: _currentEventId == null
                    ? Icon(Icons.check,
                        color: Theme.of(ctx).colorScheme.primary)
                    : null,
                onTap: () => Navigator.pop(ctx, const _MoveEventSelection(null)),
              ),
              if (events.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  child: Text('No events in this group yet.'),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: events.length,
                    itemBuilder: (_, index) {
                      final ev = events[index];
                      final isSelected = ev.id == _currentEventId;
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor:
                              Theme.of(ctx).colorScheme.primaryContainer,
                          child: Text(
                            ev.emoji?.trim().isNotEmpty == true
                                ? ev.emoji!
                                : '📅',
                          ),
                        ),
                        title: Text(ev.name),
                        subtitle: Text(
                          '${ev.members.length} members'
                          '${ev.isEnded ? ' · Ended' : ''}',
                        ),
                        trailing: isSelected
                            ? Icon(Icons.check,
                                color: Theme.of(ctx).colorScheme.primary)
                            : null,
                        onTap: () => Navigator.pop(
                            ctx, _MoveEventSelection(ev.id)),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    if (picked == null || picked.eventId == _currentEventId || !mounted) {
      return;
    }

    setState(() => _isMovingEvent = true);
    try {
      final targetEvent = picked.eventId != null
          ? eventProvider.findEvent(picked.eventId!)
          : null;
      if (targetEvent != null) {
        for (final p in _participants) {
          if (!targetEvent.hasMember(p.id)) {
            await eventProvider.addMemberToEvent(
              eventId: targetEvent.id,
              groupId: groupId,
              memberId: p.id,
              isCustom: p.isCustom,
            );
          }
        }
      }

      await eventProvider.moveExpenseToEvent(
        expense: widget.expense,
        targetEventId: picked.eventId,
      );
      if (mounted) {
        await context.read<ExpenseProvider>().fetchExpenses(force: true);
      }
      if (!mounted) return;
      setState(() => _currentEventId = picked.eventId);
      final targetLabel = targetEvent?.displayLabel;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            targetLabel != null
                ? 'Moved to $targetLabel'
                : 'Removed from event',
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              friendlyError(e, fallback: 'Could not move expense to event.'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isMovingEvent = false);
      }
    }
  }
}

class _MoveEventSelection {
  final int? eventId;
  const _MoveEventSelection(this.eventId);
}
