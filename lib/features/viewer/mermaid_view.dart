import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 内联在 Markdown 流中的 Mermaid 图块。
///
/// 关键设计（都是踩坑换来的）：
/// 1. **首帧就挂载 WebView**：WebViewController 的构造是同步的，只有加载是异步的。
///    如果等 controller 建好再 setState 挂载，iOS 上会一直停在加载圈（实测）。
/// 2. **宽度由 Flutter 传入**：iOS 的 WKWebView 可能先以 0 宽完成布局（clientWidth 只剩
///    padding 的 24px），用 JS 自己量宽度会算错缩放。
/// 3. **尺寸同步回传**：不依赖 requestAnimationFrame —— 平台视图不可见时它会被节流。
class MermaidBlock extends StatefulWidget {
  const MermaidBlock({
    super.key,
    required this.code,
    this.onTapFullscreen,
  });

  final String code;
  final VoidCallback? onTapFullscreen;

  @override
  State<MermaidBlock> createState() => _MermaidBlockState();
}

class _MermaidBlockState extends State<MermaidBlock> {
  late final WebViewController _web;

  double _height = 140;
  double _viewportWidth = 0;
  bool _ready = false;
  bool _rendered = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..addJavaScriptChannel('FlutterBridge', onMessageReceived: _onBridge);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      await _web.loadFlutterAsset('assets/webview/mermaid.html');
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '加载渲染页失败：$e');
    }
  }

  void _onBridge(JavaScriptMessage message) {
    if (message.message.length > 400) return; // 只处理控制消息
    Map<String, dynamic> data;
    try {
      data = jsonDecode(message.message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (kDebugMode && data['type'] == 'error') {
      debugPrint('[mermaid] error: ${message.message}');
    }
    switch (data['type']) {
      case 'ready':
        _ready = true;
        _renderIfPossible();
      case 'resize':
        final h = (data['height'] as num?)?.toDouble() ?? 0;
        if (!mounted || h <= 0) return;
        setState(() {
          _height = h.clamp(60.0, 6000.0) + 16;
          _rendered = true;
          _error = null;
        });
      case 'error':
        if (!mounted) return;
        setState(() => _error = data['message'] as String? ?? '渲染失败');
    }
  }

  void _renderIfPossible() {
    if (!_ready || _viewportWidth <= 0) return;
    final payload = jsonEncode(widget.code);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final width = _viewportWidth.toStringAsFixed(1);
    unawaited(
      _web
          .runJavaScript(
            'window.__render($payload, "${dark ? 'dark' : 'light'}", false, $width);',
          )
          .catchError((Object e) {
        if (mounted) setState(() => _error = '渲染失败：$e');
      }),
    );
  }

  @override
  void dispose() {
    super.dispose();
  }

  /// iOS 上内嵌 WKWebView 放进 Markdown 的滚动容器里不可靠（实测会渲染成空白），
  /// 因此只显示可点按的占位卡片，真正的渲染放到全屏页（那里没有滚动容器，已验证正常）。
  bool get _inlineWebViewSupported => !Platform.isIOS;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_error != null) {
      return _MermaidErrorCard(code: widget.code, error: _error!);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (width.isFinite && width > 0 && (width - _viewportWidth).abs() > 1) {
          _viewportWidth = width;
          // 首帧拿不到宽度，等这一帧结束再渲染
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _renderIfPossible();
          });
        }

        if (!_inlineWebViewSupported) {
          return _MermaidTapCard(
            onTap: widget.onTapFullscreen,
            preview: widget.code,
          );
        }

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTapFullscreen,
            child: Stack(
              children: <Widget>[
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    border: Border.all(
                        color: theme.dividerColor.withValues(alpha: 0.5)),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: SizedBox(
                      height: _height,
                      // 内联态禁用 WebView 触摸，点击交给外层；
                      // 缩放交互留给全屏页。
                      child: Stack(
                          children: <Widget>[
                            Positioned.fill(
                              child: IgnorePointer(
                                child: WebViewWidget(controller: _web),
                              ),
                            ),
                            if (!_rendered)
                              const Center(
                                child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                ),
                              ),
                          ],
                        ),
                    ),
                  ),
                ),
                if (widget.onTapFullscreen != null)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color:
                              theme.colorScheme.surface.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: theme.dividerColor.withValues(alpha: 0.6),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(Icons.zoom_out_map,
                                size: 12,
                                color: theme.colorScheme.onSurfaceVariant),
                            const SizedBox(width: 4),
                            Text(
                              '查看大图',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// iOS 的内联占位：一张可点开的卡片，避免在滚动容器里塞平台视图。
class _MermaidTapCard extends StatelessWidget {
  const _MermaidTapCard({required this.preview, this.onTap});

  final String preview;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lines = preview.trim().split('\n');
    final kind = lines.isEmpty ? 'mermaid' : lines.first.trim();

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          decoration: BoxDecoration(
            border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
            borderRadius: BorderRadius.circular(10),
            color: theme.colorScheme.surfaceContainerHighest
                .withValues(alpha: 0.25),
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.account_tree_outlined,
                  size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Mermaid 图表',
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      kind,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right,
                  size: 18, color: theme.colorScheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

class _MermaidErrorCard extends StatelessWidget {
  const _MermaidErrorCard({required this.code, required this.error});

  final String code;
  final String error;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.error.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(Icons.warning_amber_rounded,
                  size: 16, color: theme.colorScheme.error),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  error,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.error),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy, size: 16),
                onPressed: () => Clipboard.setData(ClipboardData(text: code)),
                tooltip: '复制源码',
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '已降级显示源码，可复制后到别处渲染。',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
