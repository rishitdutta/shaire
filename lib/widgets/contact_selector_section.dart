import 'package:flutter/material.dart';
import '../theme/theme.dart';
import 'add_friend_dialog.dart';

class ContactSelectorSection extends StatefulWidget {
  final TextEditingController searchController;
  final String searchQuery;
  final List<Map<String, dynamic>> availableContacts;
  final List<Map<String, dynamic>> selectedContacts;
  final ValueChanged<Map<String, dynamic>> onContactSelected;
  final ValueChanged<Map<String, dynamic>> onContactRemoved;
  final ValueChanged<Map<String, dynamic>>? onFriendAdded;
  final String? activeGroupName;
  final VoidCallback? onClearGroup;
  final String? activeEventLabel;
  final VoidCallback? onTapEvent;
  final VoidCallback? onClearEvent;
  final bool isPersonalMode;
  final ValueChanged<bool>? onPersonalModeChanged;

  const ContactSelectorSection({
    super.key,
    required this.searchController,
    required this.searchQuery,
    required this.availableContacts,
    required this.selectedContacts,
    required this.onContactSelected,
    required this.onContactRemoved,
    this.onFriendAdded,
    this.activeGroupName,
    this.onClearGroup,
    this.activeEventLabel,
    this.onTapEvent,
    this.onClearEvent,
    this.isPersonalMode = false,
    this.onPersonalModeChanged,
  });

  @override
  State<ContactSelectorSection> createState() => _ContactSelectorSectionState();
}

