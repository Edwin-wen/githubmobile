import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_config.dart';
import '../../core/models.dart';
import '../../core/network/api_exception.dart';
import '../../core/network/github_api.dart';
import '../../core/network/interceptors.dart';
import '../../core/storage/token_store.dart';
import 'device_flow.dart';

/// 认证状态。
sealed class AuthState {
  const AuthState();
}

class AuthUnknown extends AuthState {
  const AuthUnknown();
}

class AuthSignedOut extends AuthState {
  const AuthSignedOut({this.message});
  final String? message;
}

/// 本地有凭据，但恢复会话时网络不可用。
/// 关键：**不能**因此清掉 token，否则一次断网就要求用户重新授权。
class AuthRestoreFailed extends AuthState {
  const AuthRestoreFailed({required this.message, required this.user});
  final String message;

  /// 上次成功登录的账号（若本地有缓存则用于展示）。
  final GhUser? user;
}

class AuthSignedIn extends AuthState {
  const AuthSignedIn({required this.user, required this.auth});
  final GhUser user;
  final StoredAuth auth;
}

/// 认证控制器：负责 token 生命周期与账号态。
class AuthNotifier extends ChangeNotifier {
  // 命名参数无法用私有字段 (this._store) 直接初始化，这里保留显式赋值。
  // ignore_for_file: prefer_initializing_formals
  AuthNotifier({
    required SecureTokenStore store,
    required AppPrefs prefs,
    required RateLimitInterceptor rateLimit,
    // 仅测试用：直接指定初始状态，避免依赖安全存储/网络
    AuthState? initialState,
  })  : _store = store,
        _prefs = prefs,
        _rateLimit = rateLimit,
        _state = initialState ?? const AuthUnknown() {
    _dio = buildDio(
      // 注意：PAT 首次登录时 _currentAuth 还没建立，必须同时看 _tokenOverride，
      // 否则首个 /user 请求不带 Authorization，会被当成匿名请求撞限流。
      tokenProvider: () => _currentAuth?.accessToken ?? _tokenOverride,
      onUnauthorized: _handleUnauthorized,
      rateLimit: rateLimit,
    );
    _api = GithubApi(_dio);
  }

  final SecureTokenStore _store;
  final AppPrefs _prefs;
  final RateLimitInterceptor _rateLimit;

  late final dynamic _dio;
  late final GithubApi _api;

  AuthState _state;
  StoredAuth? _currentAuth;
  String? _tokenOverride;

  /// 最近一次成功拉到的账号，用于断网时仍能显示「已登录的是谁」。
  GhUser? _lastKnownUser;

  AuthState get state => _state;

  void _setState(AuthState next) {
    _state = next;
    notifyListeners();
  }

  GithubApi get api => _api;
  AppPrefs get prefs => _prefs;
  RateLimitSnapshot get rateLimit => _rateLimit.snapshot;
  String? get token => _currentAuth?.accessToken ?? _tokenOverride;

  /// 冷启动恢复登录态。
  Future<void> restore() async {
    await _prefs.ready;
    await _store.read().then((auth) async {
      if (auth == null) {
        _setState(const AuthSignedOut());
        return;
      }
      _currentAuth = auth;

      // access token 已过期且可刷新
      if (auth.isExpired && auth.canRefresh) {
        final ok = await _refreshToken();
        if (!ok) {
          await _signOutInternal(message: '登录已过期，请重新登录');
          return;
        }
      }

      try {
        final user = await api.currentUser();
        _lastKnownUser = user;
        await _store.saveLastLogin(user.login);
        await _prefs.saveLastUserJson(jsonEncode(user.toJson()));
        _setState(AuthSignedIn(user: user, auth: _currentAuth!));
      } on UnauthorizedException {
        final ok = await _refreshToken();
        if (!ok) {
          await _signOutInternal(message: '登录已失效，请重新登录');
          return;
        }
        try {
          final user = await api.currentUser();
          _setState(AuthSignedIn(user: user, auth: _currentAuth!));
        } catch (e) {
          await _signOutInternal(message: _msg(e));
        }
      } catch (e) {
        // 网络问题：凭据仍在本地。若能拿到上次的用户快照，就按"已登录但离线"处理，
        // 让列表/目录走本地缓存；只有连快照都没有时才要求重试。
        final cached = _cachedUser();
        if (cached != null) {
          _lastKnownUser = cached;
          _setState(AuthSignedIn(user: cached, auth: _currentAuth!));
        } else {
          _setState(AuthRestoreFailed(
            message: '无法连接 GitHub：${_msg(e)}',
            user: _lastKnownUser,
          ));
        }
      }
    });
  }

  /// 设备码登录成功后的落库与身份校验。
  Future<void> completeSignIn(
    StoredAuth auth, {
    required DeviceFlowClient client,
  }) async {
    _currentAuth = auth;
    await _store.write(auth);
    final user = await api.currentUser();
    _lastKnownUser = user;
    await _store.saveLastLogin(user.login);
    await _prefs.saveLastUserJson(jsonEncode(user.toJson()));
    _setState(AuthSignedIn(user: user, auth: auth));
  }

