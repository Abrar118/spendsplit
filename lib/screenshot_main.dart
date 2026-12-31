// Screenshot entry point. Lives only on the `screenshots` branch.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'bootstrap.dart';
import 'core/constants/enums.dart';
import 'features/home_sync/home_sync_providers.dart';
import 'features/widget/widget_data_service.dart';
import 'providers/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;
  await WidgetDataService.initialize();
  await fakeAddress();

  final container = ProviderContainer(overrides: await bootstrapOverrides());
  attachHomeSync(container);
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SpendSplitApp(),
    ),
  );
  await Future<void>.delayed(const Duration(seconds: 3));
  await container
      .read(appSettingsProvider.notifier)
      .setCardNumber('0000111122223333');
  await Future<void>.delayed(const Duration(seconds: 12));
  unawaited(container.read(routerProvider).push(AppRoute.settings.path));
  await Future<void>.delayed(const Duration(seconds: 2));
  await scrollToEnd();
  // The first picture is taken here.
  await Future<void>.delayed(const Duration(seconds: 40));
  tapRow('Home sync');
}

/// Scrolls every list on screen to its end.
Future<void> scrollToEnd() async {
  for (var pass = 0; pass < 4; pass++) {
    _walk((element) {
      if (element is StatefulElement && element.state is ScrollableState) {
        final position = (element.state as ScrollableState).position;
        if (position.axis == Axis.vertical) {
          position.jumpTo(position.maxScrollExtent);
        }
      }
    });
    await Future<void>.delayed(const Duration(milliseconds: 600));
  }
}

/// Taps the row titled [label].
void tapRow(String label) {
  Element? title;
  _walk((element) {
    final widget = element.widget;
    if (widget is Text && widget.data == label) title ??= element;
  });
  title?.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is InkWell && widget.onTap != null) {
      widget.onTap!();
      return false;
    }
    return true;
  });
}

void _walk(void Function(Element) visit) {
  void next(Element element) {
    visit(element);
    element.visitChildren(next);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(next);
}

Future<void> fakeAddress() async {
  final preferences = await SharedPreferences.getInstance();
  // Made-up values. The workflow runs a test receiver on this address.
  await preferences.setString('home_sync_address', '100.64.0.10:8765');
  await preferences.setString('home_sync_code', 'example-code');
}
