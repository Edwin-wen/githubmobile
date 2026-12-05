import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/core/models.dart';
import 'package:githubmobile/core/network/api_exception.dart';
import 'package:githubmobile/core/storage/repo_cache.dart';
import 'package:githubmobile/features/auth/auth_controller.dart';
import 'package:githubmobile/features/browser/browser_controller.dart';
import 'package:githubmobile/features/repos/repo_list_page.dart';

import 'fake_api.dart';

/// 网络全部失败，用来验证"有缓存就离线可用"。
class _OfflineApi extends FakeGithubApi {
  @override
  Future<GhRepo> repo(String owner, String name) async =>
      throw const NetworkException('offline');

  @override
  Future<List<GhBranch>> branches(String owner, String name) async =>
      throw const NetworkException('offline');

  @override
  Future<RepoTree> treeRecursive(String owner, String name, String ref) async =>
      throw const NetworkException('offline');

  @override
  Future<List<GhRepo>> userRepos(
          {int page = 1, int perPage = 30, String sort = 'updated'}) async =>
      throw const NetworkException('offline');

  @override
  Future<FileContent> fileContent(
          String owner, String name, String path, String ref) async =>
      throw const NetworkException('offline');
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('gh_offline'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  group('RepoCache', () {
    test('写入后能读回；超过 TTL 视为失效', () async {
      var now = DateTime(2026, 12, 5, 12);
      final cache = RepoCache(baseDir: tmp, clock: () => now);

      await cache.write('k1', 'hello');
      expect(await cache.read('k1'), 'hello');

      now = now.add(RepoCache.ttl + const Duration(minutes: 1));
      expect(await cache.read('k1'), isNull, reason: '过期应返回 null');
    });

    test('键哈希稳定且不同键不冲突', () {
      expect(RepoCache.hashKey('a/b@main'), RepoCache.hashKey('a/b@main'));
      expect(RepoCache.hashKey('a/b@main'), isNot(RepoCache.hashKey('a/b@dev')));
      expect(RepoCache.hashKey('x'), hasLength(16));
    });

    test('缓存文件损坏时返回 null 而不是抛异常', () async {
      final cache = RepoCache(baseDir: tmp);
      await cache.write('bad', 'v');
      final file = File('${tmp.path}/repo_cache/${RepoCache.hashKey('bad')}.json');
      file.writeAsStringSync('{not json');
      expect(await cache.read('bad'), isNull);
    });

    test('clear 清空缓存', () async {
      final cache = RepoCache(baseDir: tmp);
      await cache.write('a', '1');
      await cache.clear();
      expect(await cache.read('a'), isNull);
    });
  });

  group('离线可用', () {
    test('仓库列表也能离线展示（列表缓存 + 离线标记）', () async {
      final cache = RepoCache(baseDir: tmp);
      final repo = GhRepo.fromJson(<String, dynamic>{
        'id': 1,
        'name': 'hello-world',
        'full_name': 'octocat/hello-world',
        'default_branch': 'main',
        'owner': <String, dynamic>{'login': 'octocat'},
      });
      await cache.write(
        'repos:octocat',
        jsonEncode(<Map<String, dynamic>>[repo.toJson()]),
      );

      final container = ProviderContainer(overrides: [
        currentApiProvider.overrideWithValue(_OfflineApi()),
        repoCacheProvider.overrideWithValue(cache),
        currentUserProvider
            .overrideWithValue(const GhUser(login: 'octocat')),
      ]);
      addTearDown(container.dispose);

      container.read(repoListProvider.notifier).loadInitial();
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        if (container.read(repoListProvider).repos.isNotEmpty) break;
      }

      final state = container.read(repoListProvider);
      expect(state.repos.single.fullName, 'octocat/hello-world');
      expect(state.offline, isTrue, reason: '网络失败应标记离线但保留列表');
      expect(state.error, isNull);
    });

    test('网络失败但有树缓存时，进入离线模式而不是报错', () async {
      final cache = RepoCache(baseDir: tmp);
      final tree = RepoTree.fromJson(<String, dynamic>{
        'sha': 'x',
        'truncated': false,
        'tree': <Map<String, dynamic>>[
          {'path': 'README.md', 'type': 'blob', 'size': 10},
          {'path': 'lib', 'type': 'tree'},
          {'path': 'lib/main.dart', 'type': 'blob', 'size': 20},
        ],
      });
      // 真实场景里 meta 与 tree 是一起写的
      await cache.write(
        repoMetaCacheKey('octocat', 'hello-world'),
        jsonEncode(<String, dynamic>{
          'defaultBranch': 'main',
          'branches': <Map<String, String>>[
            {'name': 'main', 'sha': 'x'},
          ],
        }),
      );
      await cache.write(
        repoTreeCacheKey('octocat', 'hello-world', 'main'),
        jsonEncode(tree.toJson()),
      );

      final container = ProviderContainer(overrides: [
        currentApiProvider.overrideWithValue(_OfflineApi()),
        repoCacheProvider.overrideWithValue(cache),
      ]);
      addTearDown(container.dispose);

      final args = const BrowserArgs(owner: 'octocat', repo: 'hello-world');
      container.read(browserProvider(args).notifier).ensureLoaded(args);

      // 等异步加载跑完
      for (var i = 0; i < 40; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        if (container.read(browserProvider(args)).tree != null) break;
      }

      final state = container.read(browserProvider(args));
      expect(state.tree, isNotNull, reason: '应从缓存拿到目录树');
      expect(state.error, isNull, reason: '有缓存时不应报错');
      expect(state.offline, isTrue, reason: '刷新失败应标记离线');
      expect(state.currentDir, '');
      expect(state.tree!.childrenOf('').map((n) => n.name),
          containsAll(<String>['lib', 'README.md']));
    });
  });
}
