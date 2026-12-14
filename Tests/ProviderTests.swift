import Foundation
import IOKit.ps
import WidgetKit

private extension HTTP {
    static func reply(_ body: String, status: Int = 200, token: String) -> HTTP {
        HTTP { request in
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(token)",
                         "使用了错误的账号或令牌")
            return (Data(body.utf8), status)
        }
    }
}

private struct StubProvider: QuotaProvider {
    let load: @Sendable () async -> [QuotaItem]
    func fetch() async -> [QuotaItem] { await load() }
}

private actor LogoutProvider: QuotaProvider {
    var loggedOut = false
    func fetch() async -> [QuotaItem] {
        if loggedOut { try? await Task.sleep(for: .seconds(5)) }
        loggedOut = true
        return []
    }
}

private actor CodexRequests {
    private(set) var rotations = 0
    private var expired = 0

    // 两个请求都读到旧令牌后再返回 401，避免依赖调度顺序。
    func rejectExpiredToken() async throws {
        expired += 1
        let deadline = ContinuousClock.now + .seconds(2)
        while expired < 2 {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func rotate() { rotations += 1 }
}

extension WidgetTests {
    static func providerTests() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["HOME"], path == env["TMPDIR"], env["QUOTA_RINGS_CONFIG"] == path + "/config.json",
              URL(fileURLWithPath: path).lastPathComponent.hasPrefix(".quota-tests.") else {
            fatalError("请通过 Tests/run.sh 在临时目录运行")
        }
        let work = URL(fileURLWithPath: path, isDirectory: true)
        var before = passed
        battery()
        print("Battery: \(passed - before) passed")
        before = passed
        try await codex(work.appendingPathComponent("codex.json"))
        print("Codex: \(passed - before) passed")
        before = passed
        try await grok(work.appendingPathComponent("grok.json"))
        print("Grok: \(passed - before) passed")
        before = passed
        try await miniMax(work)
        print("MiniMax: \(passed - before) passed")
        before = passed
        await deepSeek()
        print("DeepSeek: \(passed - before) passed")
        before = passed
        try await configuration(work.appendingPathComponent("config.json"))
        await timeouts()
        print("Config, Store & Widget: \(passed - before) passed")
    }

    static func battery() {
        var source: [String: Any] = [kIOPSTypeKey: kIOPSInternalBatteryType,
                                    kIOPSCurrentCapacityKey: 30, kIOPSMaxCapacityKey: 40,
                                    kIOPSIsChargingKey: true]
        let item = BatteryProvider.item(from: source)
        check(item?.id == "mac.battery" && item?.remaining == 75 && item?.note == "充电中", "电量与充电状态")
        source[kIOPSMaxCapacityKey] = 0
        check(BatteryProvider.item(from: source)?.remaining == nil, "电池容量为零")
        source[kIOPSTypeKey] = "UPS"
        check(BatteryProvider.item(from: source) == nil, "跳过外部电源")
    }

    static func codex(_ file: URL) async throws {
        let auth = Data(#"{"other":17,"tokens":{"access_token":"old","refresh_token":"r1","account_id":"acct","keep":true}}"#.utf8)
        try auth.write(to: file)
        let usage = """
        {"rate_limit":{"primary_window":{"used_percent":21.5,"limit_window_seconds":7200,"reset_at":1700000000},
                       "secondary_window":{"used_percent":92,"limit_window_seconds":259200}}}
        """
        var provider = CodexProvider(allowTokenRefresh: false, authPath: file.path,
                                     http: .reply(usage, token: "old"))
        let items = await provider.fetch()
        check(items.map(\.id) == ["codex.5h", "codex.week"] && items.map(\.remaining) == [78.5, 8], "Codex 额度")
        check(items.map(\.centerLabel) == ["2h", "3天"] && items.first?.resetDate == start, "动态窗口和重置时间")
        check([604800, 18000, 90, 120].map(CodexProvider.windowLabel) == ["周", "5h", "90s", "2m"], "窗口单位")
        for body in ["broken", "{}", #"{"rate_limit":{}}"#] {
            provider.http = .reply(body, token: "old")
            check(await provider.fetch().map(\.error) == ["响应异常", "响应异常"], "非法 200 不显示 HTTP 200")
        }
        provider.http = .reply("", status: 401, token: "old")
        check(await provider.fetch().map(\.error) == ["令牌过期", "令牌过期"], "Codex 只读 401")
        check(try Data(contentsOf: file) == auth && !FileManager.default.fileExists(atPath: file.path + ".lock"),
              "Codex 只读不写盘")

        let requests = CodexRequests()
        provider.allowTokenRefresh = true
        provider.http = HTTP { request in
            if request.httpMethod == "POST" {
                precondition(HTTP.json(request.httpBody!)?["refresh_token"] as? String == "r1")
                await requests.rotate()
                return (Data(#"{"access_token":"new","refresh_token":"r2"}"#.utf8), 200)
            }
            precondition(request.value(forHTTPHeaderField: "ChatGPT-Account-Id") == "acct")
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer old" {
                try await requests.rejectExpiredToken()
                return (Data(), 401)
            }
            return try await HTTP.reply(usage, token: "new").send(request)
        }
        let concurrent = provider
        async let first = concurrent.fetch()
        async let second = concurrent.fetch()
        let results = await [first, second]
        check(results == [items, items], "并发采集均使用新令牌")
        check(await requests.rotations == 1, "锁内只轮换一次")
        let root = JSONFile.readObject(at: file.path)
        let tokens = root?["tokens"] as? JSONFile.Object
        check(tokens?["access_token"] as? String == "new" && tokens?["refresh_token"] as? String == "r2"
              && DateParse.iso(root?["last_refresh"]) != nil, "Codex 刷新写盘")
        check(root?["other"] as? Int == 17 && tokens?["keep"] as? Bool == true, "保留根与账号字段")

        let external = Data(#"{"tokens":{"access_token":"external","refresh_token":"changed"}}"#.utf8)
        for duringRefresh in [false, true] {
            try auth.write(to: file)
            provider.http = HTTP { request in
                if request.httpMethod == "POST" {
                    precondition(duringRefresh, "磁盘已更新时不能再刷新")
                    try external.write(to: file, options: .atomic)
                    return (Data(#"{"access_token":"obsolete"}"#.utf8), 200)
                }
                if request.value(forHTTPHeaderField: "Authorization") == "Bearer old" {
                    if !duringRefresh { try external.write(to: file, options: .atomic) }
                    return (Data(), 401)
                }
                return try await HTTP.reply(usage, token: "external").send(request)
            }
            check(await provider.fetch() == items, "锁前或轮换期间改用外部令牌")
            check(try Data(contentsOf: file) == external, "保留外部写入")
        }
    }

    static func grok(_ file: URL) async throws {
        let thirdParty = #""https://auth.x.ai::a":{"oidc_issuer":"https://enterprise.invalid","key":"other"},"b":{"oidc_issuer":"https://auth.x.ai.invalid","key":"other"}"#
        try Data("{\(thirdParty)}".utf8).write(to: file)
        let noRequest = HTTP { _ in fatalError("不应发送 Grok 请求") }
        var provider = GrokProvider(allowTokenRefresh: false, authPath: file.path, http: noRequest)
        check(await provider.fetch().isEmpty, "排除第三方 OIDC 和相似域名")
        try Data(#"{\#(thirdParty),"z":{"oidc_issuer":"https://auth.x.ai","key":"official"}}"#.utf8).write(to: file)
        let periods: [(String, String?)] = [("WEEKLY", "周"), ("monthly", "月"), ("DAILY", "日"), ("CUSTOM", nil)]
        for (period, label) in periods {
            let billing = #"{"config":{"creditUsagePercent":28,"currentPeriod":{"type":"\#(period)"}}}"#
            provider.http = .reply(billing, token: "official")
            let item = await provider.fetch().first
            check(item?.remaining == 72 && item?.centerLabel == label && item?.windowLabel == label,
                  "Grok 周期 \(period)（未知周期不显示周）")
        }
        provider.http = .reply(#"{"config":{}}"#, token: "official")
        check(await provider.fetch().first?.error == "响应异常", "Grok 200 结构错误")
        let auth = Data(#"{"https://auth.x.ai::cli":{"key":"old","oidc_client_id":"cli","refresh_token":"r+1","expires_at":"2020-01-01T00:00:00Z"}}"#.utf8)
        try auth.write(to: file)
        provider.http = noRequest
        check(await provider.fetch().first?.error == "令牌过期", "Grok 只读过期")
        check(try Data(contentsOf: file) == auth && !FileManager.default.fileExists(atPath: file.path + ".lock"),
              "Grok 只读不写盘")
        provider.allowTokenRefresh = true
        provider.http = HTTP { request in
            if request.httpMethod == "POST" {
                precondition(request.url?.host == "auth.x.ai")
                precondition(String(decoding: request.httpBody!, as: UTF8.self).contains("refresh_token=r%2B1"))
                return (Data(#"{"access_token":"new","refresh_token":"r2","expires_in":3600}"#.utf8), 200)
            }
            return try await HTTP.reply(#"{"creditUsagePercent":30}"#, token: "new").send(request)
        }
        check(await provider.fetch().first?.remaining == 70, "Grok 刷新后取数")
        let record = JSONFile.readObject(at: file.path)?["https://auth.x.ai::cli"] as? JSONFile.Object
        check(record?["key"] as? String == "new" && record?["refresh_token"] as? String == "r2"
              && record?["oidc_client_id"] as? String == "cli"
              && (DateParse.iso(record?["expires_at"]) ?? .distantPast) > Date(), "Grok 刷新写盘")
    }

    static func miniMax(_ work: URL) async throws {
        for region in ["cn", "en"] {
            let directory = work.appendingPathComponent(region)
            let account = directory.appendingPathComponent("\(region)/mcode-public")
            try FileManager.default.createDirectory(at: account, withIntermediateDirectories: true)
            let prefix = "com.minimax.mcode.oauth.prod."
            let records = """
            {"records":{"\(prefix)\(region).z":{"accessToken":"wrong"},
                        "\(prefix)\(region).a":{"accessToken":" chosen "},
                        "\(prefix)\(region == "cn" ? "en" : "cn")":{"accessToken":"wrong"},
                        "another":{"accessToken":"wrong"}}}
            """
            try Data(records.utf8).write(to: account.appendingPathComponent("auth.json"))
            let balance = """
            {"base_resp":{"status_code":0},"model_remains":[{"current_interval_remaining_percent":" 82.5% ",
            "current_interval_used_percent":99,"end_time":1700000000000,"current_weekly_used_percent":27}]}
            """
            var provider = MiniMaxProvider(authDirectory: directory.path, http: .reply(balance, token: "chosen"))
            let items = await provider.fetch()
            check(items.map(\.id) == ["mcode.5h", "mcode.week"] && items.map(\.remaining) == [82.5, 73]
                  && items.first?.resetDate == start, "MCode \(region) 确定性选号和剩余优先")
            let mixed = #"{"model_remains":[{"current_interval_used_percent":"13%","current_weekly_remaining_percent":45}]}"#
            provider.http = .reply(mixed, token: "chosen")
            check(await provider.fetch().map(\.remaining) == [87, 45], "MCode 兼容字符串和数字")
            provider.http = .reply(balance.replacingOccurrences(of: #""status_code":0"#, with: #""status_code":7"#),
                                   token: "chosen")
            check(await provider.fetch().first?.error == "响应异常", "MCode 非零业务码拒绝余额")
        }
    }

    static func deepSeek() async {
        func fetch(_ body: String, status: Int = 200) async -> QuotaItem? {
            let provider = DeepSeekProvider(http: .reply(body, status: status, token: "mock"), apiKey: { " mock " })
            return await provider.fetch().first
        }
        for (currency, value, expected) in [
            ("CNY", #""9.876""#, "¥9.88"), ("USD", "10", "$10"), ("USD", "10.47", "$10.5"),
            ("EUR", #""99.84""#, "EUR 99.8"), ("CNY", "100", "¥100"), ("USD", "100.51", "$101")
        ] {
            let item = await fetch(#"{"balance_infos":[{"currency":"\#(currency)","total_balance":\#(value)}]}"#)
            check(item?.valueText == expected && item?.neutral == true, "DeepSeek \(expected)")
        }
        for value in ["NaN", "inf", "-Infinity"] {
            let item = await fetch(#"{"balance_infos":[{"currency":"USD","total_balance":"\#(value)"}]}"#)
            check(item?.error == "响应异常", "拒绝 \(value)")
        }
        check(await fetch("{}", status: 401)?.error == "密钥无效", "DeepSeek 401")
        check(await fetch(#"{"balance_infos":[]}"#)?.error == "响应异常", "DeepSeek 200 结构异常")
        let env = ProcessInfo.processInfo.environment
        check(env["DEEPSEEK_API_KEY"] != nil && env["ANTHROPIC_API_KEY"] != nil, "父进程已设置测试变量")
        let output = await Shell.runAsync("/usr/bin/env", [])
        check(output.contains("HOME=") && !output.contains("DEEPSEEK_API_KEY=") && !output.contains("ANTHROPIC_API_KEY="),
              "最小子进程环境不继承 API 密钥")
    }

    static func configuration(_ file: URL) async throws {
        func defaults(_ config: QuotaConfig) -> Bool {
            config.enabledProviders == QuotaCatalog.softwareKeys && config.allowTokenRefresh &&
                config.refreshIntervalSeconds == 300 && config.displayOrder == nil && config.deepseekApiKey == nil
        }
        check(defaults(QuotaConfig.load()), "缺失配置回退")
        for invalid in ["{", #"{"enabledProviders":[],"allowTokenRefresh":"false"}"#] {
            try Data(invalid.utf8).write(to: file)
            check(defaults(QuotaConfig.load()), "非法配置回退")
        }
        let options = """
        {"enabledProviders":["grok","unknown","codex","grok","deepseek"],"allowTokenRefresh":false,
         "displayOrder":["deepseek","mac","unknown","mac","mcode"],"deepseekApiKey":" configured ",
         "refreshIntervalSeconds":1}
        """
        try Data(options.utf8).write(to: file)
        let config = QuotaConfig.load()
        let providers = ProviderFactory.makeProviders(config: config)
        check(config.enabledProviders == ["grok", "codex", "deepseek"] &&
              providers.keys.sorted() == ["codex", "deepseek", "grok"], "过滤未知、重复和禁用数据源")
        check((providers["codex"] as? CodexProvider)?.allowTokenRefresh == false &&
              (providers["grok"] as? GrokProvider)?.allowTokenRefresh == false, "工厂传递只读模式")
        let key = await (providers["deepseek"] as? DeepSeekProvider)?.apiKey()
        check(key == "configured", "空白环境变量回退到配置密钥")
        check(config.refreshIntervalSeconds == 30 && config.displayOrder == ["deepseek", "mac", "mcode"],
              "刷新间隔下限和自定义顺序去重")
        try Data(#"{"enabledProviders":[],"refreshIntervalSeconds":9999}"#.utf8).write(to: file)
        let disabled = QuotaConfig.load()
        check(ProviderFactory.makeProviders(config: disabled).isEmpty && disabled.refreshIntervalSeconds == 3600,
              "显式禁用全部和间隔上限")

        let groups = QuotaCatalog.grouped(QuotaCatalog.placeholders)
        let stubs = Dictionary(uniqueKeysWithValues: groups.map { group in
            (group.key, StubProvider { group.items })
        })
        let store = QuotaStore(config: config, providers: stubs, previous: .empty)
        let items = await store.collectItems()
        let order = ["deepseek", "mac", "mcode", "codex", "gemini", "grok"]
        check(items.map(\.id) == ["deepseek.balance","mac.battery","mcode.5h","mcode.week","codex.5h",
                                 "codex.week","gemini.5h","gemini.week","grok.week"], "采集后按配置排序")
        let snapshot = Snapshot(generatedAt: start.addingTimeInterval(0.123), lastHandledRequestID: "prior",
                                items: items, softwareOrder: store.softwareOrder)
        let decoded = try QuotaJSON.decoder.decode(Snapshot.self, from: QuotaJSON.encoder.encode(snapshot))
        for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge] {
            let view = QuotaRingsWidgetView(snapshot: decoded, previewFamily: family, now: start)
            check(view.columns.map(\.key) == (family == .systemSmall ? Array(order.prefix(4)) : order),
                  "快照自定义排序传至 \(family)")
        }
        let request = RefreshRequestPayload(requestID: "next", requestedAt: start.addingTimeInterval(0.124))
        let next = try QuotaJSON.decoder.decode(RefreshRequestPayload.self, from: QuotaJSON.encoder.encode(request))
        check(!decoded.confirms(next), "早一毫秒不能确认新请求")
        check(decoded.confirms(.init(requestID: "next", requestedAt: decoded.generatedAt)), "同毫秒可确认")
        check(decoded.confirms(.init(requestID: "prior", requestedAt: next.requestedAt)), "请求 ID 匹配优先")
        var item = QuotaCatalog.placeholders[0]
        check(!RingStyle(item: item).isError, "占位不告警")
        item.error = "响应异常"
        check(RingStyle(item: item).isError, "无数据且异常时告警")
        item.remaining = 0
        check(!RingStyle(item: item).isError, "零额度仍是有效数据")
    }

    static func timeouts() async {
        let last = QuotaItem(id: "codex.5h", title: "Codex", symbol: "clock", remaining: 43)
        let error = QuotaItem(id: "codex.week", title: "Codex", symbol: "clock", error: "无数据")
        let current = QuotaItem(id: "mac.battery", title: "Mac", symbol: "bolt", remaining: 88)
        let previous = Snapshot(generatedAt: start, items: [last, error])
        let slow = StubProvider {
            try? await Task.sleep(for: .seconds(5))
            return []
        }
        let store = QuotaStore(config: QuotaConfig(), providers: ["mac": StubProvider { [current] }, "codex": slow],
                               previous: previous)
        let before = ContinuousClock.now
        let collected = await store.collectItems(timeout: 0.2)
        check(collected == [current, last] && before.duration(to: .now) < .seconds(2),
              "单源超时仅保留该源有效快照，不阻塞其他源")
        let logout = QuotaStore(config: QuotaConfig(), providers: ["codex": LogoutProvider()], previous: previous)
        check(await logout.collectItems(timeout: 0.2).isEmpty, "正常空结果不保留旧值")
        check(await logout.collectItems(timeout: 0.2).isEmpty, "退出后再次超时也不恢复旧账号")
    }
}
