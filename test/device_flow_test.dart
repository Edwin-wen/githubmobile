import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/features/auth/device_flow.dart';

/// 可编排响应的假 HTTP 适配器，用来模拟 GitHub 的设备码端点。
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this._handler);

  /// 参数：请求路径；返回：JSON 字符串。
  final Future<String> Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final body = await _handler(options);
    return ResponseBody.fromString(
      body,
      200,
      headers: <String, List<String>>{
        Headers.contentTypeHeader: <String>['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _dioWith(Future<String> Function(RequestOptions) handler) {
  final dio = Dio(BaseOptions(baseUrl: 'https://github.com'));
  dio.httpClientAdapter = _FakeAdapter(handler);
  return dio;
}

String _deviceCodeJson({String userCode = 'WDJB-MJHT', int interval = 1}) =>
    jsonEncode(<String, dynamic>{
      'device_code': 'dev-code-123',
      'user_code': userCode,
      'verification_uri': 'https://github.com/login/device',
      'expires_in': 900,
      'interval': interval,
    });

String _tokenJson({
  String access = 'gho_test_access',
  String? refresh = 'ghr_test_refresh',
  int expiresIn = 28800,
}) =>
    jsonEncode(<String, dynamic>{
      'access_token': access,
      'token_type': 'bearer',
      'scope': 'repo,read:user',
      'refresh_token': ?refresh,
      'expires_in': expiresIn,
      'refresh_token_expires_in': 15897600,
    });

void main() {
  // 设备码申请强制要求 client_id，测试里直接给一个假值。
  setUpAll(() {
    // ignore: avoid_print
  });

  group('requestDeviceCode', () {
    test('client_id 无效时（GitHub 返回 404/Not Found）给出可诊断提示', () async {
      final client = DeviceFlowClient(
        clientId: 'fake-client-id',
        dio: _dioWith((_) async => jsonEncode(<String, dynamic>{
              'error': 'Not Found',
            })),
      );
      expect(
        () => client.requestDeviceCode(),
        throwsA(isA<StateError>().having(
          (e) => e.message,
          'message',
          allOf(contains('404'), contains('Enable Device Flow')),
        )),
      );
    });

    test('未配置 client_id 时给出可读错误', () async {
      // 显式传空串：AppConfig 现在有内置默认值，这里验证的是"完全没有 id"的兜底
      final client =
          DeviceFlowClient(clientId: '', dio: _dioWith((_) async => '{}'));
      expect(
        () => client.requestDeviceCode(),
        throwsA(isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('client_id'),
        )),
      );
    });
  });

  group('pollForToken', () {
    test('pending 之后成功，解析出 access/refresh 与过期时间', () async {
      var tokenCalls = 0;
      final client = DeviceFlowClient(
        dio: _dioWith((options) async {
          if (options.path == '/login/device/code') return _deviceCodeJson();
          tokenCalls++;
          if (tokenCalls <= 2) {
            return jsonEncode(<String, dynamic>{
              'error': 'authorization_pending',
            });
          }
          return _tokenJson();
        }),
      );

      final states = <DeviceFlowState>[];
      final auth = await client.pollForToken(
        deviceCode: 'dev-code-123',
        interval: 1,
        expiresIn: 30,
        onState: states.add,
      );

      expect(auth.accessToken, 'gho_test_access');
      expect(auth.refreshToken, 'ghr_test_refresh');
      expect(auth.scope, 'repo,read:user');
      expect(auth.accessTokenExpiresAt, isNotNull);
      expect(auth.isExpired, isFalse);
      expect(tokenCalls, 3);
      expect(states.whereType<DeviceFlowFailure>(), isEmpty);
      expect(states.whereType<DeviceFlowSuccess>(), hasLength(1));
      client.dispose();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('slow_down 后仍能继续并最终成功', () async {
      var tokenCalls = 0;
      final client = DeviceFlowClient(
        dio: _dioWith((options) async {
          tokenCalls++;
          if (tokenCalls == 1) {
            return jsonEncode(<String, dynamic>{
              'error': 'slow_down',
              'interval': 1,
            });
          }
          return _tokenJson();
        }),
      );

      final auth = await client.pollForToken(
        deviceCode: 'dev-code-123',
        interval: 1,
        expiresIn: 30,
        onState: (_) {},
      );
      expect(auth.accessToken, 'gho_test_access');
      client.dispose();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('access_denied 抛出并标记 isDenied', () async {
      final client = DeviceFlowClient(
        dio: _dioWith((_) async =>
            jsonEncode(<String, dynamic>{'error': 'access_denied'})),
      );

      DeviceFlowState? last;
      await expectLater(
        client.pollForToken(
          deviceCode: 'x',
          interval: 1,
          expiresIn: 10,
          onState: (s) => last = s,
        ),
        throwsA(isA<StateError>()),
      );
      expect(last, isA<DeviceFlowFailure>());
      expect((last! as DeviceFlowFailure).isDenied, isTrue);
      client.dispose();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('expired_token 给出过期提示', () async {
      final client = DeviceFlowClient(
        dio: _dioWith((_) async =>
            jsonEncode(<String, dynamic>{'error': 'expired_token'})),
      );

      DeviceFlowState? last;
      await expectLater(
        client.pollForToken(
          deviceCode: 'x',
          interval: 1,
          expiresIn: 10,
          onState: (s) => last = s,
        ),
        throwsA(isA<StateError>()),
      );
      expect((last! as DeviceFlowFailure).message, contains('过期'));
      client.dispose();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('device_flow_disabled 提示去开启开关', () async {
      final client = DeviceFlowClient(
        dio: _dioWith((_) async =>
            jsonEncode(<String, dynamic>{'error': 'device_flow_disabled'})),
      );

      DeviceFlowState? last;
      await expectLater(
        client.pollForToken(
          deviceCode: 'x',
          interval: 1,
          expiresIn: 10,
          onState: (s) => last = s,
        ),
        throwsA(isA<StateError>()),
      );
      expect((last! as DeviceFlowFailure).message, contains('Enable Device Flow'));
      client.dispose();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('本地超时（expiresIn 用尽）不会一直等下去', () async {
      final client = DeviceFlowClient(
        dio: _dioWith((_) async =>
            jsonEncode(<String, dynamic>{'error': 'authorization_pending'})),
      );

      await expectLater(
        client.pollForToken(
          deviceCode: 'x',
          interval: 1,
          expiresIn: 1,
          onState: (_) {},
        ),
        throwsA(isA<StateError>()),
      );
      client.dispose();
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('cancel() 能中断轮询', () async {
      final client = DeviceFlowClient(
        dio: _dioWith((_) async =>
            jsonEncode(<String, dynamic>{'error': 'authorization_pending'})),
      );

      final future = client.pollForToken(
        deviceCode: 'x',
        interval: 5,
        expiresIn: 60,
        onState: (_) {},
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      client.cancel();

      await expectLater(future, throwsA(isA<StateError>()));
    }, timeout: const Timeout(Duration(seconds: 30)));
  });

  group('refresh', () {
    test('换取新 token 并保留 refresh 兜底', () async {
      late Map<String, dynamic> sent;
      final client = DeviceFlowClient(
        dio: _dioWith((options) async {
          sent = Map<String, dynamic>.from(options.data as Map);
          return _tokenJson(access: 'gho_new', refresh: null);
        }),
      );

      final auth = await client.refresh('ghr_old');
      expect(auth.accessToken, 'gho_new');
      expect(auth.refreshToken, 'ghr_old', reason: '响应未带新 refresh 时沿用旧值');
      expect(sent['grant_type'], 'refresh_token');
      expect(sent.containsKey('client_secret'), isFalse,
          reason: 'device flow 的 refresh 不得发送 client_secret');
      client.dispose();
    });
  });
}
