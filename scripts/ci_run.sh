#!/usr/bin/env bash
# CI 里的命令包装器：把步骤输出落到日志，失败时生成可读的注解与 job summary。
# 起因：私有/受限令牌读不到 Actions 日志时，注解和 summary 是唯一可观测通道。
#
# 用法： bash scripts/ci_run.sh "依赖安装" flutter pub get
set -uo pipefail
name="${1:-step}"; shift
[ "$#" -gt 0 ] || { echo "usage: ci_run.sh <name> <command...>"; exit 2; }

safe="${name// /_}"
log="/tmp/ci-${safe}.log"
: > "$log"

set -o pipefail
"$@" 2>&1 | tee "$log"
code=$?

if [ "$code" -ne 0 ]; then
  tail_txt="$(tail -6 "$log" | tr '\n' ' ' | cut -c1-800)"
  echo "::error title=${name} 失败::exit ${code}；末尾输出：${tail_txt}"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    {
      echo "### ${name} 失败（exit ${code}）"
      echo ""
      echo '```'
      tail -80 "$log"
      echo '```'
    } >> "$GITHUB_STEP_SUMMARY"
  fi
fi
exit "$code"
