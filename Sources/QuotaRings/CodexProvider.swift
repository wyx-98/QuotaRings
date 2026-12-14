import Foundation

struct CodexProvider: QuotaProvider {
    var allowTokenRefresh = true
    var authPath = NSHomeDirectory() + "/.codex/auth.json"
    var http: HTTP = .live
    private let clientID = "app_EMoamEEZ73f0CkXaXp7hrann"

    func fetch() async -> [QuotaItem] {
        guard FileManager.default.fileExists(atPath: authPath) else { return [] }
        guard let tokens = JSONFile.readObject(at: authPath)?["tokens"] as? JSONFile.Object,
              let token = tokens["access_token"] as? String, !token.isEmpty else {
            return Self.failure("未登录")
        }

        var result = await request(accessToken: token, accountID: tokens["account_id"] as? String)
        if case .unauthorized = result {
            guard allowTokenRefresh, !Task.isCancelled else { return Self.failure("令牌过期") }
            do {
                guard let current = try await JSONFile.refresh(at: authPath, recordKey: "tokens",
                        tokenKey: "access_token", oldToken: token, updateLastRefresh: true, rotate: refresh),
                      let next = current["access_token"] as? String, !next.isEmpty, !Task.isCancelled else {
                    return Self.failure("令牌过期")
                }
                result = await request(accessToken: next, accountID: current["account_id"] as? String)
            } catch is CancellationError {
                return Self.failure("令牌过期")
            } catch {
                quotaLog.error("Codex 凭证加锁或写回失败，错误码 \((error as NSError).code)")
                return Self.failure("凭证写回失败")
            }
        }
        switch result {
        case let .success(items): return items
        case .unauthorized: return Self.failure("令牌过期")
        case let .failed(message): return Self.failure(message)
        }
    }

    private enum Result {
        case success([QuotaItem])
        case unauthorized
        case failed(String)
    }

    private func request(accessToken: String, accountID: String?) async -> Result {
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            return .failed("地址错误")
        }
        var headers = ["Authorization": "Bearer \(accessToken)", "Accept": "application/json"]
        if let accountID { headers["ChatGPT-Account-Id"] = accountID }
        guard let (data, status) = try? await http.request(url, headers: headers) else { return .failed("网络错误") }
        if status == 401 { return .unauthorized }
        guard status == 200 else { return .failed("HTTP \(status)") }
        guard let rateLimit = HTTP.json(data)?["rate_limit"] as? JSONFile.Object else { return .failed("响应异常") }

        var items: [QuotaItem] = []
        for (key, id, fallback) in [("primary_window", "codex.5h", "5h"),
                                    ("secondary_window", "codex.week", "周")] {
            guard let window = rateLimit[key] as? JSONFile.Object,
                  let used = Double.finiteNumber(window["used_percent"]) else { continue }
            let resetAt = Double.finiteNumber(window["reset_at"]).flatMap(DateParse.timestamp)
            let label = Self.windowLabel(window["limit_window_seconds"]) ?? fallback
            items.append(QuotaItem(id: id, title: "Codex \(label)",
                                   symbolName: "chevron.left.forwardslash.chevron.right",
                                   remainingPercent: min(100, max(0, 100 - used)),
                                   resetDate: resetAt, windowLabel: label))
        }
        return items.isEmpty ? .failed("响应异常") : .success(items)
    }

    static func windowLabel(_ value: Any?) -> String? {
        guard let number = Double.finiteNumber(value), let seconds = Int(exactly: number), seconds > 0 else { return nil }
        if seconds == 604800 { return "周" }
        if seconds.isMultiple(of: 86400) { return "\(seconds / 86400)天" }
        if seconds.isMultiple(of: 3600) { return "\(seconds / 3600)h" }
        if seconds.isMultiple(of: 60) { return "\(seconds / 60)m" }
        return "\(seconds)s"
    }

    private func refresh(tokens: JSONFile.Object) async -> JSONFile.Object? {
        guard let refreshToken = tokens["refresh_token"] as? String, !refreshToken.isEmpty,
              let url = URL(string: "https://auth.openai.com/oauth/token") else { return nil }
        let body = ["client_id": clientID, "grant_type": "refresh_token", "refresh_token": refreshToken,
                    "scope": "openid profile email offline_access"]
        guard let (data, status) = try? await http.request(url, method: "POST", jsonBody: body),
              status == 200, let json = HTTP.json(data),
              let access = json["access_token"] as? String, !access.isEmpty else { return nil }
        var patch = ["access_token": access]
        for key in ["refresh_token", "id_token"] {
            if let value = json[key] as? String, !value.isEmpty { patch[key] = value }
        }
        return patch
    }

    private static func failure(_ message: String) -> [QuotaItem] {
        [QuotaItem(id: "codex.5h", title: "Codex 5h",
                   symbolName: "chevron.left.forwardslash.chevron.right", error: message),
         QuotaItem(id: "codex.week", title: "Codex 周",
                   symbolName: "chevron.left.forwardslash.chevron.right", error: message)]
    }
}
