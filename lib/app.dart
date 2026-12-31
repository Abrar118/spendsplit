import 'dart:async';

import 'package:drift/drift.dart' show TableUpdate;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'core/constants/enums.dart';
import 'core/theme/app_colors.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/bottom_nav_bar.dart';
import 'features/accounts/screens/accounts_screen.dart';
import 'features/auth/providers/auth_provider.dart';
import 'features/auth/screens/lock_screen.dart';
import 'features/dashboard/screens/dashboard_screen.dart';
import 'features/dollar_tracker/screens/dollar_tracker_screen.dart';
import 'features/export/screens/export_data_screen.dart';
import 'features/goals/screens/goal_detail_screen.dart';
import 'features/goals/screens/goals_screen.dart';
import 'features/gmail_import/gmail_controller.dart';
import 'features/graphs/screens/graphs_screen.dart';
import 'features/monthly/screens/monthly_screen.dart';
import 'features/settings/screens/manage_categories_screen.dart';
import 'features/settings/screens/manage_templates_screen.dart';
import 'features/settings/screens/settings_screen.dart';
import 'features/sms_import/screens/message_patterns_screen.dart';
import 'features/sms_import/sms_gateway.dart';
import 'features/sms_import/sms_import_runner.dart';
import 'features/transactions/screens/transactions_screen.dart';
import 'features/transactions/widgets/add_transaction_sheet.dart';
import 'features/widget/home_widget_sync.dart';
import 'providers/providers.dart';

final _rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
final _shellNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'shell');
final rootScaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// A [ChangeNotifier] that listens to auth-related Riverpod providers and
/// calls [notifyListeners] to trigger GoRouter's [redirect] re-evaluation
/// without recreating the entire router.
class _RouterNotifier extends ChangeNotifier {
  _RouterNotifier(this._ref) {
    _ref.listen(appSettingsProvider, (prev, next) => notifyListeners());
    _ref.listen(appSessionUnlockedProvider, (prev, next) => notifyListeners());
  }

  final Ref _ref;

  String? redirect(BuildContext context, GoRouterState state) {
    final settings = _ref.read(appSettingsProvider);
    final sessionUnlocked = _ref.read(appSessionUnlockedProvider);
    final isLockRoute = state.uri.path == AppRoute.lock.path;
    final shouldRequireLock = settings.biometricEnabled && !sessionUnlocked;

    if (shouldRequireLock && !isLockRoute) return AppRoute.lock.path;
    if (!shouldRequireLock && isLockRoute) return AppRoute.dashboard.path;
    return null;
  }
}

final _routerNotifierProvider = Provider<_RouterNotifier>((ref) {
  return _RouterNotifier(ref);
});

final routerProvider = Provider<GoRouter>((ref) {
  final notifier = ref.read(_routerNotifierProvider);
  return GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: AppRoute.dashboard.path,
    refreshListenable: notifier,
    redirect: notifier.redirect,
    routes: [
      ShellRoute(
        navigatorKey: _shellNavigatorKey,
        builder: (context, state, child) {
          return AppShell(currentLocation: state.uri.path, child: child);
        },
        routes: [
          GoRoute(
            path: AppRoute.dashboard.path,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: DashboardScreen()),
          ),
          GoRoute(
            path: AppRoute.transactions.path,
            pageBuilder: (context, state) => NoTransitionPage(
              child: TransactionsScreen(
                initialMonth: _parseMonthQuery(
                  state.uri.queryParameters['month'],
                ),
                initialCategoryId: int.tryParse(
                  state.uri.queryParameters['categoryId'] ?? '',
                ),
                initialReviewOnly: state.uri.queryParameters['review'] == '1',
              ),
            ),
          ),
          GoRoute(
            path: AppRoute.monthly.path,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: MonthlyScreen()),
          ),
          GoRoute(
            path: AppRoute.graphs.path,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: GraphsScreen()),
          ),
          GoRoute(
            path: AppRoute.goals.path,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: GoalsScreen()),
          ),
        ],
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: AppRoute.dollarTracker.path,
        builder: (context, state) => const DollarTrackerScreen(),
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: '${AppRoute.goalDetail.path}/:id',
        builder: (context, state) => GoalDetailScreen(
          goalId: int.tryParse(state.pathParameters['id'] ?? '') ?? -1,
        ),
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: AppRoute.settings.path,
        builder: (context, state) => const SettingsScreen(),
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: AppRoute.exportData.path,
        builder: (context, state) => const ExportDataScreen(),
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: AppRoute.manageCategories.path,
        builder: (context, state) => const ManageCategoriesScreen(),
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: AppRoute.manageTemplates.path,
        builder: (context, state) => const ManageTemplatesScreen(),
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: AppRoute.accounts.path,
        builder: (context, state) => const AccountsScreen(),
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: AppRoute.messagePatterns.path,
        builder: (context, state) => const MessagePatternsScreen(),
      ),
      GoRoute(
        parentNavigatorKey: _rootNavigatorKey,
        path: AppRoute.lock.path,
        builder: (context, state) => const LockScreen(),
      ),
    ],
  );
});

class SpendSplitApp extends ConsumerStatefulWidget {
  const SpendSplitApp({super.key});

