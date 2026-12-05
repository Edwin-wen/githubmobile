import '../../core/app_config.dart';
import '../../core/models.dart';

/// 把 Git Tree 的扁平 entries 组织成可渲染的树。
///
/// GitHub 的 `git/trees?recursive=1` 返回的是**全路径扁平列表**，
/// 需要在客户端重建层级。这里提供两种视图：
/// - 层级结构（用于侧边栏折叠树）
/// - 按目录分组的索引（用于内容区快速取某目录的子项）
class RepoTreeIndex {
  RepoTreeIndex._({
    required this.root,
    required this.byParent,
    required this.byPath,
    required this.flatCount,
    required this.truncated,
  });

  /// 根节点（path 为空）。
  final TreeNode root;

  /// 父目录路径 -> 直接子节点（目录优先，再按名称排序）。
  final Map<String, List<TreeNode>> byParent;

  final Map<String, TreeNode> byPath;
  final int flatCount;
  final bool truncated;

  factory RepoTreeIndex.build(RepoTree tree) {
    final byParent = <String, List<TreeNode>>{};
    final byPath = <String, TreeNode>{};
    final rootNode = TreeNode(name: '', path: '', type: TreeEntryType.dir);

    for (final entry in tree.entries) {
      // 忽略子模块条目，它们不是可浏览的文件
      if (entry.type == TreeEntryType.submodule) continue;

      final node = TreeNode(
        name: entry.name,
        path: entry.path,
        type: entry.type,
        size: entry.size,
        sha: entry.sha,
      );
      byPath[entry.path] = node;

      final slash = entry.path.lastIndexOf('/');
      final parentPath = slash < 0 ? '' : entry.path.substring(0, slash);
      byParent.putIfAbsent(parentPath, () => <TreeNode>[]).add(node);
    }

    // 排序：目录优先，然后按自然名（忽略大小写）
    for (final list in byParent.values) {
      list.sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    }

    for (final node in byPath.values) {
      if (node.isDir) {
        node.children = byParent[node.path] ?? const <TreeNode>[];
      }
    }
    rootNode.children = byParent[''] ?? const <TreeNode>[];

    return RepoTreeIndex._(
      root: rootNode,
      byParent: byParent,
      byPath: byPath,
      flatCount: byPath.length,
      truncated: tree.truncated,
    );
  }

  /// 取某目录的直接子项。
  List<TreeNode> childrenOf(String dirPath) =>
      byParent[dirPath] ?? const <TreeNode>[];

  /// 判断是否需要切换到扁平渲染（超大仓库）。
  bool get needsFlatRendering => flatCount > 3000;

  /// 生成面包屑：'' -> []; 'a/b/c' -> ['a','a/b','a/b/c']。
  static List<({String label, String path})> breadcrumbs(String path) {
    if (path.isEmpty) return const <({String label, String path})>[];
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    final result = <({String label, String path})>[];
    var acc = '';
    for (final seg in segments) {
      acc = acc.isEmpty ? seg : '$acc/$seg';
      result.add((label: seg, path: acc));
    }
    return result;
  }
}

class TreeNode {
  TreeNode({
    required this.name,
    required this.path,
    required this.type,
    this.size = 0,
    this.sha = '',
    this.children = const <TreeNode>[],
  });

  final String name;
  final String path;
  final TreeEntryType type;
  final int size;
  final String sha;
  List<TreeNode> children;

  bool get isDir => type == TreeEntryType.dir;
  bool get isFile => type == TreeEntryType.file;

  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }
}

/// 目录/文件类型到图标的映射（三端统一用 Material Icons）。
String fileIconName(String name, String ext) {
  switch (ext) {
    case 'md':
    case 'markdown':
    case 'mdx':
      return 'markdown';
    case 'dart':
    case 'js':
    case 'mjs':
    case 'ts':
    case 'tsx':
    case 'jsx':
    case 'py':
    case 'go':
    case 'rs':
    case 'java':
    case 'kt':
    case 'kts':
    case 'swift':
    case 'c':
    case 'h':
    case 'cpp':
    case 'hpp':
    case 'cc':
    case 'cs':
    case 'rb':
    case 'php':
    case 'sh':
    case 'bash':
    case 'zsh':
    case 'ps1':
    case 'lua':
    case 'pl':
    case 'r':
    case 'scala':
    case 'ets':
      return 'code';
    case 'json':
    case 'yaml':
    case 'yml':
    case 'toml':
    case 'ini':
    case 'xml':
    case 'gradle':
      return 'config';
    case 'png':
    case 'jpg':
    case 'jpeg':
    case 'gif':
    case 'webp':
    case 'svg':
    case 'bmp':
    case 'ico':
      return 'image';
    case 'pdf':
      return 'pdf';
    case 'zip':
    case 'tar':
    case 'gz':
    case '7z':
    case 'rar':
      return 'archive';
    case 'txt':
    case 'log':
      return 'text';
    default:
      if (name.startsWith('.') || name == 'LICENSE' || name == 'Dockerfile') {
        return 'config';
      }
      return 'file';
  }
}

/// 是否是需要走 Mermaid 的 Markdown 文件。
bool isMarkdownFile(String ext) => ext == 'md' || ext == 'markdown' || ext == 'mdx';

/// 图片扩展名集合。
const Set<String> imageExtensions = <String>{
  'png', 'jpg', 'jpeg', 'gif', 'webp', 'svg', 'bmp', 'ico',
};

/// 该文件大小是否超过内联渲染上限。
bool isOversize(int size) => size > AppConfig.maxInlineFileBytes;
