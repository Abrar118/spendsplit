import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spendsplit/core/icons/lucide_icons.dart';

import '../../../core/constants/enums.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accent_chip.dart';
import '../../../providers/providers.dart';

/// The accounts in the order they're offered: Current first.
List<int?> accountChoices(WidgetRef ref) {
  final current = ref.watch(currentAccountIdProvider);
  final ids = [
    for (final account in ref.watch(accountsProvider).valueOrNull ?? const [])
      account.id as int,
  ];
  return [null, current, ...ids.where((id) => id != current)];
}

/// One row to look at every account together or one of them. Home and History
/// share the choice. Empty until there are two accounts.
class AccountSwitcher extends ConsumerWidget {
  const AccountSwitcher({this.showManage = false, super.key});

  final bool showManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];
    if (accounts.length < 2) return const SizedBox.shrink();
    final names = {for (final account in accounts) account.id: account.name};
    final viewed = ref.watch(viewedAccountIdProvider);

    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final id in accountChoices(ref)) ...[
                  if (id != null) const SizedBox(width: 8),
                  AccentChip(
                    label: id == null ? 'All accounts' : names[id]!,
                    selected: viewed == id,
                    onTap: () =>
                        ref.read(selectedAccountProvider.notifier).state = id,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (showManage)
          IconButton(
            tooltip: 'Manage accounts',
            onPressed: () => context.push(AppRoute.accounts.path),
            icon: const Icon(
              LucideIcons.wallet,
              size: 20,
              color: AppColors.textSecondary,
            ),
          ),
      ],
    );
  }
}
