import Foundation

struct GrokProvider: QuotaProvider {
    var allowTokenRefresh = true
    var authPath = NSHomeDirectory() + "/.grok/auth.json"
    var http: HTTP = .live

    private static func official(_ record: JSONFile.Object, key: String) -> Bool {
        if let issuer = record["oidc_issuer"] {
            guard let issuer = issuer as? String else { return false }
            return issuer == "https://auth.x.ai" || issuer == "https://auth.x.ai/"
        }
        return key.hasPrefix("https://auth.x.ai::")
    }

    func fetch() async -> [QuotaItem] {
        guard let root = JSONFile.readObject(at: authPath) else { return [] }
        for key in root.keys.sorted() {
            guard let record = root[key] as? JSONFile.Object, Self.official(record, key: key) else { continue }
            guard (record["key"] as? String)?.isEmpty == false ||
                  ((record["refresh_token"] as? String)?.isEmpty == false &&
                   (record["oidc_client_id"] as? String)?.isEmpty == false) else { continue }
            return await fetch(record, key: key)
        }
        return []
    }

    private func fetch(_ record: JSONFile.Object, key: String) async -> [QuotaItem] {
        let token = record["key"] as? String
        if let token, !token.isEmpty, (DateParse.iso(record["expires_at"]) ?? .distantFuture) > Date(),
           let item = await billing(token) {
            return [item]
        }
        guard allowTokenRefresh, !Task.isCancelled else { return [Self.failure("令牌过期")] }
        do {
            guard let current = try await JSONFile.refresh(at: authPath, recordKey: key, tokenKey: "key",
                    oldToken: token, isValid: { Self.official($0, key: key) }, rotate: refresh),
                  let next = current["key"] as? String, !next.isEmpty, !Task.isCancelled else {
                return [Self.failure("令牌过期")]
            }
            return [await billing(next) ?? Self.failure("令牌过期")]
        } catch is CancellationError {
            return [Self.failure("令牌过期")]
        } catch {
            quotaLog.error("Grok 凭证加锁或写回失败，错误码 \((error as NSError).code)")
            return [Self.failure("凭证写回失败")]
        }
    }

    // 只有 401 返回 nil，允许调用方刷新后重试一次。
    private func billing(_ token: String) async -> QuotaItem? {
        guard let url = URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits") else {
            return Self.failure("地址错误")
        }
        let headers = ["Authorization": "Bearer \(token)", "Accept": "application/json",
                       "x-grok-client-version": "1.0.92"]
        guard let (data, status) = try? await http.request(url, headers: headers) else {
            return Self.failure("网络错误")
        }
        if status == 401 { return nil }
        guard status == 200 else { return Self.failure("HTTP \(status)") }
        guard let json = HTTP.json(data) else { return Self.failure("响应异常") }
        let config = (json["config"] as? JSONFile.Object) ?? json
        guard let used = Double.finiteNumber(config["creditUsagePercent"]) else { return Self.failure("响应异常") }
        let period = config["currentPeriod"] as? JSONFile.Object
        let type = (period?["type"] as? String)?.uppercased() ?? ""
        let label: String?
        if type.contains("WEEK") { label = "周" }
        else if type.contains("MONTH") { label = "月" }
        else if type.contains("DAY") || type == "DAILY" { label = "日" }
        else { label = nil }

        return QuotaItem(id: label == "周" ? "grok.week" : "grok.period",
                         title: "Grok" + (label.map { " " + $0 } ?? ""), symbolName: "bolt",
                         remainingPercent: min(100, max(0, 100 - used)),
                         resetDate: DateParse.iso(period?["end"]), windowLabel: label)
    }

    private func refresh(record: JSONFile.Object) async -> JSONFile.Object? {
        guard let refreshToken = record["refresh_token"] as? String, !refreshToken.isEmpty,
              let clientID = record["oidc_client_id"] as? String, !clientID.isEmpty,
              let url = URL(string: "https://auth.x.ai/oauth2/token") else { return nil }

        let form = [("grant_type", "refresh_token"), ("client_id", clientID), ("refresh_token", refreshToken)]
        guard let (data, status) = try? await http.request(url, method: "POST", formBody: form),
              status == 200, let json = HTTP.json(data),
              let access = json["access_token"] as? String, !access.isEmpty else { return nil }
        var patch: JSONFile.Object = ["key": access]
        if let value = json["refresh_token"] as? String, !value.isEmpty { patch["refresh_token"] = value }
        if let duration = Double.finiteNumber(json["expires_in"]), duration > 0,
           let expires = DateParse.timestamp(Date().timeIntervalSince1970 + duration) {
            patch["expires_at"] = DateParse.isoString(expires)
        } else {
            // 新令牌未提供有效期时，不沿用已过期的时间，改由 HTTP 401 触发下一次刷新。
            patch["expires_at"] = NSNull()
        }
        return patch
    }

    private static func failure(_ message: String) -> QuotaItem {
        QuotaItem(id: "grok.period", title: "Grok", symbolName: "bolt", error: message)
    }
}
