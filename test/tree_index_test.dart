import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/core/models.dart';
import 'package:githubmobile/features/browser/tree_index.dart';

void main() {
  group('RepoTreeIndex', () {
    RepoTree buildTree(List<Map<String, dynamic>> tree, {bool truncated = false}) =>
        RepoTree.fromJson(<String, dynamic>{
          'sha': 'root',
          'truncated': truncated,
          'tree': tree,
        });

    test('重建层级并按目录优先排序', () {
      final index = RepoTreeIndex.build(buildTree(<Map<String, dynamic>>[
        {'path': 'README.md', 'type': 'blob', 'size': 100},
        {'path': 'lib', 'type': 'tree'},
        {'path': 'lib/main.dart', 'type': 'blob', 'size': 200},
        {'path': 'lib/core', 'type': 'tree'},
        {'path': 'lib/core/api.dart', 'type': 'blob', 'size': 300},
        {'path': 'android', 'type': 'tree'},
        {'path': 'AndroidManifest.xml', 'type': 'blob', 'size': 10},
      ]));

      final root = index.childrenOf('');
      expect(root.map((n) => n.name).toList(),
          <String>['android', 'lib', 'AndroidManifest.xml', 'README.md'],
          reason: '目录在前，文件在后，同组按名称忽略大小写排序');

      expect(index.childrenOf('lib').map((n) => n.name).toList(),
          <String>['core', 'main.dart']);
      expect(index.childrenOf('lib/core').single.name, 'api.dart');
      expect(index.flatCount, 7, reason: '目录与文件条目都计入 byPath');
    });

    test('忽略子模块条目', () {
      final index = RepoTreeIndex.build(buildTree(<Map<String, dynamic>>[
        {'path': 'vendor/sub', 'type': 'commit'},
        {'path': 'main.go', 'type': 'blob', 'size': 1},
      ]));
      expect(index.childrenOf('vendor'), isEmpty);
      expect(index.byPath.containsKey('vendor/sub'), isFalse);
    });

    test('面包屑生成', () {
      expect(RepoTreeIndex.breadcrumbs(''), isEmpty);
      expect(
        RepoTreeIndex.breadcrumbs('a/b/c').map((e) => e.path).toList(),
        <String>['a', 'a/b', 'a/b/c'],
      );
      expect(
        RepoTreeIndex.breadcrumbs('a/b/c').map((e) => e.label).toList(),
        <String>['a', 'b', 'c'],
      );
    });
  });

  group('文件类型识别', () {
    test('markdown 判定', () {
      expect(isMarkdownFile('md'), isTrue);
      expect(isMarkdownFile('markdown'), isTrue);
      expect(isMarkdownFile('dart'), isFalse);
    });

    test('扩展名提取（含边界）', () {
      // 以点开头的隐藏文件没有扩展名（.gitignore 是文件名而非后缀）
      final e = TreeEntry.fromJson(<String, dynamic>{
        'path': 'a/b/.gitignore',
        'type': 'blob',
      });
      expect(e.extension, '');
      expect(e.name, '.gitignore');

      final dotted = TreeEntry.fromJson(<String, dynamic>{
        'path': 'a/.eslintrc.json',
        'type': 'blob',
      });
      expect(dotted.extension, 'json');

      final noExt = TreeEntry.fromJson(<String, dynamic>{
        'path': 'Makefile',
        'type': 'blob',
      });
      expect(noExt.extension, '');
    });
  });
}
