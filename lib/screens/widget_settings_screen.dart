import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:home_widget/home_widget.dart';
import 'package:provider/provider.dart';

import '../providers/currency_provider.dart';
import '../providers/friend_provider.dart';
import '../services/widget_sync_service.dart';
import '../theme/theme.dart';

class WidgetSettingsScreen extends StatefulWidget {
  final bool isWidgetConfigureLaunch;

  const WidgetSettingsScreen({
    super.key,
    this.isWidgetConfigureLaunch = false,
  });

  @override
  State<WidgetSettingsScreen> createState() => _WidgetSettingsScreenState();
}

class _WidgetSettingsScreenState extends State<WidgetSettingsScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<String> _pinnedIds = [];
  bool _loading = true;
  bool _saving = false;
  bool _pinSupported = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    if (friendProvider.friends.isEmpty) {
      await friendProvider.fetchFriendsAndRequests();
    }
    final pinned = await WidgetSyncService.instance.getPinnedFriendIds();
    bool pinSupported = false;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        pinSupported = (await HomeWidget.isRequestPinWidgetSupported()) ?? false;
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _pinnedIds = List<String>.from(pinned);
      _pinSupported = pinSupported;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _saveSelection({bool finishConfigure = false}) async {
    setState(() => _saving = true);
    try {
      final friendProvider =
          Provider.of<FriendProvider>(context, listen: false);
      final currencyCode =
          Provider.of<CurrencyProvider>(context, listen: false).currencyCode;
      final enriched = friendProvider.friends.map((f) {
        final fid = f['id'].toString();
        final bal = friendProvider.friendBalances[fid];
        final net = (bal?['youAreOwed'] ?? 0.0) - (bal?['youOwe'] ?? 0.0);
        return {
          ...f,
          'net_balance': net,
          'balance_currency': friendProvider.friendBalanceCurrency(fid),
        };
      }).toList();
      await WidgetSyncService.instance.setPinnedFriendIds(_pinnedIds);
      await WidgetSyncService.instance.syncFriends(enriched, currencyCode);

      if (!mounted) return;
      if (finishConfigure && !kIsWeb && Platform.isAndroid) {
        await HomeWidget.finishHomeWidgetConfigure();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Home screen widgets updated')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pinWidget(String androidProviderName, String label) async {
    try {
      await _saveSelection();
      await HomeWidget.requestPinWidget(androidName: androidProviderName);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Pinning $label widget to home screen…')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not pin widget: $e')),
      );
    }
  }

  void _toggleFriend(String id) {
    setState(() {
      if (_pinnedIds.contains(id)) {
        _pinnedIds.remove(id);
      } else {
        if (_pinnedIds.length >= WidgetSyncService.maxPinnedFriends) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'You can select up to ${WidgetSyncService.maxPinnedFriends} friends for the widget.',
              ),
            ),
          );
          return;
        }
        _pinnedIds.add(id);
      }
    });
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
    final friendProvider = Provider.of<FriendProvider>(context);
    final currencyProvider = Provider.of<CurrencyProvider>(context);
    final friends = friendProvider.friends;
    final query = _searchController.text.trim().toLowerCase();

    final filtered = query.isEmpty
        ? friends
        : friends.where((f) {
            final name = (f['full_name'] ?? f['username'] ?? '').toString();
            return name.toLowerCase().contains(query);
          }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Home Screen Widgets'),
        actions: [
          if (widget.isWidgetConfigureLaunch)
            TextButton(
              onPressed:
                  _saving ? null : () => _saveSelection(finishConfigure: true),
              child: const Text('Done'),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_pinSupported) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Add Widgets to Home Screen',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Pin quick shortcuts directly to your Android launcher, or long-press your home screen and choose Shaire.',
                            style: theme.textTheme.bodySmall,
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              FilledButton.tonalIcon(
                                onPressed: () => _pinWidget(
                                  WidgetSyncService.androidAddExpenseProvider,
                                  'Add Expense',
                                ),
                                icon: const Icon(Icons.add_circle_outline,
                                    size: 18),
                                label: const Text('Add Expense'),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: () => _pinWidget(
                                  WidgetSyncService.androidQuickFriendsProvider,
                                  'Quick Friends',
                                ),
                                icon: const Icon(Icons.people_outline,
                                    size: 18),
                                label: const Text('Quick Friends'),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: () => _pinWidget(
                                  WidgetSyncService.androidQuickAccessProvider,
                                  'Quick Access',
                                ),
                                icon: const Icon(Icons.bolt_outlined, size: 18),
                                label: const Text('Quick Access'),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: () => _pinWidget(
                                  WidgetSyncService
                                      .androidPersonalExpenseProvider,
                                  'Personal Expense',
                                ),
                                icon:
                                    const Icon(Icons.person_outline, size: 18),
                                label: const Text('Personal'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // Selected Friends for Quick Expense Widget
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.widgets_outlined,
                                size: 20,
                                color: AppSemanticColors.positive(context)),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Quick Expense Friends (${_pinnedIds.length}/${WidgetSyncService.maxPinnedFriends})',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (_pinnedIds.isNotEmpty)
                              TextButton(
                                onPressed: () {
                                  setState(() => _pinnedIds.clear());
                                },
                                child: const Text('Clear'),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Pick up to ${WidgetSyncService.maxPinnedFriends} friends to appear on the Quick Friends home widget. If none are picked, your top 4 friends are shown.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _searchController,
                          decoration: InputDecoration(
                            hintText: 'Search friends…',
                            prefixIcon: const Icon(Icons.search, size: 20),
                            isDense: true,
                            suffixIcon: _searchController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 18),
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() {});
                                    },
                                  )
                                : null,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 10),
                        if (filtered.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Center(
                              child: Text(
                                friends.isEmpty
                                    ? 'Add friends first to pin them to your widget.'
                                    : 'No matching friends',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          )
                        else
                          Container(
                            decoration: BoxDecoration(
                              color: colorScheme.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: theme.dividerColor),
                            ),
                            child: ListView.separated(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: filtered.length,
                              separatorBuilder: (_, __) => Divider(
                                height: 1,
                                color: theme.dividerColor,
                              ),
                              itemBuilder: (context, index) {
                                final f = filtered[index];
                                final id = f['id'].toString();
                                final name = (f['full_name'] ??
                                        f['username'] ??
                                        'Friend')
                                    .toString();
                                final isSelected = _pinnedIds.contains(id);
                                final slotNumber = isSelected
                                    ? _pinnedIds.indexOf(id) + 1
                                    : null;
                                final bal = friendProvider.friendBalances[id];
                                final net = (bal?['youAreOwed'] ?? 0.0) -
                                    (bal?['youOwe'] ?? 0.0);
                                final balCur =
                                    friendProvider.friendBalanceCurrency(id);

                                final avatarColors =
                                    AppPalette.avatarColors(context, id);
                                return CheckboxListTile(
                                  value: isSelected,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                  onChanged: (_) => _toggleFriend(id),
                                  secondary: CircleAvatar(
                                    radius: 17,
                                    backgroundColor: avatarColors.background,
                                    child: Text(
                                      _initials(name),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: avatarColors.foreground,
                                      ),
                                    ),
                                  ),
                                  title: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          name,
                                          style: TextStyle(
                                            fontWeight: isSelected
                                                ? FontWeight.w600
                                                : FontWeight.normal,
                                          ),
                                        ),
                                      ),
                                      if (slotNumber != null)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: colorScheme.primaryContainer,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            'Slot $slotNumber',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w700,
                                              color: colorScheme
                                                  .onPrimaryContainer,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  subtitle: Text(
                                    net.abs() < 0.01
                                        ? 'Settled up'
                                        : (net > 0
                                            ? 'You get ${currencyProvider.formatIn(net, balCur)}'
                                            : 'You owe ${currencyProvider.formatIn(net.abs(), balCur)}'),
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: net.abs() < 0.01
                                          ? colorScheme.onSurfaceVariant
                                          : (net > 0
                                              ? AppSemanticColors.positive(
                                                  context)
                                              : AppSemanticColors.negative(
                                                  context)),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                ElevatedButton(
                  onPressed: _saving
                      ? null
                      : () => _saveSelection(
                            finishConfigure: widget.isWidgetConfigureLaunch,
                          ),
                  child: _saving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          widget.isWidgetConfigureLaunch
                              ? 'Save & Finish Widget Setup'
                              : 'Save & Sync Widgets',
                        ),
                ),
              ],
            ),
    );
  }
}
