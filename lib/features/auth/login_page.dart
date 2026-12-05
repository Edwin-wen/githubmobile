import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_config.dart';
import '../../core/network/api_exception.dart';
import 'auth_controller.dart';
import 'device_flow.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  DeviceFlowClient? _client;
  DeviceFlowState _flow = const DeviceFlowIdle();
  bool _busy = false;
  String? _topError;

  @override
  void dispose() {
    _client?.dispose();
    super.dispose();
  }

  Future<void> _startDeviceFlow() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _topError = null;
    });

    final auth = ref.read(authControllerProvider);
    final client = DeviceFlowClient();
    _client = client;

    try {
      final info = await client.requestDeviceCode();
      if (!mounted) return;
      setState(() {
        _flow = DeviceFlowWaiting(
          userCode: info.userCode,
          verificationUri: info.verificationUri,
          expiresAt: DateTime.now().add(Duration(seconds: info.expiresIn)),
        );
        _busy = false;
      });

      // 后台开始轮询，不阻塞 UI
      unawaited(_poll(client, info.deviceCode, info.interval, info.expiresIn, auth));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _topError = e is StateError ? e.message : e.toString();
      });
    }
  }

  Future<void> _poll(
    DeviceFlowClient client,
    String deviceCode,
    int interval,
    int expiresIn,
    AuthNotifier auth,
  ) async {
    try {
      final result = await client.pollForToken(
        deviceCode: deviceCode,
        interval: interval,
        expiresIn: expiresIn,
        onState: (s) {
          if (!mounted) return;
          if (s is DeviceFlowSuccess) return;
          setState(() => _flow = s);
        },
      );
      await auth.completeSignIn(result, client: client);
      // 登录成功后 go_router 会自动跳转
    } on StateError {
      // onState 已给出具体失败原因
    } catch (e) {
      if (!mounted) return;
      setState(() => _flow = DeviceFlowFailure('授权失败：$e'));
    }
  }

  Future<void> _openVerification(String uri) async {
    final u = Uri.tryParse(uri);
    if (u == null) return;
    final ok = await launchUrl(u, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法打开浏览器，请手动访问 $uri')),
      );
    }
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制设备码')),
    );
  }

  void _cancel() {
    _client?.cancel();
    _client?.dispose();
    _client = null;
    setState(() => _flow = const DeviceFlowIdle());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final authState = ref.watch(authStateProvider);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const _GithubMark(size: 64),
                  const SizedBox(height: 20),
                  Text(
                    'GitHub Mobile',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '浏览你的仓库、代码与文档',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 32),

                  if (authState is AuthUnknown)
                    const _StartupIndicator()
                  else if (authState is AuthRestoreFailed)
                    _RestoreFailedPanel(
                      state: authState,
                      onRetry: () =>
                          ref.read(authControllerProvider).restore(),
                      onSignOut: () async {
                        await ref.read(authControllerProvider).signOut();
                      },
                    )
                  else if (_flow is DeviceFlowWaiting)
                    _DeviceCodePanel(
                      state: _flow as DeviceFlowWaiting,
                      onOpen: () => _openVerification(
                        (_flow as DeviceFlowWaiting).verificationUri,
                      ),
                      onCopy: () =>
                          _copyCode((_flow as DeviceFlowWaiting).userCode),
                      onCancel: _cancel,
                    )
                  else ...<Widget>[
                    if (authState is AuthSignedOut &&
                        authState.message != null)
                      _ErrorBanner(message: authState.message!),
                    if (_topError != null) _ErrorBanner(message: _topError!),
                    if (_flow is DeviceFlowFailure)
                      _ErrorBanner(
                        message: (_flow as DeviceFlowFailure).message,
                        onRetry: () {
                          _client?.dispose();
                          _client = null;
                          setState(() => _flow = const DeviceFlowIdle());
                        },
                      ),
                    FilledButton.icon(
                      onPressed:
                          _busy || AppConfig.githubClientId.isEmpty
                              ? null
                              : _startDeviceFlow,
                      icon: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.login, size: 18),
                      label: const Text('使用 GitHub 登录'),
                    ),
                    if (AppConfig.githubClientId.isEmpty) ...<Widget>[
                      const SizedBox(height: 10),
                      _HintCard(
                        text: '尚未配置 OAuth App 的 client_id。\n'
                            '请用 --dart-define=GITHUB_CLIENT_ID=你的ID 运行，'
                            '或直接在「个人访问令牌」中登录。',
                      ),
                    ],
                    const SizedBox(height: 14),
                    _PatEntry(
                      onSubmitted: (token) async {
                        setState(() => _topError = null);
                        try {
                          await ref
                              .read(authControllerProvider)
                              .signInWithToken(token);
                        } catch (e) {
                          if (!mounted) return;
                          setState(() {
                            _topError = e is GhException
                                ? e.message
                                : '令牌验证失败：$e';
                          });
                        }
                      },
                    ),
                    const SizedBox(height: 24),
                    Text(
                      '登录仅用于读取你的仓库与文件内容，不会修改任何数据。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 断网导致会话恢复失败：提供重试，且保留本地凭据。
class _RestoreFailedPanel extends StatelessWidget {
  const _RestoreFailedPanel({
    required this.state,
    required this.onRetry,
    required this.onSignOut,
  });

  final AuthRestoreFailed state;
  final VoidCallback onRetry;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final who = state.user?.login;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Icon(Icons.wifi_off_rounded,
            size: 44, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(height: 12),
        Text(
          '无法连接 GitHub',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Text(
          who == null
              ? '请检查网络后重试，登录状态仍保留在本机。'
              : '账号 $who 的登录状态仍保留在本机，联网后重试即可。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            state.message,
            style: theme.textTheme.labelSmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh, size: 18),
          label: const Text('重试'),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: onSignOut,
          child: const Text('改用其他账号登录'),
        ),
      ],
    );
  }
}

