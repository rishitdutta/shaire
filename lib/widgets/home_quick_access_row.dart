import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../database/group_event.dart';
import '../providers/currency_provider.dart';
import '../theme/theme.dart';

/// Home screen 3-column Quick Access strip:
/// `[Ongoing Event] | [Most Accessed Group] | [Friend 1 / Friend 2 stacked]`.
///
/// Tapping opens the destination screen; holding down opens quick expense.
class HomeQuickAccessRow extends StatelessWidget {
  final GroupEvent? ongoingEvent;
  final int liveEventCount;
  final Map<String, dynamic>? topGroup;
  final List<Map<String, dynamic>> topFriends;
  final Map<String, Map<String, double>> friendBalances;
  final String Function(String friendId) friendBalanceCurrency;
  final VoidCallback? onTapEvent;
  final VoidCallback? onLongPressEvent;
  final VoidCallback? onTapGroup;
  final VoidCallback? onLongPressGroup;
  final void Function(Map<String, dynamic> friend)? onTapFriend;
  final void Function(Map<String, dynamic> friend)? onLongPressFriend;
  final VoidCallback? onTapPersonal;

  const HomeQuickAccessRow({
    super.key,
    this.ongoingEvent,
    this.liveEventCount = 0,
    this.topGroup,
    this.topFriends = const [],
    this.friendBalances = const {},
    required this.friendBalanceCurrency,
    this.onTapEvent,
    this.onLongPressEvent,
    this.onTapGroup,
    this.onLongPressGroup,
    this.onTapFriend,
    this.onLongPressFriend,
    this.onTapPersonal,
  });

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final friend0 = topFriends.isNotEmpty ? topFriends[0] : null;
    final friend1 = topFriends.length > 1 ? topFriends[1] : null;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(
              children: [
                Text(
                  'Quick Access',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                if (onTapPersonal != null)
                  Card(
                    margin: EdgeInsets.zero,
                    elevation: 1,
                    surfaceTintColor: Colors.transparent,
                    color: colorScheme.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      key: const ValueKey('qa_personal_btn'),
                      onTap: onTapPersonal,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        child: Text(
                          '+ Personal',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.textButtonTheme.style?.foregroundColor
                                    ?.resolve(const {}) ??
                                AppSemanticColors.positive(context),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(
            height: 124,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Cell 1: Ongoing event
                Expanded(
                  flex: 10,
                  child: _buildEventCell(context),
                ),
                const SizedBox(width: 8),
                // Cell 2: Most accessed group
                Expanded(
                  flex: 10,
                  child: _buildGroupCell(context),
                ),
                const SizedBox(width: 8),
                // Cell 3: Two most accessed friends stacked vertically
                Expanded(
                  flex: 12,
                  child: Column(
                    children: [
                      Expanded(
                        child: _buildFriendSlot(context, friend0),
                      ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: _buildFriendSlot(context, friend1),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEventCell(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final ev = ongoingEvent;
    final hasEvent = ev != null;
    final isLive = hasEvent && liveEventCount > 0;
    final emoji =
        hasEvent && ev.emoji?.trim().isNotEmpty == true ? ev.emoji!.trim() : null;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 1,
      surfaceTintColor: Colors.transparent,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('qa_event_cell'),
        onTap: onTapEvent,
        onLongPress: hasEvent && onLongPressEvent != null
            ? () {
                HapticFeedback.mediumImpact();
                onLongPressEvent!();
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (emoji != null)
                    Text(emoji, style: const TextStyle(fontSize: 22))
                  else
                    Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: hasEvent
                            ? colorScheme.primaryContainer
                            : colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.event_outlined,
                        size: 16,
                        color: hasEvent
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                      ),
                    ),
                  const Spacer(),
                  if (isLive)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppSemanticColors.positiveFill,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        liveEventCount > 1
                            ? 'LIVE +${liveEventCount - 1}'
                            : 'LIVE',
                        style: const TextStyle(
                          color: AppSemanticColors.onPositiveFill,
                          fontSize: 9,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    )
                  else if (hasEvent)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'SOON',
                        style: TextStyle(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              Text(
                hasEvent ? ev.name : 'No event',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                  color: hasEvent
                      ? colorScheme.onSurface
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                !hasEvent
                    ? 'Tap for groups'
                    : isLive
                        ? '${ev.members.length} going'
                        : (ev.startDate != null
                            ? 'Starts ${DateFormat('MMM d').format(ev.startDate!)}'
                            : '${ev.members.length} going'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGroupCell(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final group = topGroup;
    final hasGroup = group != null;
    final name = hasGroup ? (group['name']?.toString() ?? 'Group') : 'No group';
    final count = hasGroup ? (group['member_count'] ?? 0) : 0;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 1,
      surfaceTintColor: Colors.transparent,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('qa_group_cell'),
        onTap: onTapGroup,
        onLongPress: hasGroup && onLongPressGroup != null
            ? () {
                HapticFeedback.mediumImpact();
                onLongPressGroup!();
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: hasGroup
                          ? colorScheme.primaryContainer
                          : colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.groups_rounded,
                      size: 16,
                      color: hasGroup
                          ? colorScheme.onPrimaryContainer
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'GROUP',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  height: 1.15,
                  color: hasGroup
                      ? colorScheme.onSurface
                      : colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                hasGroup ? '$count members' : 'Create one',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFriendSlot(
    BuildContext context,
    Map<String, dynamic>? friend,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currencyProvider = Provider.of<CurrencyProvider>(context);

    if (friend == null) {
      return Card(
        margin: EdgeInsets.zero,
        elevation: 1,
        surfaceTintColor: Colors.transparent,
        color: colorScheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Row(
          children: [
            CircleAvatar(
              radius: 12,
              backgroundColor: colorScheme.surfaceContainerHighest,
              child: Icon(
                Icons.person_outline,
                size: 14,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'No friend',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            ],
          ),
        ),
        ),
      );
    }

    final fid = friend['id'].toString();
    final fullName =
        (friend['full_name'] ?? friend['username'] ?? 'Friend').toString();
    final firstName = fullName.trim().split(RegExp(r'\s+')).first;
    final bal = friendBalances[fid];
    final net = (bal?['youAreOwed'] ?? 0.0) - (bal?['youOwe'] ?? 0.0);
    final balCur = friendBalanceCurrency(fid);

    final String balLabel;
    final Color balColor;
    if (net >= 0.01) {
      balLabel = '+${currencyProvider.formatIn(net, balCur)}';
      balColor = AppSemanticColors.positive(context);
    } else if (net <= -0.01) {
      balLabel = '-${currencyProvider.formatIn(net.abs(), balCur)}';
      balColor = AppSemanticColors.negative(context);
    } else {
      balLabel = 'Settled';
      balColor = colorScheme.onSurfaceVariant;
    }

    return Card(
      margin: EdgeInsets.zero,
      elevation: 1,
      surfaceTintColor: Colors.transparent,
      color: colorScheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('qa_friend_$fid'),
        onTap: onTapFriend != null ? () => onTapFriend!(friend) : null,
        onLongPress: onLongPressFriend != null
            ? () {
                HapticFeedback.mediumImpact();
                onLongPressFriend!(friend);
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            children: [
              Builder(builder: (context) {
                final avatarColors = AppPalette.avatarColors(context, fid);
                return CircleAvatar(
                  radius: 13,
                  backgroundColor: avatarColors.background,
                  child: Text(
                    _initials(fullName),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: avatarColors.foreground,
                    ),
                  ),
                );
              }),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      firstName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    Text(
                      balLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: balColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
