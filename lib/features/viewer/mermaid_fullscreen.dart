import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 全屏 Mermaid 查看页：沉浸式背景 + 双指缩放 + 底部操作条。
class MermaidFullscreenPage extends StatefulWidget {
  const MermaidFullscreenPage({
    super.key,
    required this.code,
    this.onShowSource,
  });

  final String code;
  final VoidCallback? onShowSource;

  @override
  State<MermaidFullscreenPage> createState() => _MermaidFullscreenPageState();
}

class _MermaidFullscreenPageState extends State<MermaidFullscreenPage> {
  WebViewController? _controller;
  bool _ready = false;
  String? _error;

  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 同 MermaidBlock：Theme 只能在 initState 之后访问
    if (_started) return;
    _started = true;
    _init();
  }

  Future<void> _init() async {
    final dark = Theme.of(context).brightness == Brightness.dark;
    late final WebViewController controller;
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(
        dark ? const Color(0xFF0D1117) : const Color(0xFFFFFFFF),
      )
      ..addJavaScriptChannel(
        'FlutterBridge',
        onMessageReceived: (JavaScriptMessage msg) async {
          if (!msg.message.contains('"ready"') || _ready) return;
          _ready = true;
          // 等一帧，确保 WebView 已完成布局（否则 viewport 为 0，fit 会失败）
          await Future<void>.delayed(const Duration(milliseconds: 80));
          if (!mounted) return;
          final payload = _jsonEscape(widget.code);
          final width = MediaQuery.sizeOf(context).width;
          await controller.runJavaScript(
            'window.__render("$payload", "${dark ? 'dark' : 'light'}", true, $width);',
          );
          if (mounted) setState(() {});
        },
      );

    try {
      await controller.loadFlutterAsset('assets/webview/mermaid.html');
    } catch (e) {
      if (mounted) setState(() => _error = '加载渲染页失败：$e');
      return;
    }
    if (mounted) setState(() => _controller = controller);
  }

  /// 简单的 JSON 字符串转义，避免手写 JS 注入时的引号问题。
  String _jsonEscape(String raw) {
    final buffer = StringBuffer();
    for (final rune in raw.runes) {
      switch (rune) {
        case 0x22:
          buffer.write(r'\"');
        case 0x5C:
          buffer.write(r'\\');
        case 0x0A:
          buffer.write(r'\n');
        case 0x0D:
          buffer.write(r'\r');
        case 0x09:
          buffer.write(r'\t');
        default:
          buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? Colors.white : Colors.black87;

    return Scaffold(
      backgroundColor: dark ? const Color(0xFF0D1117) : Colors.white,
      body: SafeArea(
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(_error!,
                            style: TextStyle(color: fg), textAlign: TextAlign.center),
                      ),
                    )
                  : _controller == null
                      ? const Center(child: CircularProgressIndicator())
                      : WebViewWidget(controller: _controller!),
            ),

            // 顶部关闭按钮
            Positioned(
              top: 8,
              left: 8,
              child: _CircleButton(
                icon: Icons.close,
                color: fg,
                background: dark ? Colors.white12 : Colors.black12,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),

            // 底部操作条
            Positioned(
              left: 0,
              right: 0,
              bottom: 8,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  decoration: BoxDecoration(
                    color: dark ? Colors.white12 : Colors.black12,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _ActionChip(
                        label: '适应屏幕',
                        // 不按 _ready 门控：JS 侧未就绪时会返回 false，界面不会误操作，
                        // 但按 _ready 门控会导致"图已显示、按钮却一直是灰的"（实测）。
                        onTap: () => _ctrl('fit'),
                        fg: fg,
                      ),
                      _ActionChip(
                        label: '1:1',
                        onTap: () => _ctrl('reset'),
                        fg: fg,
                      ),
                      if (widget.onShowSource != null)
                        _ActionChip(
                          label: '源码',
                          onTap: widget.onShowSource,
                          fg: fg,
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
  }

  Future<void> _ctrl(String action) async {
    await _controller?.runJavaScript('window.__zoom("$action");');
  }
}

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.onTap,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, size: 20, color: color),
        ),
      ),
    );
  }
}

class _ActionChip extends StatelessWidget {
  const _ActionChip({required this.label, required this.onTap, required this.fg});

  final String label;
  final VoidCallback? onTap;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Text(
          label,
          style: TextStyle(
            color: onTap == null ? fg.withValues(alpha: 0.4) : fg,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
