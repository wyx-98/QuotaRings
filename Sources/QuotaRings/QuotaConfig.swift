import Foundation
import os

struct QuotaConfig {
    var enabledProviders = QuotaCatalog.softwareKeys
    var displayOrder: [String]?
    var allowTokenRefresh = true
    var refreshIntervalSeconds: TimeInterval = 300
    var agyBinaryPath: String?
    var deepseekApiKey: String?

    private struct Options: Decodable {
        let enabledProviders: [String]?
        let displayOrder: [String]?
        let allowTokenRefresh: Bool?
        let refreshIntervalSeconds: TimeInterval?
        let agyBinaryPath: String?
        let deepseekApiKey: String?
    }

    static func load() -> QuotaConfig {
        func nonEmpty(_ value: String?) -> String? {
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
        func knownKeys(_ keys: [String]) -> [String] {
            var seen = Set<String>()
            return keys.filter { QuotaCatalog.softwareKeys.contains($0) && seen.insert($0).inserted }
        }

        let env = ProcessInfo.processInfo.environment
        let path = nonEmpty(env["QUOTA_RINGS_CONFIG"])
            ?? (nonEmpty(env["HOME"]) ?? NSHomeDirectory()) + "/.config/quotarings/config.json"
        do {
            let data = try Data(contentsOf: URL(fileURLWithPath: (path as NSString).expandingTildeInPath))
            let options = try JSONDecoder().decode(Options.self, from: data)
            var config = QuotaConfig()
            if let enabled = options.enabledProviders { config.enabledProviders = knownKeys(enabled) }
            if let order = options.displayOrder { config.displayOrder = knownKeys(order) }
            if let refresh = options.allowTokenRefresh { config.allowTokenRefresh = refresh }
            if let seconds = options.refreshIntervalSeconds {
                config.refreshIntervalSeconds = min(3600, max(30, seconds))
            }
            config.agyBinaryPath = nonEmpty(options.agyBinaryPath)
            config.deepseekApiKey = nonEmpty(options.deepseekApiKey)
            return config
        } catch CocoaError.fileReadNoSuchFile {
            return QuotaConfig()
        } catch is DecodingError {
            quotaLog.error("QuotaRings 配置 JSON 格式或字段类型无效，已使用默认配置")
        } catch {
            quotaLog.error("QuotaRings 配置读取失败，已使用默认配置，错误码 \((error as NSError).code)")
        }
        return QuotaConfig()
    }
}