  @override
  ConsumerState<SpendSplitApp> createState() => _SpendSplitAppState();
}

class _SpendSplitAppState extends ConsumerState<SpendSplitApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // SmsReceiver calls this while the app's engine is alive.
    SmsGateway.channel.setMethodCallHandler((call) async {
      if (call.method != 'import') throw MissingPluginException();
      final args = call.arguments as Map<Object?, Object?>?;
      return _importSms(waitForNew: args?['waitForNew'] == true);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _importSms());
    _scheduleMidnightTick();
  }

  Timer? _midnightTimer;

  /// iOS only: the app isn't in front, so hide it from the switcher preview.
  bool _obscured = false;

  void _scheduleMidnightTick() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    _midnightTimer = Timer(nextMidnight.difference(now), () {
      _tickClock();
      _scheduleMidnightTick();
    });
  }

  void _tickClock() => ref.read(clockTickProvider.notifier).state++;

  @override
  void dispose() {
    _midnightTimer?.cancel();
    SmsGateway.channel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final obscure =
        defaultTargetPlatform == TargetPlatform.iOS &&
        state != AppLifecycleState.resumed;
    if (obscure != _obscured) setState(() => _obscured = obscure);
    if (state == AppLifecycleState.resumed) {
      // Timers don't fire while suspended, so catch up on the date here too.
      _tickClock();
      _scheduleMidnightTick();
      // The SMS background engine inserts through its own connection, which
      // this one's live queries don't hear about. Re-run them.
      final db = ref.read(appDatabaseProvider);
      db.notifyUpdates({TableUpdate.onTable(db.transactionsTable)});
      _importSms();
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Re-lock when the app is backgrounded
      final settings = ref.read(appSettingsProvider);
      if (settings.biometricEnabled) {
        ref.read(appSessionUnlockedProvider.notifier).lock();
      }
    }
  }

  Future<int> _importSms({bool waitForNew = false}) async {
    final count = await ref
        .read(smsImportRunnerProvider)
        .run(waitForNew: waitForNew);
    _announce(count, 'SMS');
    // After the texts, so an email finds the entry its text just made.
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      unawaited(
        ref
            .read(gmailProvider.notifier)
            .sync()
            .then((added) => _announce(added, 'Gmail')),
      );
    }
    return count;
  }

  void _announce(int count, String from) {
    if (!mounted) return;
    final locked =
        ref.read(appSettingsProvider).biometricEnabled &&
        !ref.read(appSessionUnlockedProvider);
    if (count > 0 && !locked) {
      rootScaffoldMessengerKey.currentState?.showSnackBar(
        SnackBar(
          content: Text(
            'Imported $count transaction${count == 1 ? '' : 's'} from $from',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(balanceSummaryProvider, (previous, next) => _syncHomeWidget());
    ref.listen(savingsInsightsProvider, (previous, next) => _syncHomeWidget());
    _syncHomeWidget();

    final router = ref.read(routerProvider);
    return MaterialApp.router(
      title: 'SpendSplit',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: rootScaffoldMessengerKey,
      theme: AppTheme.dark(),
      routerConfig: router,
      builder: (context, child) => Stack(
        children: [
          ?child,
          // iOS snapshots the app for the switcher right after it goes
          // inactive; cover balances first. Android uses the native
          // recents flag in MainActivity instead.
          if (_obscured) const Positioned.fill(child: _PrivacyCover()),
        ],
      ),
    );
  }

  void _syncHomeWidget() {
    syncHomeWidget(ref.read);
  }
}

class _PrivacyCover extends StatelessWidget {
  const _PrivacyCover();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.background,
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Image.asset('asset/app-icon.png', width: 88, height: 88),
        ),
      ),
    );
  }
}

DateTime? _parseMonthQuery(String? value) {
  if (value == null || value.isEmpty) return null;
  final parts = value.split('-');
  if (parts.length != 2) return null;
  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  if (year == null || month == null || month < 1 || month > 12) return null;
  return DateTime(year, month);
}

class AppShell extends StatelessWidget {
  const AppShell({
    required this.currentLocation,
    required this.child,
    super.key,
  });

  final String currentLocation;
  final Widget child;

  int get currentIndex => switch (AppRoute.fromLocation(currentLocation)) {
    AppRoute.transactions => AppTab.transactions.pageIndex,
    AppRoute.monthly => AppTab.monthly.pageIndex,
    AppRoute.graphs => AppTab.graphs.pageIndex,
    AppRoute.goals => AppTab.goals.pageIndex,
    _ => AppTab.dashboard.pageIndex,
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBody: true,
      body: Stack(
        children: [
          const Positioned.fill(child: _NoiseBackdrop()),
          Positioned.fill(child: child),
        ],
      ),
      bottomNavigationBar: BottomNavBar(
        currentIndex: currentIndex,
        onDestinationSelected: (index) {
          final tab = AppTab.fromIndex(index);
          final route = tab.route;
          if (route == null) return;
          context.go(route.path);
        },
        onAddPressed: () async {
          if (!context.mounted) return;
          await showAddTransactionSheet(context);
        },
      ),
    );
  }
}

class _NoiseBackdrop extends StatelessWidget {
  const _NoiseBackdrop();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(color: AppColors.background);
  }
}
