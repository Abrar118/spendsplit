import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spendsplit/core/icons/lucide_icons.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/panel.dart';
import '../../../core/widgets/section_header.dart';
import '../../../providers/providers.dart';
import '../message_pattern.dart';
import '../sms_import_runner.dart';
import 'message_pattern_editor_screen.dart';

/// The message formats the app reads, and the messages none of them could.
class MessagePatternsScreen extends ConsumerWidget {
  const MessagePatternsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final settings = ref.watch(appSettingsProvider);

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
                    'Message formats',
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
              ],
            ),
            if (settings.unread.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.md),
              const SectionHeader("Couldn't read"),
              for (final message in settings.unread.reversed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: InkWell(
                    onTap: () => _openEditor(context, ref, body: message.body),
                    child: Panel(
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              message.body,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Dismiss',
                            icon: const Icon(LucideIcons.x, size: 18),
                            onPressed: () => ref
                                .read(appSettingsProvider.notifier)
                                .setUnread([
                                  for (final m
                                      in ref.read(appSettingsProvider).unread)
                                    if (m.ref != message.ref) m,
                                ]),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              Text(
                'Tap one to teach the app its format.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textTertiary,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.section),
            const SectionHeader('Your formats'),
            for (final pattern in settings.messagePatterns)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  onTap: () => _openEditor(context, ref, pattern: pattern),
                  child: Panel(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pattern.name,
                                style: theme.textTheme.bodyLarge,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                pattern.sample.replaceAll('\n', ' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: 'Delete format',
                          icon: const Icon(LucideIcons.trash2, size: 18),
                          onPressed: () => _delete(context, ref, pattern),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            OutlinedButton.icon(
              onPressed: () => _openEditor(context, ref),
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text('Add a format'),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'Trust Bank alerts are read without adding anything. Your '
              'formats are tried first, from the top.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openEditor(
    BuildContext context,
    WidgetRef ref, {
    MessagePattern? pattern,
    String? body,
  }) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            MessagePatternEditorScreen(pattern: pattern, body: body),
      ),
    );
    if (saved != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final added = await ref.read(smsImportRunnerProvider).retryUnread();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          added == 0
              ? 'Format saved'
              : 'Format saved. Added $added from saved messages; check them '
                    'in Review.',
        ),
      ),
    );
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    MessagePattern pattern,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceLight,
        title: Text('Delete ${pattern.name}?'),
        content: const Text('Entries it already added stay.'),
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
    await ref.read(appSettingsProvider.notifier).setMessagePatterns([
      for (final p in ref.read(appSettingsProvider).messagePatterns)
        if (p.id != pattern.id) p,
    ]);
  }
}
