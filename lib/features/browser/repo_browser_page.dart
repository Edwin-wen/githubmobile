import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/widgets/offline_banner.dart';
import '../viewer/file_viewer.dart';
import 'browser_controller.dart';
import 'tree_index.dart';
import 'tree_sidebar.dart';

/// 仓库浏览主页面。
///
/// 布局策略（移动优先）：
/// - 宽度 < 720：单栏 + 抽屉侧边栏（Drawer）
/// - 宽度 >= 720（平板/横屏）：左侧常驻目录树 + 右侧内容
class RepoBrowserPage extends ConsumerStatefulWidget {
  const RepoBrowserPage({
    super.key,
    required this.owner,
    required this.repo,
    this.initialBranch,
    this.initialPath,
  });

  final String owner;
  final String repo;
  final String? initialBranch;
  final String? initialPath;

  @override
  ConsumerState<RepoBrowserPage> createState() => _RepoBrowserPageState();
}

class _RepoBrowserPageState extends ConsumerState<RepoBrowserPage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final TextEditingController _searchCtrl = TextEditingController();
  late final BrowserArgs _args;

  bool _searching = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _toggleSearch({bool on = true}) {
    setState(() {
      _searching = on;
      if (!on) _searchCtrl.clear();
    });
  }

  @override
  void initState() {
    super.initState();
    _args = BrowserArgs(
      owner: widget.owner,
      repo: widget.repo,
      branch: widget.initialBranch,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctrl = ref.read(browserProvider(_args).notifier);
      // 每次新进入都从根（或深链路径）开始，避免复用到上次的文件状态
      ctrl.enterFresh(
        path: (widget.initialPath?.isNotEmpty ?? false) ? widget.initialPath : null,
      );
      ctrl.ensureLoaded(_args);
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(browserProvider(_args));
    final ctrl = ref.read(browserProvider(_args).notifier);
    final width = MediaQuery.sizeOf(context).width;
    final twoPane = width >= 720;

    // Drawer 不是一个路由，必须显式 closeDrawer()；
    // 早期用 Navigator.maybePop() 会导致选中目录后抽屉不关闭（甚至误弹出页面）。
    void closeDrawerIfNeeded() {
      if (!twoPane) _scaffoldKey.currentState?.closeDrawer();
    }

    final sidebar = state.tree == null
        ? const SizedBox.shrink()
        : RepoTreeSidebar(
            index: state.tree!,
            currentDir: state.currentDir,
            openFilePath: state.openFilePath,
            onSelectDir: (path) {
              ctrl.openDir(path);
              closeDrawerIfNeeded();
            },
            onSelectFile: (path) {
              ctrl.openFile(path);
              closeDrawerIfNeeded();
            },
            onClose: twoPane ? null : closeDrawerIfNeeded,
          );

    return Scaffold(
      key: _scaffoldKey,
      drawer: twoPane
          ? null
          : Drawer(
              width: 300,
              child: SafeArea(child: sidebar),
            ),
      appBar: _buildAppBar(state, ctrl, twoPane),
      body: state.loading && state.tree == null
          ? const Center(child: CircularProgressIndicator())
          : state.error != null && state.tree == null
              ? _ErrorPane(message: state.error!, onRetry: ctrl.load)
              : Row(
                  children: <Widget>[
                    if (twoPane) ...<Widget>[
                      SizedBox(
                        width: 300,
                        child: Material(
                          color: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withValues(alpha: 0.25),
                          child: SafeArea(top: false, child: sidebar),
                        ),
                      ),
                      const VerticalDivider(width: 0.6),
                    ],
                    Expanded(
                      child: _searching && _searchCtrl.text.trim().isNotEmpty
                          ? _SearchResults(
                              tree: state.tree,
                              query: _searchCtrl.text.trim(),
                              onOpenDir: (path) {
                                ctrl.openDir(path);
                                _toggleSearch(on: false);
                              },
                              onOpenFile: (path) {
                                ctrl.openFile(path);
                                _toggleSearch(on: false);
                              },
                            )
                          : state.openFilePath != null
                          ? Column(
                              children: <Widget>[
                                if (state.offline) const OfflineBanner(),
                                Expanded(
                                  child: _FilePane(
                                    state: state,
                                    owner: widget.owner,
                                    repo: widget.repo,
                                    onClose: ctrl.closeFile,
                                    onRetry: () => ctrl.openFile(
                                        state.openFilePath ?? ''),
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              children: <Widget>[
                                if (state.offline) const OfflineBanner(),
                                Expanded(
                                  child: _DirPane(
                                    state: state,
                                    owner: widget.owner,
                                    repo: widget.repo,
                                    onOpenDir: ctrl.openDir,
                                    onOpenFile: ctrl.openFile,
                                    onGoUp: ctrl.goUp,
                                    onReload: ctrl.load,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ],
                ),
    );
  }

  PreferredSizeWidget _buildAppBar(
    BrowserState state,
    BrowserController ctrl,
    bool twoPane,
  ) {
    final theme = Theme.of(context);
    final tree = state.tree;
    final isFileOpen = state.openFilePath != null;

    return AppBar(
      leading: _searching
          ? IconButton(
              icon: const Icon(Icons.close),
              tooltip: '关闭搜索',
              onPressed: () => _toggleSearch(on: false),
            )
          : isFileOpen
          ? IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: '返回目录',
              onPressed: ctrl.closeFile,
            )
          : twoPane
              ? null
              : Builder(
                  builder: (context) => IconButton(
                    icon: const Icon(Icons.menu),
                    tooltip: '目录',
                    onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                  ),
                ),
      titleSpacing: (isFileOpen || _searching) ? 0 : null,
      title: _searching
          ? TextField(
              controller: _searchCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '搜索文件路径…（如 auth/login）',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                isDense: true,
              ),
              style: const TextStyle(fontSize: 15),
              onChanged: (_) => setState(() {}),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  isFileOpen
                      ? state.openFilePath!.split('/').last
                      : '${widget.owner}/${widget.repo}',
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                ),
                if (!isFileOpen && state.branch != null)
                  Text(
                    state.branch!,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
              ],
            ),
      actions: <Widget>[
        if (!_searching && tree != null)
          IconButton(
            tooltip: '搜索文件',
            icon: const Icon(Icons.search, size: 20),
            onPressed: () => _toggleSearch(),
          ),
        if (!_searching && !isFileOpen)
          PopupMenuButton<String>(
            tooltip: '切换分支',
            icon: const Icon(Icons.alt_route, size: 20),
            onSelected: ctrl.switchBranch,
            itemBuilder: (context) => state.branches
                .map(
                  (b) => PopupMenuItem<String>(
                    value: b.name,
                    child: Row(
                      children: <Widget>[
                        if (b.name == state.branch)
                          Icon(Icons.check,
                              size: 14, color: theme.colorScheme.primary)
                        else
                          const SizedBox(width: 14),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            b.name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: b.name == state.branch
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        if (!_searching && tree != null)
          IconButton(
            tooltip: '在 GitHub 打开',
            icon: const Icon(Icons.open_in_new, size: 20),
            onPressed: () {
              final path = state.openFilePath ?? state.currentDir;
              final url = 'https://github.com/${widget.owner}/${widget.repo}'
                  '/tree/${state.branch}${path.isEmpty ? '' : '/$path'}';
              // 交给系统浏览器
              final uri = Uri.tryParse(url);
              if (uri != null) {
                launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
          ),
      ],
      bottom: (isFileOpen || _searching)
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(34),
              child: _BreadcrumbBar(
                owner: widget.owner,
                repo: widget.repo,
                path: state.currentDir,
                onTap: ctrl.openDir,
              ),
            ),
    );
  }
}

/// 面包屑导航。
class _BreadcrumbBar extends StatelessWidget {
  const _BreadcrumbBar({
    required this.owner,
    required this.repo,
    required this.path,
    required this.onTap,
  });

  final String owner;
  final String repo;
  final String path;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final crumbs = RepoTreeIndex.breadcrumbs(path);

    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: <Widget>[
          _CrumbChip(
            label: repo,
            onTap: () => onTap(''),
            isFirst: true,
            bold: crumbs.isEmpty,
          ),
          for (final c in crumbs) ...<Widget>[
            Icon(Icons.chevron_right,
                size: 15, color: theme.colorScheme.onSurfaceVariant),
            _CrumbChip(
              label: c.label,
              onTap: () => onTap(c.path),
              bold: c.path == path,
            ),
          ],
        ],
      ),
    );
  }
}

class _CrumbChip extends StatelessWidget {
  const _CrumbChip({
    required this.label,
    required this.onTap,
    this.bold = false,
    this.isFirst = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool bold;
  final bool isFirst;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
              color: bold
                  ? theme.colorScheme.onSurface
                  : theme.colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}

/// 目录内容区。
class _DirPane extends StatelessWidget {
  const _DirPane({
    required this.state,
    required this.owner,
    required this.repo,
    required this.onOpenDir,
    required this.onOpenFile,
    required this.onGoUp,
    required this.onReload,
  });

  final BrowserState state;
  final String owner;
  final String repo;
  final ValueChanged<String> onOpenDir;
  final ValueChanged<String> onOpenFile;
  final VoidCallback onGoUp;
  final Future<void> Function() onReload;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tree = state.tree;
    if (tree == null) return const SizedBox.shrink();

    final children = tree.childrenOf(state.currentDir);

    if (children.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.folder_off_outlined,
                size: 40, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 10),
            Text('空目录',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                )),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: onReload,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: children.length + (state.currentDir.isEmpty ? 0 : 1),
        separatorBuilder: (_, _) => const Divider(height: 0.6, indent: 46),
        itemBuilder: (context, index) {
          if (state.currentDir.isNotEmpty && index == 0) {
            return ListTile(
              leading: const Icon(Icons.arrow_upward, size: 18),
              title: const Text('返回上级', style: TextStyle(fontSize: 14)),
              onTap: onGoUp,
            );
          }
          final i = index - (state.currentDir.isEmpty ? 0 : 1);
          final node = children[i];
          return _EntryRow(
            node: node,
            onTap: () => node.isDir ? onOpenDir(node.path) : onOpenFile(node.path),
            onLongPress: () => showEntryMenu(
              context,
              node: node,
              owner: owner,
              repo: repo,
              branch: state.branch ?? 'HEAD',
              onOpen: () =>
                  node.isDir ? onOpenDir(node.path) : onOpenFile(node.path),
            ),
          );
        },
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.node,
    required this.onTap,
    this.onLongPress,
    this.label,
  });

  final TreeNode node;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  /// 显示文本。目录列表里用文件名，搜索结果里用完整路径（便于区分同名文件）。
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    final (IconData icon, Color? color) = node.isDir
        ? (Icons.folder_outlined, null)
        : switch (fileIconName(node.name, node.extension)) {
            'markdown' => (Icons.description_outlined, null),
            'code' => (Icons.code, null),
            'config' => (Icons.settings_suggest_outlined, null),
            'image' => (Icons.image_outlined, null),
            'pdf' => (Icons.picture_as_pdf_outlined, null),
            'archive' => (Icons.folder_zip_outlined, null),
            _ => (Icons.insert_drive_file_outlined, null),
          };

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 17, color: color ?? muted),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label ?? node.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14),
              ),
            ),
            if (node.isFile)
              Text(
                _sizeLabel(node.size),
                style: theme.textTheme.labelSmall?.copyWith(color: muted),
              ),
            if (node.isDir)
              Icon(Icons.chevron_right, size: 16, color: muted),
          ],
        ),
      ),
    );
  }

  static String _sizeLabel(int bytes) {
    if (bytes <= 0) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

/// 单文件查看区。
class _FilePane extends StatelessWidget {
  const _FilePane({
    required this.state,
    required this.owner,
    required this.repo,
    required this.onClose,
    required this.onRetry,
  });

  final BrowserState state;
  final String owner;
  final String repo;
  final VoidCallback onClose;

  /// 重新拉取当前文件（之前误传成 onClose，点「重试」会直接关掉文件页）。
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (state.fileLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.fileError != null) {
      return _ErrorPane(message: state.fileError!, onRetry: onRetry);
    }
    final file = state.file;
    if (file == null) return const SizedBox.shrink();

    return FileViewer(
      file: file,
      owner: owner,
      repo: repo,
      branch: state.branch ?? 'HEAD',
    );
  }
}

