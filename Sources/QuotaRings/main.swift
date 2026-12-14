import AppKit

let arguments = CommandLine.arguments

if arguments.contains("--dump") {
    // 命令行自检：真实取一次数，把结果按 JSON 打印出来。
    var config = QuotaConfig.load()
    config.allowTokenRefresh = false
    let items = await QuotaStore(config: config, previous: .empty).collectItems()
    let payload: [[String: Any]] = items.map { item in
        var dict: [String: Any] = ["id": item.id, "title": item.title]
        if let value = item.remainingPercent { dict["remainingPercent"] = value }
        if let reset = item.resetDate { dict["resetDate"] = ISO8601DateFormatter().string(from: reset) }
        if let label = item.windowLabel { dict["windowLabel"] = label }
        if let note = item.note { dict["note"] = note }
        if let error = item.error { dict["error"] = error }
        if let text = item.valueText { dict["valueText"] = text }
        if item.isNeutral { dict["isNeutral"] = true }
        return dict
    }
    do {
        // 非有限数字会触发 Foundation 异常，需在调用写入器前拦截。
        guard JSONSerialization.isValidJSONObject(payload) else {
            throw CocoaError(.propertyListWriteInvalid)
        }
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data("自检结果序列化失败，\(error.localizedDescription)\n".utf8))
        exit(1)
    }
}

if arguments.contains("--write-snapshot") {
    // 无界面自检：真实取一次数，写进 App Group 容器，并报告结果。
    let store = QuotaStore(config: QuotaConfig.load())
    let items = await store.collectItems()
    let ok = SnapshotWriter.write(items, generatedAt: Date(), softwareOrder: store.softwareOrder)
    print("snapshot ok=\(ok) items=\(items.count) path=\(SnapshotWriter.fileURL?.path ?? "nil")")
    exit(ok ? 0 : 1)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
