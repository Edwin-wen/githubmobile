import 'package:flutter/material.dart';

import '../../core/models.dart';
import 'tree_index.dart';

/// 侧边栏的目录树。
///
/// 交互设计：
/// - 手机竖屏：作为 Drawer 使用，默认展开当前路径的祖先。
/// - 平板/横屏：常驻在左侧。
/// - 大仓库（节点数超阈值）时切换为「扁平静态列表 + 缩进」，
///   避免深度递归 ExpansionTile 带来的构建开销。
class RepoTreeSidebar extends StatefulWidget {
  const RepoTreeSidebar({
    super.key,
    required this.index,
    required this.currentDir,
    required this.openFilePath,
    required this.onSelectDir,
    required this.onSelectFile,
    this.onClose,
  });

  final RepoTreeIndex index;
  final String currentDir;
  final String? openFilePath;
  final ValueChanged<String> onSelectDir;
  final ValueChanged<String> onSelectFile;
  final VoidCallback? onClose;

  @override
  State<RepoTreeSidebar> createState() => _RepoTreeSidebarState();
}

class _RepoTreeSidebarState extends State<RepoTreeSidebar> {
  /// 已展开的目录路径集合。
  late Set<String> _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = <String>{..._ancestorsOf(widget.currentDir)};
  }

  @override
  void didUpdateWidget(covariant RepoTreeSidebar old) {
    super.didUpdateWidget(old);
    // 当前目录变化时自动展开祖先，保证当前项可见
    final needed = _ancestorsOf(widget.currentDir);
    if (!needed.every(_expanded.contains)) {
      setState(() => _expanded.addAll(needed));
    }
  }

  static List<String> _ancestorsOf(String path) {
    if (path.isEmpty) return const <String>[];
    final segments = path.split('/');
    final result = <String>[];
    var acc = '';
    for (final s in segments) {
      acc = acc.isEmpty ? s : '$acc/$s';
      result.add(acc);
    }
    return result;
  }

  void _toggle(String path) {
    setState(() {
      if (!_expanded.remove(path)) _expanded.add(path);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
          child: Row(
            children: <Widget>[
              Icon(Icons.account_tree_outlined,
                  size: 16, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '目录',
                  style: theme.textTheme.labelLarge
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 18,
                  icon: const Icon(Icons.close),
                  onPressed: widget.onClose,
                  tooltip: '关闭',
                ),
            ],
          ),
        ),
        const Divider(height: 0.6),
        Expanded(
          child: widget.index.needsFlatRendering
              ? _FlatTreeList(
                  index: widget.index,
                  currentDir: widget.currentDir,
                  openFilePath: widget.openFilePath,
                  onSelectDir: widget.onSelectDir,
                  onSelectFile: widget.onSelectFile,
                )
              : ListView(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  children: <Widget>[
                    _TreeRow(
                      node: TreeNode(
                        name: '根目录',
                        path: '',
                        type: TreeEntryType.dir,
                      ),
                      depth: 0,
                      isRoot: true,
                      isExpanded: true,
                      isSelected: widget.currentDir.isEmpty,
                      hasChildren:
                          (widget.index.byParent[''] ?? const []).isNotEmpty,
                      onToggle: () {},
                      onSelectDir: widget.onSelectDir,
                      onSelectFile: widget.onSelectFile,
                    ),
                    ..._buildChildren('', 1),
                  ],
                ),
        ),
      ],
    );
  }

  List<Widget> _buildChildren(String parentPath, int depth) {
    final children = widget.index.childrenOf(parentPath);
    final widgets = <Widget>[];
    for (final node in children) {
      final expanded = _expanded.contains(node.path);
      final hasChildren =
          node.isDir && widget.index.childrenOf(node.path).isNotEmpty;
      widgets.add(
        _TreeRow(
          node: node,
          depth: depth,
          isExpanded: expanded,
          isSelected: node.isDir
              ? widget.currentDir == node.path
              : widget.openFilePath == node.path,
          hasChildren: hasChildren,
          isOnCurrentPath: _isOnPath(node.path),
          onToggle: () => _toggle(node.path),
          onSelectDir: widget.onSelectDir,
          onSelectFile: widget.onSelectFile,
        ),
      );
      if (node.isDir && expanded) {
        widgets.addAll(_buildChildren(node.path, depth + 1));
      }
    }
    return widgets;
  }

  /// 该节点是否位于当前浏览路径上（用于高亮路径）。
  bool _isOnPath(String path) {
    if (!widget.currentDir.startsWith(path)) return false;
    return widget.currentDir.length > path.length &&
        widget.currentDir[path.length] == '/';
  }
}

