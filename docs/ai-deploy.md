# AI 助手一键部署手册

[返回 README](../README.md) · [安全说明](../SECURITY.md) · [新增供应商](adding-provider.md)

本文档面向代表用户在 macOS 上部署 QuotaRings 的 AI 编码助手（如 Claude Code、Codex、Antigravity、Cursor 等）。请严格按以下顺序和安全红线执行，不要跳过前置检查，不要编造绕过手段。

## 安全红线（必须遵守）

1. **禁止泄露敏感信息**：不要读取、打印或复述用户的 `~/.codex/auth.json`、`~/.grok/auth.json`、`~/.minimax/...`、`~/.zshrc` 中的真实密钥、Token 或个人隐私路径。
2. **禁止污染仓库或系统配置**：不要将任何 API Key 写入仓库文件、`LaunchAgents` plist 或 Git 提交记录；不要修改、删除或覆盖用户任何第三方 CLI 的登录文件。
3. **禁止绕过签名与系统权限**：遇到缺少完整 Xcode、缺少 Apple 开发证书或 `/Applications` 权限不足时，必须停止并明确引导用户本人完成，不得伪造或禁用系统安全机制。

## 标准部署流程

### 第 1 步：获取源码并做只读环境体检

若尚未克隆仓库，先拉取到本地目录（默认可用 `~/QuotaRings` 或用户指定的目录）：

```sh
git clone https://github.com/wyx-98/QuotaRings.git
cd QuotaRings
./install.sh --check
```

根据 `--check` 输出判断：
- **系统非 macOS 14.0+**：直接告知用户本项目仅支持 macOS 14.0 及以上，停止部署。
- **缺少完整 Xcode**：停止部署，请用户安装并打开一次完整 Xcode 完成初始化后告知你继续（仅 Command Line Tools 无法编译 WidgetKit 扩展）。
- **缺少代码签名身份**：停止部署，向用户提供以下三步操作，完成后继续：
  1. 打开 Xcode → `Settings` → `Accounts`，登录 Apple ID；
  2. 选中对应开发团队，点击 `Manage Certificates`；
  3. 点击左下角 `+` 创建 `Apple Development` 证书。
- **钥匙串有多个签名身份**：先运行 `security find-identity -v -p codesigning` 列出身份摘要，如有多团队证书，请用户确认或指定 `CODESIGN_IDENTITY=<40位SHA-1指纹>`。

### 第 2 步：确认用户偏好（如用户已在首句明确，无需重复追问）

执行安装前，确认以下两项偏好（若用户直接要求默认一键部署，按默认值继续）：
- **令牌刷新策略**：默认允许后台刷新 Codex 与 Grok 轮换令牌；若用户希望完全只读（不回写外部 `auth.json`），安装时加 `--read-only`（仅在配置文件不存在时生成 `{"allowTokenRefresh": false}`）。
- **开机自启**：默认注册 `LaunchAgent` 保持后台运行；若用户不需要，安装时加 `--no-autostart`。

### 第 3 步：执行一键部署脚本

```sh
./install.sh
```

按用户偏好可组合参数：
- 只读安全模式：`./install.sh --read-only`
- 不注册开机自启：`./install.sh --no-autostart`
- 指定签名证书：`CODESIGN_IDENTITY="<40位SHA-1指纹>" ./install.sh`

脚本会自动完成：构建并签名 `QuotaRings.app` 与内嵌 `QuotaRingsWidget.appex`、安装到 `/Applications/QuotaRings.app`、注册并启动后台任务、执行一次 `--dump` 只读状态体检。

### 第 4 步：核对验收结果并引导收尾

确认脚本以退出码 `0` 结束，且满足以下三项：
1. `./sign.sh` 输出签名验证通过（`valid on disk`）。
2. 若启用了自启，`launchctl print "gui/$(id -u)/local.quotarings"` 或脚本输出确认后台任务已处于运行态。
3. `--dump` 摘要中列出了用户已登录的数据源。

向用户汇报简明结果，并提醒最后两项需要用户在图形界面完成的操作：
1. 如系统提示后台登录项，在「系统设置 → 通用 → 登录项与扩展」保持允许。
2. 在桌面右键 → 选择「编辑小组件」→ 搜索「额度圆环」并添加所需尺寸。

### 常见异常的收尾处理

- **某项显示“令牌过期”**：提示用户自行在终端重新登录对应原 CLI（例如 `codex`、`grok login`、`mcode`），然后点击小组件右下角刷新按钮。
- **DeepSeek 未出现**：提示用户在 `~/.zshrc`（或 `~/.bashrc`、`~/.config/fish/config.fish`）导出 `DEEPSEEK_API_KEY`，或写入权限 `600` 的 `~/.config/quotarings/config.json`，然后重跑 `./autostart.sh`。
- **Gemini 未出现**：确认本机已安装并登录 `agy` 且 `agy usage --json` 可返回数据；若安装在非常规路径，将可执行路径写入 `config.json` 的 `agyBinaryPath` 后重跑 `./autostart.sh`。
- **需要卸载**：运行 `./install.sh --uninstall` 并按 [README 的卸载章节](../README.md#升级与卸载) 删除 `/Applications/QuotaRings.app`。
