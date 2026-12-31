import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spendsplit/core/icons/lucide_icons.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/utils/input_formatters.dart';
import '../../../core/widgets/panel.dart';
import '../../../data/database/app_database.dart';
import '../../../data/models/accounts.dart';
import '../../../providers/providers.dart';

/// Add, rename and remove bank accounts.
class AccountsScreen extends ConsumerWidget {
  const AccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final balances = ref.watch(accountBalancesProvider);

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
                                item.account.digits.isEmpty
                                    ? 'No account digits'
                                    : 'Ends in ${item.account.digits}',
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
          ],
        ),
      ),
    );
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

  bool get _isMain => widget.account?.id == mainAccountId;

  @override
  void initState() {
    super.initState();
    final account = widget.account;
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
              keyboardType: TextInputType.number,
              maxLength: 4,
              decoration: const InputDecoration(
                labelText: 'Last digits in bank messages',
                helperText: 'For AC No 012***345, type 345',
                counterText: '',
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
    final digits = _digits.text.replaceAll(RegExp(r'\D'), '');
    final opening = double.tryParse(_opening.text.trim()) ?? 0;
    final repository = ref.read(accountRepositoryProvider);
    final settings = ref.read(appSettingsProvider.notifier);
    final navigator = Navigator.of(context);
    final account = widget.account;

    if (account == null) {
      await repository.create(
        name: name,
        digits: digits,
        openingBalance: opening,
      );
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
    }
    navigator.pop();
  }

  Future<void> _delete(AccountsTableData account) async {
    final repository = ref.read(accountRepositoryProvider);
    final navigator = Navigator.of(context);
    final count = await repository.entryCount(account.id);
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceLight,
        title: Text('Delete ${account.name}?'),
        content: Text(
          '${count == 0 ? 'It has no entries.' : 'Its $count ${count == 1 ? 'entry moves' : 'entries move'} to the main account.'}'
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
    navigator.pop();
  }
}
