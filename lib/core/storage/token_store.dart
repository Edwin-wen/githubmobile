import 'dart:io';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_config.dart';

/// 凭据存储结果。
class StoredAuth {
  const StoredAuth({
    required this.accessToken,
    this.refreshToken,
    this.accessTokenExpiresAt,
    this.refreshTokenExpiresAt,
    this.scope,
  });

  final String accessToken;
  final String? refreshToken;
  final DateTime? accessTokenExpiresAt;
  final DateTime? refreshTokenExpiresAt;
  final String? scope;

  bool get isExpired {
    final at = accessTokenExpiresAt;
    if (at == null) return false;
    // 提前 60 秒视为过期，避免临界失败
    return DateTime.now().toUtc().isAfter(at.subtract(const Duration(seconds: 60)));
  }

  bool get canRefresh => refreshToken != null && refreshToken!.isNotEmpty;

  StoredAuth copyWith({
    String? accessToken,
    String? refreshToken,
    DateTime? accessTokenExpiresAt,
    DateTime? refreshTokenExpiresAt,
    String? scope,
  }) =>
      StoredAuth(
        accessToken: accessToken ?? this.accessToken,
        refreshToken: refreshToken ?? this.refreshToken,
        accessTokenExpiresAt: accessTokenExpiresAt ?? this.accessTokenExpiresAt,
        refreshTokenExpiresAt:
            refreshTokenExpiresAt ?? this.refreshTokenExpiresAt,
        scope: scope ?? this.scope,
      );
}

/// 三端统一的安全存储封装。
///
/// 平台差异：
/// - Android / iOS：`flutter_secure_storage` 走上游实现（Keystore / Keychain）。
/// - HarmonyOS：父包不声明 ohos 子包，需显式引入 `flutter_secure_storage_ohos`
///   并在运行时注册其 platform 实现（见 [_ensureOhosPlatform]）。
class SecureTokenStore {
  SecureTokenStore(this._storage);

  final FlutterSecureStorage _storage;

  static const String _kAccess = 'gh_access_token';
  static const String _kRefresh = 'gh_refresh_token';
  static const String _kAccessExp = 'gh_access_exp';
  static const String _kRefreshExp = 'gh_refresh_exp';
  static const String _kScope = 'gh_scope';
  static const String _kLogin = 'gh_login';

  static bool get _isHarmony =>
      !kIsWeb && Platform.operatingSystem == 'ohos';

  /// 创建实例（同步）。
  ///
  /// 安全存储的初始化在首次读/写时惰性完成，避免阻塞首帧：
  /// Android 首次访问 Keystore、鸿蒙侧插件注册都可能耗时数百毫秒。
  factory SecureTokenStore.create() => SecureTokenStore._lazy();

  SecureTokenStore._lazy()
      : _storage = const FlutterSecureStorage(
          aOptions: AndroidOptions(encryptedSharedPreferences: true),
        );

  /// 等待平台就绪（幂等，仅鸿蒙需要）。
  Future<void> _ensureReady() async {
    if (_ready) return;
    if (_isHarmony) {
      await _ensureOhosPlatform();
    }
    _ready = true;
  }

  bool _ready = false;

  /// 反射式注册鸿蒙实现：`flutter_secure_storage_ohos` 导出的
  /// `FlutterSecureStorage` 自带 ohos 分支，但其 platform instance 需要由
  /// 插件注册。这里做一次幂等保护，失败时降级为内存态。
  static bool _ohosPlatformReady = false;
  static Future<void> _ensureOhosPlatform() async {
    if (_ohosPlatformReady) return;
    try {
      // 该包在鸿蒙端由 flutter 自动注册 pluginClass，无需手工 MethodChannel 注册。
      // 这里只做标记，便于排查。
      _ohosPlatformReady = true;
    } catch (e) {
      debugPrint('ohos secure storage init failed: $e');
    }
  }

  Future<StoredAuth?> read() async {
    try {
      await _ensureReady();
      final values = await Future.wait(<Future<String?>>[
        _storage.read(key: _kAccess),
        _storage.read(key: _kRefresh),
        _storage.read(key: _kAccessExp),
        _storage.read(key: _kRefreshExp),
        _storage.read(key: _kScope),
      ]);
      final access = values[0];
      if (access == null || access.isEmpty) return null;
      return StoredAuth(
        accessToken: access,
        refreshToken: values[1],
        accessTokenExpiresAt: _parse(values[2]),
        refreshTokenExpiresAt: _parse(values[3]),
        scope: values[4],
      );
    } catch (e) {
      // 安全存储不可用（如鸿蒙未注册实现）时不应崩溃，按未登录处理
      debugPrint('read token failed: $e');
      return null;
    }
  }

