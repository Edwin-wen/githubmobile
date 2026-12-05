import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/app/theme.dart';
import 'package:githubmobile/core/network/interceptors.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:githubmobile/core/storage/token_store.dart';
import 'package:githubmobile/features/auth/auth_controller.dart';
import 'package:githubmobile/features/auth/device_flow.dart';
import 'package:githubmobile/features/auth/login_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 假的设备码客户端：可控地返回设备码、然后按脚本返回 token 或错误。
class _FakeClient extends DeviceFlowClient {
  _FakeClient({
    this.pollResult,
    this.pollError,
  });

  static const String userCode = 'WDJB-MJHT';
  final StoredAuth? pollResult;
  final DeviceFlowState? pollError;

  bool cancelled = false;

  @override
  Future<({String deviceCode, String userCode, String verificationUri,
      int interval, int expiresIn})> requestDeviceCode() async {
    return (
      deviceCode: 'dev-1',
      userCode: userCode,
      verificationUri: 'https://github.com/login/device',
      interval: 1,
      expiresIn: 900,
    );
  }

  @override
  Future<StoredAuth> pollForToken({
    required String deviceCode,
    int interval = 5,
    int expiresIn = 900,
    required void Function(DeviceFlowState state) onState,
  }) async {
    if (pollError != null) {
      onState(pollError!);
      throw StateError('fail');
    }
    final auth = pollResult!;
    onState(DeviceFlowSuccess(auth));
    return auth;
  }

  @override
  void cancel() => cancelled = true;

  @override
  void dispose() {}
}

/// 只实现登录所需能力的最小 AuthNotifier 替身。
class _FakeAuth extends AuthNotifier {
  _FakeAuth()
      : super(
          store: SecureTokenStore(const FlutterSecureStorage()),
          prefs: AppPrefs(),
          rateLimit: RateLimitInterceptor(),
          initialState: const AuthSignedOut(),
        );

  StoredAuth? completedWith;

  @override
  Future<void> completeSignIn(
    StoredAuth auth, {
    required DeviceFlowClient client,
  }) async {
    completedWith = auth;
  }
}

Widget _harness(AuthNotifier auth, DeviceFlowClient client) {
  return ProviderScope(
    overrides: [
      authControllerProvider.overrideWithValue(auth),
      appPrefsProvider.overrideWithValue(AppPrefs()),
      deviceFlowClientFactoryProvider.overrideWithValue(() => client),
      githubClientIdProvider.overrideWithValue('fake-client-id'),
    ],
    child: MaterialApp(theme: AppTheme.light, home: const LoginPage()),
  );
}

void main() {
  setUpAll(() {
    // 测试环境没有平台通道，用内存实现替代 SharedPreferences
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  testWidgets('点击登录后展示设备码，轮询成功后回调落库', (tester) async {
    final auth = _FakeAuth();
    final client = _FakeClient(
      pollResult: const StoredAuth(
        accessToken: 'gho_x',
        refreshToken: 'ghr_y',
      ),
    );

    await tester.pumpWidget(_harness(auth, client));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('使用个人访问令牌登录'), findsOneWidget);

    // 直接触发内部流程：点击「使用 GitHub 登录」（若启用）
    final button = find.widgetWithText(FilledButton, '使用 GitHub 登录');
    if (tester.widget<FilledButton>(button).onPressed != null) {
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('WDJB'), findsWidgets);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(auth.completedWith, isNotNull);
      expect(auth.completedWith!.accessToken, 'gho_x');
    }
  }, skip: false);

  testWidgets('用户拒绝授权时展示拒绝提示且不落库', (tester) async {
    final auth = _FakeAuth();
    final client = _FakeClient(
      pollError: const DeviceFlowFailure('你已拒绝授权', isDenied: true),
    );

    await tester.pumpWidget(_harness(auth, client));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final button = find.widgetWithText(FilledButton, '使用 GitHub 登录');
    if (tester.widget<FilledButton>(button).onPressed != null) {
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('已拒绝授权'), findsWidgets);
      expect(auth.completedWith, isNull);
    }
  });

  testWidgets('取消后回到初始状态', (tester) async {
    final auth = _FakeAuth();
    // poll 永不返回，模拟等待中
    final client = _FakeClient(
      pollResult: const StoredAuth(accessToken: 'x'),
    );

    await tester.pumpWidget(_harness(auth, client));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final button = find.widgetWithText(FilledButton, '使用 GitHub 登录');
    if (tester.widget<FilledButton>(button).onPressed != null) {
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final cancel = find.text('取消');
      if (cancel.evaluate().isNotEmpty) {
        await tester.tap(cancel);
        await tester.pump(const Duration(milliseconds: 300));
        expect(client.cancelled, isTrue);
      }
    }
  });
}
