import AppKit
import os

@MainActor
final class QuotaStore {
    private let providers: [String: QuotaProvider]
    private let refreshInterval: TimeInterval
    let softwareOrder: [String]?
    private var lastValid: [String: [QuotaItem]] = [:]
    private var task: Task<Void, Never>?
    private var timer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var wakeTask: Task<Void, Never>?
    private var pendingWake = false

    var onChange: (([QuotaItem], String?) -> Void)?

    init(config: QuotaConfig, providers: [String: QuotaProvider]? = nil,
         previous: Snapshot = QuotaAppGroup.loadSnapshot()) {
        self.providers = providers ?? ProviderFactory.makeProviders(config: config)
        refreshInterval = config.refreshIntervalSeconds
        softwareOrder = config.displayOrder
        remember(previous.items)
    }

    private func remember(_ items: [QuotaItem]) {
        let valid = items.filter { $0.hasData || $0.error == nil }
        for group in QuotaCatalog.grouped(valid) where providers[group.key] != nil {
            lastValid[group.key] = group.items
        }
    }

    deinit {
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeTask?.cancel()
        timer?.invalidate()
        task?.cancel()
    }

    func start() {
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.scheduleWakeRefresh() }
            }
        }
    }

    private func scheduleWakeRefresh() {
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self else { return }
            if task == nil { refresh() } else { pendingWake = true }
        }
    }

    func refresh(requestID: String? = nil) {
        // 启动或定时刷新不打断正在进行的手动刷新。
        if requestID == nil && task != nil { return }
        task?.cancel()
        pendingWake = false
        task = Task { [weak self] in
            guard let collected = await self?.collectItems() else { return }
            guard !Task.isCancelled, let self else { return }
            self.task = nil
            self.onChange?(collected, requestID)
            if self.pendingWake { self.refresh() }
        }
    }

    func collectItems(timeout: TimeInterval = 20) async -> [QuotaItem] {
        let collected = await withTaskGroup(of: [QuotaItem].self) { group in
            for (key, provider) in providers {
                let fallback = lastValid[key] ?? []
                group.addTask { await Self.fetch(provider, timeout: timeout) ?? fallback }
            }
            var collected: [QuotaItem] = []
            for await items in group { collected.append(contentsOf: items) }
            return collected
        }
        guard !Task.isCancelled else { return [] }
        // 超时源已经补入旧值。没有返回任何条目的源已退出登录或不可用，清除其缓存。
        let returned = Set(collected.map { QuotaCatalog.softwareKey(for: $0.id) })
        lastValid = lastValid.filter { returned.contains($0.key) }
        remember(collected)
        return QuotaCatalog.sorted(collected, softwareOrder: softwareOrder)
    }

    // 任务组退出会等所有子任务。只让组内任务等一次结果，超时后取消采集，
    // 即使底层调用不响应取消，也不能阻止其他数据写入快照。
    // nil 仅表示超时。正常返回空数组（例如已退出登录）时不展示旧值。
    private nonisolated static func fetch(_ provider: QuotaProvider, timeout: TimeInterval) async -> [QuotaItem]? {
        guard !Task.isCancelled, timeout.isFinite, timeout > 0 else { return [] }
        let (results, continuation) = AsyncStream<[QuotaItem]>.makeStream()
        let work = Task {
            guard !Task.isCancelled else { return }
            continuation.yield(await provider.fetch())
            continuation.finish()
        }
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(timeout)) } catch { return }
            continuation.finish()
        }
        defer {
            deadline.cancel()
            work.cancel()
            continuation.finish()
        }
        var iterator = results.makeAsyncIterator()
        if let items = await iterator.next() { return items }
        guard !Task.isCancelled else { return [] }
        quotaLog.warning("采集超时 \(String(describing: type(of: provider)), privacy: .public)")
        return nil
    }
}
