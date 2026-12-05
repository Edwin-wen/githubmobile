import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import 'dart:convert';

import '../../core/network/api_exception.dart';
import '../../core/storage/repo_cache.dart';
import '../auth/auth_controller.dart';
import 'tree_index.dart';

/// 仓库浏览器状态：分支、树、当前路径、当前文件。
class BrowserState {
  const BrowserState({
    this.branch,
    this.branches = const <GhBranch>[],
    this.tree,
    this.loading = true,
    this.error,
    this.currentDir = '',
    this.openFilePath,
    this.file,
    this.fileLoading = false,
    this.fileError,
    this.truncatedFallback = false,
    this.offline = false,
  });

  final String? branch;
  final List<GhBranch> branches;
  final RepoTreeIndex? tree;
  final bool loading;
  final String? error;
  final String currentDir;
  final String? openFilePath;
  final FileContent? file;
  final bool fileLoading;
  final String? fileError;

  /// 树被 GitHub 截断时是否已降级为逐目录加载。
  final bool truncatedFallback;

  /// 当前展示的是磁盘缓存，且最近一次刷新失败（离线）。
  final bool offline;

  BrowserState copyWith({
    String? branch,
    List<GhBranch>? branches,
    RepoTreeIndex? tree,
    bool? loading,
    String? error,
    bool clearError = false,
    String? currentDir,
    String? openFilePath,
    bool clearOpenFile = false,
    FileContent? file,
    bool? fileLoading,
    String? fileError,
    bool clearFileError = false,
    bool? truncatedFallback,
    bool? offline,
  }) =>
      BrowserState(
        branch: branch ?? this.branch,
        branches: branches ?? this.branches,
        tree: tree ?? this.tree,
        loading: loading ?? this.loading,
        error: clearError ? null : (error ?? this.error),
        currentDir: currentDir ?? this.currentDir,
        openFilePath: clearOpenFile ? null : (openFilePath ?? this.openFilePath),
        file: clearOpenFile ? null : (file ?? this.file),
        fileLoading: fileLoading ?? this.fileLoading,
        fileError: clearFileError ? null : (fileError ?? this.fileError),
        truncatedFallback: truncatedFallback ?? this.truncatedFallback,
        offline: offline ?? this.offline,
      );
}

class BrowserArgs {
  const BrowserArgs({required this.owner, required this.repo, this.branch});
  final String owner;
  final String repo;
  final String? branch;

  @override
  bool operator ==(Object other) =>
      other is BrowserArgs &&
      other.owner == owner &&
      other.repo == repo &&
      other.branch == branch;

  @override
  int get hashCode => Object.hash(owner, repo, branch);
}

class BrowserController extends Notifier<BrowserState> {
  /// 由 family 的 create 回调注入（Riverpod 3 中 family 参数不经过构造器）。
  BrowserArgs args = const BrowserArgs(owner: '', repo: '');

  @override
  BrowserState build() {
    return const BrowserState();
  }

  /// 由 UI 在拿到 args 后调用一次（幂等）。
  void ensureLoaded(BrowserArgs a) {
    if (args == a && (state.loading || state.tree != null || state.error != null)) {
      return;
    }
    args = a;
    Future<void>.microtask(load);
  }

