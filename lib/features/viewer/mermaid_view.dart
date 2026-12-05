import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 由 WebView 回传的渲染结果。
class MermaidRenderResult {
  const MermaidRenderResult({
    required this.height,
    this.svg,
    this.error,
  });

  final double height;
  final String? svg;
  final String? error;

  bool get hasError => error != null;
}

/// 在 WebView 中渲染 Mermaid，并把渲染后的高度回传给 Flutter，
/// 使 WebView 能以正确的高度内联在 Markdown 文档流中。
///
/// 设计要点：
/// - 资源全部离线内置（assets/webview），不依赖网络，符合「仓库离线可读」目标。
/// - 渲染完成后主动回传 SVG 尺寸，避免 WebView 撑满整屏。
/// - 鸿蒙 ArkWeb 对画布有物理像素上限，这里统一用 CSS 逻辑像素并让 Flutter 侧换行。
class MermaidController {
  MermaidController({required this.code, required this.isDark});

  final String code;
  bool isDark;

  WebViewController? _controller;

  WebViewController? get controller => _controller;
  bool _ready = false;
  String? _pendingCode;

  final Completer<void> _readyCompleter = Completer<void>();
  final StreamController<MermaidRenderResult> _results =
      StreamController<MermaidRenderResult>.broadcast();

  Stream<MermaidRenderResult> get results => _results.stream;

  bool get isReady => _ready;

  Future<WebViewController> ensureController() async {
    final existing = _controller;
    if (existing != null) return existing;

    late final WebViewController controller;
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (url) async {
          if (!kDebugMode) return;
          debugPrint('[mermaid] page finished: $url');
          try {
            final state = await controller.runJavaScriptReturningResult(
                'document.readyState + "|" + (typeof mermaid) + "|" + document.body.innerHTML.length');
            debugPrint('[mermaid] probe: $state');
          } catch (e) {
            debugPrint('[mermaid] probe failed: $e');
          }
        },
        onWebResourceError: (e) {
          if (kDebugMode) {
            debugPrint('[mermaid] resource error: ${e.description} ${e.url}');
          }
        },
      ))
      ..addJavaScriptChannel(
        'FlutterBridge',
        onMessageReceived: (m) {
          if (kDebugMode && m.message.length < 200) {
            debugPrint('[mermaid] bridge: ${m.message}');
          }
          _onBridgeMessage(m);
        },
      );

    // 先把 controller 暴露给 widget 树，再触发加载。
    // iOS 上 loadFlutterAsset 的 Future 在页面导航完成后并不总会 resolve，
    // 如果等它完成再赋值，界面会永久停在 loading（实测 WKWebView）。
    _controller = controller;
    await controller.loadFlutterAsset('assets/webview/mermaid.html');
    return controller;
  }

  void _onBridgeMessage(JavaScriptMessage message) {
    Map<String, dynamic> data;
    try {
      data = jsonDecode(message.message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }

    switch (data['type']) {
      case 'ready':
        _ready = true;
        if (!_readyCompleter.isCompleted) _readyCompleter.complete();
        final pending = _pendingCode;
        if (pending != null) {
          _pendingCode = null;
          unawaited(_doRender(pending));
        }
      case 'resize':
        final height = (data['height'] as num?)?.toDouble() ?? 0;
        if (height > 0) {
          _results.add(MermaidRenderResult(
            height: height,
            svg: data['svg'] as String?,
          ));
        }
      case 'rendered':
        // 尺寸由 resize 事件负责，这里只留存 SVG 供全屏查看/导出
        break;
      case 'error':
        _results.add(MermaidRenderResult(
          height: 0,
          error: data['message'] as String? ?? '渲染失败',
        ));
    }
  }

  /// 触发渲染。若页面尚未就绪则排队，就绪后自动执行。
  Future<void> render(String code, {bool enableZoom = false}) async {
    if (!_ready) {
      _pendingCode = code;
      await ensureController();
      await _readyCompleter.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          _results.add(const MermaidRenderResult(
            height: 0,
            error: 'WebView 加载超时',
          ));
        },
      );
      if (_pendingCode == null) return; // 已在 ready 回调里渲染
    }
    await _doRender(code, enableZoom: enableZoom);
  }

  Future<void> _doRender(String code, {bool enableZoom = false}) async {
    final controller = _controller;
    if (controller == null) return;
    final payload = jsonEncode(code);
    await controller.runJavaScript(
      'window.__render($payload, "${isDark ? 'dark' : 'light'}", $enableZoom);',
    );
  }

  Future<void> setTheme(bool dark) async {
    final controller = _controller;
    if (controller == null || !_ready) return;
    await controller.runJavaScript('window.__theme($dark);');
  }

  Future<void> zoom(String action) async {
    final controller = _controller;
    if (controller == null) return;
    await controller.runJavaScript('window.__zoom("$action");');
  }

  void dispose() {
    _results.close();
    _controller = null;
    _ready = false;
  }
}

/// 内联在 Markdown 流中的 Mermaid 图块：
/// 渲染完成后按实际高度占位；点击可进全屏查看并双指缩放。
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
  late MermaidController _ctrl;
  double _height = 120;
  String? _error;
  StreamSubscription<MermaidRenderResult>? _sub;

  @override
  void initState() {
    super.initState();
    // 注意：initState 中不能依赖 InheritedWidget（Theme），
    // 因此这里先构造 controller，深色判定留到 didChangeDependencies。
    _ctrl = MermaidController(code: widget.code, isDark: false);
    _sub = _ctrl.results.listen((r) {
      if (!mounted) return;
      setState(() {
        if (r.hasError) {
          _error = r.error;
        } else {
          _error = null;
          // 加上内边距，避免内容贴边
          _height = r.height.clamp(60.0, 4000.0) + 16;
        }
      });
    });
  }

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dark = Theme.of(context).brightness == Brightness.dark;
    if (!_started) {
      _started = true;
      _ctrl.isDark = dark;
      _ctrl.render(widget.code).catchError((Object e) {
        if (mounted) setState(() => _error = '渲染失败：$e');
      });
    } else {
      _ctrl.setTheme(dark);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_error != null) {
      return _MermaidErrorCard(code: widget.code, error: _error!);
    }

    final controller = _ctrl._controller;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Stack(
        children: <Widget>[
          // 图表本体
          Container(
            width: double.infinity,
            decoration: BoxDecoration(
              border:
                  Border.all(color: theme.dividerColor.withValues(alpha: 0.5)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: SizedBox(
                height: _height,
                child: controller == null
                    ? const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    // 内联态禁用 WebView 触摸，避免吞掉点击事件；
                    // 缩放交互交给点开后的全屏页。
                    : IgnorePointer(child: WebViewWidget(controller: controller)),
              ),
            ),
          ),

          // 点击热区（覆盖整块，含"查看大图"提示）
          if (widget.onTapFullscreen != null)
            Positioned.fill(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: widget.onTapFullscreen,
                  borderRadius: BorderRadius.circular(10),
                  child: Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surface
                              .withValues(alpha: 0.88),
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
                ),
              ),
            ),
        ],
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
                onPressed: () =>
                    Clipboard.setData(ClipboardData(text: code)),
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