class _ErrorPane extends StatelessWidget {
  const _ErrorPane({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.error_outline, size: 40, color: theme.colorScheme.error),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}


/// 长按条目的操作菜单：复制路径 / 在 GitHub 打开 / 直接打开。
Future<void> showEntryMenu(
  BuildContext context, {
  required TreeNode node,
  required String owner,
  required String repo,
  required String branch,
  required VoidCallback onOpen,
}) async {
  final url = node.isDir
      ? 'https://github.com/$owner/$repo/tree/$branch/${node.path}'
      : 'https://github.com/$owner/$repo/blob/$branch/${node.path}';

  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: <Widget>[
                  Icon(node.isDir ? Icons.folder_outlined : Icons.description_outlined,
                      size: 16, color: theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      node.path,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            ListTile(
              leading: const Icon(Icons.open_in_new),
              title: const Text('打开'),
              onTap: () {
                Navigator.of(ctx).pop();
                onOpen();
              },
            ),
            ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: const Text('复制路径'),
              onTap: () {
                Clipboard.setData(ClipboardData(text: node.path));
                Navigator.of(ctx).pop();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('已复制：${node.path}')),
                );
              },
            ),
            ListTile(
              leading: const Icon(Icons.public),
              title: const Text('在 GitHub 打开'),
              onTap: () {
                Navigator.of(ctx).pop();
                final uri = Uri.tryParse(url);
                if (uri != null) {
                  launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      );
    },
  );
}

