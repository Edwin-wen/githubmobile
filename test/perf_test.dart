import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/core/models.dart';
import 'package:githubmobile/features/browser/tree_index.dart';

/// 用接近真实大仓库的规模（≈4.3 万节点）校验树构建性能。
/// 目标来自 docs/01：万级节点仓库首屏 ≤ 300ms。
void main() {
  test('4.3 万节点仓库的树构建应在 300ms 内完成', () {
    final entries = <Map<String, dynamic>>[];
    // 300 个目录，每个 140 个文件 ≈ 42000 文件 + 300 目录
    for (var d = 0; d < 300; d++) {
      entries.add(<String, dynamic>{'path': 'dir$d', 'type': 'tree'});
      for (var f = 0; f < 140; f++) {
        entries.add(<String, dynamic>{
          'path': 'dir$d/file$f.dart',
          'type': 'blob',
          'size': 1024,
        });
      }
    }
    final tree = RepoTree.fromJson(<String, dynamic>{
      'sha': 'root',
      'truncated': false,
      'tree': entries,
    });
    expect(tree.entries.length, greaterThan(42000));

    final sw = Stopwatch()..start();
    final index = RepoTreeIndex.build(tree);
    sw.stop();

    // ignore: avoid_print
    print('RepoTreeIndex.build(${tree.entries.length} nodes) = ${sw.elapsedMilliseconds}ms');

    expect(index.flatCount, greaterThan(42000));
    expect(index.childrenOf('').length, 300, reason: '根目录应有 300 个子目录');
    expect(index.childrenOf('dir0').length, 140);
    expect(index.needsFlatRendering, isTrue, reason: '超阈值应切到扁平模式');
    expect(sw.elapsedMilliseconds, lessThan(300),
        reason: '构建耗时 ${sw.elapsedMilliseconds}ms，超过 300ms 预算');
  });

  test('深路径查找保持 O(1)', () {
    final entries = <Map<String, dynamic>>[];
    var path = '';
    for (var i = 0; i < 60; i++) {
      path = path.isEmpty ? 'a$i' : '$path/a$i';
      entries.add(<String, dynamic>{'path': path, 'type': 'tree'});
    }
    entries.add(<String, dynamic>{'path': '$path/deep.dart', 'type': 'blob'});
    final index = RepoTreeIndex.build(RepoTree.fromJson(<String, dynamic>{
      'sha': 'root',
      'truncated': false,
      'tree': entries,
    }));

    final sw = Stopwatch()..start();
    for (var i = 0; i < 10000; i++) {
      index.childrenOf(path);
    }
    sw.stop();
    expect(sw.elapsedMilliseconds, lessThan(200));
  });
}
