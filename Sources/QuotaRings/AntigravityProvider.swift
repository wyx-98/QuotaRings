import Foundation
import os

struct AntigravityProvider: QuotaProvider {
    private static let windows = [
        (bucket: "gemini-5h", id: "gemini.5h", title: "Gemini 5h"),
        (bucket: "gemini-weekly", id: "gemini.week", title: "Gemini 周")
    ]

    var locateBinary: @Sendable () -> String? = { findBinary() }

    static func findBinary(configuredPath: String? = nil) -> String? {
        let env = ProcessInfo.processInfo.environment
        var paths = [env["AGY_BIN"], configuredPath].compactMap { value -> String? in
            guard let path = value?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return nil }
            return (path as NSString).expandingTildeInPath
        }
        paths += [NSHomeDirectory() + "/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
        paths += (env["PATH"] ?? "").split(separator: ":").map { $0 + "/agy" }
        let files = FileManager.default
        return paths.first { path in
            var isDirectory: ObjCBool = false
            return files.isExecutableFile(atPath: path) &&
                   files.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue
        }
    }

    var runUsage: @Sendable (String) async -> String = { binary in
        await Shell.runAsync(binary, ["usage", "--json"], timeout: 15)
    }

    func fetch() async -> [QuotaItem] {
        guard let binary = locateBinary() else { return [] }
        let output = await runUsage(binary)
        guard !output.allSatisfy(\.isWhitespace) else {
            quotaLog.warning("agy usage 未返回额度数据")
            return Self.failure("取数失败")
        }
        guard let json = HTTP.json(Data(output.utf8)) ?? output.split(whereSeparator: \.isNewline)
            .reversed().lazy.compactMap({ HTTP.json(Data($0.utf8)) }).first else {
            return Self.failure("响应异常")
        }
        if let status = json["status"], status as? String != "SUCCESS" {
            return Self.failure("取数失败")
        }
        guard let command = json["command"] as? [String: Any],
              let data = command["data"] as? [String: Any],
              let groups = data["groups"] as? [[String: Any]] else { return Self.failure("响应异常") }

        var items: [String: QuotaItem] = [:]
        for group in groups {
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }
            for bucket in buckets {
                guard let id = bucket["id"] as? String,
                      let window = Self.windows.first(where: { $0.bucket == id }),
                      let fraction = Double.finiteNumber(bucket["remaining_fraction"]) else { continue }
                items[id] = QuotaItem(id: window.id, title: window.title, symbolName: "sparkle",
                                      remainingPercent: min(1, max(0, fraction)) * 100,
                                      resetDate: DateParse.iso(bucket["reset_time"]))
            }
        }
        return items.isEmpty ? Self.failure("响应异常") : Self.windows.compactMap { items[$0.bucket] }
    }

    private static func failure(_ message: String) -> [QuotaItem] {
        windows.map { QuotaItem(id: $0.id, title: $0.title, symbolName: "sparkle", error: message) }
    }
}
