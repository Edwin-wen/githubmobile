import 'package:dio/dio.dart';
import 'package:githubmobile/core/models.dart';
import 'package:githubmobile/core/network/github_api.dart';

/// 用于 widget 测试的假 API：返回固定的仓库/目录树/文件内容。
class FakeGithubApi extends GithubApi {
  FakeGithubApi() : super(Dio());

  @override
  Future<GhUser> currentUser() async => const GhUser(
        login: 'octocat',
        name: 'The Octocat',
        avatarUrl: '',
        publicRepos: 8,
      );

  @override
  Future<List<GhRepo>> userRepos({int page = 1, int perPage = 30, String sort = 'updated'}) async {
    if (page > 1) return const <GhRepo>[];
    return <GhRepo>[
      GhRepo(
        id: 1,
        owner: 'octocat',
        name: 'hello-world',
        fullName: 'octocat/hello-world',
        defaultBranch: 'main',
        description: 'My first repository on GitHub!',
        language: 'Dart',
        stargazersCount: 42,
        updatedAt: DateTime.now().subtract(const Duration(hours: 2)),
      ),
      GhRepo(
        id: 2,
        owner: 'octocat',
        name: 'private-notes',
        fullName: 'octocat/private-notes',
        defaultBranch: 'main',
        private: true,
        language: 'Markdown',
        updatedAt: DateTime.now().subtract(const Duration(days: 3)),
      ),
      GhRepo(
        id: 3,
        owner: 'octocat',
        name: 'archived-lib',
        fullName: 'octocat/archived-lib',
        defaultBranch: 'master',
        fork: true,  // 故意不带 archived：用于测「归档」筛选为空时的空态
        language: 'C++',
      ),
    ];
  }

  @override
  Future<GhRepo> repo(String owner, String name) async => GhRepo(
        id: 1,
        owner: owner,
        name: name,
        fullName: '$owner/$name',
        defaultBranch: 'main',
      );

  @override
  Future<List<GhBranch>> branches(String owner, String name) async =>
      const <GhBranch>[
        GhBranch(name: 'main', sha: 'aaa'),
        GhBranch(name: 'dev', sha: 'bbb'),
      ];

  @override
  Future<RepoTree> treeRecursive(String owner, String name, String ref) async =>
      RepoTree.fromJson(<String, dynamic>{
        'sha': ref,
        'truncated': false,
        'tree': <Map<String, dynamic>>[
          {'path': 'README.md', 'type': 'blob', 'size': 320},
          {'path': 'lib', 'type': 'tree'},
          {'path': 'lib/main.dart', 'type': 'blob', 'size': 900},
          {'path': 'lib/core', 'type': 'tree'},
          {'path': 'lib/core/api.dart', 'type': 'blob', 'size': 1200},
          {'path': 'assets', 'type': 'tree'},
          {'path': 'assets/logo.png', 'type': 'blob', 'size': 2048},
          {'path': 'lib/empty.txt', 'type': 'blob', 'size': 0},
        ],
      });

  @override
  Future<FileContent> fileContent(
      String owner, String name, String path, String ref) async {
    switch (path) {
      case 'README.md':
        return const FileContent(
          path: 'README.md',
          name: 'README.md',
          size: 320,
          text: '''
# Hello World

A demo **README** with `code`.

```dart
void main() {
  print('hi');
}
```
''',
        );
      case 'lib/main.dart':
        return const FileContent(
          path: 'lib/main.dart',
          name: 'main.dart',
          size: 900,
          text: "import 'package:flutter/material.dart';\n\nvoid main() {\n  runApp(const App());\n}\n",
        );
      case 'assets/logo.png':
        return const FileContent(
          path: 'assets/logo.png',
          name: 'logo.png',
          size: 2048,
          isBinary: true,
        );
      default:
        return FileContent(
          path: path,
          name: path.split('/').last,
          size: 0,
          text: '',
        );
    }
  }
}
