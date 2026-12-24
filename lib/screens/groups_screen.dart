import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../database/group_event.dart';
import '../providers/currency_provider.dart';
import '../providers/event_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/friend_provider.dart'; // <-- Import
import '../providers/group_provider.dart'; // <-- Import
import '../providers/user_provider.dart';
import '../widgets/friend_selection_widget.dart';
import '../widgets/loading_spinner.dart';
import '../widgets/add_friend_dialog.dart';
import '../widgets/friend_quick_action_modal.dart';
import '../widgets/group_event_tree_section.dart';
import '../theme/theme.dart';
import 'event_details_screen.dart';
import 'personal_expenses_screen.dart';
import 'friend_details_screen.dart';
import 'group_details_screen.dart';
import '../services/friendly_error.dart';
import '../services/quick_access_service.dart';

class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key});

  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen>
    with TickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  // Controllers for dialogs
  final TextEditingController _addFriendController = TextEditingController();
  final TextEditingController _joinGroupController = TextEditingController();
  final TextEditingController _createGroupController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.index = 0;
    _searchController.addListener(_updateSearchQuery);
    // Rebuild only when the tab actually changes (the old code rebuilt on
    // every animation frame of the swipe, janking the list at 60 fps).
    _tabController.addListener(_onTabIndexChanged);

    // Fetch initial data using the providers
    // Use WidgetsBinding to ensure context is available
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Provider.of<FriendProvider>(context, listen: false)
          .fetchFriendsAndRequests();
      final gp = Provider.of<GroupProvider>(context, listen: false);
      gp.fetchGroups().then((_) {
        if (mounted) {
          _prefetchGroupEvents(gp.groups);
        }
      });
    });
  }

  Future<void> _prefetchGroupEvents(List<Map<String, dynamic>> groups,
      {bool force = false}) async {
    if (!mounted || groups.isEmpty) return;
    // One request for every group's events (falls back to one per group
    // when the batch RPC isn't deployed).
    await Provider.of<EventProvider>(context, listen: false).fetchAllMyEvents(
      force: force,
      fallbackGroupIds: [
        for (final g in groups)
          if (g['id'] is int) g['id'] as int,
      ],
    );
  }

  void _toggleFriendForQuickExpense(
      FriendProvider friendProvider, String friendId) {
    friendProvider.toggleFriendForExpense(friendId);
  }

  void _updateSearchQuery() {
    setState(() {
      _searchQuery = _searchController.text;
    });
  }

  int _lastTabIndex = 0;

  void _onTabIndexChanged() {
    if (_tabController.index != _lastTabIndex) {
      setState(() => _lastTabIndex = _tabController.index);
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabIndexChanged);
    _tabController.dispose();
    _searchController.removeListener(_updateSearchQuery);
    _searchController.dispose();
    _addFriendController.dispose();
    _joinGroupController.dispose();
    _createGroupController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Get providers for easy access in build methods if needed (though Consumer is often better)
    // final friendProvider = Provider.of<FriendProvider>(context);
    // final groupProvider = Provider.of<GroupProvider>(context);

    final primaryColor = Theme.of(context).colorScheme.primary;
    final onPrimaryColor = Theme.of(context).colorScheme.onPrimary;
    final Color surfaceColor = Theme.of(context).colorScheme.surface;

    //final Color secondaryColor = Theme.of(context).colorScheme.secondary;

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: primaryColor,
        iconTheme: IconThemeData(color: onPrimaryColor),
        toolbarHeight: 0,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(kTextTabBarHeight + 12),
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TabBar(
              controller: _tabController,
              tabs: const [
                Tab(text: 'FRIENDS'),
                Tab(text: 'GROUPS'),
              ],
              indicatorColor: onPrimaryColor,
              dividerColor: Colors.transparent,
              labelColor: onPrimaryColor,
              unselectedLabelColor:
                  onPrimaryColor.withAlpha((0.7 * 255).round()),
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText:
                    'Search ${_tabController.index == 0 ? "Friends" : "Groups"}...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'Clear search',
                        onPressed: () => _searchController.clear(),
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30.0),
                  borderSide: BorderSide.none,
                ),
                filled: true,
                // --- FIX: Replace withOpacity with withAlpha ---
                fillColor: surfaceColor.withAlpha((0.5 * 255).round()),
                contentPadding:
                    const EdgeInsets.symmetric(vertical: 0, horizontal: 20),
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                Consumer<FriendProvider>(
                    builder: (context, friendProvider, child) {
                  if (friendProvider.isLoading &&
                      friendProvider.friends.isEmpty &&
                      friendProvider.pendingReceived.isEmpty) {
                    return const LoadingSpinner(
                      initialMessage: 'Loading friends...',
                      wakeUpMessage: 'Please wait as the backend wakes up...',
                    );
                  }
                  if (friendProvider.error != null) {
                    return Center(
                        child: Text("Error: ${friendProvider.error}"));
                  }
                  return _buildFriendsTabContent(friendProvider);
                }),
                Consumer<GroupProvider>(
                    builder: (context, groupProvider, child) {
                  if (groupProvider.isLoading && groupProvider.groups.isEmpty) {
                    return const LoadingSpinner(
                      initialMessage: 'Loading groups...',
                      wakeUpMessage: 'Please wait as the backend wakes up...',
                    );
                  }
                  if (groupProvider.error != null) {
                    return Center(child: Text("Error: ${groupProvider.error}"));
                  }
                  return _buildGroupsTabContent(groupProvider);
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRemoveSelectedFriends(
      FriendProvider friendProvider) async {
    final targets =
        List<Map<String, dynamic>>.from(friendProvider.selectedRemovableFriends);
    if (targets.isEmpty) return;

    final int count = targets.length;
    final bool hasCustom = targets.any((f) => f['is_custom'] == true);
    final String singleName = count == 1
        ? (targets.first['full_name'] ??
                targets.first['username'] ??
                'this friend')
            .toString()
        : '';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(count == 1 ? 'Remove Friend' : 'Remove $count Friends'),
        content: Text(
          count == 1
              ? (hasCustom
                  ? 'Are you sure you want to remove $singleName? This only works if they have no shared expenses or groups.'
                  : 'Are you sure you want to remove $singleName from your friends list? Existing shared expense history will stay intact.')
              : 'Are you sure you want to remove $count selected friends from your list?${hasCustom ? ' Name-only friends who still have shared expenses or groups will be kept.' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              'Remove',
              style: TextStyle(color: Theme.of(ctx).colorScheme.error),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      final removed = await friendProvider.deleteSelectedFriends(targets);
      if (!mounted) return;
      await Provider.of<ExpenseProvider>(context, listen: false)
          .fetchUserOverallBalances(force: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Removed $removed ${removed == 1 ? 'friend' : 'friends'}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
    }
  }

  Future<void> _addNonFriend(
      FriendProvider friendProvider, Map<String, dynamic> item) async {
    final id = item['id'].toString();
    final name = (item['full_name'] ?? item['username'] ?? 'Friend').toString();
    final isCustom = item['is_custom'] == true;
    try {
      if (isCustom) {
        await friendProvider.adoptCustomFriend(
          customFriendId: id,
          name: name,
          groupId: item['source_group_id'] as int?,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Added $name to your friends')),
        );
      } else {
        final connectedDirectly =
            await friendProvider.sendFriendRequestToUser(id);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              connectedDirectly
                  ? 'Added $name as a friend'
                  : 'Friend request sent to $name',
            ),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(friendlyError(e))),
      );
    }
  }

  double _fabBottomOffset(BuildContext context) {
    final isWide = MediaQuery.sizeOf(context).width >= 720;
    return isWide ? 24.0 : MediaQuery.paddingOf(context).bottom + 12.0;
  }

  // --- Modified Friends Tab ---
  Widget _buildFriendsTabContent(FriendProvider friendProvider) {
    final currencyProvider = Provider.of<CurrencyProvider>(context);
    final userProvider = Provider.of<UserProvider>(context);
    final expenseProvider = Provider.of<ExpenseProvider>(context);
    final Color primaryColor = Theme.of(context).colorScheme.primary;
    final Color onPrimaryColor = Theme.of(context).colorScheme.onPrimary;

    final userData = userProvider.userData;
    final rawFullName = userData?['full_name']?.toString().trim() ?? '';
    final rawUsername = userData?['username']?.toString().trim() ?? '';
    final String selfDisplayName = rawFullName.isNotEmpty
        ? rawFullName
        : (rawUsername.isNotEmpty ? rawUsername : 'You');
    final String selfSeed = (friendProvider.currentUserId?.isNotEmpty == true)
        ? friendProvider.currentUserId!
        : FriendProvider.selfSelectionId;
    final double personalMonth = expenseProvider.personalSpendThisMonth();

    final queryLower = _searchQuery.trim().toLowerCase();
    final bool showSelf = queryLower.isEmpty ||
        selfDisplayName.toLowerCase().contains(queryLower) ||
        'you'.contains(queryLower) ||
        'personal'.contains(queryLower) ||
        (rawUsername.isNotEmpty &&
            rawUsername.toLowerCase().contains(queryLower));

    final List<Map<String, dynamic>> pendingRequests =
        friendProvider.pendingReceived;
    final List<Map<String, dynamic>> pendingSent = friendProvider.pendingSent;
    final List<Map<String, dynamic>> filteredFriends = friendProvider.friends
        .where((friend) => (friend['full_name'] ?? friend['username'] ?? '')
            .toLowerCase()
            .contains(queryLower))
        .toList();
    final List<Map<String, dynamic>> filteredNonFriends = friendProvider
        .nonFriendBalances
        .where((nf) => (nf['full_name'] ?? nf['username'] ?? '')
            .toLowerCase()
            .contains(queryLower))
        .toList();

    final bool hasPending =
        pendingRequests.isNotEmpty || pendingSent.isNotEmpty;
    final bool showFriendsHeader =
        showSelf || filteredFriends.isNotEmpty || filteredNonFriends.isNotEmpty;
    final List<Map<String, dynamic>> displayItems = [
      if (hasPending) {'_type': 'header', 'title': 'Pending Invites'},
      ...pendingRequests.map((req) => {...req, '_type': 'pending'}),
      ...pendingSent.map((req) => {...req, '_type': 'pending_sent'}),
      if (showFriendsHeader) {'_type': 'header', 'title': 'Friends'},
      if (showSelf) {'_type': 'self'},
      ...filteredFriends.map((friend) => {...friend, '_type': 'friend'}),
      ...filteredNonFriends.map((nf) => {...nf, '_type': 'friend'}),
      if (friendProvider.friends.isEmpty &&
          filteredNonFriends.isEmpty &&
          queryLower.isEmpty &&
          !friendProvider.isLoading)
        {'_type': 'empty_friends_hint'},
    ];

    final itemCount = displayItems.length;
    final selectingFriends = friendProvider.selectingFriendsForExpense;
    final selectedIds = friendProvider.selectedFriendIdsForExpense;
    final removableSelected = friendProvider.selectedRemovableFriends;

    return Stack(
      children: [
        itemCount == 0 && _searchQuery.isEmpty && !friendProvider.isLoading
            ? _buildEmptyState(
                icon: Icons.person_add_alt_1,
                title: 'No friends yet',
                message:
                    'Add friends to split expenses one-on-one and keep balances straight.',
                actionLabel: 'Add friend',
                onAction: () => _showAddFriendDialog(friendProvider),
              )
            : itemCount == 0 && _searchQuery.isNotEmpty
                ? _buildEmptyState(
                    icon: Icons.search_off,
                    title: 'No matches',
                    message: 'No friends found matching “$_searchQuery”.',
                  )
                : RefreshIndicator(
                    onRefresh: () =>
                        friendProvider.fetchFriendsAndRequests(force: true),
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.only(bottom: 116),
                      itemCount: itemCount,
                      itemBuilder: (_, index) {
                      final item = displayItems[index];
                      final itemType = item['_type'];

                      if (itemType == 'header') {
                        final title = item['title'] as String;
                        return Padding(
                          padding: EdgeInsets.fromLTRB(
                              20, index == 0 ? 4 : 14, 16, 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  title,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(
                                        fontWeight: FontWeight.w700,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                ),
                              ),
                              if (title == 'Friends' && showFriendsHeader) ...[
                                if (selectingFriends &&
                                    removableSelected.isNotEmpty)
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      tapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 4),
                                      foregroundColor:
                                          AppSemanticColors.negative(context),
                                    ),
                                    onPressed: () =>
                                        _confirmRemoveSelectedFriends(
                                            friendProvider),
                                    icon: const Icon(
                                      Icons.person_remove_outlined,
                                      size: 16,
                                    ),
                                    label: Text(
                                      'Remove (${removableSelected.length})',
                                    ),
                                  ),
                                TextButton.icon(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                  ),
                                  onPressed: () => friendProvider
                                      .setSelectingFriendsForExpense(
                                          !selectingFriends),
                                  icon: Icon(
                                    selectingFriends
                                        ? Icons.close
                                        : Icons.checklist_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    selectingFriends
                                        ? 'Cancel (${selectedIds.length})'
                                        : 'Select',
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      } else if (itemType == 'pending') {
                        final sender = item['sender_profile'] ?? {};
                        final friendshipId = item['friendship_id'] as int;
                        return Card(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            leading: CircleAvatar(
                              backgroundColor:
                                  Theme.of(context).colorScheme.secondary,
                              child: const Icon(Icons.person_add,
                                  color: Colors.white),
                            ),
                            title: Text(sender['full_name'] ??
                                sender['username'] ??
                                ''),
                            subtitle: const Text('Wants to be your friend'),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Accept
                                IconButton(
                                  icon: Icon(Icons.check,
                                      color:
                                          AppSemanticColors.positive(context)),
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints(
                                      minWidth: 36, minHeight: 36),
                                  padding: EdgeInsets.zero,
                                  //tooltip: 'Accept',
                                  onPressed: () async {
                                    try {
                                      await friendProvider
                                          .respondToFriendRequest(
                                              friendshipId, true);

                                      if (!mounted) return;

                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                            content: Text(
                                                'Friend request accepted!')),
                                      );
                                    } catch (e) {
                                      if (!mounted) return;

                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(content: Text(friendlyError(e))),
                                      );
                                    }
                                  },
                                ),

// Reject
                                IconButton(
                                  icon: Icon(Icons.close,
                                      color:
                                          AppSemanticColors.negative(context)),
                                  visualDensity: VisualDensity.compact,
                                  constraints: const BoxConstraints(
                                      minWidth: 36, minHeight: 36),
                                  padding: EdgeInsets.zero,
                                  //tooltip: 'Reject',
                                  onPressed: () async {
                                    //final messenger = ScaffoldMessenger.of(context);
                                    try {
                                      await friendProvider
                                          .respondToFriendRequest(
                                              friendshipId, false);
                                      if (!mounted) return;
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          const SnackBar(
                                              content: Text(
                                                  'Friend request rejected!')),
                                        );
                                      });
                                    } catch (e) {
                                      if (!mounted) return;
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) {
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(content: Text(friendlyError(e))),
                                        );
                                      });
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                        );
                      } else if (itemType == 'pending_sent') {
                        final receiver = item['receiver_profile'] ?? {};
                        final friendshipId = item['friendship_id'] as int;
                        return Card(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            leading: CircleAvatar(
                              backgroundColor: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                              child: Icon(
                                Icons.schedule_send_outlined,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                            title: Text(receiver['full_name'] ??
                                receiver['username'] ??
                                'Invited user'),
                            subtitle: const Text('Invite pending'),
                            trailing: TextButton(
                              onPressed: () async {
                                try {
                                  await friendProvider
                                      .cancelFriendRequest(friendshipId);
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text('Invite cancelled')),
                                  );
                                } catch (e) {
                                  if (!mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(friendlyError(e))),
                                  );
                                }
                              },
                              child: const Text('Cancel'),
                            ),
                          ),
                        );
                      } else if (itemType == 'self') {
                        final avatar =
                            AppPalette.avatarColors(context, selfSeed);
                        final trimmed = selfDisplayName.trim();
                        final bool isSelfSelected =
                            friendProvider.isSelfSelectedForExpense;
                        return Card(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            leading: CircleAvatar(
                              backgroundColor: avatar.background,
                              child: Text(
                                trimmed.isNotEmpty
                                    ? trimmed[0].toUpperCase()
                                    : 'Y',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: avatar.foreground,
                                ),
                              ),
                            ),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    selfDisplayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primaryContainer,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    'You',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .onPrimaryContainer,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Text(
                              personalMonth > 0
                                  ? 'Personal · ${currencyProvider.format(personalMonth)} this month'
                                  : 'Personal expenses',
                              style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                            ),
                            trailing: selectingFriends
                                ? Checkbox(
                                    value: isSelfSelected,
                                    onChanged: (_) =>
                                        _toggleFriendForQuickExpense(
                                      friendProvider,
                                      FriendProvider.selfSelectionId,
                                    ),
                                  )
                                : null,
                            onTap: () {
                              if (selectingFriends) {
                                _toggleFriendForQuickExpense(
                                  friendProvider,
                                  FriendProvider.selfSelectionId,
                                );
                                return;
                              }
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) =>
                                      const PersonalExpensesScreen(),
                                ),
                              );
                            },
                            onLongPress: () {
                              if (selectingFriends) {
                                _toggleFriendForQuickExpense(
                                  friendProvider,
                                  FriendProvider.selfSelectionId,
                                );
                                return;
                              }
                              HapticFeedback.lightImpact();
                              FriendQuickActionModal.showPersonal(
                                context,
                                onExpenseAdded: () {
                                  if (mounted) {
                                    final exp = Provider.of<ExpenseProvider>(
                                        context,
                                        listen: false);
                                    exp.fetchUserOverallBalances(force: true);
                                    exp.fetchExpenses(force: true);
                                  }
                                },
                              );
                            },
                          ),
                        );
                      } else if (itemType == 'empty_friends_hint') {
                        return Padding(
                          padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                          child: Text(
                            'No other friends yet. Tap the + button below to add a friend and split shared expenses.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                        );
                      } else if (itemType == 'friend') {
                        final friendId = item['id'].toString();
                        final isCustom = item['is_custom'] == true;
                        final isLinked = item['linked_user_id'] != null;
                        final isNonFriend = item['is_non_friend'] == true;
                        final isPendingSent = isNonFriend &&
                            friendProvider.pendingSent.any((r) =>
                                r['receiver_profile']?['id']?.toString() ==
                                friendId);
                        final balance =
                            friendProvider.friendBalances[friendId] ??
                                {'youOwe': 0.0, 'youAreOwed': 0.0};
                        final youGet = balance['youAreOwed'] ?? 0.0;
                        final youOwe = balance['youOwe'] ?? 0.0;
                        final netBalance = youGet - youOwe;
                        final balanceCurrency =
                            friendProvider.friendBalanceCurrency(friendId);
                        final otherCurrencies =
                            currencyProvider.otherCurrenciesLabel(
                                friendProvider.friendNets[friendId] ?? const {},
                                balanceCurrency);
                        final extra = otherCurrencies.isEmpty
                            ? ''
                            : ' · $otherCurrencies';
                        final displayName =
                            item['full_name'] ?? item['username'] ?? 'Unknown';

                        return Card(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            leading: Builder(builder: (context) {
                              final avatar = AppPalette.avatarColors(
                                  context, friendId);
                              final trimmed = displayName.toString().trim();
                              return CircleAvatar(
                                backgroundColor: avatar.background,
                                child: isCustom && !isLinked
                                    ? Icon(
                                        Icons.person_outline,
                                        color: avatar.foreground,
                                      )
                                    : Text(
                                        trimmed.isNotEmpty
                                            ? trimmed[0].toUpperCase()
                                            : '?',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: avatar.foreground,
                                        ),
                                      ),
                              );
                            }),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(displayName),
                                ),
                                if (isNonFriend) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .secondaryContainer,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      'Not a friend',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSecondaryContainer,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                if (isCustom && !isLinked)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      item['link_pending'] == true ? 'Link pending' : 'Name only',
                                      style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w500),
                                    ),
                                  ),
                              ],
                            ),
                            subtitle: (netBalance > 0
                                ? Text(
                                    'You get ${currencyProvider.formatIn(netBalance, balanceCurrency)}$extra',
                                    style: TextStyle(
                                        color:
                                            AppSemanticColors.positive(context),
                                        fontWeight: FontWeight.w600),
                                  )
                                : netBalance < 0
                                    ? Text(
                                        'You owe ${currencyProvider.formatIn(netBalance.abs(), balanceCurrency)}$extra',
                                        style: TextStyle(
                                            color: AppSemanticColors.negative(
                                                context),
                                            fontWeight: FontWeight.w600),
                                      )
                                    : Text(
                                        'Settled up',
                                        style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      )),
                            trailing: selectingFriends
                                ? Checkbox(
                                    value: selectedIds.contains(friendId),
                                    onChanged: (_) =>
                                        _toggleFriendForQuickExpense(
                                            friendProvider, friendId),
                                  )
                                : isNonFriend
                                    ? (isPendingSent
                                        ? Chip(
                                            label: const Text('Requested',
                                                style: TextStyle(fontSize: 11)),
                                            visualDensity: VisualDensity.compact,
                                            backgroundColor: Theme.of(context)
                                                .colorScheme
                                                .surfaceContainerHighest,
                                          )
                                        : FilledButton.tonalIcon(
                                            style: FilledButton.styleFrom(
                                              visualDensity:
                                                  VisualDensity.compact,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 4),
                                            ),
                                            onPressed: () => _addNonFriend(
                                                friendProvider, item),
                                            icon: const Icon(
                                              Icons.person_add_outlined,
                                              size: 16,
                                            ),
                                            label: const Text('Add',
                                                style: TextStyle(fontSize: 12)),
                                          ))
                                    : null,
                            onTap: () {
                              if (selectingFriends) {
                                _toggleFriendForQuickExpense(
                                    friendProvider, friendId);
                                return;
                              }
                              final targetId =
                                  item['linked_user_id'] ?? friendId;
                              unawaited(QuickAccessService.instance
                                  .recordFriendAccess(targetId.toString()));
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) =>
                                      FriendDetailsScreen(friendId: targetId),
                                ),
                              ).then((_) {
                                if (mounted) {
                                  friendProvider.fetchFriendsAndRequests();
                                }
                              });
                            },
                            onLongPress: () {
                              if (selectingFriends) {
                                _toggleFriendForQuickExpense(
                                    friendProvider, friendId);
                                return;
                              }
                              HapticFeedback.lightImpact();
                              final targetId =
                                  (item['linked_user_id'] ?? friendId)
                                      .toString();
                              unawaited(QuickAccessService.instance
                                  .recordFriendAccess(targetId));
                              FriendQuickActionModal.show(
                                context,
                                friend: item,
                                onFriendDeleted: () {
                                  if (mounted) {
                                    friendProvider.fetchFriendsAndRequests(
                                        force: true);
                                    Provider.of<ExpenseProvider>(context,
                                            listen: false)
                                        .fetchUserOverallBalances(force: true);
                                  }
                                },
                                onExpenseAdded: () {
                                  if (mounted) {
                                    friendProvider.fetchFriendsAndRequests(
                                        force: true);
                                    final exp = Provider.of<ExpenseProvider>(
                                        context,
                                        listen: false);
                                    exp.fetchUserOverallBalances(force: true);
                                    exp.fetchExpenses(force: true);
                                  }
                                },
                              );
                            },
                          ),
                        );
                      } else {
                        return const SizedBox.shrink();
                      }
                    },
                  ),
                ),
        if (!selectingFriends)
          Positioned(
            right: 16,
            bottom: _fabBottomOffset(context),
            child: FloatingActionButton(
            heroTag: 'addFriendFab',
            backgroundColor: primaryColor,
            foregroundColor: onPrimaryColor,
            onPressed: () {
              _showAddFriendDialog(friendProvider);
            },
            child: const Icon(Icons.person_add),
          ),
        ),
      ],
    );
  }

  // --- Modified Groups Tab ---
  Widget _buildGroupsTabContent(GroupProvider groupProvider) {
    final Color primaryColor = Theme.of(context).colorScheme.primary;
    final Color onPrimaryColor = Theme.of(context).colorScheme.onPrimary;
    final eventProvider = context.watch<EventProvider>();

    final List<Map<String, dynamic>> filteredGroups = groupProvider.groups
        .where((group) => (group['name'] ?? '')
            .toLowerCase()
            .contains(_searchQuery.toLowerCase()))
        .toList();
    final itemCount = filteredGroups.length;

    return Stack(
      children: [
        itemCount == 0 && _searchQuery.isEmpty && !groupProvider.isLoading
            ? _buildEmptyState(
                icon: Icons.groups_2,
                title: 'No groups yet',
                message:
                    'Create a group for trips, flatmates or projects, or join one your friends made.',
                actionLabel: 'Create group',
                onAction: () => _showCreateGroupDialog(groupProvider),
              )
            : itemCount == 0 && _searchQuery.isNotEmpty
                ? _buildEmptyState(
                    icon: Icons.search_off,
                    title: 'No matches',
                    message: 'No groups found matching “$_searchQuery”.',
                  )
                : RefreshIndicator(
                    onRefresh: () async {
                      await groupProvider.fetchGroups(force: true);
                      await _prefetchGroupEvents(groupProvider.groups,
                          force: true);
                    },
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(0, 10, 0, 150),
                    itemCount: itemCount,
                    itemBuilder: (context, index) {
                      final group = filteredGroups[index];
                      final int? groupId = group['id'] as int?;
                      final groupName = group['name']?.toString() ?? 'Unnamed Group';
                      final allGroupEvents = groupId != null
                          ? eventProvider.eventsForGroup(groupId)
                          : const <GroupEvent>[];
                      final avatarColors = AppPalette.avatarColors(
                        context,
                        (groupId ?? groupName).toString(),
                      );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Card(
                            margin: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 4),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: ListTile(
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                              leading: CircleAvatar(
                                backgroundColor: avatarColors.background,
                                child: Icon(
                                  Icons.group,
                                  color: avatarColors.foreground,
                                ),
                              ),
                              title: Text(groupName),
                              subtitle:
                                  Text('Members: ${group['member_count'] ?? 0}'),
                              onTap: () async {
                                if (groupId == null) return;
                                unawaited(QuickAccessService.instance
                                    .recordGroupAccess(groupId));
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => GroupDetailsScreen(
                                      groupId: groupId,
                                    ),
                                  ),
                                );
                                if (mounted) {
                                  unawaited(eventProvider
                                      .fetchEventsForGroup(groupId, force: true)
                                      .catchError(
                                          (_) => const <GroupEvent>[]));
                                }
                              },
                              onLongPress: () {
                                HapticFeedback.lightImpact();
                                _showGroupOptionsSheet(groupProvider, group);
                              },
                            ),
                          ),
                          if (groupId != null)
                            GroupEventTreeSection(
                              events: allGroupEvents,
                              onTapEvent: (ev) async {
                                unawaited(QuickAccessService.instance
                                    .recordGroupAccess(groupId));
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => EventDetailsScreen(
                                      eventId: ev.id,
                                      groupId: ev.groupId,
                                      groupName: groupName,
                                    ),
                                  ),
                                );
                                if (mounted) {
                                  unawaited(eventProvider
                                      .fetchEventsForGroup(groupId, force: true)
                                      .catchError(
                                          (_) => const <GroupEvent>[]));
                                }
                              },
                            ),
                        ],
                      );
                    },
                  ),
                ),
        Positioned(
          right: 16,
          bottom: _fabBottomOffset(context),
          child: FloatingActionButton(
            heroTag: 'groupActionsFab',
            tooltip: 'Create or Join Group',
            backgroundColor: primaryColor,
            foregroundColor: onPrimaryColor,
            onPressed: () => _showGroupActionSheet(groupProvider),
            child: const Icon(Icons.group),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String message,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color:
                    theme.colorScheme.primaryContainer.withValues(alpha: 0.6),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 40,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 20),
            Text(title,
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 24),
              FilledButton.tonalIcon(
                onPressed: onAction,
                icon: const Icon(Icons.add, size: 18),
                label: Text(actionLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _showGroupActionSheet(GroupProvider groupProvider) {
    showModalBottomSheet(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('Create Group'),
              subtitle: const Text('Start a new group with friends'),
              onTap: () {
                Navigator.pop(sheetCtx);
                _showCreateGroupDialog(groupProvider);
              },
            ),
            ListTile(
              leading: const Icon(Icons.group_add_outlined),
              title: const Text('Join with Invite Code'),
              subtitle: const Text('Enter a code shared by a friend'),
              onTap: () {
                Navigator.pop(sheetCtx);
                _showJoinGroupDialog(groupProvider);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }



  void _showGroupOptionsSheet(
      GroupProvider groupProvider, Map<String, dynamic> group) {
    final int groupId = group['id'] as int;
    final String currentName = group['name']?.toString() ?? 'Unnamed Group';
    final bool isAdmin = group['is_admin'] == true;

    showModalBottomSheet(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                currentName,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            if (isAdmin) ...[
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit Group Name'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _showEditGroupNameDialog(groupProvider, groupId, currentName);
                },
              ),
              ListTile(
                leading: Icon(Icons.delete_outline,
                    color: AppSemanticColors.negative(context)),
                title: Text(
                  'Delete Group',
                  style: TextStyle(color: AppSemanticColors.negative(context)),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _showDeleteGroupDialog(groupProvider, groupId, currentName);
                },
              ),
            ] else
              ListTile(
                leading: Icon(Icons.exit_to_app,
                    color: AppSemanticColors.negative(context)),
                title: Text(
                  'Leave Group',
                  style: TextStyle(color: AppSemanticColors.negative(context)),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _showLeaveGroupDialog(groupProvider, groupId, currentName);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _showLeaveGroupDialog(
      GroupProvider groupProvider, int groupId, String groupName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave Group'),
        content: Text('Are you sure you want to leave "$groupName"?'),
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
    if (confirmed == true && mounted) {
      try {
        await groupProvider.leaveGroup(groupId);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Left group')),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error leaving group: ${friendlyError(e)}')),
        );
      }
    }
  }

  Future<void> _showEditGroupNameDialog(
      GroupProvider groupProvider, int groupId, String currentName) async {
    final controller = TextEditingController(text: currentName);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Edit Group Name'),
        content: TextField(
          controller: controller,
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

    final newName = controller.text.trim();
    controller.dispose();

    if (confirmed == true && newName.isNotEmpty && mounted) {
      try {
        await groupProvider.updateGroupName(groupId, newName);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Group name updated')),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error updating group: ${friendlyError(e)}')),
        );
      }
    }
  }

  Future<void> _showDeleteGroupDialog(
      GroupProvider groupProvider, int groupId, String groupName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Group'),
        content: Text(
            'Are you sure you want to delete "$groupName"? This action cannot be undone.'),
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

    if (confirmed == true && mounted) {
      try {
        await groupProvider.deleteGroup(groupId);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Group deleted')),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error deleting group: ${friendlyError(e)}')),
        );
      }
    }
  }

  void _showAddFriendDialog(FriendProvider friendProvider) {
    AddFriendDialog.show(context, defaultNameOnly: false);
  }

  void _showJoinGroupDialog(GroupProvider groupProvider) {
    _joinGroupController.clear();
    bool isSubmitting = false;
    String? errorMessage;

    showDialog(
      context: context,
      barrierDismissible: !isSubmitting,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dCtx, setDialogState) {
          return AlertDialog(
            title: const Text('Join Group'),
            content: TextField(
              controller: _joinGroupController,
              decoration: InputDecoration(
                labelText: 'Invite Code',
                errorText: errorMessage,
              ),
              autofocus: true,
              enabled: !isSubmitting,
              onChanged: (_) {
                if (errorMessage != null) {
                  setDialogState(() => errorMessage = null);
                }
              },
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(dialogCtx),
                child: const Text('CANCEL'),
              ),
              ElevatedButton(
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final code = _joinGroupController.text.trim();
                        if (code.isEmpty) {
                          setDialogState(() {
                            errorMessage = 'Please enter an invite code';
                          });
                          return;
                        }

                        setDialogState(() {
                          isSubmitting = true;
                          errorMessage = null;
                        });

                        try {
                          await groupProvider.joinGroup(code);
                          if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                  content: Text('Joined group successfully!')),
                            );
                          }
                        } catch (e) {
                          setDialogState(() {
                            isSubmitting = false;
                            errorMessage = e
                                .toString()
                                .replaceFirst(RegExp(r'^Exception:\s*'), '');
                          });
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('JOIN'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showCreateGroupDialog(GroupProvider groupProvider) {
    _createGroupController.clear();
    List<String> selectedFriends = [];
    bool isSubmitting = false;
    String? errorMessage;

    showDialog(
      context: context,
      barrierDismissible: !isSubmitting,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dCtx, setDialogState) {
          return AlertDialog(
            title: const Text('Create Group'),
            content: SizedBox(
              width: double.maxFinite,
              height: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: _createGroupController,
                    enabled: !isSubmitting,
                    onChanged: (_) {
                      if (errorMessage != null) {
                        setDialogState(() => errorMessage = null);
                      }
                    },
                    decoration: InputDecoration(
                      labelText: 'Group Name',
                      errorText: errorMessage,
                    ),
                    autofocus: true,
                  ),
                  const SizedBox(height: 16),
                  const Text('Add friends to group:',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Expanded(
                    child: FriendSelectionWidget(
                      onSelectionChanged: isSubmitting
                          ? (_) {}
                          : (selectedIds) {
                              selectedFriends = selectedIds;
                            },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(dialogCtx),
                child: const Text('CANCEL'),
              ),
              ElevatedButton(
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final name = _createGroupController.text.trim();
                        if (name.isEmpty) {
                          setDialogState(() {
                            errorMessage = 'Please enter a group name';
                          });
                          return;
                        }

                        setDialogState(() {
                          isSubmitting = true;
                          errorMessage = null;
                        });

                        final fp = Provider.of<FriendProvider>(context,
                            listen: false);
                        try {
                          final groupId =
                              await groupProvider.createGroup(name, null);

                          if (selectedFriends.isNotEmpty) {
                            final customIds = <String>{};
                            for (final sid in selectedFriends) {
                              final match = fp.friends
                                  .where((f) =>
                                      (f['linked_user_id'] ?? f['id'])
                                          .toString() ==
                                      sid)
                                  .firstOrNull;
                              if (match != null &&
                                  match['is_custom'] == true &&
                                  match['linked_user_id'] == null) {
                                customIds.add(sid);
                              }
                            }
                            await groupProvider.addMembersToGroup(
                              groupId,
                              selectedFriends,
                              customFriendIds: customIds,
                            );
                          }

                          if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  selectedFriends.isNotEmpty
                                      ? 'Group created with ${selectedFriends.length} members!'
                                      : 'Group created successfully!',
                                ),
                              ),
                            );
                          }
                        } catch (e) {
                          setDialogState(() {
                            isSubmitting = false;
                            errorMessage = e
                                .toString()
                                .replaceFirst(RegExp(r'^Exception:\s*'), '');
                          });
                        }
                      },
                child: isSubmitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('CREATE'),
              ),
            ],
          );
        },
      ),
    );
  }

// --- Placeholder Detail Screens ---
// Replace these with actual implementations using providers to fetch data by ID
}
