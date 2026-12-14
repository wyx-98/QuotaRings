import Foundation

enum QuotaAppGroup {
    private static let groupID: String? = {
        var value = ProcessInfo.processInfo.environment["QUOTA_RINGS_APP_GROUP"]?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if value.isEmpty {
            let configured = Bundle.main.object(forInfoDictionaryKey: "QuotaRingsAppGroup") as? String
            value = configured?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        guard !value.isEmpty, !value.contains("$"), !value.hasPrefix(".") else { return nil }
        return value
    }()

    static var containerURL: URL? {
        guard let groupID else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    static var snapshotURL: URL? { containerURL?.appendingPathComponent("snapshot.json") }
    static var refreshRequestURL: URL? { containerURL?.appendingPathComponent("refresh-request.json") }

    static func loadSnapshot() -> Snapshot {
        guard let url = snapshotURL else { return .empty }
        do {
            return try QuotaJSON.decoder.decode(Snapshot.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return .empty
        } catch {
            NSLog("快照读取失败 %@", error.localizedDescription)
            return .empty
        }
    }
}

enum QuotaJSON {
    private static func fractionalFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        let formatter = fractionalFormatter()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        let formatter = fractionalFormatter()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "无效的 ISO 8601 日期")
            }
            return date
        }
        return decoder
    }
}

struct Snapshot: Codable {
    let generatedAt: Date
    var lastHandledRequestID: String? = nil
    let items: [SnapshotItem]
    var softwareOrder: [String]? = nil

    static let empty = Snapshot(generatedAt: .distantPast, items: [])
    var isEmptySnapshot: Bool { generatedAt == .distantPast || items.isEmpty }

    func confirms(_ request: RefreshRequestPayload) -> Bool {
        lastHandledRequestID == request.requestID || generatedAt >= request.requestedAt
    }
}

struct SnapshotItem: Codable, Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String
    var remaining: Double?
    var resetsAt: Date?
    var note: String?
    var error: String?
    var valueText: String?
    var neutral: Bool = false
    var windowLabel: String? = nil

    var hasData: Bool { remaining?.isFinite == true || valueText != nil }

    var centerLabel: String? {
        if let label = windowLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        return QuotaCatalog.windowLabel(for: id)
    }
}

struct QuotaSoftwareDescriptor {
    let key: String
    let name: String
    let symbol: String
    let defaultItemIDs: [String]
}

enum QuotaCatalog {
    static let descriptors: [QuotaSoftwareDescriptor] = [
        .init(key: "mac", name: "Mac", symbol: "laptopcomputer", defaultItemIDs: ["mac.battery"]),
        .init(key: "codex", name: "Codex", symbol: "chevron.left.forwardslash.chevron.right",
              defaultItemIDs: ["codex.5h", "codex.week"]),
        .init(key: "gemini", name: "Gemini", symbol: "sparkle", defaultItemIDs: ["gemini.5h", "gemini.week"]),
        .init(key: "grok", name: "Grok", symbol: "bolt", defaultItemIDs: ["grok.week"]),
        .init(key: "mcode", name: "MCode", symbol: "waveform", defaultItemIDs: ["mcode.5h", "mcode.week"]),
        .init(key: "deepseek", name: "DeepSeek", symbol: "creditcard", defaultItemIDs: ["deepseek.balance"])
    ]
    static let softwareKeys = descriptors.map(\.key)
    static let displayOrder = descriptors.flatMap(\.defaultItemIDs)
    static let smallSoftware = ["codex", "gemini", "grok", "mcode"]

    static func sorted(_ items: [SnapshotItem], softwareOrder: [String]? = nil) -> [SnapshotItem] {
        let keys = (softwareOrder ?? []) + softwareKeys
        // firstIndex 让显式顺序优先，未列出的软件沿用默认顺序。
        func position(_ id: String) -> (Int, Int) {
            let key = softwareKey(for: id)
            let itemID = id == "grok.period" ? "grok.week" : id
            return (keys.firstIndex(of: key) ?? Int.max, displayOrder.firstIndex(of: itemID) ?? Int.max)
        }
        return items.filter { softwareKey(for: $0.id) != "ag3p" }.sorted {
            position($0.id) < position($1.id)
        }
    }

    static func grouped(_ items: [SnapshotItem], softwareOrder: [String]? = nil) -> [(key: String, items: [SnapshotItem])] {
        var order: [String] = []
        var groups: [String: [SnapshotItem]] = [:]
        for item in sorted(items, softwareOrder: softwareOrder) {
            let key = softwareKey(for: item.id)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        return order.map { key in
            (key, groups[key, default: []].sorted { rank($0.id) < rank($1.id) })
        }
    }

    static func softwareKey(for id: String) -> String {
        String(id.split(separator: ".").first ?? "")
    }

    static func rank(_ id: String) -> Int {
        if id.hasSuffix(".5h") { return 0 }
        if id.hasSuffix(".week") { return 1 }
        return 2
    }

    static func windowLabel(for id: String) -> String? {
        if id.hasSuffix(".5h") { return "5h" }
        if id.hasSuffix(".week") { return "周" }
        return nil
    }

    static func softwareName(for key: String) -> String {
        descriptors.first { $0.key == key }?.name ?? key
    }

    static func softwareSymbol(for key: String) -> String {
        descriptors.first { $0.key == key }?.symbol ?? "circle"
    }

    static var placeholders: [SnapshotItem] {
        displayOrder.map { id in
            let key = softwareKey(for: id)
            let title = softwareName(for: key) + (windowLabel(for: id).map { " " + $0 } ?? "")
            return SnapshotItem(id: id, title: title, symbol: softwareSymbol(for: key))
        }
    }
}

struct RefreshRequestPayload: Codable {
    let requestID: String
    let requestedAt: Date
}

enum QuotaRefreshIPC {
    static let refreshRequested = "local.quotarings.refreshRequested"
    static let snapshotUpdated = "local.quotarings.snapshotUpdated"
    static let timeout: TimeInterval = 8

    static func post(_ name: String) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(name as CFString), nil, nil, true)
    }

    // C 回调只传递递增编号，不解引用 Swift 对象。注销后排队的回调会查不到编号。
    @MainActor private static var nextID = 0
    @MainActor private static var handlers: [Int: @MainActor () -> Void] = [:]

    @MainActor
    static func observe(_ name: String, handler: @escaping @MainActor () -> Void) -> Int {
        nextID += 1
        let id = nextID
        handlers[id] = handler
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        UnsafeRawPointer(bitPattern: id), { _, observer, _, _, _ in
            let id = Int(bitPattern: observer)
            Task { @MainActor in QuotaRefreshIPC.handlers[id]?() }
        }, name as CFString, nil, .deliverImmediately)
        return id
    }

    @MainActor
    static func removeObserver(_ id: Int) {
        handlers[id] = nil
        CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                                UnsafeRawPointer(bitPattern: id))
    }
}
