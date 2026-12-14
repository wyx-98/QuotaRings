# 新增 AI 供应商

[返回 README](../README.md) · [贡献检查](../CONTRIBUTING.md) · [安全边界](../SECURITY.md)

本文以虚构的 ExampleAI 为例，在现有六个数据源之后追加一列，显示 5 小时剩余额度。宿主负责采集，`QuotaStore` 汇总并排序，`SnapshotWriter` 写入共享快照。小组件扩展只需认识展示用的键、标签和配色。

**严禁跨工具借用其他 CLI 的凭证。** 先确认供应商提供了可用的查询方式，明确凭证归属、请求目标、时间单位，以及接口返回的是已用量还是剩余量。只向对应服务发送它自己的凭证。不要将令牌、原始响应或账号信息放入日志、快照、测试或截图。

## 1. 实现采集器

在 `Sources/QuotaRings/<Name>Provider.swift` 实现 [QuotaProvider](../Sources/QuotaRings/QuotaModels.swift)。它遵循 `Sendable`，入口为 `func fetch() async -> [QuotaItem]`。`QuotaItem` 是共享模型 `SnapshotItem` 的别名。

下面是完整的 `Sources/QuotaRings/ExampleAIProvider.swift`。示例约定从当前进程读取专属变量 `EXAMPLEAI_API_KEY`，成功响应形如 `{"remaining_percent":72,"reset_at":"2030-01-01T12:00:00Z"}`。`reset_at` 可省略。域名使用不可用的示例地址，离线测试通过注入 `HTTP` 返回数据。实际接入前需替换地址并核实字段，不要为示例配置真实密钥。

```swift
import Foundation

struct ExampleAIProvider: QuotaProvider {
    var http: HTTP = .live
    var apiKey: @Sendable () -> String = {
        ProcessInfo.processInfo.environment["EXAMPLEAI_API_KEY"] ?? ""
    }

    func fetch() async -> [QuotaItem] {
        let key = apiKey().trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.isEmpty == false else { return [] }
        guard key.contains(where: \.isWhitespace) == false else {
            return failure("密钥格式错误")
        }
        guard let url = URL(string: "https://api.example.invalid/v1/quota") else {
            return failure("地址错误")
        }

        let data: Data
        let status: Int
        do {
            (data, status) = try await http.request(url, headers: [
                "Authorization": "Bearer \(key)",
                "Accept": "application/json"
            ])
        } catch {
            return failure("网络错误")
        }

        if status == 401 { return failure("密钥无效") }
        guard status == 200 else { return failure("HTTP \(status)") }
        guard let json = HTTP.json(data),
              let remaining = Double.finiteNumber(json["remaining_percent"]),
              remaining.isFinite else { return failure("响应异常") }

        var reset: Date?
        if let raw = json["reset_at"] {
            guard let date = DateParse.iso(raw) else { return failure("响应异常") }
            reset = date
        }
        return [QuotaItem(id: "exampleai.5h", title: "ExampleAI 5h",
                          symbolName: "sparkles",
                          remainingPercent: min(100, max(0, remaining)),
                          resetDate: reset)]
    }

    private func failure(_ message: String) -> [QuotaItem] {
        [QuotaItem(id: "exampleai.5h", title: "ExampleAI 5h",
                   symbolName: "sparkles", error: message)]
    }
}
```

- 缺少程序或未配置时返回 `[]`，让整列隐藏。[QuotaStore](../Sources/QuotaRings/QuotaStore.swift) 会清除该来源的旧值。只有触发采集超时（默认 20 秒）才回退到该来源上次有效数据。已配置但请求失败时应返回带 `error` 的条目，保留可诊断的状态。
- 使用 [HTTP.swift](../Sources/QuotaRings/HTTP.swift) 的 `http: HTTP = .live`，区分传输失败、HTTP 错误和成功状态下的格式异常。`Double.finiteNumber` 已排除布尔值和非有限数。自行转换字符串或计算百分比时也要检查 `.isFinite`，再限制在 0 到 100。若返回已用百分比，先用 100 减去已用值。时间戳以秒传给 `DateParse.timestamp`，毫秒值需先除以 1000。
- 只在确需轮换令牌时添加 `allowTokenRefresh`，由第 3 步的工厂传入。为 `false` 时禁止发起刷新、加锁或写回。允许时参考 [CodexProvider](../Sources/QuotaRings/CodexProvider.swift) 和 [GrokProvider](../Sources/QuotaRings/GrokProvider.swift)，通过 `JSONFile.refresh` 指定凭证路径、记录键、令牌键和旧值，在 `rotate` 里只返回变更字段。必要时用 `isValid` 复核记录归属。让公共逻辑负责加锁、重读、合并和原子替换。写回失败要明确报告，避免无限重试。
- 如需调用本机命令，参考 [AntigravityProvider](../Sources/QuotaRings/AntigravityProvider.swift)，注入定位与执行函数，用 `Shell.runAsync` 限时执行并保留最小环境。不要转发整个进程环境。

