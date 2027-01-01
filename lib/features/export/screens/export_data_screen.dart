import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:spendsplit/core/icons/lucide_icons.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import '../../../core/constants/enums.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/panel.dart';
import '../../../data/database/app_database.dart';
import '../../../data/models/accounts.dart';
import '../../../providers/providers.dart';
import '../../auth/providers/auth_provider.dart';
import '../../sms_import/message_pattern.dart';
import '../../sms_import/providers/sms_providers.dart';
import '../../sms_import/sms_import_runner.dart';

// file_selector_ios ignores extensions/mimeTypes and throws without UTIs.
const csvTypeGroup = fs.XTypeGroup(
  label: 'CSV',
  extensions: ['csv'],
  mimeTypes: ['text/csv', 'text/plain', 'application/csv'],
  uniformTypeIdentifiers: ['public.comma-separated-values-text', 'public.text'],
);

const jsonTypeGroup = fs.XTypeGroup(
  label: 'JSON',
  extensions: ['json'],
  mimeTypes: ['application/json', 'text/plain'],
  uniformTypeIdentifiers: ['public.json', 'public.text'],
);

/// share_plus on iOS rejects an empty origin (iOS 27 gives iPhones a popover
/// controller too), so anchor the share sheet to the screen.
Rect shareOrigin(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}

enum _ExportFormat { csv, pdf }

enum _DateRange { allTime, thisMonth, custom }

class ExportDataScreen extends ConsumerStatefulWidget {
  const ExportDataScreen({super.key});

  @override
  ConsumerState<ExportDataScreen> createState() => _ExportDataScreenState();
}

