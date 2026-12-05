/// 全局常量与配置。
class AppConfig {
  AppConfig._();

  /// GitHub OAuth App 的 client_id（公开信息，可安全写入客户端）。
  /// 需在 https://github.com/settings/developers 创建 OAuth App 并勾选 Enable Device Flow。
  static const String githubClientId = String.fromEnvironment(
    'GITHUB_CLIENT_ID',
    defaultValue: '',
  );

  /// 需要访问私有仓库，因此必须有 repo；read:user 用于读取账号资料。
  static const List<String> oauthScopes = <String>['read:user', 'repo'];

  static const String githubApiBase = 'https://api.github.com';
  static const String githubWebBase = 'https://github.com';
  static const String githubRawBase = 'https://raw.githubusercontent.com';
  static const String githubDeviceCodeUrl = 'https://github.com/login/device/code';
  static const String githubTokenUrl = 'https://github.com/login/oauth/access_token';
  static const String githubDeviceVerifyUrl = 'https://github.com/login/device';

  /// 分页大小（GitHub 上限 100）。
  static const int pageSize = 30;

  /// 单个文件内联渲染的上限（字节）；超过则走原始文件或提示下载。
  static const int maxInlineFileBytes = 1024 * 1024; // 1MB

  /// 超过该大小不再尝试语法高亮。
  static const int maxHighlightBytes = 512 * 1024;

  /// 目录树节点数超过该值时切换到扁平虚拟列表。
  static const int flatTreeThreshold = 3000;

  static const Duration networkTimeout = Duration(seconds: 20);
}
