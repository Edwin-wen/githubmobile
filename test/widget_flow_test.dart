import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/core/models.dart';
import 'package:githubmobile/core/storage/repo_cache.dart';
import 'package:githubmobile/features/auth/auth_controller.dart';
import 'package:githubmobile/features/browser/repo_browser_page.dart';
import 'package:githubmobile/features/repos/repo_list_page.dart';
import 'package:githubmobile/features/viewer/code_highlighter.dart';
import 'package:githubmobile/features/viewer/code_viewer.dart';
import 'package:githubmobile/features/viewer/markdown_viewer.dart';

import 'fake_api.dart';

/// 每个测试用独立的临时缓存目录：既避开 path_provider 的平台通道，
/// 也让缓存行为可预期（不会串测试）。
late Directory _tmpCacheDir;

Widget _wrap(Widget child) {
  return ProviderScope(
    overrides: [
      currentApiProvider.overrideWithValue(FakeGithubApi()),
      currentUserProvider.overrideWithValue(const GhUser(login: 'octocat')),
      authTokenProvider.overrideWithValue(null),
      repoCacheProvider.overrideWithValue(RepoCache(baseDir: _tmpCacheDir)),
    ],
    child: MaterialApp(home: child),
  );
}

void main() {
  setUp(() {
    _tmpCacheDir = Directory.systemTemp.createTempSync('gh_cache_test');
  });
  tearDown(() {
    if (_tmpCacheDir.existsSync()) {
      _tmpCacheDir.deleteSync(recursive: true);
    }
  });

  group('仓库列表页', () {
    testWidgets('加载并渲染仓库列表', (tester) async {
      await tester.pumpWidget(_wrap(const RepoListPage()));
      await tester.pump(); // 触发 post-frame 加载
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('octocat/hello-world'), findsOneWidget);
      expect(find.text('octocat/private-notes'), findsOneWidget);
      expect(find.text('My first repository on GitHub!'), findsOneWidget);
    });

    testWidgets('筛选私有仓库', (tester) async {
      await tester.pumpWidget(_wrap(const RepoListPage()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('私有'));
      await tester.pumpAndSettle();

      expect(find.text('octocat/private-notes'), findsOneWidget);
      expect(find.text('octocat/hello-world'), findsNothing);
    });

    testWidgets('筛选无结果时提示"该分类下没有仓库"', (tester) async {
      // 默认 800x600 视口里"归档" chip 会被横向滚出屏幕，放大视口以便点中
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrap(const RepoListPage()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 用 ChoiceChip 定位：列表卡片上也有“归档”徽标，纯文本会命中两个
      await tester.tap(find.widgetWithText(ChoiceChip, '归档'));
      await tester.pumpAndSettle();

      expect(find.text('该分类下没有仓库'), findsOneWidget);
      expect(find.text('没有匹配的仓库'), findsNothing);
    });

    testWidgets('搜索过滤', (tester) async {
      await tester.pumpWidget(_wrap(const RepoListPage()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byIcon(Icons.search));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'hello');
      await tester.pumpAndSettle();

      expect(find.text('octocat/hello-world'), findsOneWidget);
      expect(find.text('octocat/private-notes'), findsNothing);
    });
  });

  group('仓库浏览页', () {
    testWidgets('目录树与文件列表', (tester) async {
      await tester.pumpWidget(_wrap(
        const RepoBrowserPage(owner: 'octocat', repo: 'hello-world'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 根目录内容
      expect(find.text('lib'), findsWidgets);
      expect(find.text('README.md'), findsWidgets);

      // 进入 lib
      await tester.tap(find.text('lib').last);
      await tester.pumpAndSettle();
      expect(find.text('main.dart'), findsWidgets);
      expect(find.text('core'), findsWidgets);
    });

    testWidgets('仓库内搜索文件路径并能直接打开', (tester) async {
      await tester.pumpWidget(_wrap(
        const RepoBrowserPage(owner: 'octocat', repo: 'hello-world'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.byTooltip('搜索文件'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'main.dart');
      await tester.pumpAndSettle();

      expect(find.text('1 个结果'), findsOneWidget);
      expect(find.text('lib/main.dart'), findsWidgets);

      await tester.tap(find.text('lib/main.dart').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CodeViewer), findsOneWidget);
    });

    testWidgets('搜索无匹配时给出空态', (tester) async {
      await tester.pumpWidget(_wrap(
        const RepoBrowserPage(owner: 'octocat', repo: 'hello-world'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.byTooltip('搜索文件'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'zzz-not-exist');
      await tester.pumpAndSettle();

      expect(find.text('没有匹配的文件路径'), findsOneWidget);
    });

    testWidgets('长按文件弹出操作菜单（复制路径 / 在 GitHub 打开）', (tester) async {
      await tester.pumpWidget(_wrap(
        const RepoBrowserPage(owner: 'octocat', repo: 'hello-world'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.longPress(find.text('README.md').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('复制路径'), findsOneWidget);
      expect(find.text('在 GitHub 打开'), findsOneWidget);
    });

    testWidgets('打开代码文件显示行号状态栏', (tester) async {
      await tester.pumpWidget(_wrap(
        const RepoBrowserPage(owner: 'octocat', repo: 'hello-world'),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('lib').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('main.dart').last);
      await tester.pumpAndSettle();

      // 状态栏信息
      expect(find.textContaining('行'), findsWidgets);
      expect(find.byType(CodeViewer), findsOneWidget);
    });
  });

  group('渲染器', () {
    testWidgets('Markdown 渲染标题与代码块', (tester) async {
      await tester.pumpWidget(_wrap(
        const Scaffold(
          body: SingleChildScrollView(
            child: MarkdownViewer(
              markdown: '# 标题\n\n正文 **粗体**\n\n```dart\nvoid main() {}\n```\n',
              owner: 'octocat',
              repo: 'hello-world',
              branch: 'main',
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.textContaining('标题'), findsWidgets);
      expect(find.textContaining('正文'), findsWidgets);
      // 代码块语言标签
      expect(find.text('Dart'), findsOneWidget);
    });

    testWidgets('代码高亮生成带颜色的 span', (tester) async {
      final span = codeHighlighter.highlight(
        "void main() { print('hi'); }",
        language: 'dart',
        isDark: false,
        baseStyle: const TextStyle(),
      );
      final colors = <Color?>{};
      span.visitChildren((InlineSpan s) {
        if (s is TextSpan && s.style?.color != null) colors.add(s.style!.color);
        return true;
      });
      expect(colors, isNotEmpty, reason: '高亮应产生多种颜色');

      final plain = codeHighlighter.highlight(
        'plain text',
        language: null,
        isDark: false,
        baseStyle: const TextStyle(),
      );
      expect(plain.text, 'plain text');
    });

    test('语言识别覆盖常见类型', () {
      expect(codeHighlighter.languageFor('main.dart', 'dart'), 'dart');
      expect(codeHighlighter.languageFor('a.ts', 'ts'), 'typescript');
      expect(codeHighlighter.languageFor('Dockerfile', ''), 'dockerfile');
      expect(codeHighlighter.languageFor('pubspec.yaml', 'yaml'), 'yaml');
      expect(codeHighlighter.languageFor('unknown.zzz', 'zzz'), isNull);
    });
  });
}
