#!/bin/bash
# 一键检查环境、构建签名、安装到 /Applications、配置登录自启并执行只读状态体检。
# 用法：./install.sh [--check] [--read-only] [--no-autostart] [--uninstall]
set -euo pipefail

cd "$(dirname "$0")"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
APP_DEST="/Applications/QuotaRings.app"
APP_BIN="$APP_DEST/Contents/MacOS/QuotaRings"
LABEL="local.quotarings"

CHECK_ONLY=0
READ_ONLY=0
NO_AUTOSTART=0
UNINSTALL=0

usage() {
  cat <<'USAGE'
用法: ./install.sh [选项]

选项:
  --check         仅检查系统环境、签名证书和当前安装状态，不做任何修改
  --read-only     在配置文件不存在时写入 allowTokenRefresh=false（已有配置不覆盖）
  --no-autostart  仅构建签名并安装到 /Applications，不注册登录自启
  --uninstall     卸载开机自启并打印彻底清理说明（不删除任何第三方 CLI 凭证）
  -h, --help      显示此帮助
USAGE
}

fail() {
  echo "错误: $1" >&2
  exit 1
}

while (( $# > 0 )); do
  case "$1" in
    --check) CHECK_ONLY=1 ;;
    --read-only) READ_ONLY=1 ;;
    --no-autostart) NO_AUTOSTART=1 ;;
    --uninstall) UNINSTALL=1 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "未知参数: ${1}（运行 ./install.sh --help 查看用法）" ;;
  esac
  shift
done

if (( UNINSTALL )); then
  exec ./autostart.sh --remove
fi

find_identity() {
  if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
    echo "$CODESIGN_IDENTITY"
    return 0
  fi
  local identities pattern line hash name fallback=""
  identities="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  pattern='^[[:space:]]*[0-9]+\)[[:space:]]+([0-9A-F]{40})[[:space:]]+"([^"]+)"'
  while IFS= read -r line; do
    [[ "$line" =~ $pattern ]] || continue
    hash="${BASH_REMATCH[1]}"
    name="${BASH_REMATCH[2]}"
    case "$name" in
      *Installer*) continue ;;
      *"Apple Development"*|*"Mac Developer"*|*"Developer ID Application"*)
        echo "$hash"
        return 0 ;;
      *) fallback="${fallback:-$hash}" ;;
    esac
  done <<< "$identities"
  [[ -n "$fallback" ]] && echo "$fallback"
}

check_macos() {
  [[ "$(uname -s)" == "Darwin" ]] || fail "仅支持 macOS 14.0 及以上系统"
  local ver major
  ver="$(sw_vers -productVersion)"
  major="${ver%%.*}"
  (( major >= 14 )) || fail "需要 macOS 14.0 及以上，当前版本为 $ver"
  echo "[OK] macOS 版本: $ver ($(uname -m))"
}

check_xcode() {
  if [[ ! -d "$DEVELOPER_DIR" ]] || ! xcodebuild -version >/dev/null 2>&1; then
    echo "[缺少] 未找到可用的完整 Xcode（当前 DEVELOPER_DIR=${DEVELOPER_DIR}）" >&2
    echo "请先安装并打开完整 Xcode 完成首次初始化，或通过 DEVELOPER_DIR 指定路径。" >&2
    return 1
  fi
  local xver
  xver="$(xcodebuild -version | tr '\n' ' ' | sed 's/[[:space:]]*$//')"
  echo "[OK] Xcode: $xver"
}

check_identity() {
  local id
  id="$(find_identity || true)"
  if [[ -z "$id" ]]; then
    echo "[缺少] 钥匙串中没有可用的代码签名身份" >&2
    echo "请打开 Xcode -> Settings -> Accounts 登录 Apple ID，在 Manage Certificates 中创建 Apple Development 证书，或指定 CODESIGN_IDENTITY。" >&2
    return 1
  fi
  echo "[OK] 代码签名身份已就绪（可通过 security find-identity -v -p codesigning 查看）"
}

