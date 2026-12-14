import Foundation

typealias QuotaItem = SnapshotItem

// 保留数据源构造参数和命令行自检使用的属性名。
extension SnapshotItem {
    init(id: String,
         title: String,
         symbolName: String,
         remainingPercent: Double? = nil,
         resetDate: Date? = nil,
         note: String? = nil,
         error: String? = nil,
         valueText: String? = nil,
         isNeutral: Bool = false,
         windowLabel: String? = nil) {
        self.init(id: id, title: title, symbol: symbolName, remaining: remainingPercent,
                  resetsAt: resetDate, note: note, error: error, valueText: valueText,
                  neutral: isNeutral, windowLabel: windowLabel)
    }

    var remainingPercent: Double? { remaining }
    var resetDate: Date? { resetsAt }
    var isNeutral: Bool { neutral }
}

protocol QuotaProvider: Sendable {
    func fetch() async -> [QuotaItem]
}