  Future<void> load() async {
    state = state.copyWith(loading: true, clearError: true);
    final api = ref.read(currentApiProvider);
    final cache = ref.read(repoCacheProvider);
    final metaKey = repoMetaCacheKey(args.owner, args.repo);

    // ---- 第一步：缓存优先，先用本地数据把界面撑起来（离线也能进） ----
    var branch = args.branch;
    var branches = state.branches;
    final metaRaw = await cache.read(metaKey);
    if (metaRaw != null) {
      try {
        final meta = jsonDecode(metaRaw) as Map<String, dynamic>;
        branch ??= meta['defaultBranch'] as String?;
        final rawBranches = (meta['branches'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>();
        if (rawBranches.isNotEmpty) {
          branches = rawBranches
              .map((b) => GhBranch(
                    name: b['name'] as String? ?? '',
                    sha: b['sha'] as String? ?? '',
                  ))
              .where((b) => b.name.isNotEmpty)
              .toList(growable: false);
        }
      } catch (_) {
        // 元信息损坏就当没有
      }
    }

    if (state.tree == null && branch != null) {
      final cachedTree =
          await cache.read(repoTreeCacheKey(args.owner, args.repo, branch));
      if (cachedTree != null) {
        try {
          final tree =
              RepoTree.fromJson(jsonDecode(cachedTree) as Map<String, dynamic>);
          state = state.copyWith(
            loading: false,
            branch: branch,
            branches: branches,
            tree: RepoTreeIndex.build(tree),
            truncatedFallback: tree.truncated,
          );
        } catch (_) {
          // 缓存损坏则忽略，交给网络
        }
      }
    }

    // ---- 第二步：网络刷新 ----
    try {
      final repo = await api.repo(args.owner, args.repo);
      final resolvedBranch = args.branch ?? repo.defaultBranch;
      final freshBranches = await api.branches(args.owner, args.repo);
      final tree = await api.treeRecursive(args.owner, args.repo, resolvedBranch);

      state = state.copyWith(
        loading: false,
        branch: resolvedBranch,
        branches: freshBranches,
        tree: RepoTreeIndex.build(tree),
        truncatedFallback: tree.truncated,
        offline: false,
      );

      await cache.write(
        metaKey,
        jsonEncode(<String, dynamic>{
          'defaultBranch': repo.defaultBranch,
          'branches': freshBranches
              .map((b) => <String, String>{'name': b.name, 'sha': b.sha})
              .toList(growable: false),
        }),
      );
      await cache.write(
        repoTreeCacheKey(args.owner, args.repo, resolvedBranch),
        jsonEncode(tree.toJson()),
      );
    } catch (e) {
      // 有缓存时降级为"离线查看"，而不是直接报错
      if (state.tree != null) {
        state = state.copyWith(loading: false, offline: true);
      } else {
        state = state.copyWith(loading: false, error: _msg(e));
      }
    }
  }

  Future<void> switchBranch(String branch) async {
    if (branch == state.branch) return;
    state = state.copyWith(
      branch: branch,
      loading: true,
      clearOpenFile: true,
      currentDir: '',
      clearError: true,
    );
    await load();
  }

  /// 从仓库列表「重新进入」仓库时调用：回到根目录（或指定路径）并关闭已打开的文件。
  ///
  /// 为什么需要它：`browserProvider` 是 family 且非 autoDispose，同参数的状态会跨路由保留，
  /// 不重置的话用户从列表点进仓库会直接看到上次打开的文件，而不是目录。
  void enterFresh({String? path}) {
    state = state.copyWith(currentDir: path ?? '', clearOpenFile: true);
  }

  void openDir(String path) {
    state = state.copyWith(currentDir: path, clearOpenFile: true);
  }

  Future<void> openFile(String path) async {
    final branch = state.branch;
    if (branch == null) return;
    state = state.copyWith(
      openFilePath: path,
      fileLoading: true,
      clearFileError: true,
      file: null,
    );

    final api = ref.read(currentApiProvider);
    final cache = ref.read(repoCacheProvider);
    // 内容按 blob sha 寻址：命中即最终内容，不需要再用网络校验。
    final sha = state.tree?.byPath[path]?.sha;
    final cacheKey =
        (sha == null || sha.isEmpty) ? null : repoFileCacheKey(args.owner, args.repo, sha);

    if (cacheKey != null) {
      final cached = await cache.read(cacheKey, maxAge: const Duration(days: 3650));
      if (cached != null) {
        final name = path.split('/').last;
        state = state.copyWith(
          file: FileContent(
            path: path,
            name: name,
            size: utf8.encode(cached).length,
            sha: sha!,
            text: cached,
          ),
          fileLoading: false,
        );
        return;
      }
    }

    try {
      final file = await api.fileContent(args.owner, args.repo, path, branch);
      state = state.copyWith(file: file, fileLoading: false);
      final text = file.text;
      if (cacheKey != null && text != null && !file.isBinary && !file.isTooLarge) {
        await cache.write(cacheKey, text);
      }
    } catch (e) {
      state = state.copyWith(fileLoading: false, fileError: _msg(e));
    }
  }

  void closeFile() => state = state.copyWith(clearOpenFile: true);

  void goUp() {
    final dir = state.currentDir;
    if (dir.isEmpty) return;
    final slash = dir.lastIndexOf('/');
    openDir(slash <= 0 ? '' : dir.substring(0, slash));
  }

  String _msg(Object e) => e is GhException ? e.message : e.toString();
}

/// 以仓库为 key 的 family provider。
final browserProvider = NotifierProvider.family<BrowserController, BrowserState,
    BrowserArgs>((BrowserArgs arg) => BrowserController());
