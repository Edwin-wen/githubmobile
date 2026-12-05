import 'package:flutter/material.dart';
import 'package:re_highlight/languages/bash.dart';
import 'package:re_highlight/languages/c.dart';
import 'package:re_highlight/languages/cpp.dart';
import 'package:re_highlight/languages/csharp.dart';
import 'package:re_highlight/languages/css.dart';
import 'package:re_highlight/languages/dart.dart';
import 'package:re_highlight/languages/dockerfile.dart';
import 'package:re_highlight/languages/go.dart';
import 'package:re_highlight/languages/java.dart';
import 'package:re_highlight/languages/javascript.dart';
import 'package:re_highlight/languages/json.dart';
import 'package:re_highlight/languages/kotlin.dart';
import 'package:re_highlight/languages/lua.dart';
import 'package:re_highlight/languages/markdown.dart';
import 'package:re_highlight/languages/objectivec.dart';
import 'package:re_highlight/languages/perl.dart';
import 'package:re_highlight/languages/php.dart';
import 'package:re_highlight/languages/python.dart';
import 'package:re_highlight/languages/r.dart';
import 'package:re_highlight/languages/ruby.dart';
import 'package:re_highlight/languages/rust.dart';
import 'package:re_highlight/languages/scala.dart';
import 'package:re_highlight/languages/shell.dart';
import 'package:re_highlight/languages/sql.dart';
import 'package:re_highlight/languages/swift.dart';
import 'package:re_highlight/languages/typescript.dart';
import 'package:re_highlight/languages/xml.dart';
import 'package:re_highlight/languages/yaml.dart';
import '../../core/app_config.dart';
import 'package:re_highlight/re_highlight.dart';
import 'package:re_highlight/styles/github-dark.dart';
import 'package:re_highlight/styles/github.dart';

/// 语言注册与识别。
///
/// 只注册常用语言，避免把 re_highlight 的全量语言包（190+）打进包里。
/// 未识别的语言降级为纯文本展示，不影响阅读。
class CodeHighlighter {
  CodeHighlighter() {
    _highlight = Highlight();
    _highlight.registerLanguages(<String, Mode>{
      'dart': langDart,
      'bash': langBash,
      'c': langC,
      'cpp': langCpp,
      'csharp': langCsharp,
      'css': langCss,
      'dockerfile': langDockerfile,
      'go': langGo,
      'java': langJava,
      'javascript': langJavascript,
      'json': langJson,
      'kotlin': langKotlin,
      'lua': langLua,
      'markdown': langMarkdown,
      'objectivec': langObjectivec,
      'perl': langPerl,
      'php': langPhp,
      'python': langPython,
      'r': langR,
      'ruby': langRuby,
      'rust': langRust,
      'scala': langScala,
      'shell': langShell,
      'sql': langSql,
      'swift': langSwift,
      'typescript': langTypescript,
      'xml': langXml,
      'yaml': langYaml,
    });
  }

  late final Highlight _highlight;

  /// 扩展名 -> re_highlight 语言名。
  static const Map<String, String> _extToLang = <String, String>{
    'dart': 'dart',
    'js': 'javascript',
    'mjs': 'javascript',
    'cjs': 'javascript',
    'jsx': 'javascript',
    'ts': 'typescript',
    'tsx': 'typescript',
    'py': 'python',
    'go': 'go',
    'rs': 'rust',
    'java': 'java',
    'kt': 'kotlin',
    'kts': 'kotlin',
    'swift': 'swift',
    'c': 'c',
    'h': 'c',
    'cpp': 'cpp',
    'cc': 'cpp',
    'cxx': 'cpp',
    'hpp': 'cpp',
    'cs': 'csharp',
    'rb': 'ruby',
    'php': 'php',
    'sh': 'bash',
    'bash': 'bash',
    'zsh': 'bash',
    'ps1': 'powershell',
    'lua': 'lua',
    'pl': 'perl',
    'r': 'r',
    'scala': 'scala',
    'sql': 'sql',
    'json': 'json',
    'yaml': 'yaml',
    'yml': 'yaml',
    'toml': 'ini',
    'ini': 'ini',
    'xml': 'xml',
    'html': 'xml',
    'htm': 'xml',
    'svg': 'xml',
    'css': 'css',
    'scss': 'scss',
    'less': 'less',
    'md': 'markdown',
    'markdown': 'markdown',
    'dockerfile': 'dockerfile',
    'm': 'objectivec',
    'mm': 'objectivec',
    'ets': 'typescript', // ArkTS 语法接近 TS，用 TS 规则高亮
    'gradle': 'groovy',
  };

  /// 文件名特判（无扩展名的常见文件）。
  static const Map<String, String> _nameToLang = <String, String>{
    'dockerfile': 'dockerfile',
    'makefile': 'makefile',
    'rakefile': 'ruby',
    'gemfile': 'ruby',
    '.gitignore': 'bash',
    '.env': 'bash',
    '.bashrc': 'bash',
    '.zshrc': 'bash',
    'pubspec.yaml': 'yaml',
    'podfile': 'ruby',
  };

  String? languageFor(String fileName, String ext) {
    final byName = _nameToLang[fileName.toLowerCase()];
    if (byName != null) return byName;
    return _extToLang[ext.toLowerCase()];
  }

  /// 该体量是否值得高亮（超过阈值降级纯文本，避免 UI 线程卡死）。
  bool shouldHighlight(int byteLength) =>
      byteLength > 0 && byteLength <= AppConfig.maxHighlightBytes;

  /// 是否支持该文件的高亮。
  bool supports(String fileName, String ext) =>
      languageFor(fileName, ext) != null;

  /// 生成高亮后的 TextSpan。
  TextSpan highlight(
    String code, {
    required String? language,
    required bool isDark,
    required TextStyle baseStyle,
  }) {
    final theme = isDark ? githubDarkTheme : githubTheme;

    // 行号单独处理，这里只处理内容
    if (language == null) {
      return TextSpan(text: code, style: baseStyle);
    }

    try {
      final result = _highlight.highlight(code: code, language: language);
      final renderer = TextSpanRenderer(baseStyle, theme);
      result.render(renderer);
      return renderer.span ?? TextSpan(text: code, style: baseStyle);
    } catch (_) {
      // 高亮失败不应影响阅读
      return TextSpan(text: code, style: baseStyle);
    }
  }

  /// 语言显示名（用于状态栏）。
  String displayName(String? language) {
    if (language == null) return '纯文本';
    const names = <String, String>{
      'dart': 'Dart',
      'javascript': 'JavaScript',
      'typescript': 'TypeScript',
      'python': 'Python',
      'go': 'Go',
      'rust': 'Rust',
      'java': 'Java',
      'kotlin': 'Kotlin',
      'swift': 'Swift',
      'c': 'C',
      'cpp': 'C++',
      'csharp': 'C#',
      'ruby': 'Ruby',
      'php': 'PHP',
      'bash': 'Shell',
      'json': 'JSON',
      'yaml': 'YAML',
      'xml': 'XML',
      'css': 'CSS',
      'markdown': 'Markdown',
      'sql': 'SQL',
      'dockerfile': 'Dockerfile',
      'objectivec': 'Objective-C',
    };
    return names[language] ?? language;
  }
}

final CodeHighlighter codeHighlighter = CodeHighlighter();
