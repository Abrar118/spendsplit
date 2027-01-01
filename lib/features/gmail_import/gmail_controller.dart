import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/providers.dart';
import '../sms_import/sms_import_runner.dart';
import 'gmail_api.dart';
import 'gmail_importer.dart';

final gmailApiProvider = Provider<GmailApi>((ref) => const GmailApi());

/// Opens Google's sign-in page and returns the address it sends back to, or
/// null if the user closed it (see AppDelegate.swift).
typedef Browser = Future<String?> Function(String url, String scheme);

final gmailBrowserProvider = Provider<Browser>(
  (ref) =>
      (url, scheme) => const MethodChannel(
        'spendsplit/oauth',
      ).invokeMethod<String>('signIn', {'url': url, 'scheme': scheme}),
);

class GmailState {
  const GmailState({
    this.clientId = '',
    this.address,
    this.lastChecked,
    this.error,
  });

  final String clientId;

  /// The connected account; null when not connected.
  final String? address;
  final DateTime? lastChecked;
  final String? error;

  bool get connected => address != null;
}

class GmailController extends Notifier<GmailState> {
  static const _clientIdKey = 'gmail_client_id';
  static const _addressKey = 'gmail_address';
  // Only mail after the moment of connecting is imported.
  static const _sinceKey = 'gmail_since';
  static const _newestKey = 'gmail_newest';
  static const _seenKey = 'gmail_seen';
  static const _checkedKey = 'gmail_checked';

  /// Mail can be listed a while after its date, so each check looks this far
  /// behind the newest one it has seen.
  static const lookback = Duration(days: 3);

  Future<int>? _inFlight;

  @override
  GmailState build() => _load();

  GmailState _load({String? error}) {
    final prefs = ref.read(sharedPreferencesProvider);
    return GmailState(
      clientId: prefs.getString(_clientIdKey) ?? '',
      address: prefs.getString(_addressKey),
      lastChecked: DateTime.tryParse(prefs.getString(_checkedKey) ?? ''),
      error: error,
    );
  }

  /// Signs in. Returns false, with [GmailState.error] set, when it can't.
  Future<bool> connect(String clientId) async {
    final scheme = redirectScheme(clientId);
    final prefs = ref.read(sharedPreferencesProvider);
    if (scheme == null) {
      state = _load(
        error: 'That is not a client ID ending in .apps.googleusercontent.com',
      );
      return false;
    }
    await prefs.setString(_clientIdKey, clientId.trim());
    final api = ref.read(gmailApiProvider);
    try {
      final verifier = randomToken();
      final stateToken = randomToken(16);
      final callback = await ref.read(gmailBrowserProvider)(
        api
            .signInUrl(
              clientId: clientId,
              verifier: verifier,
              state: stateToken,
            )
            .toString(),
        scheme,
      );
      if (callback == null) {
        state = _load();
        return false;
      }
      final tokens = await api.finishSignIn(
        clientId: clientId,
        verifier: verifier,
        state: stateToken,
        callback: Uri.parse(callback),
      );
      final address = await api.emailAddress(tokens.access);
      await ref.read(secureStorageProvider).setGmailToken(tokens.refresh);
      // Reconnecting the same account carries on where it stopped.
      if (prefs.getString(_addressKey) != address ||
          prefs.getInt(_sinceKey) == null) {
        await prefs.setInt(_sinceKey, DateTime.now().millisecondsSinceEpoch);
        await prefs.remove(_newestKey);
        await prefs.remove(_seenKey);
      }
      await prefs.setString(_addressKey, address);
      state = _load();
      return true;
    } catch (error) {
      debugPrint('Gmail sign-in failed: $error');
      state = _load(error: _describe(error));
      return false;
    }
  }

  Future<void> disconnect() async {
    final storage = ref.read(secureStorageProvider);
    final token = await storage.getGmailToken();
    await storage.setGmailToken(null);
    final prefs = ref.read(sharedPreferencesProvider);
    for (final key in [_addressKey, _sinceKey, _newestKey, _seenKey]) {
      await prefs.remove(key);
    }
    await prefs.remove(_checkedKey);
    state = _load();
    if (token == null) return;
    try {
      await ref.read(gmailApiProvider).revoke(token);
    } catch (_) {
      // Offline: the token is gone from the phone either way.
    }
  }

  /// Imports new alert emails. Never throws; returns how many entries were
  /// added. A call while one is running shares its result.
  Future<int> sync() {
    if (!state.connected) return Future.value(0);
    return _inFlight ??= _sync().whenComplete(() => _inFlight = null);
  }

  Future<int> _sync() async {
    final prefs = ref.read(sharedPreferencesProvider);
    try {
      final token = await ref.read(secureStorageProvider).getGmailToken();
      if (token == null) {
        throw const GmailException('Connect again.', signInNeeded: true);
      }
      final api = ref.read(gmailApiProvider);
      final access = await api.accessToken(state.clientId, token);

      final since = prefs.getInt(_sinceKey) ?? 0;
      var newest = prefs.getInt(_newestKey) ?? since;
      final floor = max(since, newest - lookback.inMilliseconds);
      // "<id>|<received millis>" of mail already dealt with, so a deleted
      // entry stays deleted.
      final seen = {
        for (final entry in prefs.getStringList(_seenKey) ?? const <String>[])
          entry.split('|').first: int.parse(entry.split('|').last),
      };

      final ids = await api.alertIds(
        access,
        DateTime.fromMillisecondsSinceEpoch(floor),
      );
      final emails = <AlertEmail>[];
      for (final id in ids) {
        if (seen.containsKey(id)) continue;
        final email = await api.alert(access, id);
        if (email != null && email.receivedMillis >= since) emails.add(email);
      }
      emails.sort((a, b) => a.receivedMillis.compareTo(b.receivedMillis));

      // Not while a restore is replacing the tables.
      final added = await ref
          .read(smsImportRunnerProvider)
          .whilePaused(
            () => importAlertEmails(
              ref.read(appDatabaseProvider),
              emails,
              currentAccountId: ref.read(appSettingsProvider).currentAccountId,
            ),
          );

      for (final email in emails) {
        seen[email.id] = email.receivedMillis;
        newest = max(newest, email.receivedMillis);
      }
      final keepFrom = newest - lookback.inMilliseconds;
      await prefs.setInt(_newestKey, newest);
      await prefs.setStringList(_seenKey, [
        for (final MapEntry(:key, :value) in seen.entries)
          if (value >= keepFrom) '$key|$value',
      ]);
      await prefs.setString(_checkedKey, DateTime.now().toIso8601String());
      state = _load();
      return added;
    } catch (error) {
      debugPrint('Gmail check failed: $error');
      state = _load(error: _describe(error));
      return 0;
    }
  }

  String _describe(Object error) => switch (error) {
    GmailException() => error.message,
    SocketException() => 'No connection.',
    _ => 'Something went wrong. Try again.',
  };
}

final gmailProvider = NotifierProvider<GmailController, GmailState>(
  GmailController.new,
);
