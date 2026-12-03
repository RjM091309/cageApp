import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/api_config.dart';
import 'web_token_store_stub.dart' if (dart.library.js_interop) 'web_token_store_web.dart' as web_token;

/// Secure-storage key for the token the Android background notification task uses
/// (see background_notification_task.dart). Written on login, deleted on logout.
const backgroundAuthTokenKey = 'bg_auth_token';

class AuthUser {
  final String username;
  final String firstname;
  final String lastname;
  final int userId;
  final int permissions;
  final String role;

  const AuthUser({
    required this.username,
    required this.firstname,
    required this.lastname,
    required this.userId,
    required this.permissions,
    this.role = 'User',
  });

  String get displayName {
    if (firstname.isNotEmpty || lastname.isNotEmpty) {
      return '$firstname $lastname'.trim();
    }
    return username;
  }
}

class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  static const _keyToken = 'auth_token';
  static const _keyUser = 'auth_user';
  static const _keyRememberMe = 'remember_me';
  static const _keySavedUsername = 'saved_username';
  static const _keySavedPassword = 'saved_password';
  static const _keyFingerprintEnabled = 'fingerprint_enabled';
  static const _keyNotificationsEnabled = 'notifications_enabled';

  /// The saved password lives only in the platform's encrypted store (Android Keystore,
  /// iOS Keychain), never in SharedPreferences. On web it is never saved at all: browser
  /// storage is readable by anyone with access to the browser, so "Remember me" there
  /// only remembers the username.
  static const _secureStorage = FlutterSecureStorage();
  bool _migratedLegacyStorage = false;

  /// Older builds kept the password in plain text in SharedPreferences ([_keySavedPassword])
  /// and, on web, the token in localStorage ([_keyToken]). Move the password into secure
  /// storage (mobile) and wipe both plain-text copies. Runs once per app start.
  Future<void> _migrateLegacyStorage() async {
    if (_migratedLegacyStorage) return;
    _migratedLegacyStorage = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyToken);
    final legacy = prefs.getString(_keySavedPassword);
    if (legacy == null) return;
    if (!kIsWeb && legacy.isNotEmpty) {
      try {
        await _secureStorage.write(key: _keySavedPassword, value: legacy);
      } catch (_) {
        // If secure storage fails the user just types the password again.
      }
    }
    await prefs.remove(_keySavedPassword);
  }

  /// Memory-only on mobile so that when the app is killed, session is expired (back to login +
  /// fingerprint). On web it is mirrored to sessionStorage (cleared when the tab closes) so a
  /// page refresh doesn't force a re-login. The server also expires tokens after 7 idle days.
  String? _token;

  /// True when the last [login] was refused because the account isn't an admin (HTTP 403).
  bool lastLoginForbidden = false;

  final StreamController<void> _sessionExpired = StreamController<void>.broadcast();

  /// Fires when the server rejects our token (expired, revoked or not an admin):
  /// the app should go back to the login screen.
  Stream<void> get onSessionExpired => _sessionExpired.stream;

  /// Returns current token or null.
  Future<String?> getToken() async {
    await _migrateLegacyStorage();
    if (_token != null) return _token;
    if (kIsWeb) {
      _token = web_token.readWebToken();
    }
    return _token;
  }

  /// Headers for an authenticated API call (empty when not logged in).
  Future<Map<String, String>> authHeaders() async {
    final token = await getToken();
    return {
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  /// Called by the API client when the server answers 401 to a request that carried a token.
  Future<void> handleUnauthorized() async {
    if (_token == null) return;
    await logout();
    _sessionExpired.add(null);
  }

  /// Returns stored user or null.
  Future<AuthUser?> getStoredUser() async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString(_keyUser);
    if (json == null || json.isEmpty) return null;
    try {
      final map = Map<String, dynamic>.from(jsonDecode(json) as Map);
      return AuthUser(
        username: map['username']?.toString() ?? '',
        firstname: map['firstname']?.toString() ?? '',
        lastname: map['lastname']?.toString() ?? '',
        userId: _int(map['user_id']),
        permissions: _int(map['permissions']),
        role: map['role']?.toString().trim() ?? 'User',
      );
    } catch (_) {
      return null;
    }
  }

  /// Login with username and password. On success saves token and user, returns AuthUser.
  Future<AuthUser?> login({required String username, required String password}) async {
    lastLoginForbidden = false;
    try {
      final res = await http.post(
        Uri.parse(loginApiUrl),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'username': username.trim(), 'password': password}),
      );
      if (res.statusCode == 403) {
        lastLoginForbidden = true;
        return null;
      }
      final json = _parseJson(res.body);
      if (json == null) return null;
      final success = json['success'] == true;
      if (!success) return null;
      final token = json['token']?.toString();
      final userMap = json['user'];
      if (token == null || token.isEmpty || userMap is! Map) return null;
      final user = AuthUser(
        username: (userMap['username'] ?? '').toString(),
        firstname: (userMap['firstname'] ?? '').toString(),
        lastname: (userMap['lastname'] ?? '').toString(),
        userId: _int(userMap['user_id']),
        permissions: _int(userMap['permissions']),
        role: (userMap['role']?.toString() ?? '').trim().isEmpty ? 'User' : (userMap['role']?.toString() ?? 'User').trim(),
      );
      _token = token;
      if (kIsWeb) {
        web_token.writeWebToken(token);
      } else {
        try {
          await _secureStorage.write(key: backgroundAuthTokenKey, value: token);
        } catch (_) {}
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyUser, jsonEncode({
        'username': user.username,
        'firstname': user.firstname,
        'lastname': user.lastname,
        'user_id': user.userId,
        'permissions': user.permissions,
        'role': user.role,
      }));
      return user;
    } catch (_) {
      return null;
    }
  }

  /// Clear stored auth (logout).
  Future<void> logout() async {
    _token = null;
    if (kIsWeb) {
      web_token.clearWebToken();
    } else {
      try {
        await _secureStorage.delete(key: backgroundAuthTokenKey);
      } catch (_) {}
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyToken);
    await prefs.remove(_keyUser);
  }

  /// Save login (remember me). Call after successful login when user checked Remember me.
  /// The username goes to SharedPreferences; the password goes to encrypted secure storage
  /// on mobile and is not saved on web.
  Future<void> saveRememberMe({required String username, required String password}) async {
    await _migrateLegacyStorage();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyRememberMe, true);
    await prefs.setString(_keySavedUsername, username);
    if (kIsWeb) return;
    try {
      await _secureStorage.write(key: _keySavedPassword, value: password);
    } catch (_) {
      // Secure storage unavailable: don't fall back to plain text.
    }
  }

  /// Clear saved login. Call when user unchecks Remember me or logs in with Remember me off.
  Future<void> clearRememberMe() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyRememberMe, false);
    await prefs.remove(_keySavedUsername);
    await prefs.remove(_keySavedPassword);
    if (!kIsWeb) {
      try {
        await _secureStorage.delete(key: _keySavedPassword);
      } catch (_) {}
    }
    await clearFingerprintEnabled();
  }

  /// Whether "Remember me" was last enabled.
  Future<bool> getRememberMe() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyRememberMe) ?? false;
  }

  /// Saved username when Remember me was on. Empty if none.
  Future<String> getSavedUsername() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_keySavedUsername) ?? '';
  }

  /// Saved password when Remember me was on (mobile only). Empty if none, and always empty on web.
  Future<String> getSavedPassword() async {
    await _migrateLegacyStorage();
    if (kIsWeb) return '';
    try {
      return await _secureStorage.read(key: _keySavedPassword) ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Whether fingerprint login was enabled by the user.
  Future<bool> getFingerprintEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyFingerprintEnabled) ?? false;
  }

  /// Enable or disable fingerprint login. Only meaningful when Remember me has credentials saved.
  Future<void> setFingerprintEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyFingerprintEnabled, enabled);
  }

  /// Clear fingerprint preference (e.g. when clearing remember me).
  Future<void> clearFingerprintEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyFingerprintEnabled);
  }

  /// Whether the user wants to receive notifications. Defaults to true.
  Future<bool> getNotificationsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keyNotificationsEnabled) ?? true;
  }

  /// Enable or disable receiving notifications (toasts, etc.).
  Future<void> setNotificationsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyNotificationsEnabled, enabled);
  }

  int _int(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString()) ?? 0;
  }

  Map<String, dynamic>? _parseJson(String body) {
    try {
      if (body.isEmpty) return null;
      return Map<String, dynamic>.from(jsonDecode(body) as Map);
    } catch (_) {
      return null;
    }
  }
}
