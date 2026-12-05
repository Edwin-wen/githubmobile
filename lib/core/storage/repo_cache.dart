import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

/// 仓库数据磁盘缓存。
///
/// 对应 docs/01 §5 的离线要求：最近访问的仓库树与文件可离线查看（缓存 7 天）。
///
/// 设计取舍：
/// - 键用 FNV-1a 64 位哈希（自实现，保证跨进程/跨版本稳定；`String.hashCode` 不保证）；
/// - 值存 JSON 信封，带 `savedAt`，便于 TTL 与排查；
/// - 文件内容按 **blob sha** 做键 —— 内容寻址，天然不会有"过期"问题；
/// - 目录用 `getApplicationSupportDirectory()`，不进用户可见目录，也不占备份空间偏好。
class RepoCache {
  // ignore_for_file: prefer_initializing_formals (命名参数无法直接初始化私有字段)
  RepoCache({Directory? baseDir, DateTime Function()? clock})
      : _baseDir = baseDir,
        _clock = clock ?? DateTime.now;

  /// 测试可注入临时目录，避免依赖 path_provider 的平台通道。
  final Directory? _baseDir;
  final DateTime Function() _clock;

  /// 文档要求的缓存有效期。
  static const Duration ttl = Duration(days: 7);

  Directory? _resolved;

  Future<Directory> _dir() async {
    final cached = _resolved;
    if (cached != null) return cached;
    final base = _baseDir ?? await _baseDirectory();
    final dir = Directory('${base.path}/repo_cache');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    _resolved = dir;
    return dir;
  }

  /// 取一个可写目录。
  ///
  /// 不只用 `getApplicationSupportDirectory()`：鸿蒙的 path_provider 实现里
  /// 各方法可用性不一致（实测在 HarmonyOS 6.1.1 上 support 目录取到了、但写入没生效），
  /// 所以按 support → documents → cache → temp → 系统临时目录 逐级降级，
  /// 并且把失败原因打出来（否则只能看到"缓存静默失效"）。
  Future<Directory> _baseDirectory() async {
    final candidates = <String, Future<Directory> Function()>{
      'support': getApplicationSupportDirectory,
      'documents': getApplicationDocumentsDirectory,
      'cache': getApplicationCacheDirectory,
      'temp': getTemporaryDirectory,
    };
    for (final entry in candidates.entries) {
      try {
        final dir = await entry.value();
        if (kDebugMode) {
          debugPrint('[cache] 使用 ${entry.key} 目录: ${dir.path}');
        }
        return dir;
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[cache] ${entry.key} 目录不可用: $e');
        }
      }
    }
    if (kDebugMode) debugPrint('[cache] 全部目录不可用，退回系统临时目录');
    return Directory.systemTemp;
  }

  /// FNV-1a 64 位，输出 16 位十六进制。
  static String hashKey(String input) {
    var hash = BigInt.parse('14695981039346656037'); // 0xcbf29ce484222325
    final prime = BigInt.parse('1099511628211'); // 0x100000001b3
    final mask = (BigInt.one << 64) - BigInt.one;
    for (final byte in utf8.encode(input)) {
      hash = (hash ^ BigInt.from(byte)) & mask;
      hash = (hash * prime) & mask;
    }
    return hash.toRadixString(16).padLeft(16, '0');
  }

  File _fileFor(Directory dir, String key) =>
      File('${dir.path}/${hashKey(key)}.json');

  /// 读取缓存。过期或不存在返回 null。
  Future<String?> read(String key, {Duration? maxAge}) async {
    try {
      final dir = await _dir();
      final file = _fileFor(dir, key);
      if (!file.existsSync()) return null;
      final envelope =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final savedAt = DateTime.tryParse(envelope['savedAt'] as String? ?? '');
      final age = savedAt == null ? null : _clock().difference(savedAt);
      if (age != null && age > (maxAge ?? ttl)) return null;
      return envelope['payload'] as String?;
    } catch (e) {
      if (kDebugMode) debugPrint('[cache] 读失败 $key: $e');
      return null;
    }
  }

  Future<void> write(String key, String payload) async {
    try {
      final dir = await _dir();
      final file = _fileFor(dir, key);
      await file.writeAsString(jsonEncode(<String, dynamic>{
        'key': key,
        'savedAt': _clock().toIso8601String(),
        'payload': payload,
      }));
    } catch (e) {
      // 写失败只影响离线可用性，不抛给 UI，但日志要留痕
      if (kDebugMode) debugPrint('[cache] 写失败 $key: $e');
    }
  }

  Future<void> clear() async {
    try {
      final dir = await _dir();
      if (dir.existsSync()) {
        for (final f in dir.listSync()) {
          if (f is File) f.deleteSync();
        }
      }
    } catch (_) {}
  }
}

/// 缓存实例（测试可覆盖为临时目录实现）。
final repoCacheProvider = Provider<RepoCache>((ref) => RepoCache());

/// 键构造：树按「仓库 + 分支」，文件按「仓库 + blob sha」。
String repoTreeCacheKey(String owner, String repo, String branch) =>
    'tree:$owner/$repo@$branch';

String repoFileCacheKey(String owner, String repo, String sha) =>
    'file:$owner/$repo@$sha';

/// 仓库元信息（默认分支 + 分支列表），离线时也要能知道用哪个分支。
String repoMetaCacheKey(String owner, String repo) => 'meta:$owner/$repo';