class _ExportDataScreenState extends ConsumerState<ExportDataScreen> {
  _ExportFormat _selectedFormat = _ExportFormat.csv;
  _DateRange _selectedRange = _DateRange.allTime;
  DateTime? _customStart;
  DateTime? _customEnd;
  bool _exporting = false;
  bool _importing = false;
  bool _backingUp = false;
  bool _restoring = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final transactionCount =
        ref.watch(transactionsProvider).valueOrNull?.length ?? 0;

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.md,
            AppSpacing.md,
            120,
          ),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => context.pop(),
                  icon: const Icon(LucideIcons.chevronLeft),
                ),
                const SizedBox(width: 4),
                Text('Export', style: theme.textTheme.titleLarge),
              ],
            ),
            const SizedBox(height: 32),
            Text(
              'Export',
              style: theme.textTheme.labelMedium?.copyWith(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Export Data',
              style: theme.textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Export your local transaction history for safekeeping or import a previous SpendSplit CSV backup.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 36),

            Text(
              'Import CSV',
              style: theme.textTheme.labelSmall?.copyWith(
                color: AppColors.textTertiary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 16),
            Panel(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Import a CSV created by SpendSplit export. Duplicate rows are skipped automatically.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppColors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Missing expense categories will be recreated as custom categories.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: AppColors.textTertiary,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  OutlinedButton.icon(
                    onPressed: _exporting || _importing
                        ? null
                        : _handleImportCsv,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.textPrimary,
                      side: BorderSide(
                        color: AppColors.textPrimary.withValues(alpha: 0.35),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.zero,
                      ),
                    ),
                    icon: _importing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.textPrimary,
                            ),
                          )
                        : const Icon(LucideIcons.upload, size: 18),
                    label: Text(_importing ? 'Importing…' : 'import CSV'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 36),

            Text(
              'Full backup',
              style: theme.textTheme.labelSmall?.copyWith(
                color: AppColors.textTertiary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 16),
            Panel(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'A single .json file with every transaction, goal, category, '
                    'template, budget, and your settings. Restoring replaces '
                    'everything currently in the app.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: AppColors.textSecondary,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _handleJsonExport,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.savings,
                      side: BorderSide(
                        color: AppColors.savings.withValues(alpha: 0.35),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.zero,
                      ),
                    ),
                    icon: _backingUp
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.savings,
                            ),
                          )
                        : const Icon(LucideIcons.download, size: 18),
                    label: Text(
                      _backingUp ? 'Exporting…' : 'EXPORT BACKUP (.JSON)',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton.icon(
                    onPressed: _busy ? null : _handleJsonRestore,
                    icon: _restoring
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.spend,
                            ),
                          )
                        : const Icon(LucideIcons.upload, size: 18),
                    style: TextButton.styleFrom(
                      foregroundColor: AppColors.spend,
                    ),
                    label: Text(_restoring ? 'Restoring…' : 'restore backup'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 36),

            // --- Format ---
            Text(
              'Format',
              style: theme.textTheme.labelSmall?.copyWith(
                color: AppColors.textTertiary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _FormatCard(
                    icon: LucideIcons.fileSpreadsheet,
                    title: 'CSV',
                    description: 'Best for Excel, Sheets, or scripts.',
                    accentColor: AppColors.textPrimary,
                    selected: _selectedFormat == _ExportFormat.csv,
                    onTap: () =>
                        setState(() => _selectedFormat = _ExportFormat.csv),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: _FormatCard(
                    icon: LucideIcons.fileText,
                    title: 'PDF',
                    description: 'Best for printing or sharing.',
                    accentColor: AppColors.savings,
                    selected: _selectedFormat == _ExportFormat.pdf,
                    onTap: () =>
                        setState(() => _selectedFormat = _ExportFormat.pdf),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 36),

            // --- Date Range ---
            Text(
              'Date range',
              style: theme.textTheme.labelSmall?.copyWith(
                color: AppColors.textTertiary,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _RangeChip(
                  label: 'All Time',
                  selected: _selectedRange == _DateRange.allTime,
                  onTap: () =>
                      setState(() => _selectedRange = _DateRange.allTime),
                ),
                _RangeChip(
                  label: 'This Month',
                  selected: _selectedRange == _DateRange.thisMonth,
                  onTap: () =>
                      setState(() => _selectedRange = _DateRange.thisMonth),
                ),
                _RangeChip(
                  label: 'Custom',
                  icon: LucideIcons.calendar,
                  selected: _selectedRange == _DateRange.custom,
                  onTap: _pickCustomRange,
                ),
              ],
            ),
            if (_selectedRange == _DateRange.custom &&
                _customStart != null &&
                _customEnd != null) ...[
              const SizedBox(height: 12),
              Text(
                '${DateFormat('MMM d, yyyy').format(_customStart!)} — ${DateFormat('MMM d, yyyy').format(_customEnd!)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: AppColors.textPrimary,
                ),
              ),
            ],
            const SizedBox(height: 20),

            // --- Info ---
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainerLow,
                borderRadius: BorderRadius.zero,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    LucideIcons.info,
                    size: 18,
                    color: AppColors.textPrimary.withValues(alpha: 0.6),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Your data is processed locally. ~$transactionCount transactions available.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.textSecondary.withValues(alpha: 0.8),
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 40),

            // --- Export Button ---
            Center(
              child: Container(
                decoration: BoxDecoration(borderRadius: BorderRadius.zero),
                child: FilledButton.icon(
                  onPressed: _exporting ? null : _handleExport,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.accent,
                    foregroundColor: AppColors.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 40,
                      vertical: 20,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.zero,
                    ),
                    textStyle: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  icon: _exporting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.onPrimary,
                          ),
                        )
                      : const Icon(LucideIcons.download, size: 20),
                  label: Text(_exporting ? 'Exporting…' : 'export now'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: now,
      initialDateRange: _customStart != null && _customEnd != null
          ? DateTimeRange(start: _customStart!, end: _customEnd!)
          : DateTimeRange(start: DateTime(now.year, now.month, 1), end: now),
    );
    if (picked == null || !mounted) return;

    setState(() {
      _selectedRange = _DateRange.custom;
      _customStart = picked.start;
      _customEnd = picked.end;
    });
  }

  List<TransactionsTableData> _filterByRange(List<TransactionsTableData> all) {
    switch (_selectedRange) {
      case _DateRange.allTime:
        return all;
      case _DateRange.thisMonth:
        final now = DateTime.now();
        return all
            .where((t) => t.date.year == now.year && t.date.month == now.month)
            .toList();
      case _DateRange.custom:
        if (_customStart == null || _customEnd == null) return const [];
        final endInclusive = DateTime(
          _customEnd!.year,
          _customEnd!.month,
          _customEnd!.day,
          23,
          59,
          59,
        );
        return all
            .where(
              (t) =>
                  !t.date.isBefore(_customStart!) &&
                  !t.date.isAfter(endInclusive),
            )
            .toList();
    }
  }

  Future<void> _handleExport() async {
    final origin = shareOrigin(context);
    final allTransactions = ref.read(transactionsProvider).valueOrNull;
    if (allTransactions == null || allTransactions.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No transactions to export.')),
        );
      }
      return;
    }

    if (_selectedRange == _DateRange.custom &&
        (_customStart == null || _customEnd == null)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Choose a custom date range first.')),
        );
      }
      return;
    }

    final filtered = _filterByRange(allTransactions);
    if (filtered.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No transactions in the selected range.'),
          ),
        );
      }
      return;
    }

    // Resolve category names
    final categories = ref.read(categoriesProvider).valueOrNull ?? const [];
    final catMap = {for (final c in categories) c.id: c.name};

    setState(() => _exporting = true);
    File? exportedFile;

    try {
      final dir = await getTemporaryDirectory();
      final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());

      final accountNames = {
        for (final account in await ref.read(accountsProvider.future))
          account.id: account.name,
      };

      if (_selectedFormat == _ExportFormat.csv) {
        exportedFile = await _generateCsv(
          filtered,
          catMap,
          accountNames,
          dir,
          timestamp,
        );
      } else {
        exportedFile = await _generatePdf(filtered, catMap, dir, timestamp);
      }

      await Share.shareXFiles(
        [XFile(exportedFile.path)],
        subject: 'SpendSplit Export — $timestamp',
        sharePositionOrigin: origin,
      );
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Export failed: $e')));
    } finally {
      if (mounted && _exporting) {
        setState(() => _exporting = false);
      }

      final file = exportedFile;
      if (file != null) {
        try {
          if (await file.exists()) {
            await file.delete();
          }
        } on Exception {
          // Best-effort cleanup for exported temp files.
        }
      }
    }
  }

  Future<void> _handleImportCsv() async {
    final pickedFile = await ref
        .read(appSessionUnlockedProvider.notifier)
        .stayUnlockedDuring(
          () => fs.openFile(
            acceptedTypeGroups: const [csvTypeGroup],
            confirmButtonText: 'Import',
          ),
        );

    if (pickedFile == null || !mounted) return;

    setState(() => _importing = true);

    try {
      final content = await pickedFile.readAsString();
      final result = await _importCsvContent(content);
      if (!mounted) return;

      final summary = switch (result.imported) {
        0 when result.invalidRows > 0 =>
          'No rows were imported. ${result.invalidRows} invalid row${result.invalidRows == 1 ? '' : 's'} skipped.',
        0 =>
          'No new transactions were imported. ${result.duplicateRows} duplicate row${result.duplicateRows == 1 ? '' : 's'} skipped.',
        _ =>
          'Imported ${result.imported} transaction${result.imported == 1 ? '' : 's'}'
              '${result.duplicateRows > 0 ? ', skipped ${result.duplicateRows} duplicate${result.duplicateRows == 1 ? '' : 's'}' : ''}'
              '${result.invalidRows > 0 ? ', skipped ${result.invalidRows} invalid row${result.invalidRows == 1 ? '' : 's'}' : ''}'
              '${result.createdCategories > 0 ? ', created ${result.createdCategories} categor${result.createdCategories == 1 ? 'y' : 'ies'}' : ''}.',
      };

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(summary)));
    } on FormatException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Import failed: ${e.message}')));
    } on Exception catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Import failed: $e')));
    } finally {
      if (mounted && _importing) {
        setState(() => _importing = false);
      }
    }
  }

  bool get _busy => _exporting || _importing || _backingUp || _restoring;

  Future<void> _handleJsonExport() async {
    final origin = shareOrigin(context);
    setState(() => _backingUp = true);
    File? file;
    try {
      final settings = ref.read(appSettingsProvider);
      final payload = <String, dynamic>{
        'version': 1,
        'app': 'spendsplit',
        'exportedAt': DateTime.now().toIso8601String(),
        'settings': {
          'biometricEnabled': settings.biometricEnabled,
          'dollarAnnualLimit': settings.dollarAnnualLimit,
          'dollarLimitYear': settings.dollarLimitYear,
          'initialBalance': settings.initialBalance,
          'monthlyExpenseBudget': settings.monthlyExpenseBudget,
          'cardNumber': settings.cardNumber,
          'smsImportSince': settings.smsImportSince,
          'currentAccountId': settings.currentAccountId,
          'messagePatterns': [
            for (final pattern in settings.messagePatterns) pattern.toJson(),
          ],
        },
        ...await ref.read(snapshotServiceProvider).exportTables(),
      };
      final dir = await getTemporaryDirectory();
      final timestamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      file = File(p.join(dir.path, 'spendsplit_backup_$timestamp.json'));
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(payload),
      );
      await Share.shareXFiles(
        [XFile(file.path)],
        subject: 'SpendSplit Backup — $timestamp',
        sharePositionOrigin: origin,
      );
    } on Exception catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Backup failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _backingUp = false);
      final f = file;
      if (f != null) {
        try {
          if (await f.exists()) await f.delete();
        } on Exception {
          // best-effort
        }
      }
    }
  }

  Future<void> _handleJsonRestore() async {
    final picked = await ref
        .read(appSessionUnlockedProvider.notifier)
        .stayUnlockedDuring(
          () => fs.openFile(
            acceptedTypeGroups: const [jsonTypeGroup],
            confirmButtonText: 'Restore',
          ),
        );
    if (picked == null || !mounted) return;

    Map<String, dynamic> parsed;
    try {
      parsed = jsonDecode(await picked.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('That is not a valid backup file.')),
        );
      }
      return;
    }
    if (parsed['app'] != 'spendsplit' || parsed['version'] != 1) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Unrecognised backup format or version.'),
          ),
        );
      }
      return;
    }
    if (!mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const HoldToConfirmDialog(),
    );
    if (confirmed != true || !mounted) return;

    // Everything is read up front: a settings write can redirect away from
    // this screen, and `ref` is unusable once the screen is disposed.
    final runner = ref.read(smsImportRunnerProvider);
    final snapshots = ref.read(snapshotServiceProvider);
    final ctrl = ref.read(appSettingsProvider.notifier);
    final session = ref.read(appSessionUnlockedProvider.notifier);
    final smsGateway = ref.read(smsGatewayProvider);
    final auth = ref.read(authRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);

    // Validated before any write so a bad value can't fail the restore
    // after the tables have already been replaced.
    final rawSettings = parsed['settings'];
    final settings = rawSettings is Map<String, dynamic> ? rawSettings : null;
    double? number(String key) {
      final value = settings?[key];
      return value is num && value.isFinite ? value.toDouble() : null;
    }

    final budget = number('monthlyExpenseBudget') ?? 0;
    final card = settings?['cardNumber'];
    // Absent in older backups, which keep the formats already on the phone.
    final List<MessagePattern>? patterns;
    try {
      patterns = (settings?['messagePatterns'] as List?)
          ?.map((p) => MessagePattern.fromJson(p as Map<String, dynamic>))
          .toList();
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('That backup file is damaged.')),
      );
      return;
    }
    final wantsLock = settings?['biometricEnabled'] == true;

    setState(() => _restoring = true);
    try {
      // Paused so an SMS import can't insert rows the table swap then drops
      // and advance the watermark past them.
      final (
        counts,
        smsTurnedOff,
        lockSkipped,
      ) = await runner.whilePaused(() async {
        final counts = await snapshots.importTables(parsed);

        if (settings != null) {
          await ctrl.setDollarAnnualLimit(number('dollarAnnualLimit') ?? 12000);
          await ctrl.setDollarLimitYear(
            number('dollarLimitYear')?.toInt() ?? DateTime.now().year,
          );
          await ctrl.setInitialBalance(number('initialBalance') ?? 0);
          await ctrl.setMonthlyExpenseBudget(budget < 0 ? 0 : budget);
          if (card is String && card.isNotEmpty) {
            await ctrl.setCardNumber(card);
          }
          if (patterns != null) await ctrl.setMessagePatterns(patterns);
          final current = number('currentAccountId')?.toInt();
          if (current != null) await ctrl.setCurrentAccountId(current);
        }

        // Permissions aren't in a backup: keep its SMS watermark only
        // when this phone already allows READ_SMS, otherwise import
        // goes off.
        final smsPermissions = await smsGateway.hasPermission();
        final smsTurnedOff = await ctrl.restoreSmsImport(
          since: number('smsImportSince')?.toInt(),
          readGranted: smsPermissions.read,
        );

        // Last, and with this session marked unlocked, so turning the lock
        // on can't redirect to /lock in the middle of the restore.
        final lockOn = wantsLock && await auth.isDeviceSupported();
        if (lockOn) session.unlock();
        await ctrl.setBiometricEnabled(lockOn);
        return (counts, smsTurnedOff, wantsLock && !lockOn);
      });

      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Restored ${counts.total} records.'
            '${smsTurnedOff ? ' SMS import is off — turn it on in Settings.' : ''}'
            '${lockSkipped ? ' Biometric lock is off — this device has no screen lock.' : ''}',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Restore failed: $e')));
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<_CsvImportResult> _importCsvContent(String content) async {
    final rows = _parseCsvRows(content);
    if (rows.isEmpty) {
      throw const FormatException('The selected file is empty.');
    }

    final header = rows.first.map((cell) => cell.trim().toLowerCase()).toList();
    final headerIndex = {for (var i = 0; i < header.length; i++) header[i]: i};
    const requiredHeaders = [
      'date',
      'type',
      'amount',
      'category',
      'source',
      'note',
    ];
    for (final column in requiredHeaders) {
      if (!headerIndex.containsKey(column)) {
        throw FormatException('Missing required "$column" column.');
      }
    }

    final transactionRepository = ref.read(transactionRepositoryProvider);
    final categoryRepository = ref.read(categoryRepositoryProvider);
    final database = ref.read(appDatabaseProvider);

    // Older CSVs have neither column: everything goes to the main account.
    final hasAccounts = headerIndex.containsKey('account');
    final accountRepository = ref.read(accountRepositoryProvider);
    final accountIdByName = {
      for (final account in await accountRepository.watchAccounts().first)
        _normalizeKey(account.name): account.id,
    };
    final accountNameById = {
      for (final entry in accountIdByName.entries) entry.value: entry.key,
    };

    final categories = await categoryRepository.getMainCategories();
    final existingTransactions = await transactionRepository.getTransactions();

    final categoryIdByName = {
      for (final category in categories)
        _normalizeKey(category.name): category.id,
    };
    final categoryNameById = {
      for (final category in categories)
        category.id: _normalizeKey(category.name),
    };
    // A count per signature, not a set: a file row only cancels against one
    // existing row, so two identical same-minute entries both survive a
    // fresh-device import.
    final existingSignatures = <String, int>{};
    for (final transaction in existingTransactions) {
      final signature = _transactionSignature(
        type: transaction.type,
        amount: transaction.amount,
        date: transaction.date,
        categoryName: transaction.categoryId == null
            ? null
            : categoryNameById[transaction.categoryId],
        source: transaction.source,
        note: transaction.note,
        account: hasAccounts ? accountNameById[accountOf(transaction)] : null,
        isTransfer: hasAccounts && transaction.isTransfer,
      );
      existingSignatures.update(signature, (n) => n + 1, ifAbsent: () => 1);
    }

    final parsedRows = <_ParsedCsvTransaction>[];
    var invalidRows = 0;
    var duplicateRows = 0;

    for (final row in rows.skip(1)) {
      if (row.every((cell) => cell.trim().isEmpty)) continue;

      final parsed = _tryParseImportRow(row, headerIndex);
      if (parsed == null) {
        invalidRows += 1;
        continue;
      }

      final signature = _transactionSignature(
        type: parsed.type,
        amount: parsed.amount,
        date: parsed.date,
        categoryName: parsed.categoryName,
        source: parsed.source,
        note: parsed.note,
        account: hasAccounts
            ? _normalizeKey(
                parsed.accountName ?? accountNameById[mainAccountId],
              )
            : null,
        isTransfer: parsed.isTransfer,
      );
      final existing = existingSignatures[signature] ?? 0;
      if (existing > 0) {
        existingSignatures[signature] = existing - 1;
        duplicateRows += 1;
        continue;
      }

      parsedRows.add(parsed);
    }

    if (parsedRows.isEmpty) {
      return _CsvImportResult(
        imported: 0,
        duplicateRows: duplicateRows,
        invalidRows: invalidRows,
        createdCategories: 0,
      );
    }

    var createdCategories = 0;
    await database.transaction(() async {
      for (final row in parsedRows) {
        int? categoryId;
        if (row.type == TransactionType.expense.dbValue &&
            row.categoryName != null &&
            row.displayCategoryName != null) {
          final normalized = row.categoryName!;
          categoryId = categoryIdByName[normalized];
          if (categoryId == null) {
            categoryId = await categoryRepository.createCategory(
              CategoriesTableCompanion.insert(
                name: row.displayCategoryName!,
                icon: 'more_horiz',
                color: 0xFF8892A7,
                isPredefined: const Value(false),
                isDollarCategory: const Value(false),
              ),
            );
            categoryIdByName[normalized] = categoryId;
            createdCategories += 1;
          }
        }

        var accountId = mainAccountId;
        final accountName = row.accountName;
        if (accountName != null) {
          final key = _normalizeKey(accountName);
          accountId = accountIdByName[key] ??= await accountRepository.create(
            name: accountName,
          );
        }

        await transactionRepository.createTransaction(
          TransactionsTableCompanion.insert(
            type: row.type,
            amount: row.amount,
            categoryId: Value(categoryId),
            source: Value(row.source),
            note: Value(row.note),
            date: row.date,
            savingsGoalId: const Value(null),
            accountId: Value(storedAccountId(accountId)),
            isTransfer: Value(row.isTransfer),
          ),
        );
      }
    });

    return _CsvImportResult(
      imported: parsedRows.length,
      duplicateRows: duplicateRows,
      invalidRows: invalidRows,
      createdCategories: createdCategories,
    );
  }

  _ParsedCsvTransaction? _tryParseImportRow(
    List<String> row,
    Map<String, int> headerIndex,
  ) {
    String cell(String name) {
      final index = headerIndex[name];
      if (index == null || index >= row.length) return '';
      return row[index].trim();
    }

    final type = _parseImportedType(cell('type'));
    if (type == null) return null;

    final amount = double.tryParse(cell('amount').replaceAll(',', ''));
    if (amount == null || amount <= 0) return null;

    final dateText = cell('date');
    DateTime? date;
    try {
      date = DateFormat('yyyy-MM-dd HH:mm').parseStrict(dateText);
    } on FormatException {
      date = DateTime.tryParse(dateText);
    }
    if (date == null) return null;

    final categoryCell = _csvUnescape(cell('category'));
    final sourceCell = _csvUnescape(cell('source'));
    final noteCell = _csvUnescape(cell('note'));
    final accountCell = _csvUnescape(cell('account'));

    return _ParsedCsvTransaction(
      type: type,
      amount: amount,
      date: date,
      categoryName: categoryCell.isEmpty ? null : _normalizeKey(categoryCell),
      displayCategoryName: categoryCell.isEmpty ? null : categoryCell,
      source: sourceCell.isEmpty ? null : sourceCell,
      note: noteCell.isEmpty ? null : noteCell,
      accountName: accountCell.isEmpty ? null : accountCell,
      isTransfer: cell('transfer').toLowerCase() == 'yes',
    );
  }

  List<List<String>> _parseCsvRows(String raw) {
    final input = raw.replaceFirst('\ufeff', '');
    final rows = <List<String>>[];
    final currentRow = <String>[];
    var currentField = StringBuffer();
    var inQuotes = false;

    void pushField() {
      currentRow.add(currentField.toString());
      currentField = StringBuffer();
    }

    void pushRow() {
      pushField();
      rows.add(List<String>.from(currentRow));
      currentRow.clear();
    }

    for (var i = 0; i < input.length; i++) {
      final char = input[i];

      if (inQuotes) {
        if (char == '"') {
          final hasEscapedQuote = i + 1 < input.length && input[i + 1] == '"';
          if (hasEscapedQuote) {
            currentField.write('"');
            i += 1;
          } else {
            inQuotes = false;
          }
        } else {
          currentField.write(char);
        }
        continue;
      }

      if (char == '"') {
        inQuotes = true;
        continue;
      }

      if (char == ',') {
        pushField();
        continue;
      }

      if (char == '\n') {
        pushRow();
        continue;
      }

      if (char == '\r') {
        final nextIsLf = i + 1 < input.length && input[i + 1] == '\n';
        if (!nextIsLf) {
          pushRow();
        }
        continue;
      }

      currentField.write(char);
    }

    if (inQuotes) {
      throw const FormatException('CSV contains an unterminated quoted field.');
    }

    final hasTrailingData =
        currentField.length > 0 || currentRow.any((field) => field.isNotEmpty);
    if (hasTrailingData) {
      pushRow();
    }

    return rows
        .where((row) => row.any((cell) => cell.trim().isNotEmpty))
        .toList();
  }

  String? _parseImportedType(String value) {
    final normalized = value.trim().toLowerCase();
    return switch (normalized) {
      'income' => TransactionType.income.dbValue,
      'expense' => TransactionType.expense.dbValue,
      'savings_deposit' ||
      'savings deposit' => TransactionType.savingsDeposit.dbValue,
      'savings_withdrawal' ||
      'savings withdrawal' => TransactionType.savingsWithdrawal.dbValue,
      _ => null,
    };
  }

  String _transactionSignature({
    required String type,
    required double amount,
    required DateTime date,
    required String? categoryName,
    required String? source,
    required String? note,
    required String? account,
    required bool isTransfer,
  }) {
    return [
      type,
      amount.toStringAsFixed(2),
      // Minute precision, matching what the CSV export writes.
      DateFormat('yyyy-MM-dd HH:mm').format(date),
      _normalizeKey(categoryName),
      _normalizeKey(source),
      _normalizeKey(note),
      _normalizeKey(account),
      isTransfer,
    ].join('|');
  }

  String _normalizeKey(String? value) => value?.trim().toLowerCase() ?? '';

  Future<File> _generateCsv(
    List<TransactionsTableData> transactions,
    Map<int, String> catMap,
    Map<int, String> accountNames,
    Directory dir,
    String timestamp,
  ) async {
    final buf = StringBuffer();
    buf.writeln('Date,Type,Amount,Category,Source,Note,Account,Transfer');

    for (final t in transactions) {
      final date = DateFormat('yyyy-MM-dd HH:mm').format(t.date);
      final type = t.type;
      final amount = t.amount.toStringAsFixed(2);
      final category = _csvEscape(catMap[t.categoryId] ?? '');
      final source = _csvEscape(t.source ?? '');
      final note = _csvEscape(t.note ?? '');
      final account = _csvEscape(accountNames[accountOf(t)] ?? '');
      final transfer = t.isTransfer ? 'yes' : '';
      buf.writeln(
        '$date,$type,$amount,$category,$source,$note,$account,$transfer',
      );
    }

    final file = File(p.join(dir.path, 'spendsplit_$timestamp.csv'));
    await file.writeAsString(buf.toString());
    return file;
  }

  /// Undoes the formula-injection guard [_csvEscape] adds on export.
  String _csvUnescape(String value) =>
      value.replaceFirst(RegExp(r"^'(?=[\t\r ]*[=+@-])"), '');

  String _csvEscape(String value) {
    final sanitized = RegExp(r'^[\t\r ]*[=+@-]').hasMatch(value)
        ? "'$value"
        : value;

    if (sanitized.contains(',') ||
        sanitized.contains('"') ||
        sanitized.contains('\n') ||
        sanitized.contains('\r')) {
      return '"${sanitized.replaceAll('"', '""')}"';
    }
    return sanitized;
  }

  Future<File> _generatePdf(
    List<TransactionsTableData> transactions,
    Map<int, String> catMap,
    Directory dir,
    String timestamp,
  ) async {
    final pdf = pw.Document();
    final dateFormat = DateFormat('MMM d, yyyy');

    // Split into chunks of 30 rows per page
    const rowsPerPage = 30;
    for (var page = 0; page < transactions.length; page += rowsPerPage) {
      final chunk = transactions.skip(page).take(rowsPerPage).toList();

      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a4,
          margin: const pw.EdgeInsets.all(32),
          build: (context) {
            return pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                if (page == 0) ...[
                  pw.Text(
                    'SpendSplit — Transaction Export',
                    style: pw.TextStyle(
                      fontSize: 20,
                      fontWeight: pw.FontWeight.bold,
                    ),
                  ),
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'Generated ${DateFormat('MMMM d, yyyy – h:mm a').format(DateTime.now())}',
                    style: const pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.grey600,
                    ),
                  ),
                  pw.Text(
                    '${transactions.length} transactions',
                    style: const pw.TextStyle(
                      fontSize: 10,
                      color: PdfColors.grey600,
                    ),
                  ),
                  pw.SizedBox(height: 16),
                ],
                pw.TableHelper.fromTextArray(
                  headerStyle: pw.TextStyle(
                    fontWeight: pw.FontWeight.bold,
                    fontSize: 9,
                  ),
                  cellStyle: const pw.TextStyle(fontSize: 9),
                  headerDecoration: const pw.BoxDecoration(
                    color: PdfColors.grey200,
                  ),
                  cellPadding: const pw.EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  headers: ['Date', 'Type', 'Amount', 'Category', 'Note'],
                  data: chunk.map((t) {
                    return [
                      dateFormat.format(t.date),
                      t.isTransfer ? 'Transfer' : _readableType(t.type),
                      '৳ ${t.amount.toStringAsFixed(2)}',
                      catMap[t.categoryId] ?? t.source ?? '—',
                      t.note ?? '',
                    ];
                  }).toList(),
                ),
              ],
            );
          },
        ),
      );
    }

    final file = File(p.join(dir.path, 'spendsplit_$timestamp.pdf'));
    await file.writeAsBytes(await pdf.save());
    return file;
  }

  String _readableType(String type) {
    return switch (type) {
      'income' => 'Income',
      'expense' => 'Expense',
      'savings_deposit' => 'Savings Deposit',
      'savings_withdrawal' => 'Savings Withdrawal',
      _ => type,
    };
  }
}

