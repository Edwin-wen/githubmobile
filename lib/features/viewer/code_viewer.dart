import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/theme.dart';
import 'code_highlighter.dart';

/// 代码文件渲染：
/// - 等宽字体 + 行号
/// - 双向滚动（长行不换行）
/// - 双指缩放字号（100%–300%），双击复位
/// - 长按复制全文
class CodeViewer extends StatefulWidget {
  const CodeViewer({
    super.key,
    required this.code,
    required this.fileName,
    required this.extension,
    this.size = 0,
  });

  final String code;
  final String fileName;
  final String extension;
  final int size;

  @override
  State<CodeViewer> createState() => _CodeViewerState();
}

class _CodeViewerState extends State<CodeViewer> {
  static const double _minScale = 1.0;
  static const double _maxScale = 3.0;

  double _scale = 1.0;
  double _baseScale = 1.0;
  final ScrollController _vCtrl = ScrollController();
  final ScrollController _hCtrl = ScrollController();
  bool _showLineNumbers = true;

  @override
  void dispose() {
    _vCtrl.dispose();
    _hCtrl.dispose();
    super.dispose();
  }

  void _onScaleStart(ScaleStartDetails d) {
    if (d.pointerCount >= 2) _baseScale = _scale;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    if (d.pointerCount < 2) return;
    final next = (_baseScale * d.scale).clamp(_minScale, _maxScale);
    if ((next - _scale).abs() > 0.01) setState(() => _scale = next);
  }

  void _resetScale() => setState(() => _scale = 1.0);

  String _kb(int bytes) => '${(bytes / 1024).round()} KB';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final language = codeHighlighter.languageFor(widget.fileName, widget.extension);

    final fontSize = AppTheme.mono.fontSize! * _scale;
    final baseStyle = AppTheme.mono.copyWith(fontSize: fontSize);

    // 高亮是同步且近似二次复杂度的操作（见 AppConfig.maxHighlightBytes 的实测数据），
    // 大文件必须降级为纯文本，否则会卡死 UI。
    final allowHighlight = codeHighlighter.shouldHighlight(widget.code.length);
    final span = allowHighlight
        ? codeHighlighter.highlight(
            widget.code,
            language: language,
            isDark: isDark,
            baseStyle: baseStyle,
          )
        : TextSpan(text: widget.code, style: baseStyle);

    final lines = widget.code.split('\n');
    final gutterText = List<String>.generate(lines.length, (i) => '${i + 1}');

    return Column(
      children: <Widget>[
        if (!allowHighlight && language != null)
          Container(
            width: double.infinity,
            color: theme.colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(
              '文件较大（${_kb(widget.code.length)}），已关闭语法高亮',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
        Expanded(
          child: GestureDetector(
            onScaleStart: _onScaleStart,
            onScaleUpdate: _onScaleUpdate,
            onDoubleTap: _scale > 1.01 ? _resetScale : null,
            child: Scrollbar(
              controller: _vCtrl,
              child: SingleChildScrollView(
                controller: _vCtrl,
                child: Scrollbar(
                  controller: _hCtrl,
                  notificationPredicate: (n) => n.depth == 1,
                  child: SingleChildScrollView(
                    controller: _hCtrl,
                    scrollDirection: Axis.horizontal,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 8, 16, 24),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          if (_showLineNumbers)
                            Padding(
                              padding: const EdgeInsets.only(left: 10, right: 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: <Widget>[
                                  for (final n in gutterText)
                                    Text(
                                      n,
                                      style: baseStyle.copyWith(
                                        color: theme.colorScheme.onSurfaceVariant
                                            .withValues(alpha: 0.5),
                                        fontFeatures: const <FontFeature>[
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                      textAlign: TextAlign.right,
                                    ),
                                ],
                              ),
                            ),
                          SelectableText.rich(
                            span,
                            style: baseStyle,
                            // 代码不换行，靠横向滚动
                            textWidthBasis: TextWidthBasis.longestLine,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        _StatusBar(
          language: codeHighlighter.displayName(language),
          lineCount: lines.length,
          size: widget.size,
          scale: _scale,
          showLineNumbers: _showLineNumbers,
          onToggleLineNumbers: () =>
              setState(() => _showLineNumbers = !_showLineNumbers),
          onCopy: () async {
            await Clipboard.setData(ClipboardData(text: widget.code));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('已复制文件内容')),
              );
            }
          },
        ),
      ],
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({
    required this.language,
    required this.lineCount,
    required this.size,
    required this.scale,
    required this.showLineNumbers,
    required this.onToggleLineNumbers,
    required this.onCopy,
  });

  final String language;
  final int lineCount;
  final int size;
  final double scale;
  final bool showLineNumbers;
  final VoidCallback onToggleLineNumbers;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        border: Border(top: BorderSide(color: theme.dividerColor, width: 0.6)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: SafeArea(
        top: false,
        child: Row(
          children: <Widget>[
            Flexible(
              child: Text(
                '$lineCount 行 · ${_fmtSize(size)} · $language',
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: muted),
              ),
            ),
            if (scale > 1.01) ...<Widget>[
              const SizedBox(width: 8),
              Text(
                '${(scale * 100).round()}%',
                style: theme.textTheme.labelSmall?.copyWith(color: muted),
              ),
            ],
            const Spacer(),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              tooltip: showLineNumbers ? '隐藏行号' : '显示行号',
              icon: Icon(
                showLineNumbers ? Icons.format_list_numbered : Icons.notes,
              ),
              onPressed: onToggleLineNumbers,
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              tooltip: '复制',
              icon: const Icon(Icons.copy_all_outlined),
              onPressed: onCopy,
            ),
          ],
        ),
      ),
    );
  }

  static String _fmtSize(int bytes) {
    if (bytes <= 0) return '—';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
