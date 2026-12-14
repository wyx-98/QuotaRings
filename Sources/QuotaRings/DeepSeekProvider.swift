import Foundation

struct DeepSeekProvider: QuotaProvider {
    var http: HTTP = .live
    var apiKey: @Sendable () async -> String = { await resolveKey() }

    static func resolveKey(configured: String? = nil) async -> String {
        for value in [ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"], configured] {
            if let key = value?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty { return key }
        }
        return await loginKey.value
    }

    // 静态任务惰性启动，并发调用也只启动一次，空值同样缓存。
    private static let loginKey = Task {
        let env = ProcessInfo.processInfo.environment
        let shell = env["SHELL"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "/bin/zsh"
        let command = #"printf '\0%s\0' "${DEEPSEEK_API_KEY-}""#
        // 后台进程组不能接管终端，保留 zsh 的交互式启动。
        let zshArgs = ["+m", "-lic", command]
        let key: String
        if shell.contains("bash") {
            let source = #"if [ -z "${DEEPSEEK_API_KEY-}" ] && [ -f ~/.bashrc ]; then source ~/.bashrc >/dev/null 2>&1; fi; "#
            key = await readKey("/bin/bash", ["-lc", source + command])
        } else if shell.contains("fish") {
            key = await readKey(shell, ["-lc", #"printf '\0%s\0' "$DEEPSEEK_API_KEY""#])
        } else {
            return await readKey("/bin/zsh", zshArgs)
        }
        let home = env["HOME"] ?? NSHomeDirectory()
        guard key.isEmpty, FileManager.default.fileExists(atPath: home + "/.zshrc") else { return key }
        return await readKey("/bin/zsh", zshArgs)
    }

    // 忽略启动横幅和退出消息，只读取最后一对 NUL 内的值。
    private static func readKey(_ executable: String, _ arguments: [String]) async -> String {
        let output = await Shell.runAsync(executable, arguments)
        guard let end = output.lastIndex(of: "\0"),
              let start = output[..<end].lastIndex(of: "\0") else { return "" }
        return output[output.index(after: start)..<end].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func fetch() async -> [QuotaItem] {
        let token = await apiKey().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.contains(where: \.isWhitespace),
              let url = URL(string: "https://api.deepseek.com/user/balance") else { return [] }
        guard let (data, status) = try? await http.request(url, headers: [
            "Authorization": "Bearer \(token)", "Accept": "application/json"
        ]) else { return failure("网络错误") }
        if status == 401 { return failure("密钥无效") }
        guard status == 200 else { return failure("HTTP \(status)") }
        guard let infos = HTTP.json(data)?["balance_infos"] as? [[String: Any]],
              let info = infos.first, let currency = info["currency"] as? String, !currency.isEmpty,
              let balance = (info["total_balance"] as? String).flatMap(Double.init) ?? Double.finiteNumber(info["total_balance"]),
              let amount = Self.amount(balance, currency: currency) else { return failure("响应异常") }
        return [QuotaItem(id: "deepseek.balance", title: "DeepSeek", symbolName: "creditcard",
                          note: "可用余额", valueText: amount, isNeutral: true)]
    }

    static func amount(_ balance: Double, currency: String) -> String? {
        guard balance.isFinite else { return nil }
        let symbol = currency == "CNY" ? "¥" : currency == "USD" ? "$" : "\(currency) "
        let places = abs(balance) < 10 ? 2 : abs(balance) < 100 ? 1 : 0
        let value = places == 0 ? balance.rounded() : balance
        var text = String(format: "%.*f", places, value)
        if places > 0 {
            while text.last == "0" { text.removeLast() }
            if text.last == "." { text.removeLast() }
        }
        return symbol + (text == "-0" ? "0" : text)
    }

    private func failure(_ message: String) -> [QuotaItem] {
        [QuotaItem(id: "deepseek.balance", title: "DeepSeek", symbolName: "creditcard", error: message)]
    }
}
