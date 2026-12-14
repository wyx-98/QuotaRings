import AppKit

/// 纯后台应用：定时或应小组件请求取数，写入共享快照。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = QuotaStore(config: QuotaConfig.load())

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.onChange = { [order = store.softwareOrder] items, requestID in
            SnapshotWriter.write(items, generatedAt: Date(), requestID: requestID, softwareOrder: order)
        }
        RefreshRequestWatcher.start { [weak self] requestID in
            self?.store.refresh(requestID: requestID)
        }
        store.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        RefreshRequestWatcher.stop()
    }
}
