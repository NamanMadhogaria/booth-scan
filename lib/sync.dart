import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:amplify_auth_cognito/amplify_auth_cognito.dart';
import 'package:amplify_flutter/amplify_flutter.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

import 'sheet_destinations.dart';
import 'store.dart';

typedef GoogleConnectionStatus = ({bool admin, bool ready, bool connected});
typedef BoothPhone = ({String id, String name});
typedef _PhoneAccess = ({String token, SheetDestination sheet});

class GoogleSheetIssue implements Exception {
  const GoogleSheetIssue(this.message);
  final String message;
}

class BadgeSync {
  BadgeSync(this.store);

  static const _endpoint = String.fromEnvironment('SHEETS_SYNC_URL');
  static const _publicEndpoint = String.fromEnvironment(
    'PUBLIC_SHEETS_SYNC_URL',
  );
  static const _publicPath = '/v6/public/sync';
  static const _publicSheet = String.fromEnvironment('PUBLIC_DEFAULT_SHEET_ID');
  static const _publicSheetName = String.fromEnvironment(
    'PUBLIC_DEFAULT_SHEET_NAME',
    defaultValue: 'Shared booth sheet',
  );
  static const _issuer = String.fromEnvironment('COGNITO_ISSUER');
  static const _client = String.fromEnvironment('COGNITO_CLIENT_ID');
  static const _redirect = 'com.boothscan.app://oauth';
  static const _scopes = ['openid', 'booth-scanner/write'];
  static const _auth = FlutterAppAuth();
  static const _storage = FlutterSecureStorage();
  static const _phoneStorage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  static const _refreshKey = 'booth-scan-refresh-token';
  static const _phoneKey = 'booth-scan-phone-access';
  static const _phoneDraftKey = 'booth-scan-phone-draft';
  static Future<void>? _authSetup;
  final BadgeStore store;
  String? _accessToken;
  DateTime? _expires;
  bool _refreshNativeToken = false;

  static Uri? get _publicUri {
    final endpoint = Uri.tryParse(_publicEndpoint);
    if (kIsWeb && _publicEndpoint == _publicPath) {
      return Uri.base.resolve(_publicPath);
    }
    return endpoint?.scheme == 'https' &&
            endpoint?.host.isNotEmpty == true &&
            endpoint?.path == _publicPath
        ? endpoint
        : null;
  }

  bool get publicUploads => _publicUri != null;

  bool get configured => publicUploads || _organizerConfigured;

  SheetDestination? get defaultPublicSheet =>
      SheetDestination.isValidId(_publicSheet)
      ? const SheetDestination(_publicSheet, _publicSheetName)
      : null;

  bool get _organizerConfigured =>
      [
        _endpoint,
        _issuer,
      ].every((value) => Uri.tryParse(value)?.scheme == 'https') &&
      Uri.tryParse(_endpoint)?.path.endsWith('/v2/scans') == true &&
      _pool.contains('_') &&
      _client.isNotEmpty;

  String get _pool => Uri.tryParse(_issuer)?.pathSegments.lastOrNull ?? '';

  bool get _tokenValid =>
      _accessToken != null &&
      (_expires?.isAfter(DateTime.now().add(const Duration(minutes: 1))) ??
          false);

  Future<void> _configureAuth() async {
    await Amplify.addPlugin(AmplifyAuthCognito());
    await Amplify.configure(
      jsonEncode({
        'version': '1.4',
        'auth': {
          'aws_region': _pool.split('_').first,
          'user_pool_id': _pool,
          'user_pool_client_id': _client,
        },
      }),
    );
  }

  Future<void> _ensureAuth() => _authSetup ??= _configureAuth();

  Future<SignInResult> signIn(String email, String password) async {
    await _ensureAuth();
    return Amplify.Auth.signIn(
      username: email,
      password: password,
      options: const SignInOptions(
        pluginOptions: CognitoSignInPluginOptions(
          authFlowType: AuthenticationFlowType.userSrpAuth,
        ),
      ),
    );
  }

