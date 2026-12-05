// iOS / Android 冒烟：用 PAT 直接登录（模拟器里输入文字不方便），
// 直接把路由推到包含 Mermaid 的文档，验证「登录 → 目录 → Markdown → Mermaid 图块」。
//
// 运行：
//   flutter test integration_test/app_smoke_test.dart -d <device> \
//     --dart-define=TEST_PAT=github_pat_xxx
// 未提供 TEST_PAT 时跳过。
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/app/app_router.dart';
import 'package:githubmobile/features/auth/auth_controller.dart';
import 'package:githubmobile/features/viewer/mermaid_view.dart';
import 'package:githubmobile/main.dart' as app;
import 'package:integration_test/integration_test.dart';
import 'package:webview_flutter/webview_flutter.dart';

const String _pat = String.fromEnvironment('TEST_PAT');

Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() cond,
  String what, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (cond()) {
      debugPrint('[smoke] ok: $what');
      return;
    }
  }
  fail('等待超时：$what');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('PAT 登录 → 目录 → Markdown + Mermaid', (tester) async {
    if (_pat.isEmpty) {
      debugPrint('[smoke] 跳过：未提供 TEST_PAT');
      return;
    }

    app.main();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));

    final container = ProviderScope.containerOf(
      tester.element(find.byType(MaterialApp)),
    );
    await container.read(authControllerProvider).signInWithToken(_pat);
    debugPrint('[smoke] 已注入 PAT 登录');

    await pumpUntil(tester, () => find.text('全部').evaluate().isNotEmpty,
        '仓库列表');

    // 直接把路由推到 docs/flow，避免依赖列表滚动位置
    container.read(routerProvider).push('/repo/Edwin-wen/AOSP_Learn?path=docs/flow');
    await pumpUntil(
      tester,
      () => find.textContaining('00-overview.md').evaluate().isNotEmpty,
      'docs/flow 目录内容',
    );

    await tester.tap(find.textContaining('00-overview.md').first);
    await pumpUntil(
      tester,
      () => find.byType(MermaidBlock).evaluate().isNotEmpty,
      'Markdown 中的 Mermaid 图块',
    );

    // iOS 上是占位卡片，点开全屏页验证真实渲染
    if (find.text('Mermaid 图表').evaluate().isNotEmpty) {
      await tester.tap(find.text('Mermaid 图表').first);
      await tester.pump(const Duration(seconds: 3));
      await pumpUntil(
        tester,
        () => find.byType(WebViewWidget).evaluate().isNotEmpty,
        '全屏 WebView',
      );
    }

    // 留时间给外部截图（验证图是否真的画出来）
    await tester.pump(const Duration(seconds: 90));
    debugPrint('[smoke] 完成');
  }, timeout: const Timeout(Duration(minutes: 6)));
}