class _ContactSelectorSectionState extends State<ContactSelectorSection> {
  final FocusNode _focusNode = FocusNode();
  bool _isOpen = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChange);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (_focusNode.hasFocus && !_isOpen) {
      setState(() => _isOpen = true);
    }
  }

  Future<void> _openAddFriendDialog() async {
    final newFriend = await AddFriendDialog.show(
      context,
      defaultNameOnly: true,
    );
    if (newFriend != null) {
      widget.onFriendAdded?.call(newFriend);
      setState(() {
        _isOpen = true;
      });
    }
  }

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
    final query = widget.searchController.text.trim().toLowerCase();
    final filteredContacts = query.isEmpty
        ? widget.availableContacts
        : widget.availableContacts
            .where((contact) => (contact['name'] ?? '')
                .toString()
                .toLowerCase()
                .contains(query))
            .toList();

    final hasGroup =
        widget.activeGroupName != null && widget.activeGroupName!.isNotEmpty;

    return TapRegion(
      onTapOutside: (_) {
        if (_isOpen) {
          setState(() => _isOpen = false);
          _focusNode.unfocus();
        }
      },
      child: Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    widget.isPersonalMode
                        ? Icons.person_outline
                        : Icons.people_outline,
                    size: 20,
                    color: AppSemanticColors.positive(context),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.isPersonalMode ? 'Expense Type' : 'Split With',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (!widget.isPersonalMode &&
                      widget.selectedContacts.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${widget.selectedContacts.length} selected',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
              ),
              if (widget.onPersonalModeChanged != null) ...[
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment<bool>(
                        value: false,
                        icon: Icon(Icons.group_outlined, size: 16),
                        label: Text('Shared'),
                      ),
                      ButtonSegment<bool>(
                        value: true,
                        icon: Icon(Icons.person_outline, size: 16),
                        label: Text('Personal'),
                      ),
                    ],
                    selected: {widget.isPersonalMode},
                    showSelectedIcon: false,
                    onSelectionChanged: (sel) =>
                        widget.onPersonalModeChanged!(sel.first),
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ),
              ],
              if (widget.isPersonalMode) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.lock_outline,
                        size: 16,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Just for you — included in your spending & analytics without creating friend balances.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else ...[
              if (hasGroup) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    InputChip(
                      avatar: Icon(
                        Icons.group,
                        size: 16,
                        color: colorScheme.onPrimaryContainer,
                      ),
                      label: Text('Group: ${widget.activeGroupName}'),
                      backgroundColor:
                          colorScheme.primaryContainer.withValues(alpha: 0.45),
                      side: BorderSide(
                        color: colorScheme.primary.withValues(alpha: 0.35),
                      ),
                      onDeleted: widget.onClearGroup,
                    ),
                    if (widget.activeEventLabel != null &&
                        widget.activeEventLabel!.isNotEmpty)
                      InputChip(
                        avatar: Icon(
                          Icons.event,
                          size: 16,
                          color: colorScheme.onSecondaryContainer,
                        ),
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(widget.activeEventLabel!),
                            if (widget.onTapEvent != null)
                              const Icon(Icons.arrow_drop_down, size: 16),
                          ],
                        ),
                        backgroundColor: colorScheme.secondaryContainer
                            .withValues(alpha: 0.65),
                        onPressed: widget.onTapEvent,
                        onDeleted: widget.onClearEvent,
                      )
                    else if (widget.onTapEvent != null)
                      ActionChip(
                        avatar: const Icon(Icons.event_outlined, size: 15),
                        label: const Text('Tag event',
                            style: TextStyle(fontSize: 12)),
                        visualDensity: VisualDensity.compact,
                        onPressed: widget.onTapEvent,
                      ),
                  ],
                ),
              ],
              if (widget.selectedContacts.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: widget.selectedContacts.map((contact) {
                    final name = (contact['name'] ?? '').toString();
                    final isGroup = contact['isGroup'] == true;
                    return InputChip(
                      avatar: CircleAvatar(
                        backgroundColor: colorScheme.primaryContainer,
                        child: isGroup
                            ? Icon(Icons.group,
                                size: 14, color: colorScheme.onPrimaryContainer)
                            : Text(
                                _initials(name),
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: colorScheme.onPrimaryContainer,
                                ),
                              ),
                      ),
                      label: Text(name),
                      deleteIcon: const Icon(Icons.close, size: 16),
                      onDeleted: () => widget.onContactRemoved(contact),
                    );
                  }).toList(),
                ),
              ],
              const SizedBox(height: 12),

              // Search bar aligned with AppTheme
              TextField(
                controller: widget.searchController,
                focusNode: _focusNode,
                onTap: () {
                  if (!_isOpen) {
                    setState(() => _isOpen = true);
                  }
                },
                decoration: InputDecoration(
                  hintText: 'Search friends, groups, or events',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  filled: true,
                  fillColor:
                      colorScheme.surfaceContainerHighest.withValues(alpha: 0.55),
                  suffixIcon: widget.searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            widget.searchController.clear();
                            setState(() {});
                          },
                        )
                      : IconButton(
                          icon: Icon(
                            _isOpen
                                ? Icons.keyboard_arrow_up
                                : Icons.keyboard_arrow_down,
                            size: 20,
                          ),
                          tooltip: _isOpen ? 'Hide list' : 'Show list',
                          onPressed: () {
                            setState(() => _isOpen = !_isOpen);
                            if (!_isOpen) _focusNode.unfocus();
                          },
                        ),
                ),
              ),

              if (_isOpen)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Material(
                    color: colorScheme.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: theme.dividerColor),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 240),
                      child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: filteredContacts.length + 1,
                    separatorBuilder: (_, __) =>
                        Divider(height: 1, color: theme.dividerColor),
                    itemBuilder: (context, index) {
                      if (index == filteredContacts.length) {
                        return ListTile(
                          dense: true,
                          leading: CircleAvatar(
                            radius: 16,
                            backgroundColor: colorScheme.primaryContainer,
                            child: Icon(
                              Icons.person_add_alt_1,
                              size: 16,
                              color: colorScheme.onPrimaryContainer,
                            ),
                          ),
                          title: Text(
                            'Add new friend',
                            style: TextStyle(
                              color: AppSemanticColors.positive(context),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: const Text('Add by name quickly'),
                          trailing: Icon(
                            Icons.add,
                            color: AppSemanticColors.positive(context),
                          ),
                          onTap: _openAddFriendDialog,
                        );
                      }

                      final contact = filteredContacts[index];
                      final isEvent = contact['isEvent'] == true;
                      final isGroup = contact['isGroup'] == true;
                      final isSelected = isEvent
                          ? (widget.activeEventLabel != null &&
                              widget.activeEventLabel ==
                                  (contact['name'] ?? '').toString())
                          : widget.selectedContacts.any((c) =>
                              c['id'].toString() == contact['id'].toString() &&
                              c['isGroup'] == contact['isGroup']);
                      final name = (contact['name'] ?? '').toString();
                      final emoji = contact['emoji']?.toString().trim();

                      return ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 16,
                          backgroundColor: isSelected
                              ? colorScheme.primaryContainer
                              : colorScheme.surfaceContainerHighest,
                          child: isEvent
                              ? (emoji != null && emoji.isNotEmpty
                                  ? Text(emoji,
                                      style: const TextStyle(fontSize: 15))
                                  : Icon(
                                      Icons.event,
                                      size: 16,
                                      color: isSelected
                                          ? colorScheme.onPrimaryContainer
                                          : colorScheme.onSurfaceVariant,
                                    ))
                              : isGroup
                                  ? Icon(
                                      Icons.group,
                                      size: 16,
                                      color: isSelected
                                          ? colorScheme.onPrimaryContainer
                                          : colorScheme.onSurfaceVariant,
                                    )
                                  : Text(
                                      _initials(name),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: isSelected
                                            ? colorScheme.onPrimaryContainer
                                            : colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                        ),
                        title: Text(
                          name,
                          style: TextStyle(
                            fontWeight:
                                isSelected ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                        subtitle: Text(
                          isEvent
                              ? 'Event · ${contact['group_name'] ?? 'Group'}'
                              : isGroup
                                  ? 'Group · Tap to add members'
                                  : (contact['is_custom'] == true
                                      ? 'Name-only friend'
                                      : 'Friend'),
                          style: theme.textTheme.bodySmall,
                        ),
                        trailing: Checkbox(
                          value: isSelected,
                          activeColor: colorScheme.primary,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(4),
                          ),
                          onChanged: (_) {
                            if (isSelected) {
                              widget.onContactRemoved(contact);
                            } else {
                              widget.onContactSelected(contact);
                            }
                          },
                        ),
                        onTap: () {
                          if (isSelected) {
                            widget.onContactRemoved(contact);
                          } else {
                            widget.onContactSelected(contact);
                          }
                        },
                      );
                    },
                  ),
                ),
                ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
