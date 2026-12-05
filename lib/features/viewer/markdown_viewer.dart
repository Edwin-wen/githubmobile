import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/widgets/api_image.dart';
import '../auth/auth_controller.dart';

import '../../app/theme.dart';
import 'code_highlighter.dart';
import 'mermaid_fullscreen.dart';
import 'mermaid_view.dart';

/// Markdown 渲染器。
///
/// 两个关键定制：
/// 1. `code` 块：用 re_highlight 做语法高亮，而不是纯色块。
/// 2. Mermaid：识别 ```mermaid 代码块，替换为可缩放的 WebView 图块。
class MarkdownViewer extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    // 私有仓库的图片必须带 token，否则 raw 地址返回 404
    final token = ref.watch(authTokenProvider);

    return MarkdownBody(
      data: markdown,
      // 注意：iOS 上不要把平台视图（WebView）放进这里——选区层 + 滚动容器会让它渲染成空白。
      // 因此 MermaidBlock 在 iOS 只显示占位卡片，图表在全屏页渲染。
      selectable: true,
      styleSheet: _styleSheet(context, isDark),
      // 注意：必须接管 `pre` 而不是 `code`。
      // `code` 同时用于围栏代码块与行内代码，把它注册成 block 会污染块队列，
      // 表现为 "Bad state: Too many elements"（实测于含行内代码/表格的文档）。
      builders: <String, MarkdownElementBuilder>{
        'pre': _CodeBlockBuilder(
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
        token: token,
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
    // 块内结构为 <pre><code class="language-xxx">正文</code></pre>，
    // 因此正文取 pre 的 textContent，语言名取自内层 code 的 class。
    final code = (element.textContent as String?) ?? '';
    if (code.trim().isEmpty) return null;

    String? language;
    try {
      final children = element.children as List<dynamic>? ?? const <dynamic>[];
      for (final child in children) {
        final attrs = (child.attributes as Map<String, String>?);
        final cls = attrs?['class'];
        if (cls != null && cls.startsWith('language-')) {
          language = cls.substring('language-'.length).toLowerCase();
          break;
        }
      }
    } catch (_) {
      // 结构异常时按无语言处理，不影响阅读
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

    final body = code.endsWith('\n') ? code.substring(0, code.length - 1) : code;
    // 与代码查看器同一阈值：超大代码块直接纯文本，避免卡住文档滚动
    final span = codeHighlighter.shouldHighlight(body.length)
        ? codeHighlighter.highlight(
            body,
            language: language,
            isDark: isDark,
            baseStyle: base,
          )
        : TextSpan(text: body, style: base);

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
    this.token,
  });

  final Uri uri;
  final String? title;
  final String? alt;
  final String owner;
  final String repo;
  final String branch;
  final String? token;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final resolved = _resolve();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: ApiImage(
          url: resolved,
          token: token,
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
