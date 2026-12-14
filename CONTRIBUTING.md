# 参与 QuotaRings 开发

先读 [README](README.md) 了解安装、配置和刷新行为。接入新服务请按[新增 AI 供应商指南](docs/adding-provider.md)完成采集、注册、展示和离线测试。涉及凭证泄露或越权访问时，请按[安全说明](SECURITY.md)私下报告。

## 本地开发

- 使用 macOS 14.0+、完整 Xcode、Swift 编译器和 macOS SDK。用 `xcode-select -p` 检查开发者目录，打开 `QuotaRings.xcodeproj`，主方案为 `QuotaRings`。
- 离线测试、演示预览和无签名构建不需要个人证书、真实账号或 API 密钥。验证桌面小组件与 App Group 联动时，需要按 [README 的签名步骤](README.md#安装与签名)安装。
- `Sources/QuotaRings` 是后台宿主，`Sources/Shared` 存放快照模型和数据源目录，`Sources/QuotaRingsWidget` 是扩展。取数与凭证处理放在宿主，扩展从共享快照读取展示数据。

## 代码与测试

保持实现扁平直白，沿用周围 Swift 代码的命名和缩进。一次改动解决一个问题，避免夹带重构或 Xcode 自动生成的个人设置。

未配置的来源可以隐藏。已配置但请求失败时不要静默吞错，区分网络、状态码和响应结构错误。日志只保留必要的诊断上下文，避免打印凭证、请求头和原始响应。数值要验证有限性，注意区分零值和缺失值。

修复问题时用可复现的离线用例覆盖原有失败条件。注入模拟 HTTP、命令输出或临时凭证路径，禁止读取开发者真实账号。不要放宽断言来消除失败。涉及令牌写回的改动需要验证关闭刷新时不会写盘。

## 提交 PR 前的检查

从仓库根目录用 Bash 运行以下各组检查，全部通过后再提 PR。完整检查以 [GitHub Actions 工作流](.github/workflows/ci.yml) 为准。

### 脚本和工程文件

```bash
(
  set -e
  for script in install.sh sign.sh autostart.sh Tools/render-preview.sh Tests/run.sh; do
    bash -n "$script"
  done
  plutil -lint Config/*.plist Config/*.entitlements QuotaRings.xcodeproj/project.pbxproj
)
```

### 全部数据源的离线测试

```bash
./Tests/run.sh
```

确认主测试套件和随后独立运行的登录 Shell 用例均成功。新增数据源后检查 `Tests/run.sh` 的编译列表、工厂分支和小组件组合测试是否覆盖新来源。

### Debug 和 Release 无签名构建

以下命令使用与 CI 相同的虚构 App Group，构建宿主和内嵌扩展。两个配置都应成功且无编译警告。CI 还核对两个包的 App Group、版本、宿主分类和图标资源。

```bash
(
  set -euo pipefail
  mkdir -p build
  for mode in Debug Release; do
    log="build/$mode.log"
    xcodebuild -project QuotaRings.xcodeproj -scheme QuotaRings \
      -configuration "$mode" -destination 'generic/platform=macOS' \
      -derivedDataPath build/ci QUOTA_RINGS_APP_GROUP=TESTTEAM12.quotarings.shared \
      CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
      CODE_SIGN_IDENTITY="" CODE_SIGN_ENTITLEMENTS="" build 2>&1 | tee "$log"
    if grep -E '(^|[[:space:]])(warning|error):' "$log"; then
      exit 1
    fi
  done
)
```

### 预览与隐私检查

用虚构数据渲染三种尺寸，检查列顺序、文字截断和颜色。以下命令还会检查 PNG 格式，并按 CI 的规则扫描源码和配置，匹配时只列出文件名。

```bash
(
  set -euo pipefail
  ./Tools/render-preview.sh "" ./build/ci-preview
  for size in small medium large; do
    image="build/ci-preview/preview-widget-$size.png"
    test -s "$image"
    file -b "$image" | grep -q '^PNG image data'
  done
  pattern='[A-Za-z0-9]{10}\.quotarings\.shared|/Users/|\.claude/settings\.json|ANTHROPIC_AUTH_TOKEN'
  if LC_ALL=C grep -rIlE "$pattern" Sources Config Tests Tools *.sh QuotaRings.xcodeproj/project.pbxproj; then
    exit 1
  else
    test "$?" -eq 1
  fi
  git diff --check
  git diff --cached --check
  git status --short
)
```

再人工复核待提交的差异、新文件和图片。模式扫描无法识别所有敏感内容。不要提交个人 Team ID、用户名、绝对主目录路径、密钥、签名材料、登录文件、真实快照或个人额度截图。公开预览只使用脚本内的虚构数据。

## PR 说明

说明用户能观察到的变化、复现步骤、实际执行的检查及结果。区分离线测试、无签名构建和已签名应用的桌面实测，注明未验证范围。若改变配置、接口依赖或凭证读写范围，同步更新 [README](README.md) 和 [SECURITY.md](SECURITY.md)。
