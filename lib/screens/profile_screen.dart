import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shaire/theme/theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../providers/currency_provider.dart';
import '../providers/expense_provider.dart';
import '../providers/friend_provider.dart';
import '../providers/group_provider.dart';
import '../providers/user_provider.dart';
import '../services/app_update_service.dart';
import '../services/data_cache.dart';
import '../services/custom_friend_balance_service.dart';
import '../services/data_export_service.dart';
import '../services/logger_service.dart';
import '../services/session_service.dart';
import '../widgets/feedback_sheet.dart';
import '../widgets/update_dialog.dart';
import 'edit_profile_screen.dart';
import 'edit_payment_info_screen.dart';
import 'logs_screen.dart';
import 'widget_settings_screen.dart';
import '../services/friendly_error.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late Future<Map<String, dynamic>> _userProfileFuture;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  void _loadProfile() {
    // Use the provider method which handles caching
    _userProfileFuture =
        Provider.of<UserProvider>(context, listen: false).getUserProfile();
  }

  Future<void> _refreshProfile() async {
    // Use the provider method for refreshing; await so the refresh spinner
    // stays until the data actually lands.
    final future =
        Provider.of<UserProvider>(context, listen: false).refreshUserProfile();
    setState(() => _userProfileFuture = future);
    try {
      await future;
    } catch (_) {
      // Surfaced by the error widget in the FutureBuilder below.
    }
  }

  @override
  Widget build(BuildContext context) {
    // ... (build method using Consumer and FutureBuilder remains the same) ...
    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _refreshProfile,
        child: Consumer<UserProvider>(
          builder: (context, userProvider, child) {
            final profileData = userProvider.userData;

            if (userProvider.isLoading && profileData == null) {
              return const Center(child: CircularProgressIndicator());
            } else if (!userProvider.isLoading && profileData == null) {
              return _buildErrorWidget("Failed to load profile.");
            } else if (profileData != null) {
              return _buildProfileContent(profileData);
            } else {
              return FutureBuilder<Map<String, dynamic>>(
                future: _userProfileFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  } else if (snapshot.hasError) {
                    return _buildErrorWidget(snapshot.error.toString());
                  } else if (snapshot.hasData) {
                    return _buildProfileContent(snapshot.data!);
                  } else {
                    return const Center(child: Text('No profile data found.'));
                  }
                },
              );
            }
          },
        ),
      ),
    );
  }

  Widget _buildProfileContent(Map<String, dynamic> userData) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final String fullName =
        (userData['full_name']?.toString().trim().isNotEmpty == true)
            ? userData['full_name'].toString().trim()
            : 'Shaire User';
    final String username =
        (userData['username']?.toString().trim().isNotEmpty == true)
            ? userData['username'].toString().trim()
            : '';
    final String phone =
        (userData['phone']?.toString().trim().isNotEmpty == true)
            ? userData['phone'].toString().trim()
            : 'Not set';
    final String defaultCurrencyCode = userData['currency'] ?? 'INR';
    final String defaultCurrencySymbol =
        CurrencyProvider.availableCurrencies[defaultCurrencyCode] ?? '₹';
    final String upiId =
        (userData['upi_id']?.toString().trim().isNotEmpty == true)
            ? userData['upi_id'].toString().trim()
            : 'Not set';

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
      children: [
        // Centered modern profile hero
        Column(
          children: [
            _buildProfilePhoto(userData),
            const SizedBox(height: 14),
            Text(
              fullName,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            if (username.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                '@$username',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const EditProfileScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  label: const Text('Edit Profile'),
                ),
                if (username.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(
                          text: 'io.supabase.shaire://add-friend/$username',
                        ),
                      );
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Invite link copied!')),
                      );
                    },
                    icon: const Icon(Icons.share_outlined, size: 17),
                    label: const Text('Share Invite'),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 24),

        // ACCOUNT section
        _buildSectionLabel(
          context,
          'ACCOUNT',
          onEdit: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const EditProfileScreen()),
          ),
        ),
        _buildGroupedCard(
          context,
          children: [
            _buildGroupedTile(
              context,
              icon: Icons.badge_outlined,
              label: 'Name',
              value: fullName,
            ),
            _buildGroupedTile(
              context,
              icon: Icons.alternate_email,
              label: 'Username',
              value: username.isNotEmpty ? '@$username' : 'Not set',
            ),
            _buildGroupedTile(
              context,
              icon: Icons.phone_outlined,
              label: 'Mobile',
              value: phone,
            ),
          ],
        ),
        const SizedBox(height: 20),

        // PAYMENTS section
        _buildSectionLabel(
          context,
          'PAYMENTS',
          onEdit: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const EditPaymentInfoScreen()),
          ),
        ),
        _buildGroupedCard(
          context,
          children: [
            _buildGroupedTile(
              context,
              icon: Icons.currency_exchange,
              label: 'Default Currency',
              value: '$defaultCurrencyCode ($defaultCurrencySymbol)',
            ),
            _buildGroupedTile(
              context,
              icon: Icons.qr_code_2_outlined,
              label: 'UPI ID',
              value: upiId,
            ),
          ],
        ),
        const SizedBox(height: 20),

        // PREFERENCES section
        _buildSectionLabel(context, 'PREFERENCES'),
        _buildGroupedCard(
          context,
          children: [
            _buildGroupedTile(
              context,
              icon: Icons.widgets_outlined,
              label: 'Home Widgets',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const WidgetSettingsScreen()),
              ),
            ),
            _buildGroupedTile(
              context,
              icon: Icons.feedback_outlined,
              label: 'Send Feedback',
              onTap: () => FeedbackSheet.show(context),
            ),
            _buildGroupedTile(
              context,
              icon: Icons.tune_outlined,
              label: 'Settings & Data',
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsScreen()),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSectionLabel(
    BuildContext context,
    String title, {
    VoidCallback? onEdit,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.7,
            ),
          ),
          if (onEdit != null)
            TextButton.icon(
              onPressed: onEdit,
              style: TextButton.styleFrom(
                foregroundColor: colorScheme.primary,
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              icon: const Icon(Icons.edit_outlined, size: 14),
              label: const Text('Edit'),
            ),
        ],
      ),
    );
  }

  Widget _buildGroupedCard(
    BuildContext context, {
    required List<Widget> children,
  }) {
    final dividerColor = Theme.of(context).dividerColor.withValues(alpha: 0.35);
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (int i = 0; i < children.length; i++) ...[
            children[i],
            if (i < children.length - 1)
              Divider(height: 1, indent: 56, color: dividerColor),
          ],
        ],
      ),
    );
  }

  Widget _buildGroupedTile(
    BuildContext context, {
    required IconData icon,
    required String label,
    String? value,
    VoidCallback? onTap,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return ListTile(
      onTap: onTap,
      leading: Icon(icon, size: 22, color: colorScheme.primary),
      title: Text(label, style: theme.textTheme.bodyLarge),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (onTap != null) ...[
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right,
              size: 20,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorWidget(String errorMsg) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline,
                size: 60, color: AppSemanticColors.negative(context)),
            const SizedBox(height: 16),
            Text(
              'Error loading profile: $errorMsg',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _refreshProfile,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProfilePhoto(Map<String, dynamic> userData) {
    final String? avatarUrl = userData['avatar_url'];
    final String initials =
        (userData['full_name'] ?? userData['username'] ?? '?')
            .split(' ')
            .map((e) => e.isNotEmpty ? e[0] : '')
            .take(2)
            .join()
            .toUpperCase();

    final seed = (userData['id'] ?? fullNameSeed(userData)).toString();
    final avatarColors = AppPalette.avatarColors(context, seed);

    return CircleAvatar(
      radius: 40,
      backgroundColor: avatarColors.background,
      backgroundImage: avatarUrl != null && avatarUrl.isNotEmpty
          ? NetworkImage(avatarUrl)
          : null,
      child: avatarUrl == null || avatarUrl.isEmpty
          ? Text(initials,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
                color: avatarColors.foreground,
              ))
          : null,
    );
  }

  String fullNameSeed(Map<String, dynamic> userData) =>
      (userData['full_name'] ?? userData['username'] ?? 'me').toString();
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isExporting = false;
  bool _isResetting = false;
  bool _isCheckingUpdate = false;

  Future<void> _checkForUpdates() async {
    if (_isCheckingUpdate) return;
    setState(() => _isCheckingUpdate = true);
    try {
      final info = await AppUpdateService.checkForUpdate(
        respectCooldownAndSkip: false,
      );
      if (!mounted) return;
      if (info != null) {
        await showAppUpdateDialog(context, info);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('You are on the latest version.')),
        );
      }
    } finally {
      if (mounted) setState(() => _isCheckingUpdate = false);
    }
  }

  Future<void> _signOut(BuildContext context) async {
    try {
      // SessionService clears every account-scoped cache and provider.
      await SessionService.instance.signOut();
      if (context.mounted) {
        Navigator.pushNamedAndRemoveUntil(context, '/', (route) => false);
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error signing out: ${friendlyError(e)}')),
        );
      }
    }
  }

  Future<void> _exportCsv() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    try {
      final result = await DataExportService.exportExpensesToCsv(
        expenseProvider: Provider.of<ExpenseProvider>(context, listen: false),
        groupProvider: Provider.of<GroupProvider>(context, listen: false),
      );
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Export Complete'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Exported ${result.rowCount} records to CSV.'),
              const SizedBox(height: 10),
              Text(
                result.filePath,
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                      fontFamily: 'monospace',
                      color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: result.csvContent));
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('CSV copied to clipboard')),
                  );
                }
              },
              child: const Text('COPY CSV'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('DONE'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: ${friendlyError(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _confirmAndResetAccount() async {
    final confirmController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final matches = confirmController.text.trim().toUpperCase() == 'RESET';
          return AlertDialog(
            title: const Text('Reset Account Data'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'This permanently deletes your private expenses, name-only friends, and notifications. Expenses and settlements you share with other people are kept, because they are part of their balances. You stay in groups and friendships that still have shared expenses. Your login account remains active.',
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: confirmController,
                  decoration: const InputDecoration(
                    labelText: 'Type RESET to confirm',
                    isDense: true,
                  ),
                  onChanged: (_) => setDialogState(() {}),
                ),
              ],
            ),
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
                onPressed: matches ? () => Navigator.pop(ctx, true) : null,
                child: const Text('RESET ACCOUNT'),
              ),
            ],
          );
        },
      ),
    );
    confirmController.dispose();

    if (confirmed != true || !mounted) return;
    setState(() => _isResetting = true);

    int keptShared = 0;
    try {
      final client = Supabase.instance.client;
      final uid = client.auth.currentUser?.id;
      if (uid == null) throw Exception('Not signed in');

      // Server-side only: the function deletes nothing that other people's
      // balances depend on. There is deliberately no client fallback (the
      // old one deleted shared expenses and other people's settlements).
      final dynamic raw;
      try {
        raw = await client.rpc('reset_user_account_data');
      } on PostgrestException catch (e) {
        if (e.code == 'PGRST202' ||
            e.message.contains('reset_user_account_data')) {
          throw Exception(
              'Account reset needs the latest database update. Nothing was deleted.');
        }
        rethrow;
      }
      final summary =
          raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
      keptShared = (summary['kept_shared_expenses'] as num?)?.toInt() ?? 0;

      // Local copies: this account's caches, plus the on-device history of
      // the name-only friends the server just removed.
      await SessionService.clearUserScopedStorage();
      final deletedCustomIds = (summary['deleted_custom_friend_ids'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[];
      for (final cid in deletedCustomIds) {
        await CustomFriendBalanceService.clearFriendData(cid);
      }

      DataCache.instance.reset();

      if (mounted) {
        await Future.wait([
          Provider.of<ExpenseProvider>(context, listen: false)
              .fetchExpenses(force: true),
          Provider.of<ExpenseProvider>(context, listen: false)
              .fetchUserOverallBalances(force: true),
          Provider.of<FriendProvider>(context, listen: false)
              .fetchFriendsAndRequests(force: true),
          Provider.of<GroupProvider>(context, listen: false)
              .fetchGroups(force: true),
        ]);
      }

      if (!mounted) return;
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(keptShared > 0
              ? 'Account reset. $keptShared shared expense${keptShared == 1 ? ' was' : 's were'} kept because other people are part of them.'
              : 'Account data has been reset'),
        ),
      );
      Navigator.pushNamedAndRemoveUntil(context, '/home', (route) => false);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Reset failed: ${friendlyError(e)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _isResetting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Column(
              children: [
                ListTile(
            leading: const Icon(Icons.brightness_6),
            title: const Text('Dark Theme'),
            trailing: Consumer<ThemeNotifier>(
              builder: (context, themeNotifier, child) {
                return Switch(
                  value: themeNotifier.themeMode == ThemeMode.dark,
                  onChanged: (isDark) {
                    themeNotifier.toggleTheme();
                  },
                );
              },
            ),
          ),
          Consumer<CurrencyProvider>(
            builder: (context, currencyProvider, child) {
              final String currencyCode = CurrencyProvider
                  .availableCurrencies.entries
                  .firstWhere(
                      (entry) => entry.value == currencyProvider.currencySymbol,
                      orElse: () => const MapEntry('INR', '₹'))
                  .key;

              return ListTile(
                leading: const Icon(Icons.currency_exchange),
                title: const Text('Currency'),
                subtitle: Text(
                    'Current: $currencyCode (${currencyProvider.currencySymbol})'),
                trailing: PopupMenuButton<String>(
                  onSelected: (String currency) {
                    currencyProvider.setCurrency(currency);
                    // Persist it, otherwise the next profile refresh
                    // switches back to the saved currency.
                    Provider.of<UserProvider>(context, listen: false)
                        .updateUserProfile({'currency': currency}).catchError(
                            (e) => LoggerService.warning(
                                'Could not save currency: $e'));
                  },
                  itemBuilder: (BuildContext context) {
                    return CurrencyProvider.availableCurrencies.entries
                        .map((entry) => PopupMenuItem<String>(
                              value: entry.key,
                              child: Text("${entry.key} (${entry.value})"),
                            ))
                        .toList();
                  },
                ),
              );
            },
          ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.widgets_outlined),
                  title: const Text('Home Screen Widgets'),
                  subtitle: const Text(
                      'Select friends for Quick Expense home widgets'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const WidgetSettingsScreen(),
                      ),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.system_update_outlined),
                  title: const Text('Check for Updates'),
                  subtitle: const Text('Download latest release from GitHub'),
                  trailing: _isCheckingUpdate
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.chevron_right),
                  onTap: _isCheckingUpdate ? null : _checkForUpdates,
                ),
                ListTile(
                  leading: const Icon(Icons.history),
                  title: const Text('Activity & App Logs'),
                  subtitle: const Text('View edit history and app diagnostics'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const LogsScreen()),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.feedback_outlined),
                  title: const Text('Send Feedback'),
                  subtitle: const Text('Report an issue or suggest a feature'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => FeedbackSheet.show(context),
                ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('Export Data (CSV)'),
            subtitle: const Text('Save your expenses and settlements'),
            trailing: _isExporting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.chevron_right),
            onTap: _isExporting ? null : _exportCsv,
          ),
          ListTile(
            leading: const Icon(Icons.restart_alt),
            title: const Text('Reset Account'),
            subtitle: const Text('Clear all expenses, friends, and groups'),
            iconColor: theme.colorScheme.error,
            textColor: theme.colorScheme.error,
            trailing: _isResetting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
            onTap: _isResetting ? null : _confirmAndResetAccount,
          ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Card(
            child: ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('Sign Out'),
            iconColor: theme.colorScheme.error,
            textColor: theme.colorScheme.error,
            onTap: () {
              final rootContext = context;
              showDialog(
                context: context,
                builder: (BuildContext dialogContext) {
                  return AlertDialog(
                    title: const Text('Sign Out'),
                    content: const Text('Are you sure you want to sign out?'),
                    actions: <Widget>[
                      TextButton(
                        child: const Text('Cancel'),
                        onPressed: () => Navigator.of(dialogContext).pop(),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor:
                              Theme.of(dialogContext).colorScheme.error,
                        ),
                        child: const Text('Sign Out'),
                        onPressed: () {
                          Navigator.of(dialogContext).pop();
                          _signOut(rootContext);
                        },
                      ),
                    ],
                  );
                },
              );
            },
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
