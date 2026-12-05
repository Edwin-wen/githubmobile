import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'core/network/interceptors.dart';
import 'core/storage/token_store.dart';
import 'features/auth/auth_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // 启动路径刻意保持同步：安全存储与偏好都在首次使用时惰性初始化。
  // 若在 runApp 之前 await，真机首次启动会白屏（Keystore/插件注册耗时）。
  final prefs = AppPrefs.create();
  final auth = AuthNotifier(
    store: SecureTokenStore.create(),
    prefs: prefs,
    rateLimit: RateLimitInterceptor(),
  );

  runApp(
    ProviderScope(
      overrides: [
        authControllerProvider.overrideWithValue(auth),
        appPrefsProvider.overrideWithValue(prefs),
      ],
      child: const GithubMobileApp(),
    ),
  );

  // 恢复登录态放后台，失败只记录不影响 UI
  auth.restore().catchError((Object e) {
    debugPrint('restore auth failed: $e');
  });
}
