import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../app_config.dart';
import '../models.dart';
import 'api_exception.dart';

/// GitHub REST API 封装。只读接口，全部走 Bearer token。
class GithubApi {
  GithubApi(this._dio);

  final Dio _dio;

  // ---------- 账号 ----------

  Future<GhUser> currentUser() async {
    final json = await _get<Map<String, dynamic>>('/user');
    return GhUser.fromJson(json);
  }

  // ---------- 仓库 ----------

  /// 当前用户可访问的仓库（含私有、组织、协作）。
  Future<List<GhRepo>> userRepos({
    int page = 1,
    int perPage = AppConfig.pageSize,
    String sort = 'updated',
  }) async {
    final list = await _get<List<dynamic>>(
      '/user/repos',
      query: <String, dynamic>{
        'affiliation': 'owner,collaborator,organization_member',
        'sort': sort,
        'direction': 'desc',
        'per_page': perPage,
        'page': page,
      },
    );
    return list
        .whereType<Map<String, dynamic>>()
        .map(GhRepo.fromJson)
        .toList(growable: false);
  }

  Future<GhRepo> repo(String owner, String name) async {
    final json = await _get<Map<String, dynamic>>('/repos/$owner/$name');
    return GhRepo.fromJson(json);
  }

  Future<List<GhBranch>> branches(String owner, String name) async {
    final list = await _get<List<dynamic>>(
      '/repos/$owner/$name/branches',
      query: <String, dynamic>{'per_page': 100},
    );
    return list.whereType<Map<String, dynamic>>().map((json) {
      final commit = json['commit'] as Map<String, dynamic>?;
      return GhBranch(
        name: json['name'] as String? ?? '',
        sha: commit?['sha'] as String? ?? '',
      );
    }).toList(growable: false);
  }

  // ---------- 目录树 ----------

  /// 一次性拉取整棵树（推荐做法，避免逐层 /contents/ 造成的限流风暴）。
  Future<RepoTree> treeRecursive(
    String owner,
    String name,
    String ref,
  ) async {
    final json = await _get<Map<String, dynamic>>(
      '/repos/$owner/$name/git/trees/$ref',
      query: <String, dynamic>{'recursive': '1'},
    );
    return RepoTree.fromJson(json);
  }

  /// 列出某个目录的条目（树被 truncated 时使用）。
  Future<List<TreeEntry>> contents(
    String owner,
    String name,
    String path,
    String ref,
  ) async {
    final list = await _get<List<dynamic>>(
      '/repos/$owner/$name/contents/$path',
      query: <String, dynamic>{'ref': ref},
    );
    return list.whereType<Map<String, dynamic>>().map((json) {
      final type = json['type'] as String?;
      return TreeEntry(
        path: json['path'] as String? ?? path,
        name: json['name'] as String? ?? '',
        type: type == 'dir' ? TreeEntryType.dir : TreeEntryType.file,
        size: (json['size'] as num?)?.toInt() ?? 0,
        sha: json['sha'] as String? ?? '',
      );
    }).toList(growable: false);
  }

  // ---------- 文件内容 ----------

  Future<FileContent> fileContent(
    String owner,
    String name,
    String path,
    String ref,
  ) async {
    final json = await _get<Map<String, dynamic>>(
      '/repos/$owner/$name/contents/$path',
      query: <String, dynamic>{'ref': ref},
    );

    final size = (json['size'] as num?)?.toInt() ?? 0;
    final downloadUrl = json['download_url'] as String?;
    final htmlUrl = json['html_url'] as String?;
    final sha = json['sha'] as String? ?? '';
    final base64 = json['content'] as String?;
    final encoding = json['encoding'] as String?;

    if (size > AppConfig.maxInlineFileBytes) {
      return FileContent(
        path: path,
        name: path.split('/').last,
        size: size,
        sha: sha,
        downloadUrl: downloadUrl,
        htmlUrl: htmlUrl,
        isTooLarge: true,
      );
    }

    if (base64 == null || encoding != 'base64') {
      // 大文件时 GitHub 返回 content 为空
      return FileContent(
        path: path,
        name: path.split('/').last,
        size: size,
        sha: sha,
        downloadUrl: downloadUrl,
        htmlUrl: htmlUrl,
        isTooLarge: increaseIfEmpty(size),
      );
    }

    final normalized = base64.replaceAll('\n', '').replaceAll('\r', '');
    late final List<int> bytes;
    try {
      bytes = base64Decode(normalized);
    } catch (_) {
      return FileContent(
        path: path,
        name: path.split('/').last,
        size: size,
        sha: sha,
        downloadUrl: downloadUrl,
        htmlUrl: htmlUrl,
        isBinary: true,
      );
    }

    if (_looksBinary(bytes)) {
      return FileContent(
        path: path,
        name: path.split('/').last,
        size: size,
        sha: sha,
        downloadUrl: downloadUrl,
        htmlUrl: htmlUrl,
        isBinary: true,
      );
    }

    return FileContent(
      path: path,
      name: path.split('/').last,
      size: size,
      sha: sha,
      text: utf8.decode(bytes, allowMalformed: true),
      base64: normalized,
      downloadUrl: downloadUrl,
      htmlUrl: htmlUrl,
    );
  }

  bool increaseIfEmpty(int size) => size == 0;

  /// 简易二进制探测：含 NUL 字节或不可解码比例过高即视为二进制。
  bool _looksBinary(List<int> bytes) {
    final sample = bytes.length > 8000 ? bytes.sublist(0, 8000) : bytes;
    if (sample.contains(0)) return true;
    var suspicious = 0;
    for (final b in sample) {
      if (b < 7 || (b > 13 && b < 32)) suspicious++;
    }
    return sample.isNotEmpty && suspicious / sample.length > 0.05;
  }

  /// 原始文件直链：不占用 API 限流。
  String rawUrl(String owner, String name, String ref, String path) =>
      '${AppConfig.githubRawBase}/$owner/$name/$ref/$path';

  // ---------- 内部 ----------

  Future<T> _get<T>(
    String path, {
    Map<String, dynamic>? query,
  }) async {
    try {
      final res = await _dio.get<T>(path, queryParameters: query);
      final data = res.data;
      if (data == null) {
        throw const ApiException('服务端返回空数据');
      }
      return data;
    } catch (e) {
      throw mapError(e);
    }
  }
}
