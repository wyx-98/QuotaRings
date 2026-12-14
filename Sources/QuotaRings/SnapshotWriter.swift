import Foundation
import WidgetKit

enum SnapshotWriter {
    static var fileURL: URL? { QuotaAppGroup.snapshotURL }

    @discardableResult
    static func write(_ items: [QuotaItem], generatedAt: Date, requestID: String? = nil,
                      softwareOrder: [String]? = nil) -> Bool {
        guard let url = fileURL else { return false }
        // 定时刷新和命令行写入也保留上次手动刷新的确认。
        let snapshot = Snapshot(generatedAt: generatedAt,
                                lastHandledRequestID: requestID ?? QuotaAppGroup.loadSnapshot().lastHandledRequestID,
                                items: QuotaCatalog.sorted(items, softwareOrder: softwareOrder),
                                softwareOrder: softwareOrder)
        do {
            let data = try QuotaJSON.encoder.encode(snapshot)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("快照写入失败: \(error.localizedDescription)\n".utf8))
            return false
        }
        WidgetCenter.shared.reloadAllTimelines()
        QuotaRefreshIPC.post(QuotaRefreshIPC.snapshotUpdated)
        return true
    }
}

@MainActor
enum RefreshRequestWatcher {
    private static var observer: Int?

    static func start(onRequest: @escaping @MainActor (String) -> Void) {
        stop()
        guard let url = QuotaAppGroup.refreshRequestURL else { return }
        // 允许扩展还在等待的启动前请求。时间相同的多个请求按 UUID 区分。
        let cutoff = Date().addingTimeInterval(-QuotaRefreshIPC.timeout)
        let previousID = QuotaAppGroup.loadSnapshot().lastHandledRequestID
        var latest = cutoff
        var seen = Set<String>()

        func checkRequest() {
            do {
                let payload = try QuotaJSON.decoder.decode(RefreshRequestPayload.self, from: Data(contentsOf: url))
                guard UUID(uuidString: payload.requestID) != nil,
                      payload.requestID != previousID, !seen.contains(payload.requestID),
                      payload.requestedAt > cutoff, payload.requestedAt >= latest else { return }
                if payload.requestedAt > latest {
                    latest = payload.requestedAt
                    seen.removeAll()
                }
                seen.insert(payload.requestID)
                onRequest(payload.requestID)
            } catch CocoaError.fileReadNoSuchFile {
                return
            } catch {
                NSLog("刷新请求读取失败 %@", error.localizedDescription)
            }
        }

        observer = QuotaRefreshIPC.observe(QuotaRefreshIPC.refreshRequested, handler: checkRequest)
        checkRequest()
    }

    static func stop() {
        if let observer { QuotaRefreshIPC.removeObserver(observer) }
        observer = nil
    }
}
