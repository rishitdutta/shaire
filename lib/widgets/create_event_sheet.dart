import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../database/group_event.dart';
import '../providers/currency_provider.dart';
import '../providers/event_provider.dart';
import '../services/friendly_error.dart';

/// [original] with the edit sheet's values applied. Unlike `copyWith`, a
/// null here clears the field (removed dates, emptied description).
GroupEvent applyEventEdits(
  GroupEvent original, {
  required String name,
  String? emoji,
  String? description,
  DateTime? startDate,
  DateTime? endDate,
  String? currency,
  required List<GroupEventMember> members,
}) {
  return GroupEvent(
    id: original.id,
    groupId: original.groupId,
    name: name,
    emoji: emoji,
    description: description,
    startDate: startDate,
    endDate: endDate,
    currency: currency,
    status: original.status,
    createdBy: original.createdBy,
    clientId: original.clientId,
    createdAt: original.createdAt,
    updatedAt: original.updatedAt,
    members: members,
    expenseCount: original.expenseCount,
    totalsByCurrency: original.totalsByCurrency,
  );
}

class CreateEventSheetResult {
  final int eventId;
  final String name;
  final String? emoji;
  final List<GroupEventMember> members;

  const CreateEventSheetResult({
    required this.eventId,
    required this.name,
    this.emoji,
    required this.members,
  });
}

class CreateEventSheet extends StatefulWidget {
  final int groupId;
  final List<Map<String, dynamic>> groupMembers;
  final GroupEvent? editingEvent;

  /// Optional custom submit callback for tests; defaults to [EventProvider].
  final Future<int> Function({
    required String name,
    String? emoji,
    String? description,
    DateTime? startDate,
    DateTime? endDate,
    String? currency,
    required List<GroupEventMember> members,
  })? onSubmit;

  const CreateEventSheet({
    super.key,
    required this.groupId,
    required this.groupMembers,
    this.editingEvent,
    this.onSubmit,
  });

  static Future<CreateEventSheetResult?> show(
    BuildContext context, {
    required int groupId,
    required List<Map<String, dynamic>> groupMembers,
    GroupEvent? editingEvent,
  }) {
    EventProvider? eventProvider;
    try {
      eventProvider = Provider.of<EventProvider>(context, listen: false);
    } catch (_) {}
    CurrencyProvider? currencyProvider;
    try {
      currencyProvider = Provider.of<CurrencyProvider>(context, listen: false);
    } catch (_) {}

    return showModalBottomSheet<CreateEventSheetResult>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => MultiProvider(
        providers: [
          if (eventProvider != null)
            ChangeNotifierProvider.value(value: eventProvider),
          if (currencyProvider != null)
            ChangeNotifierProvider.value(value: currencyProvider)
          else
            ChangeNotifierProvider(create: (_) => CurrencyProvider()),
        ],
        child: CreateEventSheet(
          groupId: groupId,
          groupMembers: groupMembers,
          editingEvent: editingEvent,
        ),
      ),
    );
  }

  @override
  State<CreateEventSheet> createState() => _CreateEventSheetState();
}

class _CreateEventSheetState extends State<CreateEventSheet> {
  static const List<String> _quickEmojis = [
    '🏖️',
    '🎉',
    '🍽️',
    '✈️',
    '🏔️',
    '🏠',
    '🎬',
    '🚗',
    '🛒',
    '⚽',
  ];

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _descriptionController;

  String _emoji = '🏖️';
  DateTime? _startDate;
  DateTime? _endDate;
  String? _currencyCode;
  final Set<String> _selectedMemberIds = {};
  bool _showMore = false;
  bool _saving = false;
  String? _error;

  /// One id per sheet, so retrying a create after a network error can't
  /// make a second event.
  final String _clientId = const Uuid().v4();

  @override
  void initState() {
    super.initState();
    final editing = widget.editingEvent;
    _nameController = TextEditingController(text: editing?.name ?? '');
    _descriptionController =
        TextEditingController(text: editing?.description ?? '');
    if (editing != null) {
      _emoji = (editing.emoji?.isNotEmpty == true) ? editing.emoji! : '🏖️';
      _startDate = editing.startDate;
      _endDate = editing.endDate;
      _currencyCode = editing.currency;
      _showMore = (editing.description?.isNotEmpty == true) ||
          (editing.currency?.isNotEmpty == true);
      if (editing.members.isNotEmpty) {
        _selectedMemberIds.addAll(editing.members.map((m) => m.userId));
      } else {
        _selectAllGroupMembers();
      }
    } else {
      _selectAllGroupMembers();
    }
  }

