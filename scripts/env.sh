# GitHub Mobile - 开发环境变量（source 本文件）
# 用法： source scripts/env.sh

# ---- Flutter (CPF-Flutter 鸿蒙分支，锁 tag 3.44.9+ohos-1.0.0) ----
export FLUTTER_OHOS_HOME="$HOME/ENV/flutter-ohos"
export PATH="$FLUTTER_OHOS_HOME/bin:$PATH"

# ---- HarmonyOS / DevEco ----
# DEVECO_SDK_HOME 必须指向含 <version>/sdk-pkg.json 与 openharmony/hms 的 sdk 根目录
export PATH="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains:$PATH"   # hdc
export PATH="/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin:$PATH"
export PATH="/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:$PATH"
export PATH="/Applications/DevEco-Studio.app/Contents/tools/node/bin:$PATH"

# ---- 国内镜像（避免 npm/pub 拉取超时）----
export PUB_HOSTED_URL="https://pub.flutter-io.cn"
export FLUTTER_STORAGE_BASE_URL="https://storage.flutter-io.cn"
export FLUTTER_OHOS_STORAGE_BASE_URL="https://flutter-ohos.obs.cn-south-1.myhuaweicloud.com"
export FLUTTER_GIT_URL="https://gitcode.com/CPF-Flutter/flutter_flutter.git"

# ---- Android ----
export ANDROID_HOME="$HOME/ENV/AndroidSdk"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"

# ---- 关闭 Flutter 匿名统计 ----
export FLUTTER_SUPPRESS_ANALYTICS=true

# ---- HarmonyOS SDK 布局修正 ----
export DEVECO_SDK_HOME="/Applications/DevEco-Studio.app/Contents/sdk"

# ---- 规避 CPF-Flutter fork 的 sdkVersionMap 全局污染 ----
# OhosSdk.localOhosSdk() 与 HmosSdk.localHmosSdk() 共用同一个全局 sdkVersionMap，
# 若先命中 OpenHarmony SDK（例如 PATH 里的 hdc 来自 OpenHarmonySdk/26.0.0），
# 会把 apiVersion 20 写进 map，随后 HmosSdk 校验 DevEco 目录时去找 26 的同级 20 目录而失败，
# 表现为 "No Hmos SDK found" 但 flutter doctor 却显示正常。
unset HOS_SDK_HOME OHOS_HOME OHOS_SDK_HOME
# 从 PATH 中剔除 OpenHarmonySdk 的 toolchains，hdc 一律用 DevEco 自带的
export PATH="$(echo "$PATH" | tr ':' '\n' | grep -v "OpenHarmonySdk" | paste -sd ':' -)"
