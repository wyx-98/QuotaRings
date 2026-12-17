import AppIntents
import SwiftUI
import WidgetKit

/// 一格的颜色：环、图标、百分比底色都由软件配色决定，剩余不足 25% 时整体转红。
struct RingStyle {
    let item: SnapshotItem

    var tint: WidgetTint { WidgetTint.forID(item.id) }

    var isError: Bool { !item.hasData && item.error != nil }
    private var amber: Color { Color(red: 1.00, green: 0.72, blue: 0.32) }

    var isLow: Bool {
        guard !item.neutral, let remaining = item.remaining else { return false }
        return remaining < 25
    }

    var gradient: LinearGradient {
        guard item.hasData else {
            return LinearGradient(colors: [.clear, .clear], startPoint: .top, endPoint: .bottom)
        }
        if isLow {
            return LinearGradient(colors: [Color(red: 1.00, green: 0.44, blue: 0.38),
                                           Color(red: 0.96, green: 0.22, blue: 0.30)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        return tint.gradient
    }

    var track: Color {
        if isError { return amber.opacity(0.40) }
        guard item.hasData else { return .white.opacity(0.10) }
        return isLow ? Color(red: 1.00, green: 0.27, blue: 0.23).opacity(0.30)
                     : tint.solid.opacity(0.20)
    }

    var icon: Color {
        if isError { return amber }
        guard item.hasData else { return .white.opacity(0.35) }
        return isLow ? Color(red: 1.00, green: 0.52, blue: 0.46) : tint.solid
    }

    var percent: Color {
        if isError { return amber }
        guard item.hasData else { return .white.opacity(0.40) }
        return isLow ? Color(red: 1.00, green: 0.58, blue: 0.52) : .white
    }

    var capsule: Color {
        if isError { return amber.opacity(0.18) }
        guard item.hasData else { return .white.opacity(0.08) }
        return isLow ? Color(red: 1.00, green: 0.27, blue: 0.23).opacity(0.24)
                     : tint.solid.opacity(0.20)
    }
}

/// 单个圆环：外圈是剩余比例，中间写窗口标签（5h / 周），没有窗口概念的用图标。
struct RingGlyph: View {
    let item: SnapshotItem
    let ringSize: CGFloat

    private var style: RingStyle { RingStyle(item: item) }
    private var lineWidth: CGFloat { max(2.5, ringSize * 0.13) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(style.track, lineWidth: lineWidth)
            if item.neutral && item.hasData {
                Circle()
                    .stroke(style.gradient, lineWidth: lineWidth)
            } else if let remaining = item.remaining, remaining > 0.5 {
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(remaining / 100, 0), 1)))
                    .stroke(style.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            center
        }
        .frame(width: ringSize, height: ringSize)
    }

    @ViewBuilder
    private var center: some View {
        if style.isError {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: ringSize * 0.42))
                .foregroundStyle(style.icon)
                .accessibilityLabel(Text(item.error ?? "取数失败"))
        } else if let label = item.centerLabel {
            Text(label)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .font(.system(size: max(7.5, ringSize * 0.31), weight: .semibold, design: .rounded))
                .foregroundStyle(style.icon)
        } else {
            Image(systemName: item.symbol)
                .font(.system(size: ringSize * 0.36, weight: .semibold))
                .foregroundStyle(style.icon)
        }
    }
}

/// 列里的一格：环 + 百分比胶囊 + 重置倒计时。
struct RingColumnCell: View {
    let item: SnapshotItem
    let ringSize: CGFloat
    let showsCountdown: Bool
    var spacing: CGFloat = 2
    var now: Date = Date()

    private var style: RingStyle { RingStyle(item: item) }
    /// 环越小，胶囊越窄，避免把一列撑宽。
    private var capsulePadding: CGFloat { ringSize >= 34 ? 5 : 3 }
    private var percentFontSize: CGFloat { Self.percentFontSize(for: ringSize) }
    private var subTextFontSize: CGFloat { Self.subTextFontSize(for: ringSize) }
    private var capsuleHeight: CGFloat { Self.capsuleHeight(for: ringSize) }
    private var subTextHeight: CGFloat { Self.subTextHeight(for: ringSize) }

    static func percentFontSize(for ringSize: CGFloat) -> CGFloat {
        min(max(9, ringSize * 0.32), 11.5)
    }

    static func subTextFontSize(for ringSize: CGFloat) -> CGFloat {
        max(7, ringSize * 0.24)
    }

    /// 固定胶囊和副标题高度，避免字体缩放或副标题为空时引发跨列错位。
    static func capsuleHeight(for ringSize: CGFloat) -> CGFloat {
        ceil(percentFontSize(for: ringSize) * 1.2) + 2
    }

