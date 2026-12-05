# GitHub Mobile（Flutter · Android / iOS / HarmonyOS）

[![CI](https://github.com/Edwin-wen/githubmobile/actions/workflows/ci.yml/badge.svg)](https://github.com/Edwin-wen/githubmobile/actions/workflows/ci.yml)
[![HarmonyOS](https://github.com/Edwin-wen/githubmobile/actions/workflows/harmony.yml/badge.svg)](https://github.com/Edwin-wen/githubmobile/actions/workflows/harmony.yml)

一套 Dart 代码，产出 Android、iOS 与 HarmonyOS NEXT 三端原生应用。

## 功能

- **GitHub 登录**：OAuth Device Flow（无需后端、不内置 client_secret）；另提供个人访问令牌入口
- **仓库列表**：分页、下拉刷新、搜索、按 公开/私有/Fork/归档 筛选
- **仓库浏览**：一次拉取全树 + 抽屉式目录侧边栏（平板为常驻双栏）+ 面包屑 + 分支切换
- **仓库内搜索**：按路径过滤任意深度的文件（4 万节点仓库也秒出结果）；长按文件可复制路径/在 GitHub 打开
- **文件渲染**：190+ 语言语法高亮、Markdown、Mermaid 流程图、图片；支持双指缩放
- **离线可用**：最近访问的仓库树与文件走本地缓存（7 天），断网也能从列表一路读到文件

## 快速开始

```bash
# 1. 环境（必须）
source scripts/env.sh
flutter doctor -v          # 确认 HarmonyOS toolchain 为绿

# 2. 依赖
flutter pub get

# 3. 运行（需自备 OAuth App 的 client_id）
flutter run --dart-define=GITHUB_CLIENT_ID=<你的 client_id>
```

未配置 `client_id` 时，可直接用「个人访问令牌」登录做联调。

### 构建

```bash
flutter build apk --debug                 # build/app/outputs/flutter-apk/
flutter build ios --simulator --debug      # build/ios/iphonesimulator/Runner.app
flutter build hap --debug                  # ohos/entry/build/default/outputs/default/
```

> 鸿蒙上架需 `flutter build app --release` 并配置 AGC 证书。

## 构建产物（CI）

推送到 `main` / `master` 或打 `v*` tag 会自动产出三端构建物：

| 平台 | 产物 | 说明 |
|---|---|---|
| Android | `app-{arm64-v8a,armeabi-v7a,x86_64}-release.apk` | debug 签名，可直接装 |
| iOS | `Runner-unsigned.zip` | 需自行签名 |
| HarmonyOS | `entry-default-unsigned.hap` | 跑在自建 runner 上，见 CI 文档 |

详见 [docs/04-CI.md](docs/04-CI.md)。

## 文档

| 文档 | 内容 |
|---|---|
| [05-验收报告](docs/05-验收报告.md) | **逐条需求 → 证据**（截图/测试/CI），含未闭环项 |
| [00-技术选型方案](docs/00-技术选型方案.md) | 选型对比、架构、模块设计、里程碑、风险 |
| [01-需求与交互规格](docs/01-需求与交互规格.md) | 线框图、数据模型、API 契约 |
| [02-风险与验证清单](docs/02-风险与验证清单.md) | Spike 计划与实测结论 |
| [03-实施记录与踩坑](docs/03-实施记录与踩坑.md) | 版本兼容、SDK 检测、vendor 方案、渲染实测 |

## 重要约束

Flutter 3.44 把 Material/Cupertino 拆成了 `material_ui` / `cupertino_ui`，而鸿蒙 fork 只给
`TargetPlatform` 加了 `ohos`，这两个包里的穷尽 `switch` 会编译失败（**三端都会挂**）。

因此 `flutter_riverpod` 锁 **3.4.3**、`go_router` 锁 **17.5.0**。新增依赖前请先检查：

```bash
flutter pub deps | grep -E "material_ui|cupertino_ui"
```

## 测试

```bash
flutter test        # 46 个用例：树构建/性能、Device Flow 状态机、登录 UI、列表、浏览、渲染器、降级路径
```

## 界面

| 仓库列表 | 目录浏览 | 侧边栏 |
|---|---|---|
| ![repos](docs/screenshots/05-repo-list-real.png) | ![files](docs/screenshots/06-repo-files.png) | ![sidebar](docs/screenshots/07-sidebar.png) |

| 代码高亮 | Markdown | Mermaid 全屏 |
|---|---|---|
| ![code](docs/screenshots/08-code-java.png) | ![md](docs/screenshots/09-markdown.png) | ![mermaid](docs/screenshots/03-mermaid-fullscreen.png) |
