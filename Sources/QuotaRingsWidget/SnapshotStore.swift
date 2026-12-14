import AppIntents
import Foundation
import SwiftUI

extension SnapshotItem {
    var percentText: String {
        if let valueText { return valueText }
        guard let remaining, remaining.isFinite, let percent = Int(exactly: remaining.rounded()) else { return "--" }
        return "\(percent)%"
    }

    func subText(at now: Date) -> String {
        if let note { return note }
        if let resetsAt { return WidgetFormat.countdown(to: resetsAt, now: now) }
        if let error { return error }
        return ""
    }
}

struct RefreshQuotaIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新额度"
    static var description = IntentDescription("立刻向各数据源重新取一次额度。")

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let url = QuotaAppGroup.refreshRequestURL else { throw CocoaError(.fileNoSuchFile) }
        let request = RefreshRequestPayload(requestID: UUID().uuidString, requestedAt: Date())
        let deadline = ContinuousClock.now + .seconds(QuotaRefreshIPC.timeout)

        // 先注册再写请求，快速返回的通知也能进入缓冲区。
        let (updates, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let observer = QuotaRefreshIPC.observe(QuotaRefreshIPC.snapshotUpdated) {
            continuation.yield(())
        }
        defer { QuotaRefreshIPC.removeObserver(observer) }

        try QuotaJSON.encoder.encode(request).write(to: url, options: .atomic)
        QuotaRefreshIPC.post(QuotaRefreshIPC.refreshRequested)

        // 通知丢失时每秒补查一次，所有唤醒共用同一个截止时间。
        let fallback = Task {
            defer { continuation.finish() }
            while ContinuousClock.now < deadline {
                try await Task.sleep(until: min(.now + .seconds(1), deadline), clock: .continuous)
                continuation.yield(())
            }
        }
        defer { fallback.cancel() }
        for await _ in updates {
            if QuotaAppGroup.loadSnapshot().confirms(request) || ContinuousClock.now >= deadline { break }
        }
        return .result()
    }
}

enum WidgetFormat {
    static func countdown(to date: Date, now: Date) -> String {
        let interval = date.timeIntervalSince(now)
        guard interval.isFinite, let seconds = Int(exactly: interval.rounded(.towardZero)) else { return "--" }
        if interval <= 0 { return "已重置" }
        let minutes = seconds / 60
        let days = minutes / 1440
        let hours = (minutes % 1440) / 60
        let mins = minutes % 60
        if days > 0 { return "\(days)天\(hours)时后" }
        if hours > 0 { return "\(hours)时\(mins)分后" }
        return "\(max(mins, 1))分后"
    }

    static func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

/// 每家软件一套自己的颜色，环、图标和百分比底色都用它。
struct WidgetTint {
    let start: Color
    let end: Color

    var solid: Color { start }

    var gradient: LinearGradient {
        LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func forID(_ id: String) -> WidgetTint {
        switch QuotaCatalog.softwareKey(for: id) {
        case "mac":
            return WidgetTint(start: Color(red: 0.38, green: 0.94, blue: 0.64),
                              end: Color(red: 0.13, green: 0.76, blue: 0.56))
        case "codex":
            return WidgetTint(start: Color(red: 0.62, green: 0.54, blue: 1.00),
                              end: Color(red: 0.38, green: 0.42, blue: 0.98))
        case "gemini":
            return WidgetTint(start: Color(red: 0.30, green: 0.68, blue: 1.00),
                              end: Color(red: 0.70, green: 0.42, blue: 1.00))
        case "grok":
            return WidgetTint(start: Color(red: 0.92, green: 0.94, blue: 0.98),
                              end: Color(red: 0.62, green: 0.66, blue: 0.78))
        case "mcode":
            return WidgetTint(start: Color(red: 1.00, green: 0.50, blue: 0.74),
                              end: Color(red: 0.90, green: 0.30, blue: 0.62))
        case "deepseek":
            return WidgetTint(start: Color(red: 0.32, green: 0.78, blue: 1.00),
                              end: Color(red: 0.20, green: 0.50, blue: 0.98))
        default:
            return WidgetTint(start: Color(red: 0.62, green: 0.66, blue: 0.76),
                              end: Color(red: 0.45, green: 0.50, blue: 0.60))
        }
    }
}