  /// 使用个人访问令牌登录（内测/无 OAuth App 时的兜底入口）。
  Future<void> signInWithToken(String pat) async {
    final token = pat.trim();
    if (token.isEmpty) {
      throw const ApiException('令牌不能为空');
    }
    _tokenOverride = token;
    final user = await api.currentUser();
    final auth = StoredAuth(accessToken: token);
    _currentAuth = auth;
    _tokenOverride = null;
    _lastKnownUser = user;
    await _store.write(auth);
    await _store.saveLastLogin(user.login);
    await _prefs.saveLastUserJson(jsonEncode(user.toJson()));
    _setState(AuthSignedIn(user: user, auth: auth));
  }

  Future<bool> _refreshToken() async {
    final auth = _currentAuth;
    if (auth == null || !auth.canRefresh) return false;
    try {
      final client = DeviceFlowClient();
      final fresh = await client.refresh(auth.refreshToken!);
      client.dispose();
      _currentAuth = fresh;
      await _store.write(fresh);
      return true;
    } catch (e) {
      debugPrint('refresh failed: $e');
      return false;
    }
  }

  Future<void> _handleUnauthorized() async {
    final auth = _currentAuth;
    if (auth == null) return;
    if (auth.canRefresh) {
      final ok = await _refreshToken();
      if (ok) return;
    }
    await _signOutInternal(message: '登录已失效，请重新登录');
  }

  Future<void> signOut() => _signOutInternal();

  Future<void> _signOutInternal({String? message}) async {
    _currentAuth = null;
    _tokenOverride = null;
    await _store.clear();
    _setState(AuthSignedOut(message: message));
  }

  /// 读取本地缓存的用户快照（断网时用于维持登录态展示）。
  GhUser? _cachedUser() {
    final raw = _prefs.lastUserJson();
    if (raw == null || raw.isEmpty) return null;
    try {
      return GhUser.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  String _msg(Object e) => e is GhException ? e.message : e.toString();
}

// ---------------------------------------------------------------------------
// Providers
// ---------------------------------------------------------------------------

/// 由 main() 创建并通过 ProviderScope.overrides 注入。
final authControllerProvider =
    Provider<AuthNotifier>((ref) => throw UnimplementedError('需在 main() 中 override'));

final appPrefsProvider =
    Provider<AppPrefs>((ref) => throw UnimplementedError('需在 main() 中 override'));

/// 把 ChangeNotifier 桥接成 Riverpod 可 watch 的状态。
class AuthStateNotifier extends Notifier<AuthState> {
  @override
  AuthState build() {
    final auth = ref.watch(authControllerProvider);
    void listener() {
      if (state != auth.state) state = auth.state;
    }

    auth.addListener(listener);
    ref.onDispose(() => auth.removeListener(listener));
    return auth.state;
  }
}

final authStateProvider =
    NotifierProvider<AuthStateNotifier, AuthState>(AuthStateNotifier.new);

final currentUserProvider = Provider<GhUser?>((ref) {
  final s = ref.watch(authStateProvider);
  return s is AuthSignedIn ? s.user : null;
});

final currentApiProvider = Provider<GithubApi>(
  (ref) => ref.watch(authControllerProvider).api,
);

final rateLimitProvider = Provider<RateLimitSnapshot>(
  (ref) => ref.watch(authControllerProvider).rateLimit,
);

/// OAuth App 的 client_id。默认取编译期 --dart-define，
/// 抽成 provider 便于测试与后续在设置页里覆盖。
final githubClientIdProvider = Provider<String>((ref) => AppConfig.githubClientId);

/// 设备码客户端的工厂。默认直连 GitHub；测试可覆盖为假实现，
/// 这样登录 UI 的分支（等待、拒绝、过期）才能被真正执行到。
final deviceFlowClientFactoryProvider =
    Provider<DeviceFlowClient Function()>((ref) => DeviceFlowClient.new);

/// 主题模式（系统/浅色/深色）。
///
/// 关键：不能直接改 AppPrefs 再指望 UI 重建——AppPrefs 是普通对象、不会通知。
/// 这里用 Notifier 持有状态，写入时同时落盘。
class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    final prefs = ref.watch(appPrefsProvider);
    // 偏好是惰性加载的：先用同步可见的值，就绪后再校正一次
    unawaited(prefs.ready.then((_) {
      if (!ref.mounted) return;
      final saved = ThemeMode.values[prefs.themeModeIndex.clamp(0, 2)];
      if (state != saved) state = saved;
    }));
    return ThemeMode.values[prefs.themeModeIndex.clamp(0, 2)];
  }

  Future<void> set(ThemeMode mode) async {
    if (state == mode) return;
    state = mode;
    await ref.read(appPrefsProvider).setThemeModeIndex(mode.index);
  }
}

final themeModeProvider =
    NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);

/// 当前 access token（渲染层取图用）。测试里可单独覆盖。
final authTokenProvider = Provider<String?>(
  (ref) => ref.watch(authControllerProvider).token,
);
