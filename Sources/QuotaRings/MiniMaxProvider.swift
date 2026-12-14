import Foundation

struct MiniMaxProvider: QuotaProvider {
    var authDirectory = NSHomeDirectory() + "/.minimax/auth/prod"
    var http: HTTP = .live

    func fetch() async -> [QuotaItem] {
        var failure: String?
        for region in ["cn", "en"] {
            guard !Task.isCancelled else { return [] }
            let path = "\(authDirectory)/\(region)/mcode-public/auth.json"
            guard let records = JSONFile.readObject(at: path)?["records"] as? [String: Any],
                  let token = Self.token(in: records, region: region) else { continue }

            let host = region == "cn" ? "api.minimax.cn" : "api.minimaxi.com"
            guard let url = URL(string: "https://\(host)/backend/account/token_plan/remains_percent") else { continue }
            guard let (data, status) = try? await http.request(url, headers: [
                "Authorization": "Bearer \(token)", "Accept": "application/json"
            ]) else {
                failure = "网络错误"
                continue
            }
            if status == 401 {
                failure = failure ?? "令牌过期"
                continue
            }
            guard status == 200 else {
                failure = "HTTP \(status)"
                continue
            }
            guard let json = HTTP.json(data), let items = Self.parse(json) else {
                failure = "响应异常"
                continue
            }
            return items
        }
        guard let failure else { return [] }
        return [QuotaItem(id: "mcode.5h", title: "MCode 5h", symbolName: "waveform", error: failure)]
    }

    private static func token(in records: [String: Any], region: String) -> String? {
        for key in records.keys.sorted() where key.hasPrefix("com.minimax.mcode.oauth.prod.\(region)") {
            guard let record = records[key] as? [String: Any],
                  let token = (record["accessToken"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !token.isEmpty else { continue }
            return token
        }
        return nil
    }

    private static func parse(_ json: [String: Any]) -> [QuotaItem]? {
        if let base = json["base_resp"] as? [String: Any], let code = base["status_code"],
           Double.fromPercentValue(code) != 0 { return nil }
        guard let remains = (json["model_remains"] as? [[String: Any]])?.first else { return nil }
        var items: [QuotaItem] = []
        for (prefix, id, title, end) in [("current_interval", "mcode.5h", "MCode 5h", "end_time"),
                                         ("current_weekly", "mcode.week", "MCode 周", "weekly_end_time")] {
            // status 3 表示无此限制。新格式可能只返回剩余百分比。
            guard remains["\(prefix)_status"] as? Int != 3,
                  let left = Double.fromPercentValue(remains["\(prefix)_remaining_percent"]) ??
                      Double.fromPercentValue(remains["\(prefix)_used_percent"]).map({ 100 - $0 }) else { continue }
            let date = Double.finiteNumber(remains[end]).flatMap { DateParse.timestamp($0 / 1000) }
            items.append(QuotaItem(id: id, title: title, symbolName: "waveform",
                                   remainingPercent: min(100, max(0, left)), resetDate: date))
        }
        return items.isEmpty ? nil : items
    }
}