  Future<SignInResult> setNewPassword(String password) =>
      Amplify.Auth.confirmSignIn(confirmationValue: password);

  Future<_PhoneAccess?> _phoneAccess() async {
    final stored = await _phoneStorage.read(key: _phoneKey);
    if (stored == null) return null;
    if (jsonDecode(stored) case {
      'token': final String token,
      'spreadsheetId': final String id,
    } when SheetDestination.isValidId(id)) {
      return (token: token, sheet: SheetDestination(id, 'Shared booth sheet'));
    }
    return null;
  }

  Future<SheetDestination?> assignedSheet() async =>
      (await _phoneAccess())?.sheet;

  Future<void> checkPhoneAccess() async {
    final phone = await _phoneAccess();
    if (phone == null) {
      throw const GoogleSheetIssue('Ask the organizer to set up this phone.');
    }
    final result = await _post('/v4/device/status', phone.token, const {});
    if (result.statusCode == 401) {
      throw const GoogleSheetIssue(
        'Phone access was removed. Ask the organizer to set up this phone again.',
      );
    }
    if (result.statusCode != 200) {
      throw const GoogleSheetIssue('Could not check phone access. Try again.');
    }
  }

  Future<SheetDestination> setUpPhone(String name) async {
    String? draft = await _phoneStorage.read(key: _phoneDraftKey);
    if (draft == null) {
      final random = Random.secure();
      final secret = base64UrlEncode(
        List<int>.generate(32, (_) => random.nextInt(256)),
      ).replaceAll('=', '');
      draft = '${const Uuid().v4()}.$secret';
      await _phoneStorage.write(key: _phoneDraftKey, value: draft);
    }
    final [id, secret] = draft.split('.');
    final oldId = (await _phoneAccess())?.token.split('.').first;
    final result = await _googlePost('/v4/organizer/devices', {
      'action': 'setup',
      'id': id,
      'name': name,
      'tokenHash': sha256.convert(utf8.encode(secret)).toString(),
      if (oldId != null && oldId != id) 'replaces': oldId,
    });
    final spreadsheetId = result['spreadsheetId'];
    if (spreadsheetId is! String ||
        !SheetDestination.isValidId(spreadsheetId)) {
      throw const GoogleSheetIssue(
        'Could not confirm the shared sheet. Try again.',
      );
    }
    final signOut = await Amplify.Auth.signOut();
    if (signOut is! CognitoSignOutResult || !signOut.signedOutLocally) {
      throw const GoogleSheetIssue(
        'Could not clear organizer sign-in. Try setup again before handing over this phone.',
      );
    }
    await _storage.delete(key: _refreshKey);
    _accessToken = null;
    _expires = null;
    await _phoneStorage.write(
      key: _phoneKey,
      value: jsonEncode({'token': draft, 'spreadsheetId': spreadsheetId}),
    );
    await _phoneStorage.delete(key: _phoneDraftKey);
    return SheetDestination(spreadsheetId, 'Shared booth sheet');
  }

  Future<List<BoothPhone>> boothPhones() async {
    final result = await _googlePost('/v4/organizer/devices', {
      'action': 'list',
    });
    return [
      for (final item in result['phones'] as List)
        if (item case {'id': final String id, 'name': final String name})
          (id: id, name: name),
    ];
  }

  Future<void> revokePhone(String id) async {
    await _googlePost('/v4/organizer/devices', {'action': 'revoke', 'id': id});
  }

  Future<String?> _token() async {
    await _ensureAuth();
    final plugin = Amplify.Auth.getPlugin(AmplifyAuthCognito.pluginKey);
    final session = await plugin.fetchAuthSession(
      options: FetchAuthSessionOptions(forceRefresh: _refreshNativeToken),
    );
    _refreshNativeToken = false;
    if (session.isSignedIn) {
      return session.userPoolTokensResult.value.accessToken.raw;
    }
    if (_tokenValid) return _accessToken;
    final refresh = await _storage.read(key: _refreshKey);
    if (refresh == null) return null;
    final response = await _auth.token(
      TokenRequest(
        _client,
        _redirect,
        issuer: _issuer,
        refreshToken: refresh,
        scopes: _scopes,
      ),
    );
    if (response.refreshToken != null) {
      await _storage.write(key: _refreshKey, value: response.refreshToken);
    }
    _accessToken = response.accessToken;
    _expires = response.accessTokenExpirationDateTime;
    return _accessToken;
  }

