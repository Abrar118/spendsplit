import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../app.dart';
import '../../bootstrap.dart';
import '../../core/constants/enums.dart';
import '../sms_import/sms_import_runner.dart';
import 'siri_actions.dart';

/// Channel shared with `ios/Runner/SiriIntents.swift`.
const _channel = MethodChannel('spendsplit/siri');

/// Answers Siri from the running app, so the screens update at once. iOS
/// only.
Future<void> attachSiri(ProviderContainer container) async {
  if (!Platform.isIOS) return;
  final actions = SiriActions(
    container,
    onOpenScreen: (screen) => _open(container, screen),
    refresh: () => container.read(smsImportRunnerProvider).run(),
  );
  _channel.setMethodCallHandler(
    (call) => actions.handle(
      call.method,
      (call.arguments as Map<Object?, Object?>?) ?? const {},
    ),
  );
  await _announceReady();
}

void _open(ProviderContainer container, SiriScreen screen) {
  WidgetsBinding.instance
    // After the next frame, so a cold start has its router on screen.
    ..addPostFrameCallback((_) {
      final router = container.read(routerProvider);
      // The app lock's redirect applies to both calls.
      switch (screen.route) {
        case AppRoute.dollarTracker:
        case AppRoute.settings:
        case AppRoute.exportData:
          router.go(AppRoute.dashboard.path);
          router.push(screen.route.path);
        default:
          router.go(screen.route.path);
      }
    })
    ..ensureVisualUpdate();
}

/// Entry point of the windowless engine `SiriIntents.swift` starts when the
/// app has no UI.
@pragma('vm:entry-point')
Future<void> siriMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  Future<Object?> queue = Future.value();
  _channel.setMethodCallHandler((call) {
    // One at a time: the savings rules read before they write.
    final result = queue.then(
      (_) => _runHeadless(
        call.method,
        (call.arguments as Map<Object?, Object?>?) ?? const {},
      ),
    );
    queue = result.then<Object?>((_) => null, onError: (_) => null);
    return result;
  });
  await _announceReady();
}

Future<Map<String, Object?>> _runHeadless(
  String method,
  Map<Object?, Object?> args,
) async {
  // This engine caches its own copy of the preferences.
  await (await SharedPreferences.getInstance()).reload();
  final container = ProviderContainer(overrides: await bootstrapOverrides());
  try {
    return await SiriActions(
      container,
      refresh: () => container.read(smsImportRunnerProvider).run(),
    ).handle(method, args);
  } finally {
    container.dispose();
  }
}

Future<void> _announceReady() async {
  try {
    await _channel.invokeMethod<void>('ready');
  } on MissingPluginException {
    // A build without the Siri code.
  }
}