class _StartupIndicator extends StatelessWidget {
  const _StartupIndicator();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 32),
      child: Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(strokeWidth: 2.2),
        ),
      ),
    );
  }
}

/// 设备码面板：大字展示 user_code + 打开授权页 + 取消。
class _DeviceCodePanel extends StatelessWidget {
  const _DeviceCodePanel({
    required this.state,
    required this.onOpen,
    required this.onCopy,
    required this.onCancel,
  });

  final DeviceFlowWaiting state;
  final VoidCallback onOpen;
  final VoidCallback onCopy;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final code = state.userCode;
    // GitHub 返回形如 WDJB-MJHT；分两段更易读
    final parts = code.split('-');
    final first = parts.isNotEmpty ? parts[0] : code;
    final second = parts.length > 1 ? parts.sublist(1).join('-') : '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '在 GitHub 上输入此代码',
          textAlign: TextAlign.center,
          style: theme.textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 20),
        InkWell(
          onTap: onCopy,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.dividerColor),
            ),
            child: Column(
              children: <Widget>[
                Text(
                  first,
                  style: theme.textTheme.displaySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: 6,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                if (second.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text(
                    second,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 6,
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(Icons.touch_app_outlined,
                        size: 13, color: theme.colorScheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text(
                      '点按复制',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: onOpen,
          icon: const Icon(Icons.open_in_browser, size: 18),
          label: const Text('打开 GitHub 授权页'),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Text(
              '等待授权中…',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            TextButton(
              onPressed: onCancel,
              child: const Text('取消'),
            ),
          ],
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.error.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline,
              size: 18, color: theme.colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.error),
            ),
          ),
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('重试'),
            ),
        ],
      ),
    );
  }
}

class _HintCard extends StatelessWidget {
  const _HintCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    );
  }
}

/// 个人访问令牌入口（默认折叠）。
class _PatEntry extends StatefulWidget {
  const _PatEntry({required this.onSubmitted});

  final Future<void> Function(String token) onSubmitted;

  @override
  State<_PatEntry> createState() => _PatEntryState();
}

class _PatEntryState extends State<_PatEntry> {
  bool _open = false;
  bool _submitting = false;
  final TextEditingController _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.onSubmitted(_ctrl.text);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextButton(
          onPressed: () => setState(() => _open = !_open),
          child: Text(_open ? '收起' : '使用个人访问令牌登录'),
        ),
        if (_open) ...<Widget>[
          TextField(
            controller: _ctrl,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              hintText: 'ghp_xxxxxxxxxxxx',
              labelText: 'Personal Access Token',
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 8),
          Text(
            '需勾选 repo 权限（读取私有仓库）。令牌仅保存在本机安全存储。',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _submitting ? null : _submit,
            child: _submitting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('使用令牌登录'),
          ),
        ],
      ],
    );
  }
}

/// GitHub 官方标志（Octocat mark）。
///
/// 直接用 flutter_svg 解析官方 16x16 viewBox 的 path——手写 SVG path
/// 解析器容易在小数点相邻（`7.59 4.07`）时切分错误，交给成熟库更稳。
class _GithubMark extends StatelessWidget {
  const _GithubMark({this.size = 48});

  final double size;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).brightness == Brightness.dark
        ? Colors.white
        : const Color(0xFF1F2328);
    final hex = '#${color.toARGB32().toRadixString(16).substring(2)}';
    return SvgPicture.string(
      _svg.replaceAll('%COLOR%', hex),
      width: size,
      height: size,
    );
  }

  static const String _svg = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 16 16" width="16" height="16">
  <path fill="%COLOR%" fill-rule="evenodd" d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82a7.5 7.5 0 0 1 2-.27c.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.012 8.012 0 0 0 16 8c0-4.42-3.58-8-8-8Z"/>
</svg>
''';
}
