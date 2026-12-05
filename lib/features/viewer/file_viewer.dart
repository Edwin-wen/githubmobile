import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/models.dart';
import '../../shared/widgets/api_image.dart';
import '../auth/auth_controller.dart';
import '../browser/tree_index.dart';
import 'code_highlighter.dart';
import 'code_viewer.dart';
import 'markdown_viewer.dart';

/// 文件渲染分发器：根据扩展名/大小/MIME 选择渲染器。
class FileViewer extends ConsumerWidget {
  const FileViewer({
    super.key,
    required this.file,
    required this.owner,
    required this.repo,
    required this.branch,
  });

  final FileContent file;
  final String owner;
  final String repo;
  final String branch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final name = file.name;
    final dot = name.lastIndexOf('.');
    final ext = (dot <= 0 || dot == name.length - 1)
        ? ''
        : name.substring(dot + 1).toLowerCase();

    // 1) 体积超限
    if (file.isTooLarge) {
      return _NoticeCard(
        // 别用 data_usage（静止时像加载圈），用明确表示"文件"的图标
        icon: Icons.file_present_outlined,
        title: '文件较大（${_fmtSize(file.size)}）',
        message: '为保证流畅，暂不内联渲染。可在浏览器中查看完整内容。',
        actionLabel: '在浏览器打开',
        onAction: () => _openUrl(context, file.htmlUrl),
      );
    }

    // 2) 二进制
    if (file.isBinary) {
      if (imageExtensions.contains(ext)) {
        return _ImageViewer(
          url: 'https://raw.githubusercontent.com/$owner/$repo/$branch/${_encodePath(file.path)}',
          name: name,
          size: file.size,
          token: ref.watch(authTokenProvider),
        );
      }
      return _NoticeCard(
        icon: Icons.insert_drive_file_outlined,
        title: '二进制文件',
        message: '${_fmtSize(file.size)}，无法以文本方式预览。',
        actionLabel: '在 GitHub 打开',
        onAction: () => _openUrl(context, file.htmlUrl),
      );
    }

    final text = file.text;
    if (text == null) {
      return _NoticeCard(
        icon: Icons.help_outline,
        title: '无法读取内容',
        message: '该文件可能使用了 LFS 或编码不受支持。',
        actionLabel: '在 GitHub 打开',
        onAction: () => _openUrl(context, file.htmlUrl),
      );
    }

    // 3) 空文件
    if (text.isEmpty) {
      return Center(
        child: Text(
          '空文件',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      );
    }

    // 4) Markdown
    if (isMarkdownFile(ext)) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        child: MarkdownViewer(
          markdown: text,
          owner: owner,
          repo: repo,
          branch: branch,
        ),
      );
    }

    // 5) SVG：既当文本又能当图，这里优先展示代码（可读性更高）
    // 6) 代码 / 纯文本
    if (codeHighlighter.supports(name, ext)) {
      return CodeViewer(
        code: text,
        fileName: name,
        extension: ext,
        size: file.size,
      );
    }

    // 7) 未知类型：按纯文本展示，避免用户什么都看不到
    return CodeViewer(
      code: text,
      fileName: name,
      extension: '',
      size: file.size,
    );
  }

  static String _encodePath(String path) =>
      path.split('/').map(Uri.encodeComponent).join('/');

  static Future<void> _openUrl(BuildContext context, String? url) async {
    if (url == null || url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没有可用的外部链接')),
      );
      return;
    }
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && context.mounted) {
      await Clipboard.setData(ClipboardData(text: url));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法打开浏览器，链接已复制')),
        );
      }
    }
  }

  static String _fmtSize(int bytes) {
    if (bytes <= 0) return '未知大小';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }
}

/// 图片查看器：InteractiveViewer 支持双指缩放/平移/双击放大。
class _ImageViewer extends StatefulWidget {
  const _ImageViewer({
    required this.url,
    required this.name,
    required this.size,
    this.token,
  });

  final String url;
  final String name;
  final int size;
  final String? token;

  @override
  State<_ImageViewer> createState() => _ImageViewerState();
}

class _ImageViewerState extends State<_ImageViewer> {
  final TransformationController _tc = TransformationController();

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  void _onDoubleTap() {
    // 在 1x 与 2x 之间切换
    final current = _tc.value.getMaxScaleOnAxis();
    if (current > 1.2) {
      _tc.value = Matrix4.identity();
    } else {
      _tc.value = Matrix4.identity()..scaleByDouble(2.0, 2.0, 2.0, 1.0);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Expanded(
          child: GestureDetector(
            onDoubleTap: _onDoubleTap,
            child: InteractiveViewer(
              transformationController: _tc,
              minScale: 0.5,
              maxScale: 6.0,
              boundaryMargin: const EdgeInsets.all(60),
              child: Center(
                child: ApiImage(
                  url: widget.url,
                  token: widget.token,
                  fit: BoxFit.contain,
                  loadingBuilder: (context, child, progress) {
                    if (progress == null) return child;
                    final total = progress.expectedTotalBytes;
                    final value = total == null
                        ? null
                        : progress.cumulativeBytesLoaded / total;
                    return SizedBox(
                      width: 60,
                      height: 60,
                      child: Center(
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          value: value,
                        ),
                      ),
                    );
                  },
                  errorBuilder: (context, error, stack) => Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '图片加载失败\n${widget.url}',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  widget.name,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
              Text(
                '双指缩放 · 双击复位',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 通用提示卡片（大文件 / 二进制 / 错误）。
class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.icon,
    required this.title,
    required this.message,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 44, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            OutlinedButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.open_in_new, size: 16),
              label: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}
