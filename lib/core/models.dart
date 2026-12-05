/// GitHub 领域模型。全部为不可变值对象，便于 Riverpod 缓存与测试。
library;

class GhUser {
  const GhUser({
    required this.login,
    this.name,
    this.avatarUrl,
    this.htmlUrl,
    this.publicRepos = 0,
    this.totalPrivateRepos = 0,
  });

  final String login;
  final String? name;
  final String? avatarUrl;
  final String? htmlUrl;
  final int publicRepos;
  final int totalPrivateRepos;

  String get displayName => (name == null || name!.isEmpty) ? login : name!;

  factory GhUser.fromJson(Map<String, dynamic> json) => GhUser(
        login: json['login'] as String? ?? '',
        name: json['name'] as String?,
        avatarUrl: json['avatar_url'] as String?,
        htmlUrl: json['html_url'] as String?,
        publicRepos: (json['public_repos'] as num?)?.toInt() ?? 0,
        totalPrivateRepos: (json['total_private_repos'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'login': login,
        'name': name,
        'avatar_url': avatarUrl,
        'html_url': htmlUrl,
        'public_repos': publicRepos,
        'total_private_repos': totalPrivateRepos,
      };
}

class GhRepo {
  const GhRepo({
    required this.id,
    required this.owner,
    required this.name,
    required this.fullName,
    required this.defaultBranch,
    this.private = false,
    this.fork = false,
    this.archived = false,
    this.description,
    this.language,
    this.stargazersCount = 0,
    this.updatedAt,
    this.htmlUrl,
  });

  final int id;
  final String owner;
  final String name;
  final String fullName;
  final String defaultBranch;
  final bool private;
  final bool fork;
  final bool archived;
  final String? description;
  final String? language;
  final int stargazersCount;
  final DateTime? updatedAt;
  final String? htmlUrl;

  factory GhRepo.fromJson(Map<String, dynamic> json) {
    final owner = json['owner'] as Map<String, dynamic>?;
    return GhRepo(
      id: (json['id'] as num?)?.toInt() ?? 0,
      owner: owner?['login'] as String? ?? '',
      name: json['name'] as String? ?? '',
      fullName: json['full_name'] as String? ?? '',
      defaultBranch: json['default_branch'] as String? ?? 'main',
      private: json['private'] as bool? ?? false,
      fork: json['fork'] as bool? ?? false,
      archived: json['archived'] as bool? ?? false,
      description: json['description'] as String?,
      language: json['language'] as String?,
      stargazersCount: (json['stargazers_count'] as num?)?.toInt() ?? 0,
      updatedAt: DateTime.tryParse(json['updated_at'] as String? ?? ''),
      htmlUrl: json['html_url'] as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'owner': <String, dynamic>{'login': owner},
        'name': name,
        'full_name': fullName,
        'default_branch': defaultBranch,
        'private': private,
        'fork': fork,
        'archived': archived,
        'description': description,
        'language': language,
        'stargazers_count': stargazersCount,
        'updated_at': updatedAt?.toIso8601String(),
        'html_url': htmlUrl,
      };
}

enum TreeEntryType { dir, file, symlink, submodule, unknown }

TreeEntryType _parseType(String? raw) => switch (raw) {
      'tree' => TreeEntryType.dir,
      'blob' => TreeEntryType.file,
      'commit' => TreeEntryType.submodule,
      _ => TreeEntryType.unknown,
    };

class TreeEntry {
  const TreeEntry({
    required this.path,
    required this.name,
    required this.type,
    this.size = 0,
    this.sha = '',
  });

  final String path;
  final String name;
  final TreeEntryType type;
  final int size;
  final String sha;

  bool get isDir => type == TreeEntryType.dir;
  bool get isFile => type == TreeEntryType.file;

  /// 文件扩展名（小写，不含点）；无扩展名返回空串。
  String get extension {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  factory TreeEntry.fromJson(Map<String, dynamic> json) {
    final path = json['path'] as String? ?? '';
    final segments = path.split('/');
    return TreeEntry(
      path: path,
      name: segments.isEmpty ? path : segments.last,
      type: _parseType(json['type'] as String?),
      size: (json['size'] as num?)?.toInt() ?? 0,
      sha: json['sha'] as String? ?? '',
    );
  }
}

class RepoTree {
  const RepoTree({
    required this.sha,
    required this.truncated,
    required this.entries,
  });

  final String sha;
  final bool truncated;
  final List<TreeEntry> entries;

  factory RepoTree.fromJson(Map<String, dynamic> json) => RepoTree(
        sha: json['sha'] as String? ?? '',
        truncated: json['truncated'] as bool? ?? false,
        entries: ((json['tree'] as List<dynamic>?) ?? const <dynamic>[])
            .whereType<Map<String, dynamic>>()
            .map(TreeEntry.fromJson)
            .where((e) => e.path.isNotEmpty)
            .toList(growable: false),
      );
}

extension RepoTreeJson on RepoTree {
  /// 只保留渲染目录树必需的信息（path/type/size/sha），体积更小。
  Map<String, dynamic> toJson() => <String, dynamic>{
        'sha': sha,
        'truncated': truncated,
        'tree': entries
            .map((e) => <String, dynamic>{
                  'path': e.path,
                  'type': switch (e.type) {
                    TreeEntryType.dir => 'tree',
                    TreeEntryType.submodule => 'commit',
                    _ => 'blob',
                  },
                  'size': e.size,
                  'sha': e.sha,
                })
            .toList(growable: false),
      };
}

class FileContent {
  const FileContent({
    required this.path,
    required this.name,
    required this.size,
    this.sha = '',
    this.text,
    this.base64,
    this.downloadUrl,
    this.htmlUrl,
    this.isBinary = false,
    this.isTooLarge = false,
  });

  final String path;
  final String name;
  final int size;
  final String sha;
  final String? text; // 已解码文本
  final String? base64;
  final String? downloadUrl;
  final String? htmlUrl;
  final bool isBinary;
  final bool isTooLarge;
}

class GhBranch {
  const GhBranch({required this.name, required this.sha});

  final String name;
  final String sha;
}
