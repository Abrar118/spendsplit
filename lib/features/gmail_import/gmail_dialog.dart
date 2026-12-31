import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../auth/providers/auth_provider.dart';
import 'gmail_controller.dart';

/// Connect, check and disconnect Gmail.
class GmailDialog extends ConsumerStatefulWidget {
  const GmailDialog({super.key});

  @override
  ConsumerState<GmailDialog> createState() => _GmailDialogState();
}

class _GmailDialogState extends ConsumerState<GmailDialog> {
  late final TextEditingController _clientId = TextEditingController(
    text: ref.read(gmailProvider).clientId,
  );
  bool _busy = false;

  @override
  void dispose() {
    _clientId.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final gmail = ref.watch(gmailProvider);
    final controller = ref.read(gmailProvider.notifier);
    final checked = gmail.lastChecked;

    return AlertDialog(
      backgroundColor: AppColors.surfaceLight,
      title: const Text('Bank emails from Gmail'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              gmail.connected
                  ? 'Connected to ${gmail.address}.'
                  : 'Reads Trust Bank alert emails when the app opens. A '
                        'payment that also sent a text is added once.',
            ),
            if (checked != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Last checked ${DateFormat('d MMM, h:mm a').format(checked)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _clientId,
              enabled: !_busy,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: 'Google client ID (iOS)',
                helperText: 'Ends in .apps.googleusercontent.com',
              ),
            ),
            if (gmail.error != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Text(
                gmail.error!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.warning,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Text(
              "Google's permission lets the app read all your mail. It only "
              "asks for the bank's alerts, and nothing is sent anywhere else.",
              style: theme.textTheme.bodySmall?.copyWith(
                color: AppColors.textTertiary,
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (gmail.connected) ...[
          TextButton(
            onPressed: _busy ? null : () => _run(controller.disconnect),
            style: TextButton.styleFrom(foregroundColor: AppColors.spend),
            child: const Text('Disconnect'),
          ),
          TextButton(
            onPressed: _busy ? null : () => _run(controller.sync),
            child: const Text('Check now'),
          ),
        ],
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: _busy
              ? null
              : () => _run(() async {
                  // The sign-in sheet must not trip the app lock.
                  await ref
                      .read(appSessionUnlockedProvider.notifier)
                      .stayUnlockedDuring(
                        () => controller.connect(_clientId.text),
                      );
                }),
          child: Text(gmail.connected ? 'Sign in again' : 'Connect'),
        ),
      ],
    );
  }
}
