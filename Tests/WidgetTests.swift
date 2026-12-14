import Foundation
import WidgetKit

@main
@MainActor
struct WidgetTests {
    static let start = Date(timeIntervalSince1970: 1_700_000_000)
    static var passed = 0

    static func check(_ value: Bool, _ name: String) {
        guard value else {
            FileHandle.standardError.write(Data("FAIL: \(name)\n".utf8))
            exit(1)
        }
        passed += 1
    }

    static func main() async throws {
        if CommandLine.arguments.count == 2 {
            // 每种配置单独启动一次，避免复用已缓存的登录 Shell 结果。
            let before = ContinuousClock.now
            let key = await DeepSeekProvider.resolveKey()
            let elapsed = before.duration(to: .now)
            check(key == CommandLine.arguments[1] && elapsed < .seconds(5), "DeepSeek 登录 Shell")
            print("DeepSeek Shell: 1 passed, \(elapsed)")
            return
        }
        columns()
        timeline()
        print("Widget: \(passed) passed")
        let before = passed
        await antigravity()
        print("Antigravity: \(passed - before) passed")
        try await providerTests()
        print("Offline suite: \(passed) passed (excluding separate Shell runs)")
    }

    static func antigravity() async {
        func fetch(_ output: String) async -> [QuotaItem] {
            await AntigravityProvider(locateBinary: { "/mock/agy" }, runUsage: { binary in
                binary == "/mock/agy" ? output : ""
            }).fetch()
        }

        let usage = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Gemini Models","buckets":[
            {"id":"gemini-weekly","remaining_fraction":0.7687223553657532,"reset_time":"2026-12-21T06:10:21Z"},
            {"id":"gemini-5h","remaining_fraction":0.8968614935874939,"reset_time":"2026-12-14T21:10:21Z"}
          ]},
          {"name":"Claude and GPT models","buckets":[
            {"id":"3p-weekly","remaining_fraction":0.82},{"id":"3p-5h","remaining_fraction":1}
          ]}
        ]}}}
        """
        let ids = ["gemini.5h", "gemini.week"]
        let items = await fetch(usage)
        check(items.map(\.id) == ids, "仅保留两项 Gemini，过滤 3p")
        check(items.map(\.title) == ["Gemini 5h", "Gemini 周"], "Gemini 标题")
        check(abs((items[0].remainingPercent ?? -1) - 89.68614935874939) < 1e-8 &&
              abs((items[1].remainingPercent ?? -1) - 76.87223553657532) < 1e-8, "Gemini 剩余百分比")
        check(items[1].resetDate == Date(timeIntervalSince1970: 1_797_833_421), "Gemini 周重置时间")

        let full = #"{"command":{"data":{"groups":[{"buckets":[{"id":"gemini-5h","remaining_fraction":1}]}]}}}"#
        let single = await fetch(full)
        check(single.count == 1 && single[0].id == "gemini.5h" && single[0].remainingPercent == 100 &&
              single[0].resetDate == nil && single[0].error == nil, "满额可无重置时间，允许省略状态")
        check(await fetch("banner\n{}\n\(full)\nend") == single, "读取最后一行合法 JSON")
        let bounds = usage.replacingOccurrences(of: "0.8968614935874939", with: "-0.1")
                          .replacingOccurrences(of: "0.7687223553657532", with: "1.1")
        check(await fetch(bounds).map(\.remainingPercent) == [0, 100], "Gemini 额度限制在 0 到 100")

        let missing = AntigravityProvider(locateBinary: { nil }, runUsage: { _ in
            fatalError("未安装 agy 时不应调用命令")
        })
        check(await missing.fetch().isEmpty, "未安装 agy 时隐藏")
        for (output, expected) in [
            ("", "取数失败"),
            (usage.replacingOccurrences(of: "SUCCESS", with: "ERROR"), "取数失败"),
            ("{broken", "响应异常"),
            (full.replacingOccurrences(of: "gemini-5h", with: "3p-5h"), "响应异常"),
            (full.replacingOccurrences(of: ":1", with: ":true"), "响应异常")
        ] {
            let errors = await fetch(output)
            check(errors.map(\.id) == ids && errors.allSatisfy { $0.error == expected && $0.remainingPercent == nil },
                  "Gemini 两项均显示\(expected)，输入 \(output.prefix(32))")
        }
    }

    static func columns() {
        let keys = ["mac", "codex", "gemini", "grok", "mcode", "deepseek"]
        for mask in 1..<64 {
            let selected = keys.indices.filter { mask & (1 << $0) != 0 }.map { keys[$0] }
            let items = QuotaCatalog.placeholders.filter { selected.contains(QuotaCatalog.softwareKey(for: $0.id)) }
            let snapshot = Snapshot(generatedAt: start, items: items.reversed())
            let expected: [String]
            if selected.count <= 4 {
                expected = selected
            } else {
                let order = ["codex", "gemini", "grok", "mcode", "mac", "deepseek"]
                expected = Array(order.filter(selected.contains).prefix(4))
            }
            for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge] {
                let view = QuotaRingsWidgetView(snapshot: snapshot, previewFamily: family, now: start)
                check(view.columns.map(\.key) == (family == .systemSmall ? expected : selected),
                      "\(family) \(selected)")
            }
        }
    }

    static func timeline() {
        func date(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
        func item(_ seconds: TimeInterval) -> SnapshotItem {
            SnapshotItem(id: "codex.5h", title: "Codex", symbol: "clock", resetsAt: date(seconds))
        }
        let snapshot = Snapshot(generatedAt: date(-240), items: [item(300), item(300), item(1800), item(1801), item(-1)])
        let entries = SnapshotProvider.entries(for: snapshot, start: start)
        let dates = entries.map(\.date)
        check(dates.first == start && dates.count > 1 && dates.count <= 16, "起点与帧数")
        check(dates == Set(dates).sorted(), "递增且去重")
        check(dates.contains(date(661)), "按快照生成时间切换陈旧状态")
        check(dates.contains(date(300)) && dates.last == date(1800), "重置点与 30 分钟边界")
        check(!WidgetFooter(generatedAt: snapshot.generatedAt, now: date(660)).isOld, "恰好 15 分钟")
        for entry in entries {
            let footer = WidgetFooter(generatedAt: entry.snapshot.generatedAt, now: entry.date)
            check(footer.isOld == (entry.date >= date(661)), "陈旧状态 \(entry.date)")
        }
        let labels = entries.map { $0.snapshot.items[0].subText(at: $0.date) }
        check(labels.first == "5分后" && labels[1] == "3分后", "未来帧的紧凑倒计时")
        check(item(300).subText(at: date(299.5)) == "1分后", "剩余不足一秒时尚未重置")
        check(dates.firstIndex(of: date(300)) == labels.firstIndex(of: "已重置"), "到期切换")
        let old = Snapshot(generatedAt: date(-901), items: [item(100)])
        let oldDates = SnapshotProvider.entries(for: old, start: start).map(\.date)
        check(oldDates.first == start && oldDates.filter { $0 == start }.count == 1, "过期快照")
        check(SnapshotProvider.entries(for: .empty, start: start).map(\.date) == [start], "空快照")
        let resets: [TimeInterval] = [11, 22, 33, 44, 55, 66, 77]
        let full = Snapshot(generatedAt: start, items: resets.map(item))
        let fullDates = SnapshotProvider.entries(for: full, start: start).map(\.date)
        check(fullDates.count <= 16 && (resets + [901]).allSatisfy { fullDates.contains(date($0)) },
              "七个重置点和陈旧点都保留")
    }
}