## 2. 注册元数据和窗口

在 [Sources/Shared/QuotaShared.swift](../Sources/Shared/QuotaShared.swift) 的 `QuotaCatalog.descriptors` 末尾追加一条 `QuotaSoftwareDescriptor`。先给原末项补上逗号。

```swift
.init(key: "exampleai", name: "ExampleAI", symbol: "sparkles",
      defaultItemIDs: ["exampleai.5h"])
```

`key` 用稳定、唯一、不含点的小写短名。`softwareKey(for:)` 用第一个点之前的部分分组。`name` 和 `symbol` 用于列头，`defaultItemIDs` 决定默认条目顺序和占位数据。`softwareKeys`、默认启用列表及配置键过滤都由目录派生。注册后，未显式限制 `enabledProviders` 的用户默认会启用该来源。

| ID 约定 | 展示规则 |
| --- | --- |
| `<key>.5h` | 默认标签 `5h`，列内优先，单独出现时靠上 |
| `<key>.week` | 默认标签“周”，单独出现时靠下 |
| `<key>.balance` | 余额用 `valueText` 和 `isNeutral: true`，无窗口标签时显示图标，单独出现时居中 |

实际窗口不同可传 `windowLabel: "月"` 等短标签，非空标签覆盖默认文字，不会改变按 ID 排序的规则。动态周期可参考 `grok.period`。若引入动态 ID，检查占位、排序和错误态是否仍归入同一列。

## 3. 注册宿主工厂

在 [Sources/QuotaRings/ProviderFactory.swift](../Sources/QuotaRings/ProviderFactory.swift) 的 `makeProviders(config:)` 中，把分支放在 `default` 前面。

```swift
case "exampleai": providers[key] = ExampleAIProvider()
```

工厂只遍历 `config.enabledProviders`。示例只读专属环境变量，无需增加配置字段。若供应商支持刷新，构造时显式传入 `allowTokenRefresh: config.allowTokenRefresh`，这样 `--dump` 的强制只读设置也会生效。

## 4. 设置配色并核对布局

在 [Sources/QuotaRingsWidget/SnapshotStore.swift](../Sources/QuotaRingsWidget/SnapshotStore.swift) 的 `WidgetTint.forID` 中，在 `default` 前按软件键增加渐变色。

```swift
case "exampleai":
    return WidgetTint(start: Color(red: 0.35, green: 0.95, blue: 0.92),
                      end: Color(red: 0.16, green: 0.67, blue: 0.74))
```

[WidgetViews.swift](../Sources/QuotaRingsWidget/WidgetViews.swift) 中的 `SoftwareColumn` 只渲染 `items.prefix(2)`。若上游返回多个模型或窗口，先确定最有用的两个。错误项不要填虚假的 0%，否则会按有效数值显示，失去琥珀色警告标识。

小号最多 4 列，默认优先顺序由 `QuotaCatalog.smallSoftware` 决定。注册新来源不会自动改变优先级。有非空自定义顺序时，小号取排序后的前 4 列。大号每行 4 列。中号所有列排在一行，超过约 6 至 7 家时画布会偏拥挤，这是排版限制，没有硬性截断。逐个检查列名、数值和倒计时。

## 5. 加入 Xcode 宿主目标

打开 `QuotaRings.xcodeproj`，将文件添加到 `Sources/QuotaRings` 组，Target Membership 只勾选 `QuotaRings`。在宿主 Build Phases → Compile Sources 中确认文件出现一次。扩展 `QuotaRingsWidget` 不编译凭证处理代码。

手工编辑 [QuotaRings.xcodeproj/project.pbxproj](../QuotaRings.xcodeproj/project.pbxproj) 时，可对照 `DeepSeekProvider.swift` 的四处引用，给文件引用和构建记录各分配一个不同且未使用的 24 位十六进制 ID。

