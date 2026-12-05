import 'package:dio/dio.dart';

import '../app_config.dart';

/// 限流快照，供 UI 提示用。
class RateLimitSnapshot {
  const RateLimitSnapshot({this.remaining, this.limit, this.resetAt});

  final int? remaining;
  final int? limit;
  final DateTime? resetAt;

  bool get isLow => remaining != null && remaining! < 50;
}

/// 附加到每个响应上的限流信息。
class RateLimitInterceptor extends Interceptor {
  RateLimitSnapshot snapshot = const RateLimitSnapshot();

  void _read(Headers headers) {
    final remaining = int.tryParse(headers.value('x-ratelimit-remaining') ?? '');
    final limit = int.tryParse(headers.value('x-ratelimit-limit') ?? '');
    final reset = int.tryParse(headers.value('x-ratelimit-reset') ?? '');
    if (remaining != null || limit != null) {
      snapshot = RateLimitSnapshot(
        remaining: remaining,
        limit: limit,
        resetAt: reset == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(reset * 1000, isUtc: true),
      );
    }
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    _read(response.headers);
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final headers = err.response?.headers;
    if (headers != null) _read(headers);
    handler.next(err);
  }
}

/// 负责注入 Authorization，并在 401 时触发刷新。
class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required this.tokenProvider,
    required this.onUnauthorized,
  });

  final String? Function() tokenProvider;
  final Future<void> Function() onUnauthorized;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final token = tokenProvider();
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    // GitHub 推荐固定 API 版本
    options.headers['Accept'] ??= 'application/vnd.github+json';
    options.headers['X-GitHub-Api-Version'] = '2022-11-28';
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    if (err.response?.statusCode == 401) {
      await onUnauthorized();
    }
    handler.next(err);
  }
}

Dio buildDio({
  required String? Function() tokenProvider,
  required Future<void> Function() onUnauthorized,
  RateLimitInterceptor? rateLimit,
}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: AppConfig.githubApiBase,
      connectTimeout: AppConfig.networkTimeout,
      receiveTimeout: AppConfig.networkTimeout,
      responseType: ResponseType.json,
      // 由我们自己根据状态码判定，避免 4xx 自动抛错丢失自定义信息
      validateStatus: (s) => s != null && s >= 200 && s < 400,
    ),
  );
  dio.interceptors.add(AuthInterceptor(
    tokenProvider: tokenProvider,
    onUnauthorized: onUnauthorized,
  ));
  if (rateLimit != null) dio.interceptors.add(rateLimit);
  return dio;
}