class _FormatCard extends StatelessWidget {
  const _FormatCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.accentColor,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final Color accentColor;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GestureDetector(
      onTap: onTap,
      child: Panel(
        padding: const EdgeInsets.all(20),
        child: Stack(
          children: [
            if (selected)
              Positioned(
                right: -20,
                top: -20,
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: accentColor.withValues(alpha: 0.08),
                  ),
                ),
              ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainerHighest,
                    borderRadius: BorderRadius.zero,
                    border: Border.all(
                      color: selected
                          ? accentColor.withValues(alpha: 0.5)
                          : Colors.white.withValues(alpha: 0.05),
                    ),
                  ),
                  child: Icon(icon, color: accentColor, size: 26),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
                if (selected) ...[
                  const SizedBox(height: 12),
                  Icon(LucideIcons.checkCircle, color: accentColor, size: 20),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RangeChip extends StatelessWidget {
  const _RangeChip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.surfaceContainerHighest
              : AppColors.surfaceContainer,
          borderRadius: BorderRadius.zero,
          border: Border.all(
            color: selected
                ? AppColors.textPrimary.withValues(alpha: 0.2)
                : Colors.white.withValues(alpha: 0.05),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(
                icon,
                size: 16,
                color: selected
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
              ),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              style: TextStyle(
                color: selected
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CsvImportResult {
  const _CsvImportResult({
    required this.imported,
    required this.duplicateRows,
    required this.invalidRows,
    required this.createdCategories,
  });

  final int imported;
  final int duplicateRows;
  final int invalidRows;
  final int createdCategories;
}

class _ParsedCsvTransaction {
  const _ParsedCsvTransaction({
    required this.type,
    required this.amount,
    required this.date,
    required this.categoryName,
    required this.displayCategoryName,
    required this.source,
    required this.note,
    required this.accountName,
    required this.isTransfer,
  });

  final String type;
  final double amount;
  final DateTime date;
  final String? categoryName;
  final String? displayCategoryName;
  final String? source;
  final String? note;
  final String? accountName;
  final bool isTransfer;
}

class HoldToConfirmDialog extends StatefulWidget {
  const HoldToConfirmDialog({super.key});

  @override
  State<HoldToConfirmDialog> createState() => _HoldToConfirmDialogState();
}

class _HoldToConfirmDialogState extends State<HoldToConfirmDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1500),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          Navigator.of(context).pop(true);
        }
      });

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      backgroundColor: AppColors.surfaceLight,
      title: const Text('Replace everything?'),
      // Stretch (not `width: double.infinity`): AlertDialog measures its
      // content with intrinsic widths, and an infinite one fails to lay out.
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'This wipes all current data and replaces it with the backup. '
            'It cannot be undone.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: AppColors.textSecondary,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 20),
          GestureDetector(
            onTapDown: (_) => _controller.forward(),
            onTapUp: (_) => _controller.reverse(),
            onTapCancel: () => _controller.reverse(),
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => ClipRRect(
                borderRadius: BorderRadius.zero,
                child: SizedBox(
                  height: 48,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: ColoredBox(
                          color: AppColors.spend.withValues(alpha: 0.18),
                        ),
                      ),
                      Positioned.fill(
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: _controller.value,
                          child: const ColoredBox(color: AppColors.spend),
                        ),
                      ),
                      Text(
                        'Hold to replace everything',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
