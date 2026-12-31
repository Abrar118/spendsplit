import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'gmail_importer.dart';
import 'trust_email_parser.dart';

const gmailScope = 'https://www.googleapis.com/auth/gmail.readonly';

/// Sends one request and returns the status and body.
typedef HttpSend =
    Future<(int, String)> Function(
      String method,
      Uri url, {
      Map<String, String> headers,
      String? body,
    });

Future<(int, String)> sendHttps(
  String method,
  Uri url, {
  Map<String, String> headers = const {},
  String? body,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.openUrl(method, url);
    headers.forEach(request.headers.set);
    if (body != null) request.write(body);
    final response = await request.close().timeout(const Duration(seconds: 30));
    final text = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(seconds: 30));
    return (response.statusCode, text);
  } finally {
    client.close(force: true);
  }
}

/// A problem the user can read.
class GmailException implements Exception {
  const GmailException(this.message, {this.signInNeeded = false});

  final String message;
  final bool signInNeeded;

  @override
  String toString() => message;
}

/// `123-abc.apps.googleusercontent.com` to
/// `com.googleusercontent.apps.123-abc`: the address scheme Google sends the
/// sign-in back to. Null when [clientId] isn't an iOS client ID.
String? redirectScheme(String clientId) {
  const suffix = '.apps.googleusercontent.com';
  final id = clientId.trim();
  if (!id.endsWith(suffix) || id.length == suffix.length) return null;
  final name = id.substring(0, id.length - suffix.length);
  if (!RegExp(r'^[\w.-]+$').hasMatch(name)) return null;
  return 'com.googleusercontent.apps.$name';
}

String randomToken([int bytes = 32]) {
  final random = Random.secure();
  return base64UrlEncode(
    List.generate(bytes, (_) => random.nextInt(256)),
  ).replaceAll('=', '');
}

/// Google's OAuth and the two Gmail calls the importer needs.
class GmailApi {
  const GmailApi({this.send = sendHttps});

  final HttpSend send;

  static const _tokenUrl = 'https://oauth2.googleapis.com/token';
  static const _gmail = 'https://gmail.googleapis.com/gmail/v1/users/me';

  Uri signInUrl({
    required String clientId,
    required String verifier,
    required String state,
  }) => Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
    'client_id': clientId.trim(),
    'redirect_uri': _redirectUri(clientId),
    'response_type': 'code',
    'scope': gmailScope,
    'state': state,
    'code_challenge': base64UrlEncode(
      sha256.convert(ascii.encode(verifier)).bytes,
    ).replaceAll('=', ''),
    'code_challenge_method': 'S256',
  });

  /// Trades the address Google returned to for tokens.
  Future<({String refresh, String access})> finishSignIn({
    required String clientId,
    required String verifier,
    required String state,
    required Uri callback,
  }) async {
    final code = callback.queryParameters['code'];
    if (callback.queryParameters['state'] != state || code == null) {
      throw const GmailException('Google sign-in was not completed.');
    }
    final json = await _token({
      'client_id': clientId.trim(),
      'code': code,
      'code_verifier': verifier,
      'grant_type': 'authorization_code',
      'redirect_uri': _redirectUri(clientId),
    });
    final refresh = json['refresh_token'];
    final access = json['access_token'];
    final scopes = (json['scope'] as String? ?? '').split(' ');
    if (refresh is! String || access is! String) {
      throw const GmailException('Google did not return a sign-in.');
    }
    if (!scopes.contains(gmailScope)) {
      throw const GmailException(
        'Gmail access was not ticked on the Google screen.',
      );
    }
    return (refresh: refresh, access: access);
  }

  Future<String> accessToken(String clientId, String refresh) async {
    final json = await _token({
      'client_id': clientId.trim(),
      'refresh_token': refresh,
      'grant_type': 'refresh_token',
    });
    return json['access_token'] as String;
  }

  Future<void> revoke(String token) async {
    await send(
      'POST',
      Uri.parse('https://oauth2.googleapis.com/revoke'),
      headers: const {'content-type': 'application/x-www-form-urlencoded'},
      body: Uri(queryParameters: {'token': token}).query,
    );
  }

  Future<String> emailAddress(String access) async =>
      (await _get(access, Uri.parse('$_gmail/profile')))['emailAddress']
          as String;

  /// Ids of the bank's alert emails received after [after].
  Future<List<String>> alertIds(String access, DateTime after) async {
    final ids = <String>[];
    String? page;
    do {
      final json = await _get(
        access,
        Uri.parse('$_gmail/messages').replace(
          queryParameters: {
            'q':
                'from:$trustAlertSender subject:"$trustAlertSubject" '
                'after:${after.millisecondsSinceEpoch ~/ 1000}',
            'maxResults': '100',
            'pageToken': ?page,
          },
        ),
      );
      for (final m in (json['messages'] as List?) ?? const []) {
        ids.add((m as Map)['id'] as String);
      }
      page = json['nextPageToken'] as String?;
    } while (page != null);
    return ids;
  }

  /// Null when the message isn't from the bank's alert address after all.
  Future<AlertEmail?> alert(String access, String id) async {
    final json = await _get(
      access,
      Uri.parse(
        '$_gmail/messages/$id',
      ).replace(queryParameters: {'format': 'full'}),
    );
    final payload = json['payload'] as Map<String, dynamic>;
    final from = [
      for (final h in (payload['headers'] as List?) ?? const [])
        if ((h as Map)['name'].toString().toLowerCase() == 'from')
          h['value'].toString().toLowerCase(),
    ].join();
    final address = RegExp(r'<([^<>]*)>\s*$').firstMatch(from)?.group(1);
    if ((address ?? from).trim() != trustAlertSender) return null;

    final plain = _part(payload, 'text/plain');
    final html = _part(payload, 'text/html');
    return AlertEmail(
      id: id,
      receivedMillis: int.parse(json['internalDate'] as String),
      text: html != null ? htmlToText(html) : plain ?? '',
    );
  }

  String _redirectUri(String clientId) =>
      '${redirectScheme(clientId)}:/oauth2redirect';

  String? _part(Map<String, dynamic> part, String type) {
    final data = (part['body'] as Map?)?['data'];
    if (part['mimeType'] == type && data is String) {
      return utf8.decode(
        base64Url.decode(base64Url.normalize(data)),
        allowMalformed: true,
      );
    }
    for (final child in (part['parts'] as List?) ?? const []) {
      final found = _part(child as Map<String, dynamic>, type);
      if (found != null) return found;
    }
    return null;
  }

  Future<Map<String, dynamic>> _token(Map<String, String> fields) async {
    final (status, body) = await send(
      'POST',
      Uri.parse(_tokenUrl),
      headers: const {'content-type': 'application/x-www-form-urlencoded'},
      body: Uri(queryParameters: fields).query,
    );
    if (status == 200) return jsonDecode(body) as Map<String, dynamic>;
    if (body.contains('invalid_grant')) {
      throw const GmailException(
        'Google sign-in expired. Connect again.',
        signInNeeded: true,
      );
    }
    throw GmailException('Google sign-in failed ($status).');
  }

  Future<Map<String, dynamic>> _get(String access, Uri url) async {
    final (status, body) = await send(
      'GET',
      url,
      headers: {'authorization': 'Bearer $access'},
    );
    if (status == 200) return jsonDecode(body) as Map<String, dynamic>;
    if (status == 403 && body.contains('SERVICE_DISABLED')) {
      throw const GmailException(
        'Turn on the Gmail API in your Google project, then try again.',
      );
    }
    throw GmailException('Gmail did not answer ($status).');
  }
}
