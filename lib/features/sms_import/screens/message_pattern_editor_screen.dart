import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:spendsplit/core/icons/lucide_icons.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/currency_formatter.dart';
import '../../../core/widgets/panel.dart';
import '../../../providers/providers.dart';
import '../message_pattern.dart';
import '../pattern_marking.dart';

const _labels = {
  FieldRole.amount: 'Amount',
  FieldRole.balance: 'Balance',
  FieldRole.account: 'Account no',
  FieldRole.date: 'Date',
  FieldRole.time: 'Time',
  FieldRole.direction: 'In/out word',
  FieldRole.note: 'Note',
  FieldRole.skip: 'Changes',
};

enum _Money { fromWord, out, into }

/// Paste a bank message, then tap the words that are the amount, the balance
/// and so on. Pops true once saved.
class MessagePatternEditorScreen extends ConsumerStatefulWidget {
  const MessagePatternEditorScreen({super.key, this.pattern, this.body});

  /// The format being changed, or null for a new one.
  final MessagePattern? pattern;

  /// A message to start a new format from.
  final String? body;

  @override
  ConsumerState<MessagePatternEditorScreen> createState() =>
      _MessagePatternEditorScreenState();
}

class _MessagePatternEditorScreenState
    extends ConsumerState<MessagePatternEditorScreen> {
  late final TextEditingController _sample;
  late final TextEditingController _name;
  List<MessageToken> _tokens = const [];
  Map<int, FieldRole> _roles = {};
  FieldRole _picked = FieldRole.amount;
  _Money _money = _Money.fromWord;
  int? _accountId;

  String get _text => normalizeMessage(_sample.text);

  @override
  void initState() {
    super.initState();
    final pattern = widget.pattern;
    _sample = TextEditingController(text: pattern?.sample ?? widget.body ?? '');
    _name = TextEditingController(text: pattern?.name ?? '');
    _tokens = tokenize(_text);
    if (pattern == null) {
      _suggest();
    } else {
      _roles = rolesFromMarks(_tokens, pattern.marks);
      _money = switch (pattern.isCredit) {
        null => _Money.fromWord,
        true => _Money.into,
        false => _Money.out,
      };
      _accountId = pattern.accountId;
    }
  }

  @override
  void dispose() {
    _sample.dispose();
    _name.dispose();
    super.dispose();
  }

  void _suggest() {
    _roles = suggestRoles(_tokens);
    _money = _roles.containsValue(FieldRole.direction)
        ? _Money.fromWord
        : _Money.out;
  }

  MessagePattern _build() => MessagePattern(
    id: widget.pattern?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
    name: _name.text.trim(),
    sample: _text,
    marks: marksFromRoles(_tokens, _roles),
    isCredit: switch (_money) {
      _Money.fromWord => null,
      _Money.into => true,
      _Money.out => false,
    },
    accountId: _accountId,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accounts = ref.watch(accountsProvider).valueOrNull ?? const [];
    // A deleted account falls back to matching by digits.
    if (accounts.isNotEmpty && !accounts.any((a) => a.id == _accountId)) {
      _accountId = null;
    }
    final text = _text;
    final pattern = _build();
    final problem = text.isEmpty ? null : pattern.problem;
    final preview = text.isEmpty || problem != null
        ? null
        : pattern.parse(text, DateTime.now());

    return Scaffold(
      body: SafeArea(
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
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(LucideIcons.chevronLeft),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    widget.pattern == null ? 'New format' : 'Change format',
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _sample,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: 'Paste one bank message',
                alignLabelWithHint: true,
              ),
              // New wording: the old marks no longer point at anything.
              onChanged: (_) => setState(() {
                _tokens = tokenize(_text);
                _suggest();
              }),
            ),
            if (text.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.section),
              Text(
                'Pick a label, then tap the words it belongs to.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: AppSpacing.sm),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final MapEntry(:key, :value) in _labels.entries)
                    ChoiceChip(
                      label: Text(value),
                      selected: _picked == key,
                      onSelected: (_) => setState(() => _picked = key),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              Panel(child: _message(theme, text)),
              const SizedBox(height: AppSpacing.section),
              DropdownButtonFormField<_Money>(
                key: ValueKey(_money),
                initialValue: _money,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'This message is'),
                items: const [
                  DropdownMenuItem(
                    value: _Money.fromWord,
                    child: Text('Told by the in/out word'),
                  ),
                  DropdownMenuItem(
                    value: _Money.out,
                    child: Text('Always money out'),
                  ),
                  DropdownMenuItem(
                    value: _Money.into,
                    child: Text('Always money in'),
                  ),
                ],
                onChanged: (value) => setState(() {
                  _money = value!;
                  // A fixed choice keeps the word as part of the wording.
                  if (_money != _Money.fromWord) {
                    _roles.removeWhere((_, r) => r == FieldRole.direction);
                  }
                }),
              ),
              if (accounts.length > 1) ...[
                const SizedBox(height: AppSpacing.md),
                DropdownButtonFormField<int?>(
                  key: ValueKey(_accountId),
                  initialValue: _accountId,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Account'),
                  items: [
                    const DropdownMenuItem(
                      child: Text('Match by account digits'),
                    ),
                    for (final account in accounts)
                      DropdownMenuItem(
                        value: account.id,
                        child: Text(account.name),
                      ),
                  ],
                  onChanged: (value) => setState(() => _accountId = value),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Format name',
                  hintText: 'City Bank card',
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: AppSpacing.md),
              if (problem != null)
                Text(
                  problem,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: AppColors.warning,
                  ),
                )
              else if (preview != null)
                Text(
                  'Reads as: ${preview.isCredit ? 'money in' : 'money out'} '
                  '${formatBdtExact(preview.amount)}, '
                  '${DateFormat('d MMM y, h:mm a').format(preview.dateTime)}'
                  '${preview.balance == null ? '' : ', balance ${formatBdtExact(preview.balance!)}'}'
                  '${preview.account == null ? '' : ', account ${preview.account}'}',
                  style: theme.textTheme.bodyMedium,
                ),
              if (defaultTargetPlatform == TargetPlatform.iOS) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  'Your Shortcuts automation only saves messages that contain '
                  'its trigger words. If this one has none of them, add an '
                  'automation for it.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textTertiary,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.section),
              FilledButton(
                onPressed: problem != null || _name.text.trim().isEmpty
                    ? null
                    : _save,
                child: const Text('Save'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The sample, line by line, each word a button.
  Widget _message(ThemeData theme, String text) {
    final lines = <List<int>>[[]];
    var end = 0;
    for (var i = 0; i < _tokens.length; i++) {
      if (text.substring(end, _tokens[i].start).contains('\n')) lines.add([]);
      lines.last.add(i);
      end = _tokens[i].end;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [for (final i in line) _word(theme, i)],
            ),
          ),
      ],
    );
  }

  Widget _word(ThemeData theme, int i) {
    final role = _roles[i];
    return Semantics(
      button: true,
      label: role == null
          ? _tokens[i].text
          : '${_tokens[i].text}, ${_labels[role]}',
      excludeSemantics: true,
      child: InkWell(
        onTap: () => setState(() {
          if (role == _picked) {
            _roles.remove(i);
          } else {
            _roles[i] = _picked;
            if (_picked == FieldRole.direction) _money = _Money.fromWord;
          }
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          color: role == null
              ? AppColors.surfaceContainerLow
              : AppColors.textPrimary,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _tokens[i].text,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: role == null
                      ? AppColors.textPrimary
                      : AppColors.background,
                ),
              ),
              if (role != null)
                Text(
                  _labels[role]!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: AppColors.background,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _save() async {
    final pattern = _build();
    final navigator = Navigator.of(context);
    final patterns = ref.read(appSettingsProvider).messagePatterns;
    final exists = patterns.any((p) => p.id == pattern.id);
    await ref.read(appSettingsProvider.notifier).setMessagePatterns([
      for (final p in patterns) p.id == pattern.id ? pattern : p,
      if (!exists) pattern,
    ]);
    navigator.pop(true);
  }
}
