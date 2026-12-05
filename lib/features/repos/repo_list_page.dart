import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_router.dart';
import '../../core/app_config.dart';
import '../../core/models.dart';
import '../../core/network/api_exception.dart';
import '../../core/storage/repo_cache.dart';
import '../../shared/widgets/offline_banner.dart';
import '../auth/auth_controller.dart';

/// 仓库筛选维度。
enum RepoFilter { all, publicOnly, privateOnly, forked, archived }

extension RepoFilterLabel on RepoFilter {
  String get label => switch (this) {
        RepoFilter.all => '全部',
        RepoFilter.publicOnly => '公开',
        RepoFilter.privateOnly => '私有',
        RepoFilter.forked => 'Fork',
        RepoFilter.archived => '归档',
      };

  bool matches(GhRepo repo) => switch (this) {
        RepoFilter.all => true,
        RepoFilter.publicOnly => !repo.private,
        RepoFilter.privateOnly => repo.private,
        RepoFilter.forked => repo.fork,
        RepoFilter.archived => repo.archived,
      };
}

/// 仓库列表状态。
class RepoListState {
  const RepoListState({
    this.repos = const <GhRepo>[],
    this.page = 1,
    this.loading = false,
    this.loadingMore = false,
    this.hasMore = true,
    this.error,
    this.query = '',
    this.filter = RepoFilter.all,
    this.offline = false,
  });

  final List<GhRepo> repos;
  final int page;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final String? error;
  final String query;
  final RepoFilter filter;

  /// 当前列表来自本地缓存且刷新失败。
  final bool offline;

  RepoListState copyWith({
    List<GhRepo>? repos,
    int? page,
    bool? loading,
    bool? loadingMore,
    bool? hasMore,
    String? error,
    bool clearError = false,
    String? query,
    RepoFilter? filter,
    bool? offline,
  }) =>
      RepoListState(
        repos: repos ?? this.repos,
        page: page ?? this.page,
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        hasMore: hasMore ?? this.hasMore,
        error: clearError ? null : (error ?? this.error),
        query: query ?? this.query,
        filter: filter ?? this.filter,
        offline: offline ?? this.offline,
      );

  /// 应用搜索与筛选后的可见列表（客户端过滤，保证已加载内容立即可见）。
  List<GhRepo> get visibleRepos {
    final q = query.trim().toLowerCase();
    return repos.where((r) {
      if (!filter.matches(r)) return false;
      if (q.isEmpty) return true;
      return r.name.toLowerCase().contains(q) ||
          r.fullName.toLowerCase().contains(q) ||
          (r.description?.toLowerCase().contains(q) ?? false) ||
          (r.language?.toLowerCase().contains(q) ?? false);
    }).toList(growable: false);
  }
}

class RepoListController extends Notifier<RepoListState> {
  @override
  RepoListState build() => const RepoListState();

  int _requestSeq = 0;

  Future<void> loadInitial() async {
    if (state.loading) return;
    final seq = ++_requestSeq;
    final cache = ref.read(repoCacheProvider);
    final login = ref.read(currentUserProvider)?.login;
    final cacheKey = login == null ? null : 'repos:$login';

    // 缓存优先：有缓存就先渲染，冷启动不必等网络（docs 要求有缓存时首屏 ≤500ms）
    if (state.repos.isEmpty && cacheKey != null) {
      final raw = await cache.read(cacheKey);
      if (raw != null) {
        try {
          final list = (jsonDecode(raw) as List<dynamic>)
              .whereType<Map<String, dynamic>>()
              .map(GhRepo.fromJson)
              .toList(growable: false);
          if (list.isNotEmpty && seq == _requestSeq) {
            state = state.copyWith(
              repos: list,
              loading: false,
              page: 1,
              hasMore: list.length >= AppConfig.pageSize,
            );
          }
        } catch (_) {
          // 缓存损坏则忽略
        }
      }
    }

    state = state.copyWith(loading: true, clearError: true, page: 1);
    try {
      final api = ref.read(currentApiProvider);
      final repos = await api.userRepos(page: 1);
      if (seq != _requestSeq) return;
      state = state.copyWith(
        repos: repos,
        loading: false,
        page: 1,
        hasMore: repos.length >= AppConfig.pageSize,
        offline: false,
      );
      if (cacheKey != null) {
        await cache.write(
          cacheKey,
          jsonEncode(repos.map((r) => r.toJson()).toList(growable: false)),
        );
      }
    } catch (e) {
      if (seq != _requestSeq) return;
      // 有缓存就降级为离线可用，而不是把用户挡在门外
      if (state.repos.isNotEmpty) {
        state = state.copyWith(loading: false, offline: true);
      } else {
        state = state.copyWith(loading: false, error: _msg(e));
      }
    }
  }