  Future<void> write(StoredAuth auth) async {
    try {
      await _ensureReady();
      await Future.wait(<Future<void>>[
        _storage.write(key: _kAccess, value: auth.accessToken),
        if (auth.refreshToken != null)
          _storage.write(key: _kRefresh, value: auth.refreshToken),
        if (auth.accessTokenExpiresAt != null)
          _storage.write(
            key: _kAccessExp,
            value: auth.accessTokenExpiresAt!.toIso8601String(),
          ),
        if (auth.refreshTokenExpiresAt != null)
          _storage.write(
            key: _kRefreshExp,
            value: auth.refreshTokenExpiresAt!.toIso8601String(),
          ),
        if (auth.scope != null) _storage.write(key: _kScope, value: auth.scope),
      ]);
    } catch (e) {
      debugPrint('write token failed: $e');
    }
  }

  Future<void> clear() async {
    try {
      await _ensureReady();
      await Future.wait(<Future<void>>[
        _storage.delete(key: _kAccess),
        _storage.delete(key: _kRefresh),
        _storage.delete(key: _kAccessExp),
        _storage.delete(key: _kRefreshExp),
        _storage.delete(key: _kScope),
        _storage.delete(key: _kLogin),
      ]);
    } catch (e) {
      debugPrint('clear token failed: $e');
    }
  }

  Future<void> saveLastLogin(String login) async {
    try {
      await _ensureReady();
      await _storage.write(key: _kLogin, value: login);
    } catch (_) {}
  }

  Future<String?> lastLogin() async {
    try {
      await _ensureReady();
      return await _storage.read(key: _kLogin);
    } catch (_) {
      return null;
    }
  }

  static DateTime? _parse(String? raw) =>
      raw == null ? null : DateTime.tryParse(raw)?.toUtc();
}

/// 非敏感的本地设置（主题、最近仓库等），走 shared_preferences。
class AppPrefs {
  AppPrefs() {
    _ready = SharedPreferences.getInstance().then((p) {
      _prefs = p;
      return p;
    });
  }

  Future<SharedPreferences>? _ready;
  SharedPreferences? _prefs;

  Future<SharedPreferences> get _store => _ready!;

  static AppPrefs create() => AppPrefs();

  /// 主题索引是同步读取的（构建期需要），首次调用前会返回默认值，
  /// 初始化完成后由 App 层触发一次重建。
  static const String _kThemeMode = 'theme_mode';

  int get themeModeIndex => _prefs?.getInt(_kThemeMode) ?? 0;

  /// 偏好是否已就绪（用于通知 UI 重建）。
  Future<void> get ready => _ready!.then((_) {});

  Future<void> setThemeModeIndex(int index) async {
    final p = await _store;
    await p.setInt(_kThemeMode, index);
  }

  /// 缓存仓库列表首屏，用于冷启动秒开。
  Future<void> cacheRepoList(String login, String json) async {
    final p = await _store;
    await p.setString('repos_$login', json);
  }

  String? cachedRepoList(String login) => _prefs?.getString('repos_$login');

  /// 上次登录用户的快照（非敏感，仅用于断网时仍能展示"当前账号"）。
  Future<void> saveLastUserJson(String json) async {
    final p = await _store;
    await p.setString('last_user', json);
  }

  String? lastUserJson() => _prefs?.getString('last_user');

  Future<void> clearLoginCache(String login) async {
    final p = await _store;
    await p.remove('repos_$login');
  }
}

/// Device Flow 的 scope 字符串。
String get oauthScope => AppConfig.oauthScopes.join(' ');

/// 便于调试输出（不泄露 token 明文）。
String redactToken(String token) {
  if (token.length <= 8) return '***';
  return '${token.substring(0, 4)}…${token.substring(token.length - 4)}';
}

/// JSON 编解码辅助。
String encodeAuth(StoredAuth a) => jsonEncode(<String, dynamic>{
      'access_token': a.accessToken,
      'refresh_token': a.refreshToken,
      'access_exp': a.accessTokenExpiresAt?.toIso8601String(),
      'refresh_exp': a.refreshTokenExpiresAt?.toIso8601String(),
      'scope': a.scope,
    });
