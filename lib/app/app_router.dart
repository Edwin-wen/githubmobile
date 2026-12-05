import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/login_page.dart';
import '../features/browser/repo_browser_page.dart';
import '../features/repos/repo_list_page.dart';
import '../features/settings/settings_page.dart';

/// 路由表。
///
/// 使用 go_router 的 `refreshListenable` 感知登录态变化，自动在登录页与主页之间切换。
final routerProvider = Provider<GoRouter>((ref) {
  final notifier = ref.watch(authControllerProvider);
  final refresh = _AuthListenable(notifier);

  return GoRouter(
    initialLocation: '/repos',
    refreshListenable: refresh,
    redirect: (context, state) {
      final auth = notifier.state;
      final loggingIn = state.matchedLocation == '/login';

      if (auth is AuthUnknown) {
        return loggingIn ? null : '/login';
      }
      if (auth is AuthSignedOut || auth is AuthRestoreFailed) {
        return loggingIn ? null : '/login';
      }
      if (auth is AuthSignedIn && loggingIn) {
        return '/repos';
      }
      return null;
    },
    routes: <RouteBase>[
      GoRoute(
        path: '/login',
        builder: (context, state) => const LoginPage(),
      ),
      GoRoute(
        path: '/repos',
        builder: (context, state) => const RepoListPage(),
      ),
      GoRoute(
        path: '/settings',
        builder: (context, state) => const SettingsPage(),
      ),
      GoRoute(
        path: '/repo/:owner/:name',
        builder: (context, state) {
          final owner = state.pathParameters['owner']!;
          final name = state.pathParameters['name']!;
          final branch = state.uri.queryParameters['branch'];
          final path = state.uri.queryParameters['path'];
          return RepoBrowserPage(
            owner: owner,
            repo: name,
            initialBranch: branch,
            initialPath: path,
          );
        },
      ),
      GoRoute(
        path: '/rate-limited',
        builder: (context, state) => const _RateLimitedPage(),
      ),
    ],
  );
});

/// 把 StateNotifier 适配为 Listenable 供 go_router 监听。
class _AuthListenable extends ChangeNotifier {
  _AuthListenable(this._notifier) {
    _notifier.addListener(_onChange);
  }

  final AuthNotifier _notifier;

  void _onChange() => notifyListeners();

  @override
  void dispose() {
    _notifier.removeListener(_onChange);
    super.dispose();
  }
}

class _RateLimitedPage extends StatelessWidget {
  const _RateLimitedPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('访问频繁')),
      body: const Center(child: Text('GitHub API 调用已达上限，请稍后再试')),
    );
  }
}

/// 便捷构造仓库路由。
String repoLocation({
  required GhRepo repo,
  String? branch,
  String? path,
}) {
  final params = <String, String>{
    if (branch != null && branch != repo.defaultBranch) 'branch': branch,
    if (path != null && path.isNotEmpty) 'path': path,
  };
  final uri = Uri(
    path: '/repo/${repo.owner}/${repo.name}',
    queryParameters: params.isEmpty ? null : params,
  );
  return uri.toString();
}