  Future<void> loadMore() async {
    if (state.loadingMore || state.loading || !state.hasMore) return;
    final seq = _requestSeq;
    state = state.copyWith(loadingMore: true);
    try {
      final api = ref.read(currentApiProvider);
      final next = state.page + 1;
      final repos = await api.userRepos(page: next);
      if (seq != _requestSeq) return;
      state = state.copyWith(
        repos: <GhRepo>[...state.repos, ...repos],
        loadingMore: false,
        page: next,
        hasMore: repos.length >= AppConfig.pageSize,
      );
    } catch (e) {
      if (seq != _requestSeq) return;
      state = state.copyWith(loadingMore: false, error: _msg(e));
    }
  }

  void setQuery(String q) => state = state.copyWith(query: q);

  void setFilter(RepoFilter f) => state = state.copyWith(filter: f);

  String _msg(Object e) => e is GhException ? e.message : e.toString();
}

final repoListProvider =
    NotifierProvider<RepoListController, RepoListState>(RepoListController.new);

class RepoListPage extends ConsumerStatefulWidget {
  const RepoListPage({super.key});

  @override
  ConsumerState<RepoListPage> createState() => _RepoListPageState();
}

class _RepoListPageState extends ConsumerState<RepoListPage> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _search = TextEditingController();
  bool _searchVisible = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(repoListProvider.notifier).loadInitial();
    });
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final threshold = _scroll.position.maxScrollExtent - 400;
    if (_scroll.position.pixels >= threshold) {
      ref.read(repoListProvider.notifier).loadMore();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(repoListProvider);
    final user = ref.watch(currentUserProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: _searchVisible
            ? TextField(
                controller: _search,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '搜索仓库…',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  isDense: true,
                ),
                onChanged: (v) => ref.read(repoListProvider.notifier).setQuery(v),
              )
            : Row(
                children: <Widget>[
                  _Avatar(url: user?.avatarUrl, size: 26),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      user?.displayName ?? '我的仓库',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
        actions: <Widget>[
          IconButton(
            tooltip: _searchVisible ? '关闭搜索' : '搜索',
            icon: Icon(_searchVisible ? Icons.close : Icons.search),
            onPressed: () {
              setState(() {
                _searchVisible = !_searchVisible;
                if (!_searchVisible) {
                  _search.clear();
                  ref.read(repoListProvider.notifier).setQuery('');
                }
              });
            },
          ),
          IconButton(
            tooltip: '设置',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => context.push('/settings'),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(44),
          child: _FilterBar(
            current: state.filter,
            onChanged: (f) => ref.read(repoListProvider.notifier).setFilter(f),
          ),
        ),
      ),
      body: Column(
        children: <Widget>[
          if (state.offline)
            const OfflineBanner(message: '离线模式：显示最近一次拉取的仓库列表'),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () =>
                  ref.read(repoListProvider.notifier).loadInitial(),
              child: _buildBody(state, theme),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(RepoListState state, ThemeData theme) {
    if (state.loading && state.repos.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (state.error != null && state.repos.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: <Widget>[
          const SizedBox(height: 120),
          _ErrorView(
            message: state.error!,
            onRetry: () => ref.read(repoListProvider.notifier).loadInitial(),
          ),
        ],
      );
    }

    final visible = state.visibleRepos;
    if (visible.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: <Widget>[
          const SizedBox(height: 120),
          _EmptyView(
            hasQuery: state.query.isNotEmpty,
            hasFilter: state.filter != RepoFilter.all,
          ),
        ],
      );
    }

    return ListView.separated(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: visible.length + (state.hasMore ? 1 : 0),
      separatorBuilder: (_, _) => const Divider(height: 0.6, indent: 56),
      itemBuilder: (context, index) {
        if (index >= visible.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          );
        }
        final repo = visible[index];
        return _RepoRow(
          repo: repo,
          onTap: () => context.push(repoLocation(repo: repo)),
        );
      },
    );
  }
}

class _RepoRow extends StatelessWidget {
  const _RepoRow({required this.repo, required this.onTap});

  final GhRepo repo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  repo.private ? Icons.lock_outline : Icons.menu_book_outlined,
                  size: 16,
                  color: muted,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: <InlineSpan>[
                        TextSpan(
                          text: '${repo.owner}/',
                          style: TextStyle(fontSize: 14.5, color: muted),
                        ),
                        TextSpan(
                          text: repo.name,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (repo.archived)
                  _Badge(text: '归档', color: muted),
              ],
            ),
            if (repo.description != null && repo.description!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.only(left: 24),
                child: Text(
                  repo.description!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              ),
            ],
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Row(
                children: <Widget>[
                  if (repo.language != null) ...<Widget>[
                    _LangDot(language: repo.language!),
                    const SizedBox(width: 5),
                    Text(
                      repo.language!,
                      style: theme.textTheme.labelSmall?.copyWith(color: muted),
                    ),
                    const SizedBox(width: 12),
                  ],
                  if (repo.stargazersCount > 0) ...<Widget>[
                    Icon(Icons.star_border, size: 13, color: muted),
                    const SizedBox(width: 2),
                    Text(
                      '${repo.stargazersCount}',
                      style: theme.textTheme.labelSmall?.copyWith(color: muted),
                    ),
                    const SizedBox(width: 12),
                  ],
                  if (repo.updatedAt != null)
                    Text(
                      '更新于 ${_relative(repo.updatedAt!)}',
                      style: theme.textTheme.labelSmall?.copyWith(color: muted),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _relative(DateTime time) {
    final diff = DateTime.now().difference(time.toLocal());
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes} 分钟前';
    if (diff.inDays < 1) return '${diff.inHours} 小时前';
    if (diff.inDays < 30) return '${diff.inDays} 天前';
    if (diff.inDays < 365) return '${(diff.inDays / 30).floor()} 个月前';
    return '${(diff.inDays / 365).floor()} 年前';
  }
}

class _FilterBar extends StatelessWidget {
  const _FilterBar({required this.current, required this.onChanged});

  final RepoFilter current;
  final ValueChanged<RepoFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        itemCount: RepoFilter.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final f = RepoFilter.values[i];
          final selected = f == current;
          return ChoiceChip(
            label: Text(f.label),
            selected: selected,
            onSelected: (_) => onChanged(f),
            visualDensity: VisualDensity.compact,
            labelStyle: TextStyle(
              fontSize: 12.5,
              fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
            ),
          );
        },
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({this.url, this.size = 24});

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (url == null || url!.isEmpty) {
      return CircleAvatar(
        radius: size / 2,
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        child: Icon(Icons.person, size: size * 0.6),
      );
    }
    return ClipOval(
      child: Image.network(
        url!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => CircleAvatar(
          radius: size / 2,
          backgroundColor: theme.colorScheme.surfaceContainerHighest,
          child: Icon(Icons.person, size: size * 0.6),
        ),
      ),
    );
  }
}

class _LangDot extends StatelessWidget {
  const _LangDot({required this.language});

  final String language;

  static const Map<String, Color> _colors = <String, Color>{
    'Dart': Color(0xFF00B4AB),
    'TypeScript': Color(0xFF3178C6),
    'JavaScript': Color(0xFFF1E05A),
    'Python': Color(0xFF3572A5),
    'Go': Color(0xFF00ADD8),
    'Rust': Color(0xFFDEA584),
    'Java': Color(0xFFB07219),
    'Kotlin': Color(0xFFA97BFF),
    'Swift': Color(0xFFF05138),
    'C': Color(0xFF555555),
    'C++': Color(0xFFF34B7D),
    'C#': Color(0xFF178600),
    'Ruby': Color(0xFF701516),
    'PHP': Color(0xFF4F5D95),
    'HTML': Color(0xFFE34C26),
    'CSS': Color(0xFF563D7C),
    'Shell': Color(0xFF89E051),
    'ArkTS': Color(0xFF0A59F7),
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: _colors[language] ?? const Color(0xFF8B949E),
        shape: BoxShape.circle,
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(text, style: TextStyle(fontSize: 10, color: color)),
    );
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView({required this.hasQuery, required this.hasFilter});

  final bool hasQuery;
  final bool hasFilter;

  /// 搜索无结果、筛选无结果、真的没有仓库——三种情况文案与图标都应不同，
  /// 否则用户会以为"搜索失败"而其实是分类为空。
  ({IconData icon, String text}) get _content {
    if (hasQuery) return (icon: Icons.search_off, text: '没有匹配的仓库');
    if (hasFilter) return (icon: Icons.folder_off_outlined, text: '该分类下没有仓库');
    return (icon: Icons.folder_open_outlined, text: '还没有可访问的仓库');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = _content;
    return Column(
      children: <Widget>[
        Icon(
          content.icon,
          size: 44,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(height: 12),
        Text(
          content.text,
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: <Widget>[
        Icon(Icons.cloud_off_outlined,
            size: 44, color: theme.colorScheme.error),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            message,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton(onPressed: onRetry, child: const Text('重试')),
      ],
    );
  }
}
