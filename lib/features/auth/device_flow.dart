import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../core/app_config.dart';
import '../../core/storage/token_store.dart';

/// Device Flow 各阶段状态。
sealed class DeviceFlowState {
  const DeviceFlowState();
}

class DeviceFlowIdle extends DeviceFlowState {
  const DeviceFlowIdle();
}

class DeviceFlowWaiting extends DeviceFlowState {
  const DeviceFlowWaiting({
    required this.userCode,
    required this.verificationUri,
    this.expiresAt,
  });

  final String userCode;
  final String verificationUri;
  final DateTime? expiresAt;
}

class DeviceFlowSuccess extends DeviceFlowState {
  const DeviceFlowSuccess(this.auth);
  final StoredAuth auth;
}

class DeviceFlowFailure extends DeviceFlowState {
  const DeviceFlowFailure(this.message, {this.isDenied = false});
  final String message;
  final bool isDenied;
}

/// GitHub OAuth Device Flow 客户端。
///
/// 为什么用 Device Flow：移动端是公共客户端，无法安全保存 client_secret，
/// 而 GitHub 的授权码交换强制要求 secret。设备码流程官方明确不需要 secret。
class DeviceFlowClient {
  DeviceFlowClient({Dio? dio, String? clientId})
      : _clientId = clientId ?? AppConfig.githubClientId,
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: AppConfig.networkTimeout,
              receiveTimeout: AppConfig.networkTimeout,
              headers: <String, String>{
                'Accept': 'application/json',
                'Content-Type': 'application/x-www-form-urlencoded',
              },
            ));

  /// OAuth App 的 client_id。默认取编译期注入的值，测试可显式传入。
  final String _clientId;

  final Dio _dio;
  Timer? _pollTimer;
  bool _cancelled = false;

  /// 当前正在等待结果的轮询。cancel() 必须让它立即失败，
  /// 否则只取消 Timer 会让 completer 永远悬挂（实测超时是 30s+ 不返回）。
  Completer<StoredAuth>? _activePoll;

  /// 连续瞬时失败次数；到阈值才放弃（避免 GitHub 偶发 502 把登录打死）。
  int transientFailures = 0;

  /// 第一步：申请设备码 + 用户码。
  Future<({String deviceCode, String userCode, String verificationUri,
      int interval, int expiresIn})> requestDeviceCode() async {
    if (_clientId.isEmpty) {
      throw StateError(
        '未配置 GitHub OAuth App 的 client_id。\n'
        '请用 --dart-define=GITHUB_CLIENT_ID=xxx 启动，'
        '或在 lib/core/app_config.dart 中填写。',
      );
    }

    final res = await _dio.post<Map<String, dynamic>>(
      AppConfig.githubDeviceCodeUrl,
      data: <String, String>{
        'client_id': _clientId,
        'scope': oauthScope,
      },
    );

    final data = res.data ?? const <String, dynamic>{};
    if (data['error'] != null) {
      // 实测（2026-12）：client_id 不存在时 GitHub 返回 404 + {"error":"Not Found"}，
      // 而不是旧文档里的 incorrect_client_credentials，直接用原文会让人一头雾水。
      final code = data['error'].toString();
      if (code == 'Not Found' || code == 'not_found') {
        throw StateError(
          'GitHub 返回 404：client_id 可能无效\n'
          '请确认 OAuth App 存在、且已勾选 Enable Device Flow。',
        );
      }
      throw StateError(data['error_description'] as String? ?? code);
    }

    return (
      deviceCode: data['device_code'] as String,
      userCode: data['user_code'] as String,
      verificationUri: data['verification_uri'] as String? ??
          AppConfig.githubDeviceVerifyUrl,
      interval: (data['interval'] as num?)?.toInt() ?? 5,
      expiresIn: (data['expires_in'] as num?)?.toInt() ?? 900,
    );
  }

  void _failLogin(
    void Function(DeviceFlowState) onState,
    Completer<StoredAuth> completer,
    String message,
  ) {
    onState(DeviceFlowFailure(message));
    _activePoll = null;
    if (!completer.isCompleted) completer.completeError(StateError(message));
  }

  /// 第二步：按 interval 轮询换取 token，直到成功 / 拒绝 / 过期 / 取消。
  Future<StoredAuth> pollForToken({
    required String deviceCode,
    int interval = 5,
    int expiresIn = 900,
    required void Function(DeviceFlowState state) onState,
  }) async {
    _cancelled = false;
    transientFailures = 0;
    final completer = Completer<StoredAuth>();
    _activePoll = completer;
    var currentInterval = interval;
    final deadline = DateTime.now().add(Duration(seconds: expiresIn));

    Future<void> tick() async {
      if (_cancelled) {
        if (!completer.isCompleted) {
          completer.completeError(StateError('已取消'));
        }
        return;
      }
      if (DateTime.now().isAfter(deadline)) {
        onState(const DeviceFlowFailure('授权码已过期，请重新发起登录'));
        _activePoll = null;
        if (!completer.isCompleted) {
          completer.completeError(StateError('expired_token'));
        }
        return;
      }

      // 轮询是幂等的：瞬时故障（断网、5xx、响应不是 JSON）不该把整个登录判死，
      // 否则一次 502 就会让用户看到一堆 DioException 原文（实测 GitHub 会偶发 502）。
      Map<String, dynamic>? data;
      try {
        final res = await _dio.post<dynamic>(
          AppConfig.githubTokenUrl,
          data: <String, String>{
            'client_id': _clientId,
            'device_code': deviceCode,
            'grant_type': 'urn:ietf:params:oauth:grant-type:device_code',
          },
        );
        final raw = res.data;
        if (raw is Map) data = Map<String, dynamic>.from(raw);
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        final transient = e.response == null ||
            status == null ||
            status >= 500 ||
            status == 429;
        if (!transient) {
          _failLogin(
            onState,
            completer,
            '授权失败（HTTP $status），请重新发起登录',
          );
          return;
        }
        transientFailures++;
        if (kDebugMode) {
          debugPrint('[device_flow] 轮询瞬时失败 HTTP $status，继续等待');
        }
      } catch (e) {
        // 解析失败（如 502 返回 HTML 错误页）同样按瞬时处理
        transientFailures++;
        if (kDebugMode) debugPrint('[device_flow] 轮询响应解析失败: $e');
      }

      if (transientFailures >= 12) {
        _failLogin(onState, completer, '网络不稳定，多次重试仍失败，请稍后再试');
        return;
      }

      if (data != null) {
        final error = data['error'] as String?;

        if (data['access_token'] != null) {
          final auth = _authFromTokenResponse(data);
          onState(DeviceFlowSuccess(auth));
          _activePoll = null;
          if (!completer.isCompleted) completer.complete(auth);
          return;
        }

        switch (error) {
          case 'authorization_pending':
            // 继续等
            break;
          case 'slow_down':
            // 官方要求：间隔至少 +5 秒
            currentInterval = ((data['interval'] as num?)?.toInt() ??
                    currentInterval + 5);
            break;
          case 'expired_token':
            _failLogin(onState, completer, '授权码已过期，请重新发起登录');
            return;
          case 'access_denied':
            onState(const DeviceFlowFailure('你已拒绝授权', isDenied: true));
            _activePoll = null;
            if (!completer.isCompleted) {
              completer.completeError(StateError('access_denied'));
            }
            return;
          case 'device_flow_disabled':
            _failLogin(
              onState,
              completer,
              '该 OAuth App 未启用 Device Flow，请到 GitHub 设置里勾选 Enable Device Flow',
            );
            return;
          default:
            if (error != null) {
              final desc = data['error_description'] as String? ?? error;
              _failLogin(onState, completer, '授权失败：$desc');
              return;
            }
        }
      }

      _pollTimer = Timer(Duration(seconds: currentInterval), () {
        unawaited(tick());
      });
    }

    await tick();
    return completer.future;
  }

  /// 刷新 token（device flow 获得的 token 刷新时无需 secret）。
  Future<StoredAuth> refresh(String refreshToken) async {
    final res = await _dio.post<Map<String, dynamic>>(
      AppConfig.githubTokenUrl,
      data: <String, String>{
        'client_id': _clientId,
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
      },
    );
    final data = res.data ?? const <String, dynamic>{};
    if (data['access_token'] == null) {
      throw StateError(data['error_description'] as String? ??
          data['error'] as String? ??
          '刷新 token 失败');
    }
    return _authFromTokenResponse(data, fallbackRefresh: refreshToken);
  }

  StoredAuth _authFromTokenResponse(
    Map<String, dynamic> data, {
    String? fallbackRefresh,
  }) {
    final now = DateTime.now().toUtc();
    final expiresIn = (data['expires_in'] as num?)?.toInt();
    final refreshExpiresIn = (data['refresh_token_expires_in'] as num?)?.toInt();
    return StoredAuth(
      accessToken: data['access_token'] as String,
      refreshToken: data['refresh_token'] as String? ?? fallbackRefresh,
      accessTokenExpiresAt:
          expiresIn == null ? null : now.add(Duration(seconds: expiresIn)),
      refreshTokenExpiresAt: refreshExpiresIn == null
          ? null
          : now.add(Duration(seconds: refreshExpiresIn)),
      scope: data['scope'] as String?,
    );
  }

  void cancel() {
    _cancelled = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    final pending = _activePoll;
    _activePoll = null;
    if (pending != null && !pending.isCompleted) {
      pending.completeError(StateError('已取消'));
    }
  }

  void dispose() => cancel();
}