1. `PBXFileReference` 新增文件引用，类型 `sourcecode.swift`，路径 `ExampleAIProvider.swift`，`sourceTree` 为 `"<group>"`。
2. `PBXBuildFile` 新增构建记录，`fileRef` 指向上一步的文件引用 ID。
3. `PBXGroup` 中将文件引用 ID 加入 `Sources/QuotaRings` 的 `children`。
4. `PBXSourcesBuildPhase` 中将构建记录 ID 加入宿主的 `files`。用已有的 `DeepSeekProvider.swift in Sources` 识别宿主编译阶段。

## 6. 补齐离线测试

1. [Tests/run.sh](../Tests/run.sh) 的 `swiftc` 使用显式文件列表。在 `DeepSeekProvider` 旁加入 `ExampleAIProvider`，或单独添加 `Sources/QuotaRings/ExampleAIProvider.swift`。只改 Xcode 工程无法让该脚本编译新文件。
2. 在 [Tests/ProviderTests.swift](../Tests/ProviderTests.swift) 的 `extension WidgetTests` 中添加下面的函数，并在 `providerTests()` 里调用 `await exampleAI()`。同文件的 `HTTP.reply` 会检查授权头。测试一律注入虚构密钥和模拟传输。

```swift
static func exampleAI() async {
    let offline = HTTP { _ in throw URLError(.notConnectedToInternet) }
    let missing = ExampleAIProvider(http: offline, apiKey: { " " })
    check(await missing.fetch().isEmpty, "未配置时隐藏")

    var provider = ExampleAIProvider(http: offline, apiKey: { "mock" })
    check(await provider.fetch().first?.error == "网络错误", "传输失败")
    provider.http = .reply(#"{"remaining_percent":72}"#, token: "mock")
    let items = await provider.fetch()
    check(items.map(\.id) == ["exampleai.5h"] && items.first?.remaining == 72, "正常额度")
    for (body, status, expected) in [
        ("", 401, "密钥无效"),
        ("", 429, "HTTP 429"),
        ("{}", 200, "响应异常"),
        (#"{"remaining_percent":true}"#, 200, "响应异常"),
        (#"{"remaining_percent":"NaN"}"#, 200, "响应异常")
    ] {
        provider.http = .reply(body, status: status, token: "mock")
        check(await provider.fetch().first?.error == expected, "ExampleAI \(status) \(expected)")
    }
}
```

3. 同一文件的 `configuration(_:)` 用全部占位条目验证排序。按本例在 `order` 末尾追加 `"exampleai"`，给 `items.map(\.id)` 的期望数组追加 `"exampleai.5h"`。显式限制启用来源的断言仍应排除新来源。另测工厂启用与禁用、数值边界、重置时间。支持轮换时覆盖只读、并发更新和写回失败。
4. 在 [Tests/WidgetTests.swift](../Tests/WidgetTests.swift) 的 `WidgetTests.columns()` 更新 `keys` 键集合和默认小号优先序列 `order`，本例都在末尾追加 `"exampleai"`。把 `for mask in 1..<64` 改为 `for mask in 1..<(1 << keys.count)`，否则第七个键不会进入组合测试。七个来源应遍历 127 种非空组合，每种验证三种尺寸。
5. 在根目录运行 `./Tests/run.sh`。若新增重置点，还要检查 `timeline()` 中的帧数上限、重置和陈旧提示。

## 7. 更新演示和用户说明

在 [Tools/render-preview.sh](../Tools/render-preview.sh) 的演示快照 `items` 中追加虚构条目，记得在前一项末尾补逗号。快照使用 `symbol`、`remaining` 和 `neutral` 等序列化字段。

```json
{"id":"exampleai.5h","title":"ExampleAI 5h","symbol":"sparkles","remaining":72,"neutral":false}
```

执行 `./Tools/render-preview.sh "" ./build/demo`，检查三种尺寸。若新列未进入小号，可用只含少量虚构来源的自定义快照检查。确认脱敏后才用无参数的 `./Tools/render-preview.sh` 更新公开图片。

同步更新 [README](../README.md) 的数据源前提、默认键顺序、配置示例和故障排查，并在[安全说明](../SECURITY.md)中列明读取、网络访问和写回范围。最后完成[贡献检查](../CONTRIBUTING.md)中的无签名构建与隐私检查。
