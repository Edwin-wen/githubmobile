import 'package:flutter/material.dart';

/// 带 GitHub 鉴权头的网络图片。
///
/// 私有仓库的图片走 `raw.githubusercontent.com`，不加 `Authorization`
/// 会返回 404，所以这里统一注入 token。
/// 注意：Flutter 的图片缓存以 URL 为 key（不区分 headers），
/// 同一 URL 在登录/登出之间可能命中旧缓存，因此 URL 里带上登录标识。
class ApiImage extends StatelessWidget {
  const ApiImage({
    super.key,
    required this.url,
    this.token,
    this.fit = BoxFit.contain,
    this.borderRadius,
    this.loadingBuilder,
    this.errorBuilder,
    this.width,
    this.height,
  });

  final String url;

  /// GitHub access token；为空时按公开资源处理。
  final String? token;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Widget Function(BuildContext, Widget, ImageChunkEvent?)? loadingBuilder;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final headers = (token == null || token!.isEmpty)
        ? null
        : <String, String>{'Authorization': 'Bearer $token'};

    Widget child = Image.network(
      url,
      fit: fit,
      width: width,
      height: height,
      headers: headers,
      loadingBuilder: loadingBuilder,
      errorBuilder: errorBuilder,
    );

    if (borderRadius != null) {
      child = ClipRRect(borderRadius: borderRadius!, child: child);
    }
    return child;
  }
}