  Future<Map<String, dynamic>> _googlePost(
    String path, [
    Map<String, Object?> data = const {},
  ]) async {
    if (!_organizerConfigured) {
      throw const GoogleSheetIssue('Google Sheets setup is required.');
    }
    final token = await _token();
    if (token == null) {
      throw const GoogleSheetIssue('Sign in to your booth account first.');
    }
    final response = await _post(path, token, data);
    if (response.statusCode == 401) {
      _accessToken = null;
      _refreshNativeToken = true;
      throw const GoogleSheetIssue('Sign in to your booth account again.');
    }
    if (response.statusCode == 403) {
      throw const GoogleSheetIssue('A sheet administrator can do this.');
    }
    final result = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode != 200) {
      throw GoogleSheetIssue(
        result['error'] as String? ??
            'Google Sheets is unavailable. Try again.',
      );
    }
    return result;
  }

  Future<http.Response> _post(
    String path,
    String? token,
    Map<String, Object?> data,
  ) => http
      .post(
        path == _publicPath
            ? _publicUri!
            : Uri.parse(_endpoint).replace(path: path, query: null),
        headers: {
          if (token != null) 'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(data),
      )
      .timeout(const Duration(seconds: 28));

  Future<String> inviteBoothMember(String email) async {
    final result = await _googlePost('/v3/booth/invite', {'email': email});
    return result['message'] as String;
  }

  Future<GoogleConnectionStatus> googleStatus() async {
    final result = await _googlePost('/v3/google/status');
    return (
      admin: result['admin'] == true,
      ready: result['ready'] == true,
      connected: result['connected'] == true,
    );
  }

  Future<Uri> connectGoogle() async {
    final result = await _googlePost('/v3/google/authorize');
    final url = Uri.tryParse(result['authorizationUrl'] as String? ?? '');
    if (url == null ||
        url.scheme != 'https' ||
        url.host != 'accounts.google.com' ||
        url.path != '/o/oauth2/v2/auth') {
      throw const GoogleSheetIssue('Could not open Google approval.');
    }
    return url;
  }

  Future<SheetDestination> createGoogleSheet(
    String title,
    String requestId,
  ) async {
    final result = await _googlePost('/v3/sheets/create', {
      'title': title,
      'requestId': requestId,
    });
    final id = result['id'];
    final name = result['name'];
    if (id is! String || !SheetDestination.isValidId(id) || name is! String) {
      throw const GoogleSheetIssue(
        'Could not confirm the new sheet. Try again.',
      );
    }
    return SheetDestination(id, name);
  }

  Future<String> sync() async {
    if (!configured) return 'Google Sheets sync is awaiting setup.';
    if (publicUploads) return _syncPublicChanges();
    final phone = await _phoneAccess();
    final destination =
        phone?.sheet ?? (await const SheetDestinationStore().load()).selected;
    if (destination == null) {
      return 'Ask the organizer to set up this phone or select a Google Sheet.';
    }
    var pending = await store.list(pendingOnly: true, limit: 10);
    if (pending.isEmpty) return 'All scans synced.';
    final token = phone?.token ?? await _token();
    if (token == null) {
      return 'Ask the organizer to set up this phone for sync.';
    }
    while (pending.isNotEmpty) {
      final route = phone == null ? '/v2/scans' : '/v4/device/scans';
      final response = await _post(route, token, {
        if (phone == null) 'spreadsheetId': destination.id,
        'scans': pending.map((badge) => badge.toUpload()).toList(),
      });
      if (response.statusCode == 401 || response.statusCode == 403) {
        if (phone != null) {
          return 'Phone access was removed. Ask the organizer to set up this phone again.';
        }
        _accessToken = null;
        _refreshNativeToken = response.statusCode == 401;
        return 'Sign in again to sync your saved scans.';
      }
      if (response.statusCode == 429) {
        return 'The shared sheet is busy. Your scans are saved. Try syncing again shortly.';
      }
      if (response.statusCode != 200) {
        final error = _uploadError(response.body);
        if (error != null) return error;
        return 'Sync unavailable. Scans remain saved on this phone.';
      }
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final submitted = pending.map((badge) => badge.id).toSet();
      final confirmed = (decoded['synced'] as List)
          .whereType<String>()
          .toSet()
          .intersection(submitted);
      await store.markSynced(confirmed);
      if (confirmed.length != pending.length) {
        return 'Some scans are still waiting to sync.';
      }
      pending = await store.list(pendingOnly: true, limit: 10);
    }
    return 'All scans synced.';
  }

  Future<SheetDestination> approveSheetLink(SheetDestination sheet) async {
    final result = await _post(_publicPath, null, {
      'action': 'sheet',
      'spreadsheetId': sheet.id,
    });
    if (result.statusCode != 200) {
      throw GoogleSheetIssue(
        _uploadError(result.body) ??
            'Could not verify this sheet. Check your connection and try again.',
      );
    }
    final data = jsonDecode(result.body) as Map<String, dynamic>;
    final name = data['name'];
    return SheetDestination(
      sheet.id,
      name is String && name.isNotEmpty ? name : sheet.name,
    );
  }

  Future<String> _syncPublicChanges() async {
    final destinations = await const SheetDestinationStore().load(
      defaultSheet: defaultPublicSheet,
    );
    while (true) {
      final change = await store.nextBadgeChange(destinations.selectedId);
      if (change == null) {
        return await store.pendingCount() == 0
            ? 'All badge changes synced.'
            : 'Select a Google Sheet for your pending badges.';
      }
      final result = await _post(_publicPath, null, {
        'action': change.deleted ? 'delete' : 'upsert',
        'spreadsheetId': change.sheetId,
        'editKey': change.editKey,
        'revision': change.revision,
        'scan': change.scan,
      });
      if (result.statusCode == 429) {
        return 'The shared sheet is busy. Your changes are saved. Try syncing again shortly.';
      }
      if (result.statusCode != 200) {
        return _uploadError(result.body) ??
            'Sync unavailable. Your badge changes remain saved on this phone.';
      }
      final confirmation = jsonDecode(result.body) as Map<String, dynamic>;
      if (confirmation['revision'] != change.revision) {
        return 'Could not confirm the badge change. Try syncing again.';
      }
      await store.confirmBadgeChange(change);
    }
  }

  String? _uploadError(String body) {
    try {
      final result = jsonDecode(body);
      return switch (result) {
        {'error': 'Destination sheet is not approved'} =>
          'This sheet is awaiting booth approval. Select an approved sheet.',
        {
          'error': 'Destination sheet needs editor access for the sync service',
        } =>
          'This sheet needs to be shared with the Booth Scan sync account as an editor.',
        {'error': 'Google Sheets integration is awaiting setup'} =>
          'Google Sheets setup is incomplete. Ask the booth owner to connect it.',
        {'error': 'Public sync is paused'} =>
          'Shared sheet sync is paused. Your scans are saved on this phone.',
        {'error': 'The original sheet row moved'} =>
          'A row moved in Google Sheets. Restore the original row order before retrying.',
        {'error': 'This phone cannot change that upload'} =>
          'This upload is from an older build or another phone. Update that row in Google Sheets.',
        {'error': 'Badge sync is in progress'} =>
          'The badge change is still syncing. Try again shortly.',
        {'error': 'A scan could not be assigned to the shared sheet'} =>
          'A scan conflicts with an existing upload. Check the saved scans before retrying.',
        {'error': 'A scan in this batch belongs to another sheet'} =>
          'An upload was started for another sheet. Select that sheet to retry.',
        _ => null,
      };
    } on FormatException {
      return null;
    }
  }
}
