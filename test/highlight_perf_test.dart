import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/core/app_config.dart';
import 'package:githubmobile/features/viewer/code_highlighter.dart';

String _dartOf(int targetBytes) {
  final sb = StringBuffer();
  var i = 0;
  while (sb.length < targetBytes) {
    sb.writeln('class C$i { final int v = $i; void f() { doSomething(v); } }');
    i++;
  }
  return sb.toString();
}

void main() {
  test('高亮阈值：48KB 内高亮，超出降级纯文本', () {
    expect(codeHighlighter.shouldHighlight(1), isTrue);
    expect(codeHighlighter.shouldHighlight(AppConfig.maxHighlightBytes), isTrue);
    expect(codeHighlighter.shouldHighlight(AppConfig.maxHighlightBytes + 1),
        isFalse);
    expect(codeHighlighter.shouldHighlight(0), isFalse, reason: '空内容无需高亮');
  });

  // 性能回归门禁：高亮耗时近似二次增长（128KB 就要 1s+），
  // 一旦有人把阈值调大或换了更慢的实现，这里会拦住。
  test('48KB 代码高亮应在 1.5s 内完成（回归门禁）', () {
    final code = _dartOf(AppConfig.maxHighlightBytes);
    // 预热，避免 JIT 计入
    codeHighlighter.highlight('class A {}',
        language: 'dart', isDark: false, baseStyle: const TextStyle());

    final sw = Stopwatch()..start();
    final span = codeHighlighter.highlight(
      code,
      language: 'dart',
      isDark: false,
      baseStyle: const TextStyle(),
    );
    sw.stop();
    // ignore: avoid_print
    print('48KB highlight = ${sw.elapsedMilliseconds}ms');
    expect(span, isNotNull);
    expect(sw.elapsedMilliseconds, lessThan(1500),
        reason: '48KB 高亮耗时 ${sw.elapsedMilliseconds}ms，疑似退化');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
