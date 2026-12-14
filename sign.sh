#!/bin/bash
# 免账号构建 + 用钥匙串里的开发证书手工签名。
# App Group 用团队 ID 前缀形式，不需要描述文件，所以不需要在 Xcode 里登录账号。
set -euo pipefail

cd "$(dirname "$0")"

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

fail() {
  echo "$1" >&2
  exit 1
}

IDENTITY_HASH="${CODESIGN_IDENTITY:-}"
if [[ -z "$IDENTITY_HASH" ]]; then
  identities="$(security find-identity -v -p codesigning)" || fail "无法查询钥匙串中的代码签名身份"
  # 只接受带编号、完整 SHA-1 和引号名称的记录，跳过统计行。
  pattern='^[[:space:]]*[0-9]+\)[[:space:]]+([0-9A-F]{40})[[:space:]]+"([^"]+)"'
  while IFS= read -r line; do
    [[ "$line" =~ $pattern ]] || continue
    hash="${BASH_REMATCH[1]}"
    name="${BASH_REMATCH[2]}"
    case "$name" in
      *Installer*) continue ;;
      *"Apple Development"*|*"Mac Developer"*|*"Developer ID Application"*)
        IDENTITY_HASH="$hash"
        break ;;
      *) IDENTITY_HASH="${IDENTITY_HASH:-$hash}" ;;
    esac
  done <<< "$identities"
  [[ -n "$IDENTITY_HASH" ]] || fail "钥匙串里没有可用的代码签名身份，请安装 Apple 开发证书或指定 CODESIGN_IDENTITY"
fi

work_dir="$(mktemp -d)"
trap 'rm -rf -- "$work_dir"' EXIT

if [[ -z "${TEAM_ID:-}" ]]; then
  # 证书显示名称中的括号不一定是团队 ID，以实际签名为准。
  cp /usr/bin/true "$work_dir/probe"
  chmod u+w "$work_dir/probe"
  codesign --force --sign "$IDENTITY_HASH" "$work_dir/probe"
  TEAM_ID="$(codesign -dv "$work_dir/probe" 2>&1 | sed -n 's/^TeamIdentifier=//p')" \
    || fail "无法读取签名信息，请检查所选的 Apple 开发证书"
fi
if [[ -z "$TEAM_ID" || "$TEAM_ID" == "not set" ]]; then
  fail "免描述文件的 App Group 需要带团队 ID 的 Apple 开发证书，请检查签名身份"
fi
[[ "$TEAM_ID" =~ ^[A-Za-z0-9]+$ ]] || fail "TEAM_ID 只能包含英文字母和数字"
APP_GROUP="${TEAM_ID}.quotarings.shared"

# 手工 codesign 不会展开 Xcode 构建变量。
for target in Widget App; do
  sed "s/[$](QUOTA_RINGS_APP_GROUP)/$APP_GROUP/g" \
    "Config/$target.entitlements" > "$work_dir/$target.entitlements"
done

rm -rf build
xcodebuild -project QuotaRings.xcodeproj -scheme QuotaRings -configuration Release \
  -derivedDataPath build \
  QUOTA_RINGS_APP_GROUP="$APP_GROUP" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" CODE_SIGN_ENTITLEMENTS="" \
  build >"$work_dir/xcodebuild.log" 2>&1 || {
    status=$?
    cat "$work_dir/xcodebuild.log" >&2
    exit "$status"
  }

APP="build/Build/Products/Release/QuotaRings.app"
APPEX="$APP/Contents/PlugIns/QuotaRingsWidget.appex"

codesign --force --sign "$IDENTITY_HASH" --entitlements "$work_dir/Widget.entitlements" "$APPEX"
codesign --force --sign "$IDENTITY_HASH" --entitlements "$work_dir/App.entitlements" "$APP"

codesign --verify --deep --strict --verbose=2 "$APP"
echo "签名完成: $APP"
