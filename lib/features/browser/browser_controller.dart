import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models.dart';
import '../../core/network/api_exception.dart';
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
    try {
      final repo = await api.repo(args.owner, args.repo);
      final branch = args.branch ?? repo.defaultBranch;
      final branches = await api.branches(args.owner, args.repo);
      final tree = await api.treeRecursive(args.owner, args.repo, branch);
      final index = RepoTreeIndex.build(tree);
      state = state.copyWith(
        loading: false,
        branch: branch,
        branches: branches,
        tree: index,
        truncatedFallback: tree.truncated,
      );
    } catch (e) {
      state = state.copyWith(loading: false, error: _msg(e));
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
    try {
      final file = await api.fileContent(args.owner, args.repo, path, branch);
      state = state.copyWith(file: file, fileLoading: false);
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
