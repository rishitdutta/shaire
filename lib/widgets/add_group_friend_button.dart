import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/friend_provider.dart';
import '../services/friendly_error.dart';

/// Compact trailing button inside group and event member lists to add a
/// registered or name-only member directly to the current user's friends list.
class AddGroupFriendButton extends StatefulWidget {
  final int groupId;
  final String memberId;
  final String memberName;
  final bool isCustom;
  final String? linkedUserId;
  final bool compact;

  const AddGroupFriendButton({
    super.key,
    required this.groupId,
    required this.memberId,
    required this.memberName,
    this.isCustom = false,
    this.linkedUserId,
    this.compact = false,
  });

  @override
  State<AddGroupFriendButton> createState() => _AddGroupFriendButtonState();
}

class _AddGroupFriendButtonState extends State<AddGroupFriendButton> {
  bool _submitting = false;

  bool _isAlreadyFriend(FriendProvider fp) {
    final linked = widget.linkedUserId;
    return fp.friends.any((f) {
      final fid = f['id']?.toString();
      final fLinked = f['linked_user_id']?.toString();
      final fSource = f['shared_source_id']?.toString();
      return fid == widget.memberId ||
          fLinked == widget.memberId ||
          fSource == widget.memberId ||
          (linked != null && linked.isNotEmpty && fid == linked);
    });
  }

  bool _isPendingSent(FriendProvider fp) {
    if (widget.isCustom) return false;
    return fp.pendingSent.any(
      (r) => r['receiver_profile']?['id']?.toString() == widget.memberId,
    );
  }

  Future<void> _onPressed() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final fp = Provider.of<FriendProvider>(context, listen: false);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      if (widget.isCustom) {
        await fp.adoptGroupCustomFriend(
          groupId: widget.groupId,
          customFriendId: widget.memberId,
          name: widget.memberName,
        );
        messenger?.showSnackBar(
          SnackBar(content: Text('Added ${widget.memberName} to your friends')),
        );
      } else {
        final connectedDirectly =
            await fp.sendFriendRequestToUser(widget.memberId);
        messenger?.showSnackBar(
          SnackBar(
            content: Text(
              connectedDirectly
                  ? 'Added ${widget.memberName} to your friends'
                  : 'Friend request sent to ${widget.memberName}',
            ),
          ),
        );
      }
    } catch (e) {
      messenger?.showSnackBar(
        SnackBar(content: Text(friendlyError(e, fallback: 'Could not add friend'))),
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fp = context.watch<FriendProvider>();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    if (widget.memberId.isEmpty || widget.memberId == fp.currentUserId) {
      return const SizedBox.shrink();
    }

    if (_isAlreadyFriend(fp)) {
      if (widget.compact) {
        return Tooltip(
          message: 'Already in friends',
          child: Icon(Icons.how_to_reg_outlined,
              size: 18, color: colorScheme.primary),
        );
      }
      return Chip(
        avatar: Icon(Icons.check, size: 15, color: colorScheme.primary),
        label: const Text('Friends', style: TextStyle(fontSize: 11)),
        visualDensity: VisualDensity.compact,
        backgroundColor: colorScheme.surfaceContainerHighest,
      );
    }

    if (_isPendingSent(fp)) {
      if (widget.compact) {
        return Tooltip(
          message: 'Friend request pending',
          child: Icon(Icons.schedule,
              size: 18, color: colorScheme.onSurfaceVariant),
        );
      }
      return Chip(
        label: const Text('Requested', style: TextStyle(fontSize: 11)),
        visualDensity: VisualDensity.compact,
        backgroundColor: colorScheme.surfaceContainerHighest,
      );
    }

    if (_submitting) {
      return const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    }

    if (widget.compact) {
      return IconButton(
        icon: const Icon(Icons.person_add_outlined, size: 20),
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
        padding: EdgeInsets.zero,
        tooltip: widget.isCustom
            ? 'Add ${widget.memberName} to your friends'
            : 'Send friend request to ${widget.memberName}',
        onPressed: _onPressed,
      );
    }

    return FilledButton.tonalIcon(
      style: FilledButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      onPressed: _onPressed,
      icon: const Icon(Icons.person_add_outlined, size: 16),
      label: Text(
        widget.isCustom ? 'Add Friend' : 'Add',
        style: const TextStyle(fontSize: 12),
      ),
    );
  }
}
