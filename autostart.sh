#!/bin/bash
# 登录时自动在后台启动取数进程（桌面小组件靠它供数）。撤销：./autostart.sh --remove
set -euo pipefail

PLIST="$HOME/Library/LaunchAgents/local.quotarings.plist"
APP_BIN="/Applications/QuotaRings.app/Contents/MacOS/QuotaRings"
LABEL="local.quotarings"

if [ "${1:-}" = "--remove" ]; then
  service="gui/$(id -u)/$LABEL"
  status=0
  if launchctl bootout "$service" 2>/dev/null; then
    rm -f "$PLIST"
    echo "已取消开机自启"
  elif launchctl print "$service" >/dev/null 2>&1; then
    echo "自启任务仍在运行，未能卸载 $service" >&2
    status=1
  elif [[ -e "$PLIST" ]]; then
    rm -f "$PLIST"
    echo "已取消开机自启（已移除未加载的配置）"
  else
    echo "未检测到已注册的自启任务"
  fi
  echo "如需彻底卸载，可删除 /Applications/QuotaRings.app。卸载不会删除任何第三方 CLI 的登录凭证。"
  exit "$status"
fi

if [ ! -x "$APP_BIN" ]; then
  echo "没找到 ${APP_BIN}，请先运行 ./sign.sh 并把应用装到 /Applications" >&2
  exit 1
fi

mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$APP_BIN</string></array>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Standard</string>
</dict>
</plist>
PLIST

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "已设置开机自启：$PLIST"
