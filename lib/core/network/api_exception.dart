import 'package:dio/dio.dart';

/// 统一业务异常，UI 层只处理这几种。
sealed class GhException implements Exception {
  const GhException(this.message);
  final String message;

  @override
  String toString() => message;
}

class NetworkException extends GhException {
  const NetworkException(super.message);
}

class UnauthorizedException extends GhException {
  const UnauthorizedException([super.message = '登录已失效，请重新登录']);
}

class RateLimitException extends GhException {
  const RateLimitException(this.resetAt)
      : super('GitHub API 调用已达上限，请稍后重试');

  /// 限流解除时间（UTC）。
  final DateTime? resetAt;

  Duration? get retryAfter =>
      resetAt == null ? null : resetAt!.difference(DateTime.now().toUtc());
}

class NotFoundException extends GhException {
  const NotFoundException([super.message = '内容不存在或无权访问']);
}

class ApiException extends GhException {
  const ApiException(super.message, {this.statusCode});

  final int? statusCode;
}

/// 把 DioException / 状态码映射为业务异常。
GhException mapError(Object error) {
  if (error is GhException) return error;
  if (error is! DioException) {
    return ApiException('未知错误：$error');
  }

  final status = error.response?.statusCode;
  final data = error.response?.data;

  String? serverMessage;
  if (data is Map && data['message'] is String) {
    serverMessage = data['message'] as String;
  }

  // 限流：403 + message 含 rate limit，或 429
  final headers = error.response?.headers;
  final remaining = headers?.value('x-ratelimit-remaining');
  if (status == 429 ||
      (status == 403 &&
          (remaining == '0' ||
              (serverMessage?.toLowerCase().contains('rate limit') ?? false)))) {
    final resetEpoch = int.tryParse(headers?.value('x-ratelimit-reset') ?? '');
    return RateLimitException(
      resetEpoch == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(resetEpoch * 1000, isUtc: true),
    );
  }

  switch (status) {
    case 401:
      return const UnauthorizedException();
    case 404:
      return const NotFoundException();
    case null:
      return NetworkException('网络连接失败：${error.message ?? '请检查网络'}');
    default:
      return ApiException(
        serverMessage ?? '请求失败（HTTP $status）',
        statusCode: status,
      );
  }
}
