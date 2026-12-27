import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'screens/home_screen.dart';
import 'screens/groups_screen.dart';
import 'screens/add_expense_screen.dart';
import 'screens/event_details_screen.dart';
import 'screens/group_details_screen.dart';
import 'screens/expenses_screen.dart';
import 'screens/profile_screen.dart';
import 'screens/landing_screen.dart';
import 'screens/widget_settings_screen.dart';
import 'theme/theme.dart';
import 'providers/currency_provider.dart';
import 'providers/event_provider.dart';
import 'providers/expense_provider.dart';
import 'providers/group_provider.dart';
import 'providers/user_spending_analytics_provider.dart';
import 'providers/user_provider.dart';
import 'providers/prediction_provider.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'screens/auth_screen.dart';
import 'screens/complete_profile_screen.dart';
import 'providers/friend_provider.dart';
import 'database/notifications.dart';
import 'services/offline_queue_service.dart';
import 'services/realtime_service.dart';
import 'services/session_service.dart';
import 'widgets/notifications_sheet.dart';
import 'services/crash_report_service.dart';
import 'services/deep_link_service.dart';
import 'services/env_config.dart';
import 'services/local_notification_service.dart';
import 'services/logger_service.dart';
import 'services/quick_access_service.dart';
import 'services/widget_sync_service.dart';
import 'widgets/friend_quick_action_modal.dart';

