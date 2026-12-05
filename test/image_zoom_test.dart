import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:githubmobile/core/models.dart';
import 'package:githubmobile/features/auth/auth_controller.dart';
import 'package:githubmobile/features/viewer/file_viewer.dart';

/// docs 要求：图片支持双指缩放、双击放大。
/// 这里用真实的双指手势驱动 InteractiveViewer，验证变换矩阵确实变了。
Widget _imageViewer(String name) {
  return ProviderScope(
    overrides: [authTokenProvider.overrideWithValue(null)],
    child: MaterialApp(
      home: Scaffold(
        body: FileViewer(
          file: FileContent(
            path: name,
            name: name,
            size: 2048,
            isBinary: true, // 图片在 FileViewer 里归在二进制分支，按扩展名分流
            htmlUrl: 'https://github.com/o/r/blob/main/$name',
          ),
          owner: 'o',
          repo: 'r',
          branch: 'main',
        ),
      ),
    ),
  );
}

TransformationController _controller(WidgetTester tester) {
  final viewer = tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
  return viewer.transformationController!;
}

void main() {
  testWidgets('图片：双指张开会放大', (tester) async {
    await tester.pumpWidget(_imageViewer('photo.png'));
    await tester.pump();

    final tc = _controller(tester);
    expect(tc.value.getMaxScaleOnAxis(), closeTo(1.0, 0.001),
        reason: '初始应为 1x');

    final center = tester.getCenter(find.byType(InteractiveViewer));
    final g1 = await tester.startGesture(center - const Offset(30, 0), pointer: 1);
    final g2 = await tester.startGesture(center + const Offset(30, 0), pointer: 2);
    await tester.pump();
    // 两指反向拉开
    await g1.moveBy(const Offset(-90, 0));
    await g2.moveBy(const Offset(90, 0));
    await tester.pump();
    await g1.up();
    await g2.up();
    // InteractiveViewer 松手后有惯性/回弹动画，等它跑完，否则测试结束时会报"Timer 未清理"
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 2));

    expect(tc.value.getMaxScaleOnAxis(), greaterThan(1.3),
        reason: '双指张开后应明显放大');
  });

  testWidgets('图片：双击在 1x / 2x 之间切换', (tester) async {
    await tester.pumpWidget(_imageViewer('photo.jpg'));
    await tester.pump();

    final tc = _controller(tester);
    final center = tester.getCenter(find.byType(InteractiveViewer));

    // 双击放大
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tc.value.getMaxScaleOnAxis(), closeTo(2.0, 0.05));

    // 再次双击复位
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tc.value.getMaxScaleOnAxis(), closeTo(1.0, 0.05));
  });
}