summarize_dump() {
  local bin="$1"
  [[ -x "$bin" ]] || return 0
  echo "正在执行只读自检（--dump，不刷新令牌、不写共享快照）..."
  local json
  if ! json="$("$bin" --dump 2>&1)"; then
    echo "[警告] --dump 执行失败：$json" >&2
    return 0
  fi
  python3 - "$json" <<'PY'
import json, sys
try:
    items = json.loads(sys.argv[1])
except Exception:
    print("[警告] --dump 输出不是有效 JSON")
    sys.exit(0)
if not items:
    print("当前未检测到已登录或已配置的数据源（未配置的来源会自动隐藏）。")
    sys.exit(0)
print(f"已识别 {len(items)} 项额度条目：")
for item in items:
    title = item.get("title") or item.get("id")
    if "error" in item:
        print(f"  - {title}: 错误（{item['error']}）")
    elif "valueText" in item:
        print(f"  - {title}: {item['valueText']}")
    elif "remainingPercent" in item:
        print(f"  - {title}: {round(item['remainingPercent'])}%")
    else:
        print(f"  - {title}: 已加载")
PY
}

prepare_read_only_config() {
  local cfg_path="${QUOTA_RINGS_CONFIG:-$HOME/.config/quotarings/config.json}"
  cfg_path="${cfg_path/#\~/$HOME}"
  if [[ -e "$cfg_path" ]]; then
    echo "[提示] 配置文件已存在：${cfg_path}（未覆盖，请自行确认其中 allowTokenRefresh 设置）"
    return 0
  fi
  mkdir -p "$(dirname "$cfg_path")"
  (
    umask 077
    cat > "$cfg_path" <<'JSON'
{
  "allowTokenRefresh": false
}
JSON
  )
  chmod 600 "$cfg_path"
  echo "[OK] 已创建只读模式配置（权限 600）：${cfg_path}"
}

echo "=== QuotaRings 环境检查 ==="
ok=0
check_macos || ok=1
check_xcode || ok=1
check_identity || ok=1

if (( CHECK_ONLY )); then
  if [[ -x "$APP_BIN" ]]; then
    echo "[OK] 已安装应用: $APP_DEST"
  else
    echo "[信息] 尚未安装应用: $APP_DEST"
  fi
  if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
    echo "[OK] 后台自启任务已注册: gui/$(id -u)/$LABEL"
  else
    echo "[信息] 后台自启任务未注册"
  fi
  if [[ -x "$APP_BIN" ]]; then
    summarize_dump "$APP_BIN"
  fi
  exit "$ok"
fi

(( ok == 0 )) || fail "前置环境未满足，请按上方提示补齐后重试"

if (( READ_ONLY )); then
  prepare_read_only_config
fi

echo "=== 1/3 构建与签名 ==="
./sign.sh

echo "=== 2/3 安装到 /Applications ==="
if [[ ! -w "/Applications" ]] || ([[ -e "$APP_DEST" ]] && [[ ! -w "$APP_DEST" ]]); then
  fail "没有写入 $APP_DEST 的权限，请手动执行: sudo ditto build/Build/Products/Release/QuotaRings.app $APP_DEST"
fi
ditto build/Build/Products/Release/QuotaRings.app "$APP_DEST"
echo "[OK] 已安装: $APP_DEST"

echo "=== 3/3 启动与体检 ==="
if (( NO_AUTOSTART )); then
  echo "[提示] 已跳过开机自启注册。如需手动启动请运行: open $APP_DEST"
else
  ./autostart.sh
  if launchctl print "gui/$(id -u)/$LABEL" 2>/dev/null | grep -q "state = running"; then
    echo "[OK] 后台进程运行中: gui/$(id -u)/$LABEL"
  else
    echo "[提示] 自启任务已加载，可用 launchctl print gui/$(id -u)/$LABEL 查看运行状态"
  fi
fi

summarize_dump "$APP_BIN"

cat <<'NEXT'

=== 下一步（桌面添加小组件） ===
1. 如系统弹出后台项通知，请在「系统设置 -> 通用 -> 登录项与扩展」保持允许。
2. 在桌面空白处右键 -> 选择「编辑小组件」-> 搜索「额度圆环」并添加所需尺寸。
NEXT
