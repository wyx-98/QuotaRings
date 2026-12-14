#!/bin/bash
set -euo pipefail

if (( $# > 2 )); then
  echo "用法: ./Tools/render-preview.sh [snapshot.json] [输出目录]" >&2
  exit 2
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
snapshot="${1:-}"
output="${2:-}"
if [[ -z "$output" ]]; then
  if [[ -n "$snapshot" ]]; then
    output="$root/build/preview"
    echo "使用自定义快照，默认输出到 ${output}，避免覆盖公开截图。" >&2
  else
    output="$root"
  fi
fi
work="$(mktemp -d "$root/.widget-preview.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT
export TMPDIR="$work" MACOSX_DEPLOYMENT_TARGET=14.0

swiftc -module-cache-path "$work/modules" \
  "$root/Sources/Shared/QuotaShared.swift" \
  "$root/Sources/QuotaRingsWidget/SnapshotStore.swift" \
  "$root/Sources/QuotaRingsWidget/WidgetViews.swift" \
  "$root/Tools/widget-preview/main.swift" \
  -o "$work/widget-preview"

if [[ -z "$snapshot" ]]; then
  snapshot="$work/snapshot.json"
  # 用 macOS 的 date 生成相对于渲染时间的示例窗口，不访问本机凭证或应用容器。
  timestamp() { date -u -v"+${1}M" '+%Y-%m-%dT%H:%M:%SZ'; }
  cat > "$snapshot" <<JSON
{
  "generatedAt": "$(timestamp 0)",
  "items": [
    {"id":"mac.battery", "title":"Mac", "symbol":"laptopcomputer", "remaining":84, "note":"充电中", "neutral":false},
    {"id":"codex.5h", "title":"Codex 5h", "symbol":"chevron.left.forwardslash.chevron.right", "remaining":72, "resetsAt":"$(timestamp 138)", "neutral":false},
    {"id":"codex.week", "title":"Codex 周", "symbol":"chevron.left.forwardslash.chevron.right", "remaining":46, "resetsAt":"$(timestamp 4620)", "neutral":false},
    {"id":"gemini.5h", "title":"Gemini 5h", "symbol":"sparkle", "remaining":91, "resetsAt":"$(timestamp 259)", "neutral":false},
    {"id":"gemini.week", "title":"Gemini 周", "symbol":"sparkle", "remaining":63, "resetsAt":"$(timestamp 7620)", "neutral":false},
    {"id":"grok.week", "title":"Grok 周", "symbol":"bolt", "remaining":57, "resetsAt":"$(timestamp 3570)", "neutral":false},
    {"id":"mcode.5h", "title":"MCode 5h", "symbol":"waveform", "remaining":18, "resetsAt":"$(timestamp 43)", "neutral":false},
    {"id":"mcode.week", "title":"MCode 周", "symbol":"waveform", "remaining":76, "resetsAt":"$(timestamp 6180)", "neutral":false},
    {"id":"deepseek.balance", "title":"DeepSeek", "symbol":"creditcard", "valueText":"¥128", "note":"可用余额", "neutral":true}
  ]
}
JSON
fi

"$work/widget-preview" "$snapshot" "$output"