/// 仓库内文件搜索：按路径过滤，结果可直接点开。
class _SearchResults extends StatelessWidget {
  const _SearchResults({
    required this.tree,
    required this.query,
    required this.onOpenDir,
    required this.onOpenFile,
  });

  final RepoTreeIndex? tree;
  final String query;
  final ValueChanged<String> onOpenDir;
  final ValueChanged<String> onOpenFile;

  static const int _maxResults = 300;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final index = tree;
    if (index == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final q = query.toLowerCase();
    final matches = <TreeNode>[];
    for (final node in index.byPath.values) {
      if (node.path.toLowerCase().contains(q)) {
        matches.add(node);
        if (matches.length >= _maxResults) break;
      }
    }
    matches.sort((a, b) => a.path.compareTo(b.path));

    if (matches.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.search_off,
                size: 40, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 10),
            Text('没有匹配的文件路径',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      );
    }

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Row(
            children: <Widget>[
              Text('${matches.length} 个结果',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              if (matches.length >= _maxResults) ...<Widget>[
                const SizedBox(width: 6),
                Text('（仅显示前 $_maxResults 个）',
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ],
            ],
          ),
        ),
        const Divider(height: 0.6),
        Expanded(
          child: ListView.separated(
            itemCount: matches.length,
            separatorBuilder: (_, _) => const Divider(height: 0.6, indent: 46),
            itemBuilder: (context, i) {
              final node = matches[i];
              return _EntryRow(
                node: node,
                label: node.path,
                onTap: () => node.isDir
                    ? onOpenDir(node.path)
                    : onOpenFile(node.path),
              );
            },
          ),
        ),
      ],
    );
  }
}