  void _selectAllGroupMembers() {
    for (final m in widget.groupMembers) {
      final uid = m['user_id']?.toString();
      if (uid != null && uid.isNotEmpty) {
        _selectedMemberIds.add(uid);
      }
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  void _applyThisWeekend() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // Saturday..Sunday of this weekend (or today..Sunday if already weekend).
    final daysUntilSat = (DateTime.saturday - today.weekday) % 7;
    final sat = today.weekday == DateTime.sunday
        ? today.subtract(const Duration(days: 1))
        : today.add(Duration(days: daysUntilSat));
    final sun = sat.add(const Duration(days: 1));
    setState(() {
      _startDate = sat;
      _endDate = sun;
    });
  }

  void _applyToday() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    setState(() {
      _startDate = today;
      _endDate = today;
    });
  }

  Future<void> _pickDateRange() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final initialRange = (_startDate != null && _endDate != null)
        ? DateTimeRange(start: _startDate!, end: _endDate!)
        : DateTimeRange(
            start: today,
            end: today.add(const Duration(days: 2)),
          );
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 3),
      initialDateRange: initialRange,
    );
    if (picked != null && mounted) {
      setState(() {
        _startDate = picked.start;
        _endDate = picked.end;
      });
    }
  }

  String _formatDateRange() {
    if (_startDate == null && _endDate == null) return 'Pick dates';
    final s = _startDate!;
    final e = _endDate ?? s;
    if (s.year == e.year && s.month == e.month && s.day == e.day) {
      return DateFormat('MMM d').format(s);
    }
    if (s.month == e.month && s.year == e.year) {
      return '${DateFormat('MMM d').format(s)}–${e.day}';
    }
    return '${DateFormat('MMM d').format(s)}–${DateFormat('MMM d').format(e)}';
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedMemberIds.isEmpty) {
      setState(() => _error = 'Select at least 1 member for this event');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final selectedMembers = <GroupEventMember>[];
    for (final m in widget.groupMembers) {
      final uid = m['user_id']?.toString();
      if (uid == null || !_selectedMemberIds.contains(uid)) continue;
      selectedMembers.add(GroupEventMember(
        userId: uid,
        isCustom: m['is_custom'] == true,
        username: m['username']?.toString(),
        fullName: m['full_name']?.toString(),
        avatarUrl: m['avatar_url']?.toString(),
      ));
    }

    final name = _nameController.text.trim();
    final desc = _descriptionController.text.trim();

    try {
      int eventId;
      if (widget.onSubmit != null) {
        eventId = await widget.onSubmit!(
          name: name,
          emoji: _emoji,
          description: desc.isEmpty ? null : desc,
          startDate: _startDate,
          endDate: _endDate,
          currency: _currencyCode,
          members: selectedMembers,
        );
      } else {
        final provider = Provider.of<EventProvider>(context, listen: false);
        if (widget.editingEvent != null) {
          final updated = applyEventEdits(
            widget.editingEvent!,
            name: name,
            emoji: _emoji,
            description: desc.isEmpty ? null : desc,
            startDate: _startDate,
            endDate: _endDate,
            currency: _currencyCode,
            members: selectedMembers,
          );
          await provider.updateEvent(event: updated, members: selectedMembers);
          eventId = updated.id;
        } else {
          eventId = await provider.createEvent(
            groupId: widget.groupId,
            name: name,
            emoji: _emoji,
            description: desc.isEmpty ? null : desc,
            startDate: _startDate,
            endDate: _endDate,
            currency: _currencyCode,
            members: selectedMembers,
            clientId: _clientId,
          );
        }
      }

      if (!mounted) return;
      Navigator.pop(
        context,
        CreateEventSheetResult(
          eventId: eventId,
          name: name,
          emoji: _emoji,
          members: selectedMembers,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isEdit = widget.editingEvent != null;
    final totalCount = widget.groupMembers.length;
    final goingCount = _selectedMemberIds.length;

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          bottom: MediaQuery.of(context).viewInsets.bottom + 20,
        ),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  isEdit ? 'Edit Event' : 'New Event',
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 14),

                // 1. Emoji + Event Name
                SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _quickEmojis.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                    itemBuilder: (_, idx) {
                      final em = _quickEmojis[idx];
                      final selected = _emoji == em;
                      return InkWell(
                        onTap: () => setState(() => _emoji = em),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          width: 40,
                          height: 40,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected
                                ? colorScheme.primaryContainer
                                : colorScheme.surfaceContainerHighest
                                    .withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(12),
                            border: selected
                                ? Border.all(
                                    color: colorScheme.primary, width: 1.5)
                                : null,
                          ),
                          child: Text(em, style: const TextStyle(fontSize: 20)),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),

                TextFormField(
                  controller: _nameController,
                  textCapitalization: TextCapitalization.sentences,
                  maxLength: 60,
                  autofocus: !isEdit,
                  decoration: InputDecoration(
                    labelText: 'Event name',
                    hintText: 'e.g. Goa trip, Diwali party',
                    prefixText: '$_emoji  ',
                    counterText: '',
                  ),
                  validator: (v) {
                    if (v == null || v.trim().isEmpty) {
                      return 'Please enter an event name';
                    }
                    if (v.trim().length > 60) {
                      return 'Keep the name under 60 characters';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),

                // 2. Optional Date Range with quick picks
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ActionChip(
                      avatar:
                          const Icon(Icons.calendar_today_outlined, size: 15),
                      label: Text(_formatDateRange()),
                      onPressed: _pickDateRange,
                    ),
                    ActionChip(
                      label: const Text('Today'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _applyToday,
                    ),
                    ActionChip(
                      label: const Text('This weekend'),
                      visualDensity: VisualDensity.compact,
                      onPressed: _applyThisWeekend,
                    ),
                    if (_startDate != null || _endDate != null)
                      IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: 'Clear dates',
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          setState(() {
                            _startDate = null;
                            _endDate = null;
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),

                // 3. Members as avatar chips (all selected by default)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '$goingCount of $totalCount going',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        setState(() {
                          if (goingCount == totalCount) {
                            _selectedMemberIds.clear();
                          } else {
                            _selectAllGroupMembers();
                          }
                        });
                      },
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: Text(
                        goingCount == totalCount ? 'Clear' : 'Select all',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in widget.groupMembers)
                      Builder(builder: (context) {
                        final uid = m['user_id']?.toString() ?? '';
                        final name = (m['full_name'] ??
                                m['username'] ??
                                'Member')
                            .toString();
                        final selected = _selectedMemberIds.contains(uid);
                        return FilterChip(
                          avatar: CircleAvatar(
                            backgroundColor: selected
                                ? colorScheme.primaryContainer
                                : colorScheme.surfaceContainerHighest,
                            child: Text(
                              _initials(name),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: selected
                                    ? colorScheme.onPrimaryContainer
                                    : colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          label: Text(name.split(' ').first),
                          selected: selected,
                          showCheckmark: false,
                          onSelected: (val) {
                            setState(() {
                              _error = null;
                              if (val) {
                                _selectedMemberIds.add(uid);
                              } else {
                                _selectedMemberIds.remove(uid);
                              }
                            });
                          },
                        );
                      }),
                  ],
                ),
                const SizedBox(height: 8),

                // Collapsed "More" (Currency + Description)
                InkWell(
                  onTap: () => setState(() => _showMore = !_showMore),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(
                          _showMore
                              ? Icons.keyboard_arrow_up
                              : Icons.keyboard_arrow_down,
                          size: 18,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'More options (currency, notes)',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_showMore) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String?>(
                    initialValue: _currencyCode,
                    decoration: const InputDecoration(
                      labelText: 'Event currency (optional)',
                      isDense: true,
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Use default currency'),
                      ),
                      for (final e
                          in CurrencyProvider.availableCurrencies.entries)
                        DropdownMenuItem<String?>(
                          value: e.key,
                          child: Text('${e.value}  ${e.key}'),
                        ),
                    ],
                    onChanged: (val) => setState(() => _currencyCode = val),
                  ),
                  const SizedBox(height: 10),
                  TextFormField(
                    controller: _descriptionController,
                    textCapitalization: TextCapitalization.sentences,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                      hintText: 'Stay details, flight info, etc.',
                      isDense: true,
                    ),
                  ),
                ],

                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: TextStyle(color: colorScheme.error, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 16),

                ElevatedButton(
                  onPressed: _saving ? null : _submit,
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(isEdit ? 'Save event' : 'Create event'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
