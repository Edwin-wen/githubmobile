import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

import 'package:githubmobile/core/models.dart';
import 'package:githubmobile/core/storage/repo_cache.dart';
import 'package:githubmobile/core/network/api_exception.dart';
import 'package:githubmobile/features/auth/auth_controller.dart';
import 'package:githubmobile/features/browser/repo_browser_page.dart';
import 'package:githubmobile/features/viewer/code_viewer.dart';

import 'fake_api.dart';

/// 第一次读文件失败，第二次成功——用来验证「重试」是真的重新拉取。
class _FlakyApi extends FakeGithubApi {
  int fileCalls = 0;

  @override
  Future<FileContent> fileContent(
      String owner, String name, String path, String ref) async {
    fileCalls++;
    if (fileCalls == 1) {
      throw const NetworkException('模拟网络失败');
    }
    return super.fileContent(owner, name, path, ref);
  }
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('gh_retry'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  extraRefreshTest();

  testWidgets('文件加载失败后点「重试」会重新拉取，而不是关闭文件页', (tester) async {
    final api = _FlakyApi();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentApiProvider.overrideWithValue(api),
        currentUserProvider.overrideWithValue(const GhUser(login: 'octocat')),
        authTokenProvider.overrideWithValue(null),
        repoCacheProvider.overrideWithValue(RepoCache(baseDir: tmp)),
      ],
      child: const MaterialApp(
        home: RepoBrowserPage(owner: 'octocat', repo: 'hello-world'),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 进 lib → 打开 main.dart（第一次会失败）
    await tester.tap(find.text('lib').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('main.dart').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('模拟网络失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    // 点重试：应重新拉取并显示代码，而不是回到目录
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(api.fileCalls, 2, reason: '重试应触发第二次请求');
    expect(find.byType(CodeViewer), findsOneWidget, reason: '应展示文件内容');
    expect(find.textContaining('模拟网络失败'), findsNothing);
  });
}

/// 纯内存缓存：测试里不要碰真实文件 IO（flutter_test 的 FakeAsync 下会一直等）
class _MemCache extends RepoCache {
  _MemCache() : super(baseDir: Directory.systemTemp);
  final Map<String, String> _m = <String, String>{};

  @override
  Future<String?> read(String key, {Duration? maxAge}) async => _m[key];

  @override
  Future<void> write(String key, String payload) async {
    _m[key] = payload;
  }

  @override
  Future<void> clear() async => _m.clear();
}

/// 记录 tree 拉取次数，用于验证下拉刷新。
class _CountingApi extends FakeGithubApi {
  int treeCalls = 0;

  @override
  Future<RepoTree> treeRecursive(String owner, String name, String ref) {
    treeCalls++;
    return super.treeRecursive(owner, name, ref);
  }
}

// 便于在同一文件里追加第二个测试
void extraRefreshTest() {
  testWidgets('目录页下拉可刷新（重新拉取目录树）', (tester) async {
    final api = _CountingApi();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        currentApiProvider.overrideWithValue(api),
        currentUserProvider.overrideWithValue(const GhUser(login: 'octocat')),
        authTokenProvider.overrideWithValue(null),
        repoCacheProvider.overrideWithValue(_MemCache()),
      ],
      child: const MaterialApp(
        home: RepoBrowserPage(owner: 'octocat', repo: 'hello-world'),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final before = api.treeCalls;
    expect(before, greaterThan(0));

    // RefreshIndicator 需要分多步的下拉手势才会触发
    // 手势在测试环境里触发 RefreshIndicator 不稳定，这里直接调用它的 onRefresh，
    // 验证"下拉刷新确实接到 load()"这条接线（手势本身是 Flutter 标准行为）。
    final indicator =
        tester.widget<RefreshIndicator>(find.byType(RefreshIndicator).first);
    await indicator.onRefresh();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(api.treeCalls, greaterThan(before), reason: '下拉应重新拉取目录树');
  });
}