    static func subTextHeight(for ringSize: CGFloat) -> CGFloat {
        ceil(subTextFontSize(for: ringSize) * 1.35)
    }

    static func height(ringSize: CGFloat, showsCountdown: Bool, spacing: CGFloat) -> CGFloat {
        let base = ringSize + spacing + capsuleHeight(for: ringSize)
        return showsCountdown ? base + spacing + subTextHeight(for: ringSize) : base
    }

    var body: some View {
        VStack(spacing: spacing) {
            RingGlyph(item: item, ringSize: ringSize)

            Text(item.percentText)
                .font(.system(size: percentFontSize, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(style.percent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, capsulePadding)
                .frame(height: capsuleHeight)
                .background(Capsule().fill(style.capsule))

            if showsCountdown {
                let subText = item.subText(at: now)
                Text(subText)
                    .font(.system(size: subTextFontSize, weight: .regular, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 1)
                    .frame(height: subTextHeight)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// 一家软件占一列：列头是软件名，下面固定为 5h（上槽）和 周（下槽）双行网格；
/// 无窗口概念的单环项（电量、余额等）在双槽之间垂直居中。
struct SoftwareColumn: View {
    let key: String
    let items: [SnapshotItem]
    let ringSize: CGFloat
    let showsCountdown: Bool
    /// 小号列太窄，列头只留软件名，颜色已经能区分。
    var showsHeaderIcon: Bool = true
    var headerSpacing: CGFloat = 3
    var cellSpacing: CGFloat = 2
    var slotSpacing: CGFloat = 2
    var now: Date = Date()

    private var tint: WidgetTint { WidgetTint.forID(items.first?.id ?? key) }
    private var headerFontSize: CGFloat { min(max(7.5, ringSize * 0.285), 9) }
    private var headerIconSize: CGFloat { min(max(7, ringSize * 0.25), 8) }
    private var headerHeight: CGFloat { ceil(headerFontSize * 1.35) }
    private var headerHorizontalPadding: CGFloat { 2 }

    private var topItem: SnapshotItem? {
        if items.count >= 2 { return items[0] }
        guard let first = items.first, QuotaCatalog.rank(first.id) == 0 else { return nil }
        return first
    }

    private var bottomItem: SnapshotItem? {
        if items.count >= 2 { return items[1] }
        guard let first = items.first, QuotaCatalog.rank(first.id) == 1 else { return nil }
        return first
    }

    private var centeredItem: SnapshotItem? {
        guard items.count == 1, let first = items.first, QuotaCatalog.rank(first.id) == 2 else { return nil }
        return first
    }

    var body: some View {
        VStack(spacing: headerSpacing) {
            header
            ZStack {
                VStack(spacing: slotSpacing) {
                    slot(topItem)
                    slot(bottomItem)
                }
                if let centeredItem {
                    RingColumnCell(item: centeredItem,
                                   ringSize: ringSize,
                                   showsCountdown: showsCountdown,
                                   spacing: cellSpacing,
                                   now: now)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func slot(_ item: SnapshotItem?) -> some View {
        Group {
            if let item {
                RingColumnCell(item: item,
                               ringSize: ringSize,
                               showsCountdown: showsCountdown,
                               spacing: cellSpacing,
                               now: now)
            } else {
                Color.clear
                    .frame(height: RingColumnCell.height(ringSize: ringSize,
                                                         showsCountdown: showsCountdown,
                                                         spacing: cellSpacing))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 2) {
            if showsHeaderIcon {
                Image(systemName: QuotaCatalog.softwareSymbol(for: key))
                    .font(.system(size: headerIconSize, weight: .semibold))
            }
            Text(QuotaCatalog.softwareName(for: key))
                .font(.system(size: headerFontSize, weight: .semibold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .foregroundStyle(tint.solid)
        .padding(.horizontal, headerHorizontalPadding)
        .frame(maxWidth: .infinity, minHeight: headerHeight, maxHeight: headerHeight)
    }
}

/// 右下角的圆形刷新按钮：按下后由小组件发请求，应用立刻重新取数。
struct RefreshButton: View {
    var body: some View {
        Button(intent: RefreshQuotaIntent()) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.88))
                .frame(width: 18, height: 18)
                .background(Circle().fill(.white.opacity(0.16)))
        }
        .buttonStyle(.plain)
    }
}

struct WidgetFooter: View {
    let generatedAt: Date
    var now: Date = Date()

    var isOld: Bool { now.timeIntervalSince(generatedAt) > 15 * 60 }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isOld ? "exclamationmark.circle.fill" : "clock")
                .font(.system(size: 8, weight: .semibold))
            Text(isOld ? "数据较旧 · \(WidgetFormat.clock(generatedAt))"
                       : "更新于 \(WidgetFormat.clock(generatedAt))")
                .font(.system(size: 8.5, weight: .medium, design: .rounded))
            Spacer(minLength: 0)
            RefreshButton()
        }
        .foregroundStyle(isOld ? Color(red: 1.00, green: 0.72, blue: 0.32) : .white.opacity(0.50))
    }
}

struct QuotaRingsWidgetView: View {
    @Environment(\.widgetFamily) private var environmentFamily
    let snapshot: Snapshot
    /// 仅供离线预览渲染使用；真实小组件里留空，走环境里的尺寸。
    var previewFamily: WidgetFamily?
    var now: Date = Date()

    private var family: WidgetFamily { previewFamily ?? environmentFamily }

    var columns: [(key: String, items: [SnapshotItem])] {
        let groups = QuotaCatalog.grouped(snapshot.items, softwareOrder: snapshot.softwareOrder)
        guard family == .systemSmall, groups.count > 4 else { return groups }
        if snapshot.softwareOrder?.isEmpty == false { return Array(groups.prefix(4)) }
        let preferred = QuotaCatalog.smallSoftware.compactMap { key in
            groups.first { $0.key == key }
        }
        let rest = groups.filter { !QuotaCatalog.smallSoftware.contains($0.key) }
        return Array((preferred + rest).prefix(4))
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(WidgetSurface(preview: previewFamily != nil))
    }

    @ViewBuilder
    private var content: some View {
        if snapshot.isEmptySnapshot || columns.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
                Text("暂无数据")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
                Text("请保持「额度圆环」在后台运行")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
                    .multilineTextAlignment(.center)
                RefreshButton()
                    .padding(.top, 2)
            }
            .padding(12)
        } else {
            VStack(spacing: outerSpacing) {
                ForEach(columnRows.indices, id: \.self) { index in
                    row(columnRows[index])
                }
                WidgetFooter(generatedAt: snapshot.generatedAt, now: now)
            }
            .padding(contentInsets)
        }
    }

    /// 大号一行放四家，排成两行；小号和中号一行放完。
    private var columnRows: [[(key: String, items: [SnapshotItem])]] {
        guard family == .systemLarge else { return [columns] }
        return stride(from: 0, to: columns.count, by: 4).map {
            Array(columns[$0..<min($0 + 4, columns.count)])
        }
    }

    /// 大号按四列定宽，凑不满的一行居中而不是靠左。
    private var fixedColumnWidth: CGFloat? { family == .systemLarge ? 80 : nil }

    private func row(_ row: [(key: String, items: [SnapshotItem])]) -> some View {
        HStack(spacing: 0) {
            if fixedColumnWidth != nil { Spacer(minLength: 0) }
            ForEach(row, id: \.key) { column in
                SoftwareColumn(key: column.key,
                               items: column.items,
                               ringSize: ringSize,
                               showsCountdown: showsCountdown,
                               showsHeaderIcon: family != .systemSmall,
                               headerSpacing: headerSpacing,
                               cellSpacing: cellSpacing,
                               slotSpacing: slotSpacing,
                               now: now)
                    .frame(width: fixedColumnWidth)
            }
            if fixedColumnWidth != nil { Spacer(minLength: 0) }
        }
    }

    /// 三种尺寸都按系统给的真实画布排版：小 164×164、中 344×164、大 344×344。
    private var ringSize: CGFloat {
        switch family {
        case .systemSmall: return 28
        case .systemMedium: return 28
        default: return 34
        }
    }

    /// 小号太挤，只放环和百分比；中号、大号带重置倒计时。
    private var showsCountdown: Bool { family != .systemSmall }

    private var contentInsets: EdgeInsets {
        switch family {
        case .systemSmall: return EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        case .systemMedium: return EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10)
        default: return EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        }
    }

    private var outerSpacing: CGFloat {
        switch family {
        case .systemMedium: return 3
        case .systemLarge: return 6
        default: return 4
        }
    }

    private var headerSpacing: CGFloat {
        family == .systemMedium ? 2 : 3
    }

    private var cellSpacing: CGFloat {
        family == .systemLarge ? 1.5 : 2
    }

    private var slotSpacing: CGFloat {
        switch family {
        case .systemSmall: return 4
        case .systemMedium: return 2
        default: return 3
        }
    }
}

/// 真实小组件必须用 containerBackground；离线预览时环境里没有小组件上下文，改用普通背景。
private struct WidgetSurface: ViewModifier {
    let preview: Bool

    private var background: some View {
        LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.13),
                                Color(red: 0.11, green: 0.08, blue: 0.16)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    func body(content: Content) -> some View {
        if preview {
            content.background(background)
        } else {
            content.containerBackground(for: .widget) { background }
        }
    }
}
