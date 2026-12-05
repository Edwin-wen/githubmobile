import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/auth/auth_controller.dart';
import 'app_router.dart';
import 'theme.dart';

class GithubMobileApp extends ConsumerStatefulWidget {
  const GithubMobileApp({super.key});

  @override
  ConsumerState<GithubMobileApp> createState() => _GithubMobileAppState();
}

class _GithubMobileAppState extends ConsumerState<GithubMobileApp> {
  @override
  Widget build(BuildContext context) {
    final router = ref.watch(routerProvider);
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp.router(
      title: 'GitHub Mobile',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      routerConfig: router,
    );
  }
}
