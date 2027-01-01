import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spendsplit/core/icons/lucide_icons.dart';

import '../../../core/constants/enums.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/input_formatters.dart';
import '../../../core/widgets/panel.dart';
import '../../../data/database/app_database.dart';
import '../../../data/models/accounts.dart';
import '../../../providers/providers.dart';

/// Add, rename and remove bank accounts, pick the Current one, and say which
/// messages each one gets.
class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final balances = ref.watch(accountBalancesProvider);
    final currentId = ref.watch(currentAccountIdProvider);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md,
            32,
          ),
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Back',
                  onPressed: () => context.pop(),
                  icon: const Icon(LucideIcons.chevronLeft),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'Bank accounts',
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            if (balances.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: Text(
                  'Combined balance '
                  '${formatBdtAmount(balances.fold(0.0, (sum, b) => sum + b.balance))}',
                  style: theme.textTheme.titleMedium,
                ),
              ),
            for (final item in balances)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  onTap: () => _edit(context, ref, item.account),
                  child: Panel(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.account.name,
                                style: theme.textTheme.bodyLarge,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${item.account.id == currentId ? 'Current' : 'Savings'}'
                                ' · ${_routing(item.account, item.account.id == currentId)}',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          formatBdtAmount(item.balance),
                          style: theme.textTheme.titleMedium,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.sm),
            OutlinedButton.icon(
              onPressed: () => _edit(context, ref, null),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text('Add account'),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              'A text or email goes to the account whose digits it shows. A '
              'message format can name its own account. Anything else goes to '
              'the Current account.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textTertiary,
              ),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => context.push(AppRoute.messagePatterns.path),
                child: const Text('Message formats'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _routing(AccountsTableData account, bool current) {
    final digits = savedDigits(account.digits).join(', ');
    if (digits.isEmpty) {
      return current ? 'gets unmatched messages' : 'no message digits';
    }
    return 'messages ending $digits${current ? ' and unmatched' : ''}';
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    AccountsTableData? account,
  ) {
    return showDialog<void>(
      context: context,
      builder: (_) => _AccountDialog(account: account),
    );
  }
}

class _AccountDialog extends ConsumerStatefulWidget {
  const _AccountDialog({required this.account});

  /// Null adds a new one.
  final AccountsTableData? account;

  @override
  ConsumerState<_AccountDialog> createState() => _AccountDialogState();
}

class _AccountDialogState extends ConsumerState<_AccountDialog> {
  late final TextEditingController _name;
  late final TextEditingController _digits;
  late final TextEditingController _opening;
  String? _nameError;
  String? _digitsError;
  late bool _current;

  bool get _isMain => widget.account?.id == mainAccountId;

  /// Exactly one account is Current, so it can only be moved, not turned off.
  bool get _wasCurrent =>
      widget.account?.id != null &&
      widget.account!.id == ref.read(currentAccountIdProvider);

  @override
  void initState() {
    super.initState();
    final account = widget.account;
    _current =
        account != null && account.id == ref.read(currentAccountIdProvider);
    final opening = _isMain
        ? ref.read(appSettingsProvider).initialBalance
        : account?.openingBalance ?? 0;
    _name = TextEditingController(text: account?.name ?? '');
    _digits = TextEditingController(text: account?.digits ?? '');
    _opening = TextEditingController(
      text: opening == 0
          ? ''
          : opening.toStringAsFixed(opening % 1 == 0 ? 0 : 2),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _digits.dispose();
    _opening.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    return AlertDialog(
      backgroundColor: AppColors.surfaceLight,
      title: Text(account == null ? 'New account' : 'Edit account'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _name,
              autofocus: account == null,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Name',
                errorText: _nameError,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _digits,
              // Numbers and punctuation, for the comma.
              keyboardType: const TextInputType.numberWithOptions(signed: true),
              decoration: InputDecoration(
                labelText: 'Last digits in its texts and emails',
                helperText: 'For 012***345 type 345. Several: 345, 812',
                helperMaxLines: 2,
                errorText: _digitsError,
                errorMaxLines: 2,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _opening,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [DecimalTextInputFormatter(maxDecimalPlaces: 2)],
              decoration: const InputDecoration(
                labelText: 'Starting balance',
                prefixText: '৳ ',
                helperText: 'Before your first entry in it',
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Current account'),
              subtitle: Text(
                _wasCurrent
                    ? 'To change it, switch this on for another account'
                    : 'For day-to-day spending. The others are savings',
              ),
              value: _current,
              onChanged: _wasCurrent
                  ? null
                  : (value) => setState(() => _current = value),
            ),
          ],
        ),
      ),
      actions: [
        if (account != null && !_isMain)
          TextButton(
            onPressed: () => _delete(account),
            style: TextButton.styleFrom(foregroundColor: AppColors.spend),
            child: const Text('Delete'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = 'Give the account a name');
      return;
    }
    final groups = savedDigits(_digits.text).toList();
    if (groups.any((g) => g.length < 3)) {
      setState(() => _digitsError = 'Use at least 3 digits');
      return;
    }
    // Two accounts with the same digits would match neither.
    for (final other in ref.read(accountsProvider).valueOrNull ?? const []) {
      if (other.id == widget.account?.id) continue;
      final taken = groups.where((g) => sameAccountDigits(other.digits, g));
      if (taken.isNotEmpty) {
        setState(
          () => _digitsError = '${other.name} already uses ${taken.first}',
        );
        return;
      }
    }
    final digits = groups.join(', ');
    final opening = double.tryParse(_opening.text.trim()) ?? 0;
    final repository = ref.read(accountRepositoryProvider);
    final settings = ref.read(appSettingsProvider.notifier);
    final navigator = Navigator.of(context);
    final account = widget.account;

    if (account == null) {
      final id = await repository.create(
        name: name,
        digits: digits,
        openingBalance: opening,
      );
      if (_current) await settings.setCurrentAccountId(id);
    } else {
      await repository.update(
        account.copyWith(
          name: name,
          digits: digits,
          // The main account's starting balance lives in the keystore.
          openingBalance: _isMain ? 0 : opening,
        ),
      );
      if (_isMain) await settings.setInitialBalance(opening);
      if (_current) await settings.setCurrentAccountId(account.id);
    }
    navigator.pop();
  }

  Future<void> _delete(AccountsTableData account) async {
    final repository = ref.read(accountRepositoryProvider);
    final navigator = Navigator.of(context);
    final settings = ref.read(appSettingsProvider.notifier);
    final wasCurrent = _wasCurrent;
    final mainName =
        (ref.read(accountsProvider).valueOrNull ?? const [])
            .where((a) => a.id == mainAccountId)
            .map((a) => a.name)
            .firstOrNull ??
        'the first account';
    final count = await repository.entryCount(account.id);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceLight,
        title: Text('Delete ${account.name}?'),
        content: Text(
          '${count == 0 ? 'It has no entries.' : 'Its $count ${count == 1 ? 'entry moves' : 'entries move'} to $mainName.'}'
          ' Its starting balance is removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await repository.delete(account.id);
    // A new account could reuse the id, so don't leave it pointing there.
    if (wasCurrent) await settings.setCurrentAccountId(mainAccountId);
    navigator.pop();
  }
}