class _TreeRow extends StatelessWidget {
  const _TreeRow({
    required this.node,
    required this.depth,
    required this.isExpanded,
    required this.isSelected,
    required this.hasChildren,
    required this.onToggle,
    required this.onSelectDir,
    required this.onSelectFile,
    this.isRoot = false,
    this.isOnCurrentPath = false,
  });

  final TreeNode node;
  final int depth;
  final bool isExpanded;
  final bool isSelected;
  final bool hasChildren;
  final bool isOnCurrentPath;
  final bool isRoot;
  final VoidCallback onToggle;
  final ValueChanged<String> onSelectDir;
  final ValueChanged<String> onSelectFile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final indent = 10.0 + depth * 14.0;

    final row = InkWell(
      onTap: () {
        if (node.isDir) {
          onSelectDir(node.path);
          if (hasChildren && !isExpanded) onToggle();
        } else {
          onSelectFile(node.path);
        }
      },
      child: Container(
        padding: EdgeInsets.only(
          left: indent,
          right: 12,
          top: 7,
          bottom: 7,
        ),
        color: isSelected
            ? theme.colorScheme.primary.withValues(alpha: 0.1)
            : Colors.transparent,
        child: Row(
          children: <Widget>[
            if (hasChildren)
              GestureDetector(
                onTap: onToggle,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Icon(
                    isExpanded ? Icons.expand_more : Icons.chevron_right,
                    size: 16,
                    color: muted,
                  ),
                ),
              )
            else
              const SizedBox(width: 18),
            Icon(
              node.isDir
                  ? (isExpanded && hasChildren
                      ? Icons.folder_open
                      : Icons.folder_outlined)
                  : _fileIcon(node),
              size: 15,
              color: node.isDir
                  ? (isSelected ? theme.colorScheme.primary : muted)
                  : muted,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                node.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected || isOnCurrentPath
                      ? FontWeight.w600
                      : FontWeight.normal,
                  color: isSelected ? theme.colorScheme.primary : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (isRoot) {
      return Container(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
        child: row,
      );
    }
    return row;
  }

  IconData _fileIcon(TreeNode node) {
    switch (fileIconName(node.name, node.extension)) {
      case 'markdown':
        return Icons.description_outlined;
      case 'code':
        return Icons.code;
      case 'config':
        return Icons.settings_suggest_outlined;
      case 'image':
        return Icons.image_outlined;
      case 'pdf':
        return Icons.picture_as_pdf_outlined;
      case 'archive':
        return Icons.folder_zip_outlined;
      case 'text':
        return Icons.article_outlined;
      default:
        return Icons.insert_drive_file_outlined;
    }
  }
}

/// 超大仓库使用的扁平列表（只展示目录，避免渲染数万行）。
class _FlatTreeList extends StatelessWidget {
  const _FlatTreeList({
    required this.index,
    required this.currentDir,
    required this.openFilePath,
    required this.onSelectDir,
    required this.onSelectFile,
  });

  final RepoTreeIndex index;
  final String currentDir;
  final String? openFilePath;
  final ValueChanged<String> onSelectDir;
  final ValueChanged<String> onSelectFile;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 只列出目录 + 当前目录下的文件，节点数可控
    final dirs = index.byPath.values.where((n) => n.isDir).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final currentFiles = index.childrenOf(currentDir).where((n) => n.isFile);

    return ListView(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: Text(
            '该仓库节点较多（${index.flatCount}），已切换为扁平目录列表',
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        const Divider(height: 0.6),
        for (final dir in dirs.take(2000))
          InkWell(
            onTap: () => onSelectDir(dir.path),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.folder_outlined, size: 14),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      dir.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: dir.path == currentDir
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (currentFiles.isNotEmpty) ...<Widget>[
          const Divider(height: 12),
          for (final f in currentFiles)
            InkWell(
              onTap: () => onSelectFile(f.path),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.insert_drive_file_outlined, size: 14),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        f.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: f.path == openFilePath
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ],
    );
  }
}
