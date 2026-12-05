import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/core/models.dart';
import 'package:githubmobile/features/auth/auth_controller.dart';
import 'package:githubmobile/features/viewer/file_viewer.dart';

Widget _wrap(FileContent file) {
  return ProviderScope(
    overrides: [authTokenProvider.overrideWithValue(null)],
    child: MaterialApp(
      home: Scaffold(
        body: FileViewer(
          file: file,
          owner: 'o',
          repo: 'r',
          branch: 'main',
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('超过 1MB 的文件走"文件较大"降级，并提供浏览器入口', (tester) async {
    await tester.pumpWidget(_wrap(const FileContent(
      path: 'big.bin',
      name: 'big.bin',
      size: 52 * 1024 * 1024,
      isTooLarge: true,
      htmlUrl: 'https://github.com/o/r/blob/main/big.bin',
    )));
    await tester.pump();

    expect(find.textContaining('文件较大'), findsOneWidget);
    expect(find.textContaining('52.0 MB'), findsOneWidget);
    expect(find.text('在浏览器打开'), findsOneWidget);
    // 图标不能是看起来像加载圈的 data_usage
    expect(find.byIcon(Icons.file_present_outlined), findsOneWidget);
  });

  testWidgets('非图片的二进制文件给出二进制提示', (tester) async {
    await tester.pumpWidget(_wrap(const FileContent(
      path: 'a.exe',
      name: 'a.exe',
      size: 2048,
      isBinary: true,
      htmlUrl: 'https://github.com/o/r/blob/main/a.exe',
    )));
    await tester.pump();

    expect(find.text('二进制文件'), findsOneWidget);
    expect(find.text('在 GitHub 打开'), findsOneWidget);
  });

  testWidgets('空文件给出空态而不是白屏', (tester) async {
    await tester.pumpWidget(_wrap(const FileContent(
      path: 'empty.txt',
      name: 'empty.txt',
      size: 0,
      text: '',
    )));
    await tester.pump();

    expect(find.text('空文件'), findsOneWidget);
  });

  testWidgets('未知扩展名降级为纯文本展示，而不是报错', (tester) async {
    await tester.pumpWidget(_wrap(const FileContent(
      path: 'notes.zzz',
      name: 'notes.zzz',
      size: 12,
      text: 'hello world',
    )));
    await tester.pump();

    // 代码查看器里的状态栏会显示行数与"纯文本"
    expect(find.textContaining('纯文本'), findsWidgets);
  });
}
