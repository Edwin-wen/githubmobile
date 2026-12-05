import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/theme.dart';
import 'code_highlighter.dart';
import 'mermaid_fullscreen.dart';
import 'mermaid_view.dart';

/// Markdown 渲染器。
///
/// 两个关键定制：
/// 1. `code` 块：用 re_highlight 做语法高亮，而不是纯色块。
/// 2. Mermaid：识别 ```mermaid 代码块，替换为可缩放的 WebView 图块。
class MarkdownViewer extends StatelessWidget {
  const MarkdownViewer({
    super.key,
    required this.markdown,
    required this.owner,
    required this.repo,
    required this.branch,
  });

  final String markdown;
  final String owner;
  final String repo;
  final String branch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return MarkdownBody(
      data: markdown,
      selectable: true,
      styleSheet: _styleSheet(context, isDark),
      builders: <String, MarkdownElementBuilder>{
        'code': _CodeBlockBuilder(
          isDark: isDark,
          owner: owner,
          repo: repo,
          branch: branch,
        ),
      },
      onTapLink: (text, href, title) async {
        if (href == null || href.isEmpty) return;
        final resolved = _resolveRelativeLink(href);
        final uri = Uri.tryParse(resolved);
        if (uri == null) return;
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      },
      imageBuilder: (uri, title, alt) => _MarkdownImage(
        uri: uri,
        title: title,
        alt: alt,
        owner: owner,
        repo: repo,
        branch: branch,
      ),
    );
  }

  /// 相对链接转成 GitHub 上的绝对地址，避免点击后无处可去。
  String _resolveRelativeLink(String href) {
    if (href.startsWith('http://') || href.startsWith('https://')) return href;
    if (href.startsWith('#')) {
      return 'https://github.com/$owner/$repo/blob/$branch/README.md$href';
    }
    if (href.startsWith('/')) {
      return 'https://github.com$href';
    }
    return 'https://github.com/$owner/$repo/blob/$branch/$href';
  }

  MarkdownStyleSheet _styleSheet(BuildContext context, bool isDark) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final body = theme.textTheme.bodyMedium!.copyWith(height: 1.62, fontSize: 14.5);

    return MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: body,
      pPadding: const EdgeInsets.only(bottom: 10),
      h1: theme.textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        fontSize: 22,
        height: 1.4,
      ),
      h1Padding: const EdgeInsets.only(top: 8, bottom: 10),
      h2: theme.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        fontSize: 19,
        height: 1.45,
      ),
      h2Padding: const EdgeInsets.only(top: 16, bottom: 8),
      h3: theme.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
        fontSize: 16.5,
      ),
      h3Padding: const EdgeInsets.only(top: 14, bottom: 6),
      h4: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
      h4Padding: const EdgeInsets.only(top: 12, bottom: 4),
      listBullet: body,
      listBulletPadding: const EdgeInsets.only(right: 6),
      blockquote: body.copyWith(color: muted, fontStyle: FontStyle.italic),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: theme.dividerColor,
            width: 3,
          ),
        ),
      ),
      blockquotePadding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
      code: AppTheme.mono.copyWith(
        fontSize: 12.5,
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
      ),
      codeblockDecoration: BoxDecoration(
        color: isDark ? const Color(0xFF161B22) : const Color(0xFFF6F8FA),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      codeblockPadding: const EdgeInsets.all(12),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      a: TextStyle(
        color: theme.colorScheme.primary,
        decoration: TextDecoration.none,
      ),
      tableHead: body.copyWith(fontWeight: FontWeight.w600),
      tableBody: body.copyWith(fontSize: 13.5),
      tableBorder: TableBorder.all(
        color: theme.dividerColor,
        width: 0.6,
      ),
      tableCellsPadding:
          const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      blockSpacing: 10,
    );
  }
}

/// 代码块构建器：识别 mermaid，其它语言走语法高亮。
class _CodeBlockBuilder extends MarkdownElementBuilder {
  _CodeBlockBuilder({
    required this.isDark,
    required this.owner,
    required this.repo,
    required this.branch,
  });

  final bool isDark;
  final String owner;
  final String repo;
  final String branch;

