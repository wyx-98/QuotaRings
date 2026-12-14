# QuotaRings · 额度圆环

QuotaRings 是 macOS 14.0+ 桌面小组件，用圆环显示 Mac 电量、Codex、Gemini、Grok、MCode 的剩余额度和 DeepSeek 的可用余额。当前提供源码自构建安装，需要完整 Xcode，以及钥匙串中带私钥和 Team ID 的有效 Apple 开发证书。

**首次启动前请了解以下边界。**

- 本项目与各 AI 供应商无官方隶属关系。DeepSeek 使用公开余额 API。Codex、Grok、MCode 依赖各自客户端使用的后端接口，Gemini 依赖本机 `agy` CLI 的输出结构。上游变更可能导致取数失效。
- 正常后台运行默认允许刷新 Codex 和 Grok 的令牌，并把轮换结果写回各自的原生凭证文件。若不希望写回，请在首次运行前按[本地配置](#本地配置)设置 `"allowTokenRefresh": false`。这仍允许网络请求和外部命令执行，详见[安全说明](SECURITY.md)。

[AI 一键部署](#ai-一键部署) · [安装与签名](#安装与签名) · [系统设置](#系统设置) · [故障排查](#故障排查) · [升级与卸载](#升级与卸载) · [新增供应商](docs/adding-provider.md)

## 预览

<p>
  <img src="preview-widget-large.png" width="344" alt="大号组件分两行显示六个数据源">
  <img src="preview-widget-medium.png" width="344" alt="中号组件显示六列额度和重置倒计时">
  <img src="preview-widget-small.png" width="164" alt="小号组件显示四列额度">
</p>

三张图均使用虚构数据。中号和大号可显示重置倒计时或错误说明。小号最多显示四列，实际可用列不超过四列时全部保留。超过四列时，默认优先选择 Codex、Gemini、Grok、MCode，再按默认顺序补齐。若 `displayOrder` 过滤后非空，小号直接选排序后的前四列。

非中性圆环剩余不足 25% 时变红。取数报错且没有可显示的数值或余额时，圆环中心显示琥珀色警告三角。剩余 0% 仍是有效数据。

## AI 一键部署

如果你本机正在使用 Claude Code、Codex、Antigravity 或 Cursor 等 AI 编程助手，直接复制下面这句话发给它即可自动完成环境体检、构建签名、安装与自启：

```text
请帮我把 https://github.com/wyx-98/QuotaRings 部署到我这台 Mac 上：先克隆仓库并完整阅读其中的 docs/ai-deploy.md，严格按里面的步骤、安全红线和验收标准执行 ./install.sh 完成构建签名、安装与自启；遇到需要我操作的步骤（例如安装 Xcode、生成开发证书或在桌面添加小组件）先停下来引导我完成后再继续。
```

更习惯在终端直接操作的用户，也可以克隆后运行一键脚本（AI 助手执行的详细规范见 [AI 一键部署手册](docs/ai-deploy.md)）：

```sh
git clone https://github.com/wyx-98/QuotaRings.git
cd QuotaRings
./install.sh
```

常用参数：`./install.sh --check`（仅体检不改动环境）、`./install.sh --read-only`（首次生成只读配置，关闭 Codex/Grok 令牌写回）、`./install.sh --no-autostart`（仅安装不注册自启）、`./install.sh --uninstall`（取消自启并打印卸载说明）。

## 平台与数据源

| 项目 | 支持情况 |
| --- | --- |
| 系统 | macOS 14.0 及以上，不支持 iOS、Windows 或 Linux |
| 硬件 | Apple Silicon 已实测，Intel Mac 暂未实测 |
| 构建 | 需要完整 Xcode，仅安装 Command Line Tools 无法编译 WidgetKit 扩展 |
| 本机安装 | 宿主与扩展使用同一签名团队的 App Group 共享数据 |

按需准备数据源，无需安装全部工具。只有 Gemini 通过供应商 CLI 取数。Codex、Grok 和 MCode 读取各自的本地登录文件后直接请求对应服务。缺少设备、程序或凭证时，相关列通常隐藏。已有文件但登录信息无效时也可能显示错误。

| 数据源与配置键 | 显示内容 | 先在这台 Mac 上准备 |
| --- | --- | --- |
| Mac `mac` | 电量、充电状态 | 通过 IOKit 读取内置电池，无需登录。没有内置电池时隐藏 |
| Codex `codex` | 主、次窗口，通常为 5 小时和每周，标签按返回时长调整 | 用 Codex 登录，读取 `~/.codex/auth.json` 中的 `tokens.access_token` |
| Gemini `gemini` | 5 小时、每周 | 安装并登录 Antigravity CLI，确认 `agy usage --json` 可以返回 Gemini 额度 |
| Grok `grok` | 当前计费周期的剩余额度 | 用 Grok 登录，读取 `~/.grok/auth.json` 中对应 `auth.x.ai` 的记录 |
| MCode `mcode` | 5 小时、每周，按可用窗口显示 | 用 MCode 登录，读取 `~/.minimax/auth/prod/{cn,en}/mcode-public/auth.json` 中对应区域的 `records`，先查 `cn`，再查 `en` |
| DeepSeek `deepseek` | 可用余额及币种 | 提供 DeepSeek 自己的 API 密钥，可通过进程环境、配置文件或登录 Shell 读取 |

### DeepSeek 密钥

先查进程环境变量 `DEEPSEEK_API_KEY`，再查配置文件的 `deepseekApiKey`，最后尝试登录 Shell。环境变量未设置、为空或只有空白时会继续回退。配置值也会去除首尾空白，空值继续回退。非空但无效的密钥不会自动改用下一来源。

登录自启的进程可能拿不到终端里临时导出的变量。选择登录 Shell 时，将下面的占位文字替换为自己的密钥，写入对应的本地启动文件，避免把真实密钥留在命令历史中。

| 后台进程的 `SHELL` | 启动文件和写法 | 程序如何读取 |
| --- | --- | --- |
| zsh 或未指定 | `~/.zshrc` 中写 `export DEEPSEEK_API_KEY='替换为自己的密钥'` | `/bin/zsh +m -lic`，交互式登录并关闭作业控制 |
| bash | `~/.bash_profile` 或 `~/.bashrc` 中写同样的 `export` 行 | `/bin/bash -lc`，登录后变量仍为空时尝试加载 `~/.bashrc` |
| fish | `~/.config/fish/config.fish` 中写 `set -gx DEEPSEEK_API_KEY '替换为自己的密钥'` | 用 `SHELL` 指定的 fish 执行 `-lc`，设置应在非交互登录时生效 |

bash 或 fish 未读到值且存在 `~/.zshrc` 时，程序还会尝试 zsh。每次 Shell 调用最多等待 5 秒，启动脚本不能依赖键盘输入。登录 Shell 的读取结果会在进程内缓存，包括空值。修改后请重启后台任务。

## 安装与签名

### 1. 获取源码并检查 Xcode

后续项目脚本均在仓库根目录执行。

```sh
git clone https://github.com/wyx-98/QuotaRings.git
cd QuotaRings
xcode-select -p
```

常规安装路径为 `/Applications/Xcode.app/Contents/Developer`。如果只看到 `/Library/Developer/CommandLineTools`，先安装并打开完整 Xcode，完成首次设置，在 Xcode → Settings → Locations 中选择对应的 Command Line Tools。`sign.sh` 默认使用上述 Xcode 路径，非标准安装可通过 `DEVELOPER_DIR` 指向实际的 `Contents/Developer`。

### 2. 准备签名身份

已有可用证书和私钥时可直接查询。否则打开 Xcode → Settings → Accounts，登录 Apple ID，选择开发团队，打开 Manage Certificates，点加号创建 Apple Development 证书。回到终端查看有效身份。

```sh
security find-identity -v -p codesigning
```

若没有有效身份，先在钥匙串中确认开发证书有效且有对应私钥。脚本默认从实际签名中读取 Team ID，生成 `<TEAM_ID>.quotarings.shared`，供宿主和扩展共用。

### 3. 构建并安装

`sign.sh` 会先清空项目的 `build/` 目录，请提前移出要保留的文件。脚本构建 Release，依次签名扩展和宿主并验证签名。若 `xcodebuild` 失败，脚本会打印完整构建日志。

```sh
./sign.sh
```

多个身份时可改用 `CODESIGN_IDENTITY='替换为上一步列出的40位SHA-1指纹' ./sign.sh`。看到“签名完成”后再安装。

```sh
ditto build/Build/Products/Release/QuotaRings.app /Applications/QuotaRings.app
```

## 本地配置

全部字段可选。默认读取 `~/.config/quotarings/config.json`。如需自定义配置，先运行 `mkdir -p ~/.config/quotarings`，再用纯文本编辑器创建 `config.json`。下面的示例启用全部来源、优先展示 DeepSeek，并关闭令牌写回。空的密钥字段允许继续从登录 Shell 读取。

```json
{
  "enabledProviders": ["mac", "codex", "gemini", "grok", "mcode", "deepseek"],
  "displayOrder": ["deepseek", "codex", "gemini", "grok"],
  "allowTokenRefresh": false,
  "refreshIntervalSeconds": 300,
  "agyBinaryPath": "~/.local/bin/agy",
  "deepseekApiKey": ""
}
```

| 字段 | 默认值 | 取值与行为 |
| --- | --- | --- |
| `enabledProviders` | 全部六个键 | 字符串数组。仅采集列出的来源，`[]` 禁用全部。键名区分大小写 |
| `displayOrder` | 未设置，按 `mac`、`codex`、`gemini`、`grok`、`mcode`、`deepseek` 排列 | 字符串数组。列出的来源优先，其余按默认顺序补齐。不会启用被禁用的来源 |
| `allowTokenRefresh` | `true` | 布尔值。`false` 禁止本程序刷新和写回 Codex、Grok 令牌 |
| `refreshIntervalSeconds` | `300` | 秒数，低于 30 按 30，高于 3600 按 3600 |
| `agyBinaryPath` | 未设置，自动查找 | 可执行文件路径，支持 `~`。先查进程的 `AGY_BIN`，再查此字段、`~/.local/bin/agy`、`/opt/homebrew/bin/agy`、`/usr/local/bin/agy` 和 `PATH`，取首个可执行文件 |
| `deepseekApiKey` | 未设置 | 明文字符串，优先级低于非空进程环境变量，高于登录 Shell |

两个数组都忽略未知键并去重，保留第一次出现的位置。进程环境变量 `QUOTA_RINGS_CONFIG` 可指定另一份配置文件路径，支持 `~`，空白值使用默认路径。`autostart.sh` 不会把当前终端的变量写进启动项。

若填写 `deepseekApiKey`，建议执行 `chmod 600 ~/.config/quotarings/config.json`。使用自定义路径时对实际文件设置权限。

**配置缺失、读取失败、JSON 格式或字段类型错误时会使用整套默认值，包括允许令牌刷新。** 关闭写回时请使用 JSON 布尔值 `false`，不要加引号。修改配置后重跑 `./autostart.sh` 使后台进程重新读取。

## 系统设置

1. 确认配置后运行 `./autostart.sh`。它会写入 `~/Library/LaunchAgents/local.quotarings.plist`，并启动由 launchd 保持运行的后台任务。无需自启时也可用 `open /Applications/QuotaRings.app` 手动启动。
2. 在“系统设置 → 通用 → 登录项与扩展”确认允许相应后台项目运行。在“系统设置 → 桌面与程序坞 → 小组件”开启在桌面显示小组件。不同 macOS 版本的选项名称可能略有不同。
3. 右键点桌面，选择“编辑小组件”，搜索“额度圆环”，添加需要的尺寸。

**应用没有主窗口。** 使用自启方式时，以下第一条命令应列出 `/Applications/QuotaRings.app/Contents/MacOS/QuotaRings` 宿主进程，第二条应显示 `state = running` 和对应的 `pid`。仅看到扩展进程不足以确认宿主已启动。小组件出现“更新于”和数据列时，说明已读到非空快照。

```sh
pgrep -fl QuotaRings
launchctl print "gui/$(id -u)/local.quotarings"
log show --last 15m --style compact --predicate 'subsystem == "local.quotarings.app"'
```

宿主在启动、定时和 Mac 唤醒后采集，也会响应小组件右下角的刷新请求。单个来源超过采集时限（默认 20 秒）时，有旧值就沿用该来源上次的有效数据。正常返回空列表会清除该来源的缓存。页脚时间对应整份快照，不能保证每一项都是新值。

快照生成超过 15 分钟后，页脚提示“数据较旧”。“已重置”表示已到上次记录的重置时间，实际剩余额度以重新采集为准。小组件显示更新由 macOS 调度。

## 故障排查

先用上面的命令检查宿主、启动项和日志。需要区分取数与快照写入问题时，先在终端运行一次自检。

```sh
APP=/Applications/QuotaRings.app/Contents/MacOS/QuotaRings
"$APP" --dump
```

`--dump` 输出一次采集的 JSON 数组，不使用旧快照兜底，不写共享快照，并强制关闭本次进程对 Codex、Grok 的令牌刷新与写回。它仍可能访问网络、调用 `agy` 和登录 Shell。外部子进程只继承最小必要的环境变量，仍会执行各自的程序或启动脚本。此选项不改变已运行的后台进程。

若接受按当前配置刷新令牌并覆盖共享快照，在同一终端运行 `"$APP" --write-snapshot`。它会正常采集，向 App Group 写入 `snapshot.json`，成功后通知小组件并请求重载时间线。输出包含 `snapshot ok=`、条目数和路径。`ok=true` 仅表示写入成功，还要检查 `items` 是否为零、各列是否报错。请勿公开原始输出。

| 现象 | 检查与处理 |
| --- | --- |
| 点开应用没有窗口 | 这是后台应用。用 `pgrep` 确认宿主进程，再从桌面添加小组件 |
| 小组件列表搜不到 | 确认系统版本、安装位置和桌面小组件开关，启动一次已签名的宿主，再打开“编辑小组件”搜索“额度圆环”。仍找不到时检查 `./sign.sh` 是否成功验证扩展与宿主 |
| 始终“暂无数据” | 检查后台项和 `launchctl` 状态。若 `--dump` 返回 `[]`，核对启用列表和登录状态。若有条目，再检查 `--write-snapshot` 的结果，写入失败时确认宿主与扩展使用同一 Team ID 和 App Group |
| 某一项显示“令牌过期” | 回到对应的 Codex、Grok 或 MCode 客户端重新登录，再点小组件刷新。关闭令牌刷新后需要由原客户端更新登录状态。MCode 始终由原客户端更新 |
| 终端正常，后台缺少 DeepSeek | 先排除小号选列限制。核对实际配置路径、文件权限和登录 Shell 启动文件，避免仅在当前终端导出变量。可改用 `deepseekApiKey`，然后重跑 `./autostart.sh` |
| 终端正常，后台缺少 Gemini | 用 `command -v agy` 查找可执行文件，确认 `agy usage --json` 可用。将可信的绝对路径填入 `agyBinaryPath` 并重启后台。检查日志中是否有命令超时，`agy` 调用限时 15 秒 |

## 升级与卸载

**升级**时在新版源码根目录重新构建，用同一团队签名，覆盖应用并重新加载后台任务。每一步成功后再继续。

```sh
./sign.sh
ditto build/Build/Products/Release/QuotaRings.app /Applications/QuotaRings.app
./autostart.sh
```

**彻底卸载**按以下顺序操作。

1. 从桌面移除小组件。在项目根目录执行 `./autostart.sh --remove`，停止并移除自启任务。若提示任务仍在运行，先排查该错误。手动启动的宿主可在“活动监视器”中退出。
2. 如需清理快照，删除应用前先运行 `plutil -extract QuotaRingsAppGroup raw /Applications/QuotaRings.app/Contents/Info.plist`，记下实际的组名。
3. 在访达中将 `/Applications/QuotaRings.app` 移到废纸篓。
4. 可选清理本地数据。在访达“前往文件夹”中定位 `~/Library/Group Containers/<TEAM_ID>.quotarings.shared`，用第 2 步得到的完整组名替换最后一段，确认后只删除该目录。按需删除 `~/.config/quotarings/config.json` 或自定义配置文件。

这些卸载操作不会触碰任何第三方 CLI 的登录凭证，也不会修改 Shell 启动文件。

## 离线预览与测试

预览和测试需要本机 Swift 编译工具及 macOS SDK，无需签名或登录。下列预览命令任选一条。

```sh
./Tools/render-preview.sh "" ./build/demo
./Tools/render-preview.sh
./Tools/render-preview.sh /path/to/snapshot.json
./Tools/render-preview.sh /path/to/snapshot.json ./build/private-preview
```

第一个参数为空时使用六个来源的虚构数据。无参数运行会覆盖仓库根目录的三张公开预览图。传入自定义快照但未指定第二个参数时，默认输出到 `build/preview/`，避免覆盖公开截图。输入应为 `--write-snapshot` 写出的快照文件，`--dump` 的数组格式不适用。

执行 `./Tests/run.sh` 运行覆盖全部六个数据源、配置、超时回退和小组件逻辑的离线单测。测试使用临时目录、模拟响应和虚构凭证，不验证真实服务的可用性。

## 参与项目

- [AI 一键部署手册](docs/ai-deploy.md)
- [新增 AI 供应商指南](docs/adding-provider.md)
- [贡献流程与本地检查](CONTRIBUTING.md)
- [凭证处理与安全漏洞报告](SECURITY.md)
- [MIT 许可证](LICENSE)
