import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/enums.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/dot_figure.dart';
import '../../../core/widgets/stat_strip.dart';
import '../../../data/models/accounts.dart';
import '../../../data/models/financial_summaries.dart';
import '../../../providers/providers.dart';
import '../../dashboard/widgets/available_hero.dart';
import 'account_switcher.dart';

/// Home's top: every account together, or the one picked. A swipe moves to
/// the next one.
class HomeBalance extends ConsumerWidget {
  const HomeBalance({required this.summary, super.key});

  final BalanceSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balances = ref.watch(accountBalancesProvider);
    if (balances.length < 2) return AvailableHero(summary: summary);

    final viewed = ref.watch(viewedAccountIdProvider);
    final choices = accountChoices(ref);
    final item = balances.where((b) => b.account.id == viewed).firstOrNull;

    void step(int by) {
      final next = (choices.indexOf(viewed) + by) % choices.length;
      ref.read(selectedAccountProvider.notifier).state = choices[next];
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const AccountSwitcher(showManage: true),
        const SizedBox(height: 12),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragEnd: (details) {
            final speed = details.primaryVelocity ?? 0;
            if (speed.abs() > 200) step(speed < 0 ? 1 : -1);
          },
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 200),
            child: KeyedSubtree(
              key: ValueKey(viewed),
              child: item == null
                  ? AvailableHero(
                      summary: summary,
                      totalLabel: 'Combined balance',
                    )
                  : _AccountHero(item),
            ),
          ),
        ),
      ],
    );
  }
}

class _AccountHero extends ConsumerWidget {
  const _AccountHero(this.item);

  final AccountBalance item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrent = item.account.id == ref.watch(currentAccountIdProvider);
    final now = DateTime.now();
    var moneyIn = 0.0;
    var moneyOut = 0.0;
    for (final entry
        in ref.watch(postedTransactionsProvider).valueOrNull ?? const []) {
      if (accountOf(entry) != item.account.id ||
          entry.date.year != now.year ||
          entry.date.month != now.month) {
        continue;
      }
      if (entry.type == 'income') moneyIn += entry.amount;
      if (entry.type == 'expense') moneyOut += entry.amount;
    }
    final overdrawn = item.balance < 0;
    final kind = isCurrent ? 'Current' : 'Savings';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DotFigure(
          label: overdrawn ? '$kind account · overdrawn' : '$kind account',
          value: item.balance.abs(),
          prefix: '৳',
          color: overdrawn
              ? AppColors.spend
              : isCurrent
              ? AppColors.accent
              : AppColors.savings,
          semanticLabel:
              '${item.account.name} ${formatBdtAmount(item.balance)}',
        ),
        const SizedBox(height: 16),
        StatStrip(
          cells: [
            StatCell(label: 'In this month', value: formatBdtAmount(moneyIn)),
            StatCell(label: 'Out this month', value: formatBdtAmount(moneyOut)),
          ],
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => context.go(AppRoute.transactions.path),
            child: const Text('See its history'),
          ),
        ),
      ],
    );
  }
}