  @override
  bool isBlockElement() => true;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    dynamic element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    // flutter_markdown_plus 处理围栏代码块时会先访问 pre 再访问 code。
    // 这里用 textContent 兼容两种结构：children 可能是 Text 也可能是 Element。
    var code = (element.textContent as String?) ?? '';
    if (code.isEmpty) {
      final children = element.children as List<dynamic>? ?? const <dynamic>[];
      if (children.isEmpty) return null;
      code = (children.first.textContent as String?) ?? '';
    }
    if (code.isEmpty) return null;

    // 从 class="language-xxx" 提取语言（可能挂在 <code> 或 <pre> 上）
    String? language;
    Map<String, String>? attrs;
    try {
      attrs = element.attributes as Map<String, String>?;
    } catch (_) {
      attrs = null;
    }
    if (attrs == null) {
      final children = element.children as List<dynamic>? ?? const <dynamic>[];
      for (final child in children) {
        try {
          final a = child.attributes as Map<String, String>?;
          if (a != null) {
            attrs = a;
            break;
          }
        } catch (_) {
          // 该子节点没有 attributes（例如 md.Text）
        }
      }
    }
    final cls = attrs?['class'];
    if (cls != null && cls.startsWith('language-')) {
      language = cls.substring('language-'.length).toLowerCase();
    }

    // Mermaid 分支
    if (language == 'mermaid') {
      return MermaidBlock(
        code: code,
        onTapFullscreen: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => MermaidFullscreenPage(
                code: code,
                onShowSource: () => _showSource(context, code),
              ),
            ),
          );
        },
      );
    }

    return _HighlightedCodeBlock(code: code, language: language, isDark: isDark);
  }

  void _showSource(BuildContext context, String code) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.55,
        maxChildSize: 0.9,
        builder: (ctx, controller) => Container(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text('Mermaid 源码',
                      style: TextStyle(fontWeight: FontWeight.w600)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.copy, size: 18),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: code));
                      Navigator.of(ctx).maybePop();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: SingleChildScrollView(
                  controller: controller,
                  child: SelectableText(
                    code,
                    style: AppTheme.mono.copyWith(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 高亮代码块（带语言标签与复制按钮）。
class _HighlightedCodeBlock extends StatelessWidget {
  const _HighlightedCodeBlock({
    required this.code,
    required this.language,
    required this.isDark,
  });

  final String code;
  final String? language;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final base = AppTheme.mono.copyWith(
      fontSize: 12.5,
      color: isDark ? const Color(0xFFE6EDF3) : const Color(0xFF1F2328),
    );

    final span = codeHighlighter.highlight(
      code.endsWith('\n') ? code.substring(0, code.length - 1) : code,
      language: language,
      isDark: isDark,
      baseStyle: base,
    );

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF161B22) : const Color(0xFFF6F8FA),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.only(left: 12, right: 4, top: 2, bottom: 2),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: theme.dividerColor.withValues(alpha: 0.5),
                  width: 0.6,
                ),
              ),
            ),
            child: Row(
              children: <Widget>[
                Text(
                  language == null
                      ? 'text'
                      : codeHighlighter.displayName(language),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  iconSize: 15,
                  tooltip: '复制',
                  icon: const Icon(Icons.copy_outlined),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: code));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制代码')),
                    );
                  },
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SelectableText.rich(
                span,
                style: base,
                textWidthBasis: TextWidthBasis.longestLine,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Markdown 图片：支持相对路径（转 raw 地址）与加载占位。
class _MarkdownImage extends StatelessWidget {
  const _MarkdownImage({
    required this.uri,
    required this.title,
    required this.alt,
    required this.owner,
    required this.repo,
    required this.branch,
  });

  final Uri uri;
  final String? title;
  final String? alt;
  final String owner;
  final String repo;
  final String branch;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final resolved = _resolve();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.network(
          resolved,
          fit: BoxFit.contain,
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return Container(
              height: 120,
              alignment: Alignment.center,
              color: theme.colorScheme.surfaceContainerHighest,
              child: const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            );
          },
          errorBuilder: (context, error, stack) => Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.broken_image_outlined,
                    size: 16, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    alt?.isNotEmpty == true ? alt! : '图片加载失败',
                    style: theme.textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _resolve() {
    final raw = uri.toString();
    if (raw.startsWith('http://') || raw.startsWith('https://')) return raw;
    if (raw.startsWith('//')) return 'https:$raw';
    final cleaned = raw.startsWith('/') ? raw.substring(1) : raw;
    return 'https://raw.githubusercontent.com/$owner/$repo/$branch/$cleaned';
  }
}
