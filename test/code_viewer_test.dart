import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/core/app_config.dart';
import 'package:githubmobile/features/viewer/code_viewer.dart';

String _bigCode(int bytes) {
  final sb = StringBuffer();
  var i = 0;
  while (sb.length < bytes) {
    sb.writeln('final int value$i = $i;');
    i++;
  }
  return sb.toString();
}

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('超过阈值的代码显示"已关闭语法高亮"提示', (tester) async {
    final code = _bigCode(AppConfig.maxHighlightBytes + 8 * 1024);
    await tester.pumpWidget(_wrap(
      CodeViewer(code: code, fileName: 'big.dart', extension: 'dart', size: code.length),
    ));
    await tester.pump();

    expect(find.textContaining('已关闭语法高亮'), findsOneWidget);
  });

  testWidgets('小文件不显示降级提示', (tester) async {
    await tester.pumpWidget(_wrap(
      const CodeViewer(
        code: 'void main() {}',
        fileName: 'a.dart',
        extension: 'dart',
        size: 14,
      ),
    ));
    await tester.pump();

    expect(find.textContaining('已关闭语法高亮'), findsNothing);
  });
}
