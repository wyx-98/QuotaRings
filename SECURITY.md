# 安全与凭证处理

[返回 README](README.md) · [本地配置](README.md#本地配置) · [贡献指南](CONTRIBUTING.md)

## 私下报告安全漏洞

请勿在公开 Issue、PR、讨论或截图中粘贴 `auth.json`、`DEEPSEEK_API_KEY` 的值、配置文件、授权头、完整日志、`--dump` 输出或真实个人快照。

1. 如果仓库的 Security 页面提供 **Report a vulnerability**，请通过该入口私下报告。
2. 若没有该入口，请使用维护者在仓库或个人资料中公布的私密联系方式。找不到私密渠道时，可以在公开 Issue 中仅请求安全联络方式，等获得私密渠道后再提供细节。
3. 私下报告请附受影响的版本或提交、macOS 版本、涉及的数据源、触发条件、预期与实际行为及影响。使用虚构数据提供最小复现，移除个人路径、Team ID、账号标识和凭证。

若真实凭证已公开，请尽快在对应服务撤销或轮换密钥、使受影响的会话失效，并删除公开内容中的敏感信息。只需向维护者说明泄露类型和影响范围。

## 宿主读取哪些数据

后台宿主在当前用户权限下运行，未启用 App Sandbox。它只为启用的数据源创建采集器。默认启用全部来源，可在 `enabledProviders` 中只保留需要的键。小组件扩展启用了沙盒，从 App Group 读取展示快照，不负责登录或查询供应商接口。

| 来源 | 读取和使用 | QuotaRings 对原生凭证的写入 |
| --- | --- | --- |
| Mac | 通过 IOKit 读取内置电池状态，在本机计算电量 | 无 |
| Codex | 读取 `~/.codex/auth.json` 的 `tokens`，用访问令牌和可选账号 ID 查询 `chatgpt.com` | 查询返回 401 且允许刷新时，可向 `auth.openai.com` 换取令牌，更新原文件的令牌字段及 `last_refresh` |
| Gemini | 执行本机 `agy usage --json`，只提取 Gemini 的 5 小时和每周额度及重置时间 | 本程序不直接写 Gemini 凭证，`agy` 自行管理登录状态 |
| Grok | 读取 `~/.grok/auth.json`，仅选取与 `auth.x.ai` 匹配的记录，向 `cli-chat-proxy.grok.com` 查询计费周期 | 访问令牌缺失、过期或查询返回 401 且允许刷新时，可向 `auth.x.ai` 换取令牌，更新对应记录的 `key`、轮换令牌和有效期信息 |
| MCode | 先后检查 `~/.minimax/auth/prod/{cn,en}/mcode-public/auth.json` 的对应区域记录，使用其 `accessToken` 请求 `api.minimax.cn` 或 `api.minimaxi.com` | 无 |
| DeepSeek | 依次尝试进程的 `DEEPSEEK_API_KEY`、配置中的 `deepseekApiKey`、登录 Shell，向 `api.deepseek.com` 请求余额 | 无 |

宿主的 [HTTP 实现](Sources/QuotaRings/HTTP.swift) 使用临时会话，禁用自动设置 Cookie 和 URL 凭证存储，拒绝跟随重定向。不要把某个工具的凭证用于另一个工具。外部 CLI 的网络行为由该工具控制。

## 关闭令牌刷新与写回

在首次启动前，将以下内容保存到 `~/.config/quotarings/config.json`。如已有配置，只需合并这个字段。如果设置了 `QUOTA_RINGS_CONFIG`，请修改对应进程实际读取的文件。

```json
{
  "allowTokenRefresh": false
}
```

已启用登录自启时，在项目根目录重跑 `./autostart.sh`。手动运行时退出宿主并重新启动。配置缺失、不可读、JSON 格式或字段类型错误都会回退到默认配置，默认允许刷新。排查时可按 [README](README.md#系统设置) 查看配置错误日志。

- 关闭后，本程序仍可用现有令牌查询服务。令牌过期时需用对应客户端重新登录。正常运行仍会写入共享快照。
- 开启时，Codex 和 Grok 通过 `JSONFile.refresh` 使用同目录的 `.lock` 伴生锁，重新读取记录并核对令牌，只合并相关变更，以权限为 `0600` 的临时文件原子替换。外部 CLI 未必遵守该锁。
- `--dump` 强制关闭本次进程的刷新与写回，不写共享快照。`--write-snapshot` 遵守当前配置，可能刷新令牌并覆盖共享快照。两者都可能访问网络、执行 `agy` 或登录 Shell，均不会改变其他进程的设置。

## 本地文件与子进程

配置中的 `deepseekApiKey` 以明文保存，建议执行 `chmod 600 ~/.config/quotarings/config.json`。若使用自定义配置路径，请限制实际文件的权限。不要把密钥写进仓库、启动脚本示例或命令历史。

`agy` 和登录 Shell 启动时只继承最小必要的环境变量，允许的名称为 `PATH`、`HOME`、`USER`、`LOGNAME`、`SHELL`、`ZDOTDIR`、`LANG`、`LC_ALL`、`TMPDIR`。这些程序仍以当前用户权限执行，可读取自己的配置并产生副作用。请检查 `AGY_BIN`、`agyBinaryPath`、`PATH` 和 Shell 启动文件是否可信。

共享目录为 `~/Library/Group Containers/<TEAM_ID>.quotarings.shared`。宿主写入 `snapshot.json`，扩展在手动刷新时写入 `refresh-request.json`。快照包含展示项、排序和刷新状态，不包含登录令牌。余额、额度、重置时间和本机路径仍可能泄露个人信息。公开演示请使用 `./Tools/render-preview.sh "" ./build/demo` 生成的虚构数据图片。
