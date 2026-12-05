import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/models/models.dart';

class ServerPreset {
  final String label;
  final String subtitle;
  final String url;

  const ServerPreset({
    required this.label,
    required this.subtitle,
    required this.url,
  });
}

class AppConfigStore {
  static const _kServerUrl = 'finlog.server_url';
  static const _kCachedUser = 'finlog.cached_user';
  static const _kCachedPlan = 'finlog.cached_plan';
  static const _kLastSyncAt = 'finlog.last_sync_at';
  static const _kSyncCursor = 'finlog.sync_cursor';
  static const _kAccessTokenFallback = 'finlog.access_token_fb';
  static const _kRefreshTokenFallback = 'finlog.refresh_token_fb';

  static const _kSecureAccess = 'finlog_access_token';
  static const _kSecureRefresh = 'finlog_refresh_token';

  static const List<ServerPreset> presets = [
    ServerPreset(
      label: 'Wi-Fi / LAN (Physical Phone)',
      subtitle: 'Connect to PC Docker stack over local Wi-Fi',
      url: 'http://192.168.0.111:3000/api',
    ),
    ServerPreset(
      label: 'Android Emulator (Docker :3000)',
      subtitle: 'Host loopback via 10.0.2.2 → Docker web/api',
      url: 'http://10.0.2.2:3000/api',
    ),
    ServerPreset(
      label: 'Android Emulator (Dev :4000)',
      subtitle: 'Host loopback via 10.0.2.2 → npm run dev',
      url: 'http://10.0.2.2:4000/api',
    ),
    ServerPreset(
      label: 'Localhost / USB adb reverse (:3000)',
      subtitle: 'Desktop app or USB cable with adb reverse tcp:3000 tcp:3000',
      url: 'http://localhost:3000/api',
    ),
  ];

  final SharedPreferences _prefs;
  final FlutterSecureStorage _secure;

  AppConfigStore(this._prefs) : _secure = const FlutterSecureStorage();

  static String defaultServerUrl() {
    if (!kIsWeb && Platform.isAndroid) {
      return 'http://192.168.0.111:3000/api';
    }
    return 'http://localhost:3000/api';
  }

  static String normalizeApiUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return defaultServerUrl();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    if (!trimmed.endsWith('/api')) {
      trimmed = '$trimmed/api';
    }
    return trimmed;
  }

  String get serverUrl => _prefs.getString(_kServerUrl) ?? defaultServerUrl();

  Future<void> setServerUrl(String url) async {
    await _prefs.setString(_kServerUrl, normalizeApiUrl(url));
  }

  DateTime? get lastSyncAt {
    final raw = _prefs.getString(_kLastSyncAt);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> setLastSyncAt(DateTime? time) async {
    if (time == null) {
      await _prefs.remove(_kLastSyncAt);
    } else {
      await _prefs.setString(_kLastSyncAt, time.toIso8601String());
    }
  }

  String? get syncCursor => _prefs.getString(_kSyncCursor);

  Future<void> setSyncCursor(String? cursor) async {
    if (cursor == null || cursor.isEmpty) {
      await _prefs.remove(_kSyncCursor);
    } else {
      await _prefs.setString(_kSyncCursor, cursor);
    }
  }

  AppUser? get cachedUser {
    final raw = _prefs.getString(_kCachedUser);
    if (raw == null || raw.isEmpty) return null;
    try {
      return AppUser.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> setCachedUser(AppUser? user) async {
    if (user == null) {
      await _prefs.remove(_kCachedUser);
    } else {
      await _prefs.setString(_kCachedUser, jsonEncode(user.toJson()));
    }
  }

  PlanInfo? get cachedPlan {
    final raw = _prefs.getString(_kCachedPlan);
    if (raw == null || raw.isEmpty) return null;
    try {
      return PlanInfo.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> setCachedPlan(PlanInfo? plan) async {
    if (plan == null) {
      await _prefs.remove(_kCachedPlan);
    } else {
      await _prefs.setString(_kCachedPlan, jsonEncode(plan.toJson()));
    }
  }

  Future<String?> getAccessToken() async {
    try {
      final v = await _secure.read(key: _kSecureAccess);
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {
      // Fallback on desktop/test environments where keychain is unavailable.
    }
    return _prefs.getString(_kAccessTokenFallback);
  }

  Future<String?> getRefreshToken() async {
    try {
      final v = await _secure.read(key: _kSecureRefresh);
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {}
    return _prefs.getString(_kRefreshTokenFallback);
  }

  Future<void> saveTokens({
    required String? accessToken,
    required String? refreshToken,
  }) async {
    if (accessToken != null) {
      await _prefs.setString(_kAccessTokenFallback, accessToken);
      try {
        await _secure.write(key: _kSecureAccess, value: accessToken);
      } catch (_) {}
    }
    if (refreshToken != null) {
      await _prefs.setString(_kRefreshTokenFallback, refreshToken);
      try {
        await _secure.write(key: _kSecureRefresh, value: refreshToken);
      } catch (_) {}
    }
  }

  Future<void> clearSession() async {
    await _prefs.remove(_kCachedUser);
    await _prefs.remove(_kCachedPlan);
    await _prefs.remove(_kLastSyncAt);
    await _prefs.remove(_kSyncCursor);
    await _prefs.remove(_kAccessTokenFallback);
    await _prefs.remove(_kRefreshTokenFallback);
    try {
      await _secure.delete(key: _kSecureAccess);
      await _secure.delete(key: _kSecureRefresh);
    } catch (_) {}
  }
}

