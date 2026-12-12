import 'package:flutter/material.dart' hide Notification;
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../database/expense.dart';
import '../database/notifications.dart';
import '../providers/friend_provider.dart';
import '../screens/expense_details_screen.dart';
import '../screens/friend_details_screen.dart';
import '../screens/group_details_screen.dart';
import '../services/friendly_error.dart';

class NotificationsSheet extends StatefulWidget {
  const NotificationsSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const NotificationsSheet(),
    );
  }

  @override
  State<NotificationsSheet> createState() => _NotificationsSheetState();
}

class _NotificationsSheetState extends State<NotificationsSheet> {
  late Future<List<Notification>> _future;
  final _service = NotificationService();

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) {
      _future = Future.error('Not signed in');
      return;
    }
    _future = _service.fetchRecentForUser(user.id).then((list) {
      if (list.any((n) => !n.isRead)) {
        _service.markAllReadForUser(user.id);
      }
      return list;
    });
  }

  Future<void> _refresh() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    setState(() => _future = _service.fetchRecentForUser(user.id));
  }

  Future<void> _markAllRead() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    try {
      await _service.markAllReadForUser(user.id);
      await _refresh();
    } catch (_) {}
  }

  Future<void> _clearAll() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    try {
      await _service.clearAllForUser(user.id);
      await _refresh();
    } catch (_) {}
  }

  Future<String?> _resolveFriendIdFromNotification(Notification n) async {
    final me = Supabase.instance.client.auth.currentUser?.id;
    if (n.relatedEntityType == 'expense' && n.relatedEntityId != null) {
      try {
        final parts = await Supabase.instance.client
            .from('expense_participants')
            .select('user_id')
            .eq('expense_id', n.relatedEntityId!);
        for (final p in parts) {
          final uid = p['user_id']?.toString();
          if (uid != null && uid.isNotEmpty && uid != me) {
            return uid;
          }
        }
      } catch (_) {}
    }

    if (!mounted) return null;
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    if (friendProvider.friends.isEmpty) {
      await friendProvider.fetchFriendsAndRequests();
    }
    final lowerContent = n.content.toLowerCase();
    for (final f in friendProvider.friends) {
      final fullName = (f['full_name'] ?? '').toString().trim().toLowerCase();
      final username = (f['username'] ?? '').toString().trim().toLowerCase();
      if ((fullName.isNotEmpty && lowerContent.contains(fullName)) ||
          (username.isNotEmpty && lowerContent.contains(username))) {
        return (f['linked_user_id'] ?? f['id']).toString();
      }
    }
    return null;
  }

  Map<String, dynamic>? _findPendingRequestFor(Notification n) {
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    for (final req in friendProvider.pendingReceived) {
      if (n.relatedEntityId != null &&
          req['friendship_id'] == n.relatedEntityId) {
        return req;
      }
      final sender = req['sender_profile'] as Map<String, dynamic>? ?? {};
      final fullName =
          (sender['full_name'] ?? '').toString().trim().toLowerCase();
      final username =
          (sender['username'] ?? '').toString().trim().toLowerCase();
      final lower = n.content.toLowerCase();
      if ((fullName.isNotEmpty && lower.contains(fullName)) ||
          (username.isNotEmpty && lower.contains(username))) {
        return req;
      }
    }
    return null;
  }

  Future<void> _respondToInvite(Notification n, bool accept) async {
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    if (friendProvider.pendingReceived.isEmpty) {
      await friendProvider.fetchFriendsAndRequests(force: true);
    }
    final req = _findPendingRequestFor(n);
    if (req == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Invite is no longer pending.')),
        );
      }
      return;
    }
    try {
      await friendProvider.respondToFriendRequest(
        req['friendship_id'] as int,
        accept,
      );
      if (!n.isRead) {
        await _service.markRead(n.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(accept ? 'Friend request accepted!' : 'Invite declined'),
        ),
      );
      await _refresh();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not respond to invite: ${friendlyError(e)}')),
        );
      }
    }
  }

  Future<void> _onNotificationTap(Notification n) async {
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    if (!n.isRead) {
      await _service.markRead(n.id);
      _refresh();
    }

    if (n.type == 'payment_recorded' ||
        n.type == 'payment' ||
        n.type == 'settle_reminder' ||
        n.type == 'friend_accepted') {
      final fid = await _resolveFriendIdFromNotification(n);
      if (fid != null && mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => FriendDetailsScreen(friendId: fid),
          ),
        );
        return;
      }
    }

    if (n.type == 'friend_request') {
      if (friendProvider.pendingReceived.isEmpty) {
        await friendProvider.fetchFriendsAndRequests(force: true);
      }
      final req = _findPendingRequestFor(n);
      if (req != null && mounted) {
        final sender = req['sender_profile'] as Map<String, dynamic>? ?? {};
        final senderName =
            (sender['full_name'] ?? sender['username'] ?? 'Someone').toString();
        final accept = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Friend Request'),
            content: Text('Accept friend request from $senderName?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Decline'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Accept'),
              ),
            ],
          ),
        );
        if (accept != null && mounted) {
          await _respondToInvite(n, accept);
        }
        return;
      }
    }

    if ((n.type == 'group' ||
            n.type == 'group_activity' ||
            n.type == 'group_added' ||
            n.relatedEntityType == 'group') &&
        n.relatedEntityId != null &&
        mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => GroupDetailsScreen(groupId: n.relatedEntityId!),
        ),
      );
      return;
    }

    if (n.relatedEntityType == 'expense' && n.relatedEntityId != null) {
      try {
        final row = await Supabase.instance.client
            .from('expenses')
            .select('*')
            .eq('id', n.relatedEntityId!)
            .maybeSingle();
        if (row != null && mounted) {
          final expense = Expense.fromJson(row);
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ExpenseDetailsScreen(expense: expense),
            ),
          );
        }
      } catch (_) {}
    }
  }

  IconData _iconFor(String type) {
    switch (type) {
      case 'expense_added':
      case 'expense_edited':
        return Icons.receipt_long;
      case 'expense_deleted':
        return Icons.delete_outline;
      case 'payment_recorded':
      case 'payment':
        return Icons.handshake_outlined;
      case 'settle_reminder':
        return Icons.notifications_active_outlined;
      case 'friend_request':
      case 'friend_accepted':
        return Icons.person_add_alt_1;
      case 'group':
      case 'group_activity':
      case 'group_added':
        return Icons.groups_2;
      case 'event_added':
        return Icons.event_outlined;
      default:
        return Icons.notifications_outlined;
    }
  }

  String _relativeTime(DateTime date) {
    final diff = DateTime.now().difference(date);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return DateFormat('MMM d').format(date);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        return Column(
          children: [
            Center(
              child: Container(
                width: 38,
                height: 4,
                margin: const EdgeInsets.only(top: 12, bottom: 8),
                decoration: BoxDecoration(
                  color:
                      theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 8),
              child: Row(
                children: [
                  Text('Notifications',
                      style: theme.textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(
                    tooltip: 'Mark all read',
                    icon: const Icon(Icons.done_all),
                    onPressed: _markAllRead,
                  ),
                  IconButton(
                    tooltip: 'Clear all',
                    icon: const Icon(Icons.delete_sweep_outlined),
                    onPressed: _clearAll,
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: FutureBuilder<List<Notification>>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.cloud_off,
                                size: 40, color: theme.colorScheme.error),
                            const SizedBox(height: 12),
                            Text(
                              'Could not load notifications',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Check your connection and try again.',
                              style: theme.textTheme.bodySmall,
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            FilledButton.tonalIcon(
                              onPressed: _refresh,
                              icon: const Icon(Icons.refresh, size: 18),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  final items = snapshot.data ?? const <Notification>[];
                  if (items.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.notifications_none,
                              size: 48, color: theme.colorScheme.outline),
                          const SizedBox(height: 12),
                          Text('All caught up',
                              style: theme.textTheme.titleMedium),
                          const SizedBox(height: 4),
                          Text(
                            'Expenses, settlements, and reminders will show up here.',
                            style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    );
                  }
                  return RefreshIndicator(
                    onRefresh: _refresh,
                    child: ListView.separated(
                      controller: scrollController,
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: items.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, indent: 68),
                      itemBuilder: (context, index) {
                        final n = items[index];
                        return Dismissible(
                          key: ValueKey('notif_${n.id}'),
                          direction: DismissDirection.endToStart,
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            color: theme.colorScheme.errorContainer,
                            child: Icon(Icons.delete_outline,
                                color: theme.colorScheme.onErrorContainer),
                          ),
                          onDismissed: (_) async {
                            await _service.deleteNotification(n.id);
                          },
                          child: ListTile(
                            onTap: () => _onNotificationTap(n),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 2),
                            leading: CircleAvatar(
                              backgroundColor:
                                  theme.colorScheme.primaryContainer,
                              child: Icon(
                                _iconFor(n.type),
                                size: 20,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                            title: Text(
                              n.content,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: n.isRead
                                    ? FontWeight.normal
                                    : FontWeight.w600,
                              ),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_relativeTime(n.createdAt),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                        color: theme
                                            .colorScheme.onSurfaceVariant)),
                                if (n.type == 'friend_request' &&
                                    _findPendingRequestFor(n) != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 6),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        FilledButton.tonal(
                                          style: FilledButton.styleFrom(
                                            visualDensity:
                                                VisualDensity.compact,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 12),
                                          ),
                                          onPressed: () =>
                                              _respondToInvite(n, true),
                                          child: const Text('Accept'),
                                        ),
                                        const SizedBox(width: 8),
                                        FilledButton.tonal(
                                          style: FilledButton.styleFrom(
                                            visualDensity:
                                                VisualDensity.compact,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 12),
                                            backgroundColor: theme
                                                .colorScheme
                                                .surfaceContainerHighest,
                                            foregroundColor:
                                                theme.colorScheme.onSurface,
                                          ),
                                          onPressed: () =>
                                              _respondToInvite(n, false),
                                          child: const Text('Decline'),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                            trailing: n.isRead
                                ? null
                                : Container(
                                    width: 8,
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