/// Breakpoint (logical px) at which the shell switches from the phone bottom
/// bar to a tablet/desktop navigation rail.
const double kWideLayoutBreakpoint = 720;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Install crash & restart diagnostics early so startup or camera process
  // death logs are persisted before the app renders its first frame.
  await CrashReportService.instance.init();

  await EnvConfig.load();
  final supabaseUrl = EnvConfig.supabaseUrl;
  final supabaseAnonKey = EnvConfig.supabaseAnonKey;

  if (supabaseAnonKey.isEmpty) {
    runApp(
      const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Configuration error: SUPABASE_ANON_KEY is missing. Ensure .env is in the project root and listed under flutter.assets in pubspec.yaml.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }

  await Supabase.initialize(
    url: supabaseUrl,
    anonKey: supabaseAnonKey,
  );

  // Account changes (sign-out, expiry, switching users) wipe the previous
  // account's local data in one place.
  SessionService.instance.start();
  // Table-change broadcasts keep provider caches honest across devices.
  RealtimeService.instance.start();
  OfflineQueueService.instance.init();
  LocalNotificationService.instance.init();
  await WidgetSyncService.instance.init();
  await DeepLinkService.instance.init();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (context) => ThemeNotifier()),
        ChangeNotifierProvider(create: (context) => UserProvider()),
        // The currency follows the saved profile, so it survives restarts.
        ChangeNotifierProxyProvider<UserProvider, CurrencyProvider>(
          create: (context) => CurrencyProvider(),
          update: (context, user, currency) => (currency ?? CurrencyProvider())
            ..syncFromProfile(user.userData?['currency']?.toString()),
        ),
        ChangeNotifierProvider(create: (context) => GroupProvider()),
        ChangeNotifierProvider(create: (context) => EventProvider()),
        ChangeNotifierProvider(create: (context) => ExpenseProvider()),
        ChangeNotifierProvider(create: (context) => AnalyticsProvider()),
        ChangeNotifierProvider(create: (context) => PredictionProvider()),
        ChangeNotifierProvider(create: (context) => FriendProvider()),
      ],
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<ThemeNotifier>(
      builder: (context, themeNotifier, child) {
        return MaterialApp(
          title: 'Shaire',
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: themeNotifier.themeMode,
          debugShowCheckedModeBanner: false,
          navigatorObservers: [routeObserver],
          initialRoute: '/',
          routes: {
            '/': (context) => const SplashScreen(), // Root route for redirects
            '/landing': (context) => const LandingScreen(),
            '/home': (context) => const MainScreen(),
          },
          onGenerateRoute: (settings) {
            if (settings.name == '/auth') {
              final bool isSignUp = settings.arguments as bool? ?? false;
              return MaterialPageRoute(
                builder: (context) => AuthScreen(isSignUp: isSignUp),
              );
            }
            return null;
          },
        );
      },
    );
  }
}

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const _minVisibleDuration = Duration(milliseconds: 350);

  late final AnimationController _introController;

  @override
  void initState() {
    super.initState();
    _introController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    )..forward();
    _checkAuthAndNavigate();
  }

  @override
  void dispose() {
    _introController.dispose();
    super.dispose();
  }

  Future<void> _checkAuthAndNavigate() async {
    final start = DateTime.now();

    // Kick off the auth work immediately — no artificial delay before it.
    final session = Supabase.instance.client.auth.currentSession;
    final user = Supabase.instance.client.auth.currentUser;

    String? targetRoute;
    Object? targetArguments;
    var targetIsNamed = true;

    if (session == null) {
      targetRoute = '/landing';
    } else if (user?.emailConfirmedAt == null) {
      targetRoute = '/auth';
      targetArguments = false;
    } else {
      try {
        final userProvider = Provider.of<UserProvider>(context, listen: false);
        final profile = await userProvider.getUserProfile();
        final bool isProfileComplete = profile['profile_complete'] ?? false;
        if (isProfileComplete) {
          targetRoute = '/home';
        } else {
          targetIsNamed = false;
        }
      } catch (e) {
        LoggerService.error("Error fetching profile in SplashScreen: $e");
        targetRoute = '/auth';
        targetArguments = false;
      }
    }

    // Keep the brand frame visible for a beat to avoid a flash, but never
    // block on a fixed timer like the old 1500 ms delay did.
    final elapsed = DateTime.now().difference(start);
    if (elapsed < _minVisibleDuration) {
      await Future.delayed(_minVisibleDuration - elapsed);
    }

    if (!mounted) return;

    if (targetIsNamed) {
      Navigator.of(context).pushNamedAndRemoveUntil(
          targetRoute!, (route) => false,
          arguments: targetArguments);
    } else {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (context) => const CompleteProfileScreen()),
        (route) => false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final primaryColor = Theme.of(context).colorScheme.primary;

    return Scaffold(
      body: DecoratedBox(
        // Flat brand surface — no gradient.
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
        ),
        child: SafeArea(
          child: Center(
            child: FadeTransition(
              opacity: CurvedAnimation(
                parent: _introController,
                curve: Curves.easeOut,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Spacer(),
                  // Logo in center
                  SvgPicture.asset(
                    'assets/images/logo.svg',
                    height: 160,
                    width: 160,
                  ),
                  const SizedBox(height: 24),
                  // "Shaire" text logo
                  SvgPicture.asset(
                    'assets/images/logo_text.svg',
                    height: 50,
                    colorFilter: ColorFilter.mode(
                      primaryColor,
                      BlendMode.srcIn,
                    ),
                  ),
                  const Spacer(),
                  // Loader at the bottom
                  Padding(
                    padding: const EdgeInsets.only(bottom: 64.0),
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        color: primaryColor,
                        strokeWidth: 3,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

/// One tab entry of the phone bottom bar. Replaces the old raw-IconButton row
/// which had tiny (40 px) tap targets, no indicator and a hidden third
/// button with a null icon.
class _BottomNavDestination extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _BottomNavDestination({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final foreground = selected
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurfaceVariant;

    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: InkWell(
          onTap: onTap,
          splashFactory: NoSplash.splashFactory,
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOut,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  decoration: BoxDecoration(
                    color: selected
                        ? colorScheme.primaryContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Icon(icon, size: 24, color: foreground),
                ),
                const SizedBox(height: 2),
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 200),
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: foreground,
                  ),
                  child:
                      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MainScreenState extends State<MainScreen> {
  int _selectedIndex = 0;
  int _unreadNotifications = 0;
  StreamSubscription<String>? _notifSub;

  @override
  void initState() {
    super.initState();
    _refreshUnreadCount();
    _notifSub = RealtimeService.instance.changes.listen((table) {
      if (table == 'notifications' && mounted) {
        _refreshUnreadCount();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      DeepLinkService.instance.registerHandler(_handleWidgetAction);
      unawaited(_flushCrashReportsAndRecoverCamera());
    });
  }

  Future<void> _flushCrashReportsAndRecoverCamera() async {
    try {
      // 1. On Android, check if the OS killed Shaire while the external camera
      //    app was open (common on OxygenOS/OnePlus) and handed back the photo.
      if (!kIsWeb && Platform.isAndroid) {
        final picker = ImagePicker();
        final lost = await picker.retrieveLostData();
        if (!lost.isEmpty && lost.file != null) {
          final path = lost.file!.path;
          int? sizeBytes;
          try {
            sizeBytes = await File(path).length();
          } catch (_) {}
          await CrashReportService.instance.recordRecoveredCameraPhoto(
            path: path,
            fileSizeBytes: sizeBytes,
          );
          if (mounted) {
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
              const SnackBar(
                content: Text(
                  'Recovered your receipt photo after Android restarted the app.',
                ),
              ),
            );
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => AddExpenseScreen(
                  resumeDraft: true,
                  recoveredReceiptPath: path,
                ),
              ),
            );
          }
        }
      }
    } catch (e) {
      LoggerService.warning('Lost camera data recovery check failed: $e');
    }

    try {
      final sent = await CrashReportService.instance.flushPendingReports();
      if (sent > 0 && mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text(
              'Sent diagnostic logs from the last crash to help improve Shaire.',
            ),
          ),
        );
      }
    } catch (e) {
      LoggerService.warning('Crash report flush failed: $e');
    }
  }

  @override
  void dispose() {
    DeepLinkService.instance.clearHandler();
    _notifSub?.cancel();
    super.dispose();
  }

  Future<void> _handleWidgetAction(
    WidgetLaunchAction action, {
    bool isConfigureLaunch = false,
  }) async {
    if (!mounted) return;
    // If another route/modal was open when tapping a home-screen widget,
    // return cleanly to the root shell so the target modal/screen is visible.
    Navigator.of(context).popUntil((route) => route.isFirst);
    switch (action.type) {
      case WidgetActionType.addExpense:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => AddExpenseScreen(
              initialScanReceipt: action.scanReceipt,
              initialPersonalMode: action.personal,
              groupId: action.groupId,
              groupName: action.groupName,
              eventId: action.eventId,
              eventName: action.eventName,
              eventCurrency: action.eventCurrency,
            ),
          ),
        );
        break;
      case WidgetActionType.personalExpense:
        await FriendQuickActionModal.showPersonal(
          context,
          initialDescription: action.tag,
          onExpenseAdded: () {
            if (!mounted) return;
            Provider.of<ExpenseProvider>(context, listen: false)
                .fetchExpenses(force: true);
          },
        );
        break;
      case WidgetActionType.quickExpense:
        final friendProvider =
            Provider.of<FriendProvider>(context, listen: false);
        if (friendProvider.friends.isEmpty) {
          try {
            await friendProvider.fetchFriendsAndRequests();
          } catch (_) {}
        }
        if (!mounted) return;
        final fid = action.friendId!;
        final match = friendProvider.friends.where((f) {
          final id = f['id']?.toString();
          final linked = f['linked_user_id']?.toString();
          return id == fid || (linked != null && linked == fid);
        }).firstOrNull;

        final friendMap = match ??
            <String, dynamic>{
              'id': fid,
              'full_name': action.friendName ?? 'Friend',
              'is_custom': action.isCustom,
              if (!action.isCustom) 'username': action.friendName ?? 'friend',
              if (action.linkedUserId != null &&
                  action.linkedUserId!.isNotEmpty)
                'linked_user_id': action.linkedUserId,
            };

        await FriendQuickActionModal.show(
          context,
          friend: friendMap,
          initialDescription: action.tag,
          onExpenseAdded: () {
            if (!mounted) return;
            friendProvider.fetchFriendsAndRequests(force: true);
            final exp = Provider.of<ExpenseProvider>(context, listen: false);
            exp.fetchUserOverallBalances(force: true);
            exp.fetchExpenses(force: true);
          },
        );
        break;
      case WidgetActionType.configureWidgets:
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => WidgetSettingsScreen(
              isWidgetConfigureLaunch: isConfigureLaunch,
            ),
          ),
        );
        break;
      case WidgetActionType.groupEvent:
        if (action.groupId != null && action.eventId != null) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => EventDetailsScreen(
                eventId: action.eventId!,
                groupId: action.groupId!,
              ),
            ),
          );
        }
        break;
      case WidgetActionType.groupDetails:
        if (action.groupId != null) {
          unawaited(
              QuickAccessService.instance.recordGroupAccess(action.groupId!));
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => GroupDetailsScreen(
                groupId: action.groupId!,
              ),
            ),
          );
        }
        break;
    }
  }

  Future<void> _refreshUnreadCount() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    final count = await NotificationService().unreadCountForUser(user.id);
    if (mounted) setState(() => _unreadNotifications = count);
  }

  // Screen order matches the four tab destinations; index 2 in the old
  // (5-slot) scheme was just a placeholder for the FAB and is gone now.
  static const List<Widget> _screens = [
    HomeScreen(),
    GroupsScreen(),
    ExpensesScreen(),
    ProfileScreen(),
  ];

  static const List<_TabSpec> _tabs = [
    _TabSpec('Shaire', Icons.home_outlined, Icons.home),
    _TabSpec('Groups', Icons.group_outlined, Icons.group),
    _TabSpec('Expenses', Icons.receipt_long_outlined, Icons.receipt_long),
    _TabSpec('Profile', Icons.person_outline, Icons.person),
  ];

  static const Map<int, String> _screenTitles = {
    0: 'Shaire',
    2: 'Expenses',
    3: 'Profile',
  };

  /// Maps bottom-bar indices to IndexedStack children (the FAB no longer
  /// occupies a slot, but keeps the docked middle position visually).
  int get _stackIndex => _selectedIndex;

  void _openAddExpense() {
    // Returning to the shell refreshes Home and Expenses through their
    // own RouteAware didPopNext hooks — no duplicate fetch needed here.
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    List<Map<String, dynamic>>? preselectedFriends;
    bool initialPersonalMode = false;
    if (_selectedIndex == 1 && friendProvider.selectingFriendsForExpense) {
      if (friendProvider.selectedFriendsForExpense.isNotEmpty) {
        preselectedFriends = List<Map<String, dynamic>>.from(
            friendProvider.selectedFriendsForExpense);
        for (final f in preselectedFriends) {
          final tid = (f['linked_user_id'] ?? f['id'] ?? '').toString();
          if (tid.isNotEmpty) {
            unawaited(QuickAccessService.instance.recordFriendAccess(tid));
          }
        }
        friendProvider.clearSelectedFriendsForExpense();
      } else if (friendProvider.isSelfSelectedForExpense) {
        initialPersonalMode = true;
        friendProvider.clearSelectedFriendsForExpense();
      }
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddExpenseScreen(
          initialSelectedFriends: preselectedFriends,
          initialPersonalMode: initialPersonalMode,
        ),
      ),
    );
  }

  Future<void> _openQuickFriendPicker() async {
    HapticFeedback.mediumImpact();
    final friendProvider = Provider.of<FriendProvider>(context, listen: false);
    if (friendProvider.friends.isEmpty) {
      try {
        await friendProvider.fetchFriendsAndRequests();
      } catch (_) {}
    }
    if (!mounted) return;

    final friends = friendProvider.friends;

    final selected = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.65,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'Quick Expense',
                  style: Theme.of(ctx).textTheme.titleLarge,
                ),
              ),
              ListTile(
                leading: CircleAvatar(
                  backgroundColor:
                      Theme.of(ctx).colorScheme.primaryContainer,
                  child: Icon(
                    Icons.person_outline,
                    color: Theme.of(ctx).colorScheme.onPrimaryContainer,
                  ),
                ),
                title: const Text(
                  'Personal Expense',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                subtitle: const Text('Track a solo expense just for you'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(ctx, const {'_personal': true}),
              ),
              if (friends.isNotEmpty) ...[
                Divider(height: 8, color: Theme.of(ctx).dividerColor),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: friends.length,
                    itemBuilder: (ctx, i) {
                      final f = friends[i];
                      final name =
                          (f['full_name'] ?? f['username'] ?? 'Friend')
                              .toString();
                      final fid = (f['id'] ?? name).toString();
                      final avatar = AppPalette.avatarColors(ctx, fid);
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: avatar.background,
                          child: Text(
                            name.isNotEmpty ? name[0].toUpperCase() : '?',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: avatar.foreground,
                            ),
                          ),
                        ),
                        title: Text(name),
                        trailing: const Icon(Icons.add, size: 20),
                        onTap: () => Navigator.pop(ctx, f),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (selected != null && mounted) {
      if (selected['_personal'] == true) {
        await FriendQuickActionModal.showPersonal(
          context,
          onExpenseAdded: () {
            if (!mounted) return;
            final exp = Provider.of<ExpenseProvider>(context, listen: false);
            exp.fetchExpenses(force: true);
          },
        );
        return;
      }
      await FriendQuickActionModal.show(
        context,
        friend: selected,
        onExpenseAdded: () {
          if (!mounted) return;
          friendProvider.fetchFriendsAndRequests(force: true);
          final exp = Provider.of<ExpenseProvider>(context, listen: false);
          exp.fetchUserOverallBalances(force: true);
          exp.fetchExpenses(force: true);
        },
      );
    }
  }

  void _onItemTapped(int index) {
    HapticFeedback.selectionClick();
    setState(() {
      _selectedIndex = index;
    });
    if (index == 0) {
      Provider.of<ExpenseProvider>(context, listen: false)
        ..fetchExpenses()
        ..fetchUserOverallBalances();
    } else if (index == 1) {
      Provider.of<FriendProvider>(context, listen: false)
          .fetchFriendsAndRequests();
      Provider.of<GroupProvider>(context, listen: false).fetchGroups();
    } else if (index == 2) {
      Provider.of<ExpenseProvider>(context, listen: false).fetchExpenses();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isWide = size.width >= kWideLayoutBreakpoint;

    // Groups screen has its own AppBar, so we conditionally render the main
    // AppBar.
    final bool isGroupsScreen = _selectedIndex == 1;

    final theme = Theme.of(context);
    final bgColor = theme.scaffoldBackgroundColor;
    final bottomBarHeight = 64.0 + MediaQuery.paddingOf(context).bottom;

    final body = IndexedStack(
      index: _stackIndex,
      children: _screens,
    );

    final layeredBody = isWide
        ? body
        : Stack(
            children: [
              body,
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 20,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          bgColor.withValues(alpha: 0.85),
                          bgColor.withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: bottomBarHeight + 48,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          bgColor.withValues(alpha: 0.0),
                          bgColor.withValues(alpha: 0.55),
                          bgColor.withValues(alpha: 0.90),
                        ],
                        stops: const [0.0, 0.45, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );

    return Scaffold(
      extendBody: !isWide,
      // On wide screens the NavigationRail runs full height and the AppBar sits
      // inside the content column so the rail reaches the very top on all tabs.
      appBar: (isWide || isGroupsScreen)
          ? null
          : _buildTopAppBar(context, isWide: false),
      body: isWide
          ? Row(
              children: [
                _buildRail(context),
                const VerticalDivider(width: 1, thickness: 1),
                Expanded(
                  child: Column(
                    children: [
                      if (!isGroupsScreen)
                        _buildTopAppBar(context, isWide: true),
                      Expanded(
                        // Cap content width on very large screens for readability.
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 840),
                            child: layeredBody,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : layeredBody,
      // On phones the FAB docks in the notch; on wide layouts it floats at
      // the end of the content area.
      floatingActionButton: isWide
          ? null
          : GestureDetector(
              onLongPress: _openQuickFriendPicker,
              child: FloatingActionButton(
                onPressed: _openAddExpense,
                tooltip: 'Add Expense (Hold for Quick Expense)',
                child: const Icon(Icons.add),
              ),
            ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      bottomNavigationBar: isWide
          ? null
          : BottomAppBar(
              shape: const CircularNotchedRectangle(),
              notchMargin: 10,
              padding: EdgeInsets.zero,
              child: SizedBox(
                height: 64,
                child: Row(
                  children: [
                    // Two tabs, the notched gap, two tabs.
                    for (final i in const [0, 1])
                      _BottomNavDestination(
                        icon: _selectedIndex == i
                            ? _tabs[i].selectedIcon
                            : _tabs[i].icon,
                        label: _tabs[i].label,
                        selected: _selectedIndex == i,
                        onTap: () => _onItemTapped(i),
                      ),
                    const SizedBox(width: 72),
                    for (final i in const [2, 3])
                      _BottomNavDestination(
                        icon: _selectedIndex == i
                            ? _tabs[i].selectedIcon
                            : _tabs[i].icon,
                        label: _tabs[i].label,
                        selected: _selectedIndex == i,
                        onTap: () => _onItemTapped(i),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  PreferredSizeWidget _buildTopAppBar(
    BuildContext context, {
    required bool isWide,
  }) {
    return AppBar(
      automaticallyImplyLeading: false,
      backgroundColor: Colors.transparent,
      leading: isWide
          ? null
          : Padding(
              padding:
                  const EdgeInsets.only(left: 20, top: 8, bottom: 8, right: 8),
              child: Image.asset('assets/images/logo.png'),
            ),
      title: Text(
        _screenTitles[_selectedIndex] ?? '',
        style: Theme.of(context).textTheme.headlineMedium,
      ),
      centerTitle: true,
      actions: [
        if (_selectedIndex == 0)
          IconButton(
            icon: Badge(
              isLabelVisible: _unreadNotifications > 0,
              label: Text(
                  _unreadNotifications > 99 ? '99+' : '$_unreadNotifications'),
              child: const Icon(Icons.notifications_none),
            ),
            tooltip: 'Notifications',
            onPressed: () async {
              await NotificationsSheet.show(context);
              if (!mounted) return;
              _refreshUnreadCount();
            },
          )
        else if (_selectedIndex == 3)
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const SettingsScreen(),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildRail(BuildContext context) {
    return NavigationRail(
      onDestinationSelected: _onItemTapped,
      selectedIndex: _selectedIndex,
      labelType: NavigationRailLabelType.all,
      leading: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          children: [
            SvgPicture.asset('assets/images/logo.svg', height: 44, width: 44),
            const SizedBox(height: 24),
          ],
        ),
      ),
      trailing: Expanded(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: FloatingActionButton(
              heroTag: 'railAddExpense',
              onPressed: _openAddExpense,
              tooltip: 'Add Expense',
              child: const Icon(Icons.add),
            ),
          ),
        ),
      ),
      destinations: [
        for (final tab in _tabs)
          NavigationRailDestination(
            icon: Icon(tab.icon),
            selectedIcon: Icon(tab.selectedIcon),
            label: Text(tab.label),
          ),
      ],
    );
  }
}

class _TabSpec {
  final String label;
  final IconData icon;
  final IconData selectedIcon;
  const _TabSpec(this.label, this.icon, this.selectedIcon);
}
