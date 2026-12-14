import Foundation
import IOKit.ps

/// Mac 电池剩余电量。
struct BatteryProvider: QuotaProvider {
    func fetch() async -> [QuotaItem] {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return []
        }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  let battery = Self.item(from: description) else { continue }
            return [battery]
        }
        // 台式机没有电池，就不显示这一环。
        return []
    }

    static func item(from description: [String: Any]) -> QuotaItem? {
        guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { return nil }
        let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
        let maximum = description[kIOPSMaxCapacityKey] as? Int ?? 100
        let charging = description[kIOPSIsChargingKey] as? Bool ?? false
        return QuotaItem(id: "mac.battery", title: "Mac", symbolName: "laptopcomputer",
                         remainingPercent: maximum > 0 ? Double(current) / Double(maximum) * 100 : nil,
                         note: charging ? "充电中" : nil)
    }
}
