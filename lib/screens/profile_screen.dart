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

  // Extracted profile content widget (remains the same)
  Widget _buildProfileContent(Map<String, dynamic> userData) {
    // ... (ListView with calls to _buildProfilePhoto, _buildProfileInfo, _buildPaymentInfo) ...
    return ListView(
      // Use ListView for natural scrolling with RefreshIndicator
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16.0),
      children: [
        const SizedBox(height: 16), // Add some top padding
        _buildProfilePhoto(userData),
        const SizedBox(height: 24),
        _buildProfileInfo(userData),
        const SizedBox(height: 24),
        _buildPaymentInfo(context, userData),
        const SizedBox(height: 100), // Clear bottom navbar & FAB notch
      ],
    );
  }

  // --- ADD FULL IMPLEMENTATION HERE ---
  // Extracted error widget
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
              onPressed: _refreshProfile, // Use refresh function
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  // --- ADD FULL IMPLEMENTATION HERE ---
  // Profile Photo Widget
  Widget _buildProfilePhoto(Map<String, dynamic> userData) {
    final String? avatarUrl = userData['avatar_url'];
    // Basic placeholder logic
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
      radius: 60,
      backgroundColor: avatarColors.background,
      backgroundImage: avatarUrl != null && avatarUrl.isNotEmpty
          ? NetworkImage(avatarUrl)
          : null,
      child: avatarUrl == null || avatarUrl.isEmpty
          ? Text(initials,
              style: TextStyle(
                fontSize: 40,
                fontWeight: FontWeight.bold,
                color: avatarColors.foreground,
              ))
          : null,
    );
  }

  String fullNameSeed(Map<String, dynamic> userData) =>
      (userData['full_name'] ?? userData['username'] ?? 'me').toString();

  // Profile Info Card (remains the same)
  Widget _buildProfileInfo(Map<String, dynamic> userData) {
    // ... (Card with Name, Username, Mobile Number) ...
    final String fullName = userData['full_name'] ?? 'Not set';
    final String username = userData['username'] ?? 'Not set';
    final String phone = userData['phone'] ?? 'Not set';

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: 16.0, vertical: 20.0), // Adjust padding
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Profile Information',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600)), // Bolder title
            const SizedBox(height: 16), // Space before first item
            _buildInfoRow('Name', fullName),
            _buildInfoRow('Username', username),
            _buildInfoRow('Mobile Number', phone),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Icons.edit, size: 18),
                label: const Text('Edit Profile'),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (context) => const EditProfileScreen()),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Payment Info Card (remains the same)
  Widget _buildPaymentInfo(
      BuildContext context, Map<String, dynamic> userData) {
    // ... (Card with Default Currency, UPI ID) ...
    final String defaultCurrencyCode = userData['currency'] ?? 'INR';
    final String defaultCurrencySymbol =
        CurrencyProvider.availableCurrencies[defaultCurrencyCode] ?? '₹';
    final String upiId = userData['upi_id'] ?? 'Not set';

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: 16.0, vertical: 20.0), // Adjust padding
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Payment Information',
                style: Theme.of(context)
                    .textTheme
                    .titleLarge
                    ?.copyWith(fontWeight: FontWeight.w600)), // Bolder title
            const SizedBox(height: 16), // Space before first item
            _buildInfoRow('Default Currency',
                '$defaultCurrencyCode ($defaultCurrencySymbol)'),
            _buildInfoRow('UPI ID', upiId),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Icons.edit, size: 18),
                label: const Text('Edit Payment Info'),
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (context) => const EditPaymentInfoScreen()),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Info Row Helper (remains the same)
  Widget _buildInfoRow(String label, String value) {
    // ... (Row with Label and Value) ...
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              style: Theme.of(context).textTheme.bodyLarge,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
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
