import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum Theme {
    // 品牌色走动态色：浅色用原色调，深色下提亮并略降饱和，
    // 保证 5% 微染与彩色小字在深灰面板上不发闷、对比度够看。
    static let qoder = adaptive(light: (0.20, 0.49, 0.98), dark: (0.38, 0.62, 1.00))
    static let workbuddy = adaptive(light: (0.10, 0.68, 0.42), dark: (0.24, 0.82, 0.56))
    static let codex = adaptive(light: (0.55, 0.36, 0.95), dark: (0.70, 0.55, 1.00))
    static let claude = adaptive(light: (0.85, 0.47, 0.34), dark: (0.96, 0.62, 0.50))
    static let trae = adaptive(light: (0.00, 0.70, 0.95), dark: (0.30, 0.82, 1.00))

    // 三种语义色色相互不重叠：危险红 / 临近耗尽橙 / 今日待领取靛蓝。
    // 待领取原来复用 systemOrange，和低额度告警同一色相，扫视时分不出来。
    static let warning = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)
    static let claim = Color(nsColor: .systemIndigo)

    private static func adaptive(
        light: (red: Double, green: Double, blue: Double),
        dark: (red: Double, green: Double, blue: Double)
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let rgb = isDark ? dark : light
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
    }
}

enum Token {
    static let radiusCard: CGFloat = 12
    static let radiusControl: CGFloat = 8

    static let spaceTight: CGFloat = 6
    static let spaceRow: CGFloat = 8
    static let spaceCard: CGFloat = 12
    /// 区块之间（标题 / 摘要 / 卡片组 / 周汇总 / 快捷栏 / 设置）比卡片内部更松一档，层级才立得住。
    static let spaceSection: CGFloat = 16
    static let spacePanel: CGFloat = 14

    static let panelWidth: CGFloat = 382

    static let value = Font.system(size: 24, weight: .semibold)
    static let title = Font.system(size: 13, weight: .semibold)
    static let body = Font.system(size: 12, weight: .medium)
    static let label = Font.system(size: 12, weight: .medium)
    static let meta = Font.system(size: 11)
    static let caption = Font.system(size: 11)

    /// 卡片底走「磨砂面板」而不是灰色蒙版：压在冷色波形上不会发灰，边界也更干净。
    static let cardFill = Color(nsColor: .controlBackgroundColor).opacity(0.72)
    /// 次级容器（设置区等）用更弱的一层，和数据卡片拉出层级。
    static let insetPanelFill = Color(nsColor: .controlBackgroundColor).opacity(0.45)
    static let cardStroke = Color(nsColor: .separatorColor)
    static let insetFill = Color.primary.opacity(0.04)
    static let hairline: CGFloat = 0.5
    static let detailMinHeight: CGFloat = 72
}

extension View {
    /// 数据卡片：磨砂底 + 可选品牌色微染 + 发丝描边；borderTint 用于低余量告警。
    func cardSurface(tint: Color? = nil, borderTint: Color? = nil) -> some View {
        background(
            ZStack {
                RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                    .fill(Token.cardFill)
                if let tint {
                    RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                        .fill(tint.opacity(0.05))
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                    .strokeBorder(
                        borderTint?.opacity(0.7) ?? Color.primary.opacity(0.16),
                        lineWidth: 0.75
                    )
            )
        )
    }

    /// 次级容器：同一材质但更轻，且不抢主卡片的层级。
    func insetSurface() -> some View {
        background(
            RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                .fill(Token.insetPanelFill)
                .overlay(
                    RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                        .strokeBorder(Token.cardStroke.opacity(0.35), lineWidth: Token.hairline)
                )
        )
    }

    /// 文字按钮的最小点击区域：11pt 文字只有字形那么大，撑到 28pt 高再点才不挑位置。
    func hitTarget(minHeight: CGFloat = 28) -> some View {
        frame(minHeight: minHeight)
            .contentShape(Rectangle())
    }
}

enum Format {
    /// 按小数位预建的 formatter：视图重绘时只读，不在调用里改共享实例的状态。
    private static let decimals: [NumberFormatter] = {
        (0...6).map { digits in
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.maximumFractionDigits = digits
            formatter.minimumFractionDigits = 0
            return formatter
        }
    }()

    static func credits(_ value: Double?, digits: Int = 0) -> String {
        guard let value, value.isFinite else { return "--" }
        let clamped = min(max(digits, 0), decimals.count - 1)
        return decimals[clamped].string(from: NSNumber(value: value))
            ?? String(format: "%.\(digits)f", value)
    }

    static func compact(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--" }
        if abs(value) >= 1000 {
            return String(format: "%.1fk", value / 1000)
        }
        if value.rounded() == value {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }

    static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--" }
        return "\(Int(value.rounded()))%"
    }

    /// 今日消耗这类小数值：不足 10% 时保留一位小数，否则取整，避免 0.4% 被显示成 0%。
    static func percentDetailed(_ value: Double?) -> String {
        guard let value, value > 0, value < 10 else { return percent(value) }
        return String(format: "%.1f%%", value)
    }

    static func ago(_ date: Date?) -> String {
        guard let date else { return L("从未") }
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 60 { return L("刚刚") }
        if seconds < 3600 { return L("%@ 分钟前", Int(seconds / 60)) }
        if seconds < 86400 { return L("%@ 小时前", Int(seconds / 3600)) }
        return L("%@ 天前", Int(seconds / 86400))
    }

    static func window(_ minutes: Int?) -> String {
        window(minutes ?? 0)
    }

    static func window(_ minutes: Int) -> String {
        if minutes <= 0 { return L("额度") }
        if minutes == 43200 { return L("月度") }
        if minutes % 43200 == 0 { return L("%@ 月", minutes / 43200) }
        if minutes % 10080 == 0 { return L("%@ 周", minutes / 10080) }
        if minutes % 1440 == 0 { return L("%@ 天", minutes / 1440) }
        if minutes % 60 == 0 { return L("%@ 小时", minutes / 60) }
        return L("%@ 分钟", minutes)
    }

    /// 预建的两套重置时间格式：同年省略年份、跨年补上，避免每次重绘都新建 DateFormatter。
    private static let resetSameYear: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private static let resetOtherYear: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter
    }()

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static let monthDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M/d"
        return formatter
    }()

    static func reset(_ epoch: Int?) -> String {
        guard let epoch, epoch > 0 else { return "--" }
        let date = Date(timeIntervalSince1970: TimeInterval(epoch))
        let sameYear = Calendar.current.component(.year, from: date) == Calendar.current.component(.year, from: Date())
        return (sameYear ? resetSameYear : resetOtherYear).string(from: date)
    }

    static func time(_ date: Date?) -> String {
        guard let date else { return "--" }
        return clock.string(from: date)
    }

    static func monthDay(_ date: Date) -> String {
        monthDay.string(from: date)
    }

    static func plan(_ plan: String?) -> String? {
        guard let plan, !plan.isEmpty, plan != "unknown" else { return nil }
        if plan == plan.lowercased() {
            return plan.capitalized
        }
        return plan
    }
}

/// 设置区 chip 的流式布局：每个小块按文字宽度收缩，放不下才换行；
/// 横向与纵向间隔恒定为 spacing，不会出现某两块挤在一起、某两块又离得远。
@available(macOS 13.0, *)
struct ChipFlow: Layout {
    var spacing: CGFloat = Token.spaceTight

    struct Row {
        var items: [(index: Int, width: CGFloat, height: CGFloat)] = []
        var totalWidth: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let rows = arrange(maxWidth: maxWidth, subviews: subviews)
        let width = rows.map { $0.totalWidth }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: min(width, maxWidth), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let rows = arrange(maxWidth: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in rows {
            var x = bounds.minX
            for item in row.items {
                let size = subviews[item.index].sizeThatFits(.unspecified)
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += item.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !current.items.isEmpty, current.totalWidth + spacing + size.width > maxWidth {
                rows.append(current)
                current = Row()
            }
            if !current.items.isEmpty {
                current.totalWidth += spacing
            }
            current.totalWidth += size.width
            current.height = max(current.height, size.height)
            current.items.append((index: index, width: size.width, height: size.height))
        }
        if !current.items.isEmpty { rows.append(current) }
        return rows
    }
}

struct UsageBar: View {
    let label: String
    let detail: String
    let fraction: Double
    let tint: Color
    var lowThreshold: Double? = nil

    private var normalized: Double {
        min(max(fraction.isFinite ? fraction : 0, 0), 1)
    }

    /// 剩余低于预警阈值：进度条与数值自动转告警橙，不用点开通知也能看出谁快用完。
    private var isLow: Bool {
        guard let lowThreshold else { return false }
        return (1 - normalized) * 100 <= lowThreshold
    }

    private var effectiveTint: Color { isLow ? Theme.warning : tint }

    var body: some View {
        VStack(alignment: .leading, spacing: Token.spaceTight - 2) {
            HStack(spacing: 8) {
                Text(label)
                    .font(Token.label)
                Spacer(minLength: 8)
                Text(detail)
                    .font(Token.meta)
                    .foregroundStyle(isLow ? Theme.warning : Color.secondary)
                    .lineLimit(1)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12))
                    Capsule().fill(effectiveTint).frame(width: max(3, geometry.size.width * normalized))
                }
            }
            .frame(height: 6)
            .animation(.easeOut(duration: 0.25), value: normalized)
        }
        // 进度条本身画不出语义：整条合并成一个元素，朗读「标签 + 数值 + 剩余百分比」。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(L("%@，剩余 %@%", detail, Int((normalized * 100).rounded())))
    }
}

struct Sparkline: View {
    let values: [Double]
    let tint: Color
    var days: Int = UsageAnalytics.chartDays

    var body: some View {
        GeometryReader { geometry in
            let points = self.points(in: geometry.size)
            ZStack(alignment: .topLeading) {
                baseline(in: geometry.size)
                if points.count >= 2, let last = points.last {
                    areaPath(points: points, height: geometry.size.height)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.18), tint.opacity(0.02)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    linePath(points: points)
                        .stroke(
                            tint,
                            style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round)
                        )
                    todayMarker(in: geometry.size)
                    Circle()
                        .fill(tint)
                        .frame(width: 3, height: 3)
                        .position(last)
                } else {
                    Capsule()
                        .fill(Color.primary.opacity(0.12))
                        .frame(height: 2)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .accessibilityLabel(L("近 %@ 天剩余趋势，虚线为今日起点", days))
    }

    private func baseline(in size: CGSize) -> Path {
        var path = Path()
        guard size.width > 0, size.height > 0 else { return path }
        path.move(to: CGPoint(x: 0, y: size.height - Token.hairline))
        path.addLine(to: CGPoint(x: size.width, y: size.height - Token.hairline))
        return path
    }

    private func todayMarker(in size: CGSize) -> some View {
        Path { path in
            let x = size.width * todayFraction
            path.move(to: CGPoint(x: x, y: 1))
            path.addLine(to: CGPoint(x: x, y: size.height - 1))
        }
        .stroke(
            Color(nsColor: .secondaryLabelColor).opacity(0.6),
            style: StrokeStyle(lineWidth: Token.hairline, dash: [1.5, 1.5])
        )
    }

    private var todayFraction: CGFloat {
        let now = Date()
        let span = TimeInterval(max(1, days)) * 86400
        let chartStart = now.addingTimeInterval(-span)
        let startOfToday = Calendar.current.startOfDay(for: now)
        let raw = startOfToday.timeIntervalSince(chartStart) / max(span, 1)
        return min(max(CGFloat(raw), 0), 1)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        guard values.count >= 2, size.width > 0, size.height > 0 else { return [] }
        let minimum = values.min() ?? 0
        let maximum = values.max() ?? 0
        let padding = max(1.0, (maximum - minimum) * 0.08)
        let low = max(0, minimum - padding)
        let high = maximum + padding
        let span = max(high - low, padding)
        return values.enumerated().map { index, value in
            let x = size.width * CGFloat(index) / CGFloat(values.count - 1)
            let normalized = (value - low) / span
            let y = size.height - CGFloat(normalized) * max(1, size.height - 3) - 1.5
            return CGPoint(x: x, y: min(max(y, 1), size.height - 1))
        }
    }

    private func linePath(points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        return path
    }

    private func areaPath(points: [CGPoint], height: CGFloat) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: CGPoint(x: first.x, y: height))
        path.addLine(to: first)
        for point in points.dropFirst() {
            path.addLine(to: point)
        }
        path.addLine(to: CGPoint(x: last.x, y: height))
        path.closeSubpath()
        return path
    }
}

struct ProviderLink {
    let title: String
    let icon: String
    let help: String
    let action: (() -> Void)?
}

struct ProviderCard<Detail: View>: View {
    let title: String
    let subtitle: String
    let icon: String
    let color: Color
    /// 低余量时只把边框和微染换成告警色，不做整卡上色。
    let isLow: Bool
    let plan: String?
    let value: String
    let valueCaption: String
    let secondaryValue: String?
    let status: String?
    /// 错误卡里的「怎么办」：一句话建议配一个可执行动作，和红字错误同一态出现。
    let advice: ErrorAdvisor.Advice?
    let adviceAction: (() -> Void)?
    /// 这家对当前账号不适用时的说明（按 API 计费等）：中性灰底，不是红字错误。
    let note: String?
    /// 还没采到任何数据（等待首次采集）的紧凑空态：不保留固定明细高度，卡片不空一大块。
    let isEmpty: Bool
    let footer: String
    let links: [ProviderLink]
    let compact: Bool
    /// 非空时在卡片右上角画一个抓手，拖动它交换卡片顺序。
    let dragPayload: (() -> NSItemProvider)?
    /// 双击卡片空白处触发的动作（打开对应客户端）；nil 时卡片不响应双击。
    let onDoubleClick: (() -> Void)?
    /// 有双击动作时在卡片上给出的悬停提示，负责「双击可打开」的可发现性。
    let doubleClickHint: String?
    let detail: Detail

    init(
        title: String,
        subtitle: String,
        icon: String,
        color: Color,
        isLow: Bool = false,
        plan: String? = nil,
        value: String,
        valueCaption: String,
        secondaryValue: String? = nil,
        status: String? = nil,
        advice: ErrorAdvisor.Advice? = nil,
        adviceAction: (() -> Void)? = nil,
        note: String? = nil,
        isEmpty: Bool = false,
        footer: String,
        links: [ProviderLink] = [],
        compact: Bool = false,
        dragPayload: (() -> NSItemProvider)? = nil,
        onDoubleClick: (() -> Void)? = nil,
        doubleClickHint: String? = nil,
        @ViewBuilder detail: () -> Detail
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.color = color
        self.isLow = isLow
        self.plan = plan
        self.value = value
        self.valueCaption = valueCaption
        self.secondaryValue = secondaryValue
        self.status = status
        self.advice = advice
        self.adviceAction = adviceAction
        self.note = note
        self.isEmpty = isEmpty
        self.footer = footer
        self.links = links
        self.compact = compact
        self.dragPayload = dragPayload
        self.onDoubleClick = onDoubleClick
        self.doubleClickHint = doubleClickHint
        self.detail = detail()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? Token.spaceTight + 2 : Token.spaceRow) {
            HStack(spacing: Token.spaceRow) {
                RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                    .fill(color.opacity(0.14))
                    .frame(width: 28, height: 28)
                    .overlay {
                        Image(systemName: icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(color)
                    }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(Token.title)
                    if !compact {
                        Text(subtitle)
                            .font(Token.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: Token.spaceRow)
                if let dragPayload {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 12, height: 22)
                        .contentShape(Rectangle())
                    .onDrag { dragPayload() }
                    .help(L("按住上下拖动改变卡片顺序；也可以在卡片上右键选择上移或下移，或选中卡片后按 ⌥↑ / ⌥↓"))
                }
                if let plan {
                    Text(plan)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Token.insetFill))
                        .foregroundStyle(.secondary)
                } else {
                    Color.clear.frame(width: 24, height: 1)
                }
            }
            .frame(height: 28)

            HStack(alignment: .firstTextBaseline, spacing: Token.spaceTight) {
                Text(value)
                    .font(Token.value)
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let secondaryValue {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Image(systemName: "arrow.down.right")
                            .font(.system(size: 11, weight: .semibold))
                        Text(L("今日 %@", secondaryValue))
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help(L("今日为今天 0 点至今、昨天为昨天整天的消耗，按本机历史采样估算；领取或重置带来的增加不计入消耗"))
                }
                Spacer(minLength: Token.spaceTight)
                Text(valueCaption)
                    .font(Token.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .multilineTextAlignment(.trailing)
            }
            .frame(minHeight: 27)

            VStack(alignment: .leading, spacing: Token.spaceTight) {
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: compact || status != nil || isEmpty ? 0 : Token.detailMinHeight, alignment: .top)

            if let status {
                HStack(alignment: .top, spacing: Token.spaceTight - 2) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text(status)
                        .font(Token.meta)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.warning)
                .padding(.horizontal, Token.spaceTight)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                        .fill(Theme.warning.opacity(0.10))
                )
                .help(status)
            }

            if let advice, let adviceAction {
                HStack(alignment: .firstTextBaseline, spacing: Token.spaceTight - 2) {
                    Image(systemName: "lightbulb")
                        .font(.system(size: 10))
                    Text(advice.hint)
                        .font(Token.meta)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: Token.spaceTight)
                    Button {
                        adviceAction()
                    } label: {
                        Text(advice.title)
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().strokeBorder(Theme.warning.opacity(0.6), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("下一步：%@", advice.title))
                    .accessibilityHint(advice.hint)
                }
                .foregroundStyle(Theme.warning)
                .padding(.horizontal, Token.spaceTight)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                        .fill(Theme.warning.opacity(0.06))
                )
                .accessibilityElement(children: .contain)
            }

            if let note {
                HStack(alignment: .top, spacing: Token.spaceTight - 2) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                    Text(note)
                        .font(Token.meta)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, Token.spaceTight)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                        .fill(Token.insetFill)
                )
                .help(note)
            }

            if compact {
                if !links.isEmpty {
                    linksRow
                }
            } else {
                Divider()
                    .overlay(Color(nsColor: .separatorColor).opacity(0.5))
                HStack(spacing: Token.spaceRow) {
                    Text(footer)
                        .font(Token.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    Spacer(minLength: Token.spaceTight)
                    linksRow
                }
                .frame(height: 20)
            }
        }
        .padding(compact ? Token.spaceTight + 4 : Token.spaceCard)
        .cardSurface(
            tint: isLow ? Theme.warning : color,
            borderTint: isLow ? Theme.warning : nil
        )
        .contentShape(RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous))
        .modifier(DoubleClickOpen(action: onDoubleClick, hint: doubleClickHint))
    }

    private var linksRow: some View {
        HStack(spacing: Token.spaceRow) {
            ForEach(Array(links.enumerated()), id: \.offset) { _, link in
                Button {
                    link.action?()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: link.icon)
                            .font(.system(size: 10, weight: .semibold))
                        Text(link.title)
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                            .fill(Color.clear)
                    )
                }
                .buttonStyle(.plain)
                .disabled(link.action == nil)
                .help(link.help)
            }
        }
        .frame(height: 20)
    }
}

/// 双击卡片打开对应客户端：只有给了动作才挂双击手势，避免无动作的卡片凭空吞掉点击；
/// 有动作时再附一条悬停提示，负责「双击可打开」的可发现性。
private struct DoubleClickOpen: ViewModifier {
    let action: (() -> Void)?
    let hint: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let action {
            if let hint {
                content.onTapGesture(count: 2, perform: action).help(hint)
            } else {
                content.onTapGesture(count: 2, perform: action)
            }
        } else {
            content
        }
    }
}

/// 面板密度三档。常规给全部细节，简单只留主用量与今日消耗，极简一行一家只看数字。
enum PanelDensity: String, CaseIterable, Identifiable {
    case full
    case simple
    case minimal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .full: return L("常规")
        case .simple: return L("简单")
        case .minimal: return L("极简")
        }
    }

    var help: String {
        switch self {
        case .full: return L("常规模式：进度条、洞察、耗尽预测与更新时间全部显示")
        case .simple: return L("简单模式：各平台只显示主要用量与今日消耗，隐藏预测与更新时间")
        case .minimal: return L("极简模式：一家一行，只显示色点、名称、数值与口径")
        }
    }

    /// 1.8.0 之前只有 ui.simpleMode 一个布尔，没有 ui.density 时按它迁移。
    static func stored(raw: String?, legacySimple: Bool?) -> PanelDensity {
        if let raw, let value = PanelDensity(rawValue: raw) { return value }
        return legacySimple == true ? .simple : .full
    }
}

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case classic
    case compact
    case bars

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return L("数字")
        case .compact: return L("紧凑")
        case .bars: return L("条形")
        }
    }

    var sample: String {
        switch self {
        case .classic: return "Q 1,870   W 1,208   C 58%"
        case .compact: return "Q1.9k W1.2k C58%"
        case .bars: return L("条形 + 72% 40% 58%")
        }
    }
}

/// 菜单栏上单个平台的展示数据：三种样式共用同一份，隐藏开关也在这里生效。
struct MenuBarMetric {
    let letter: String
    let value: String
    let compact: String
    let percent: String
    /// 今日消耗，与 value 同口径（积分平台是积分数，百分比平台是百分点）；样本不足时为 nil。
    let today: String?
    let todayCompact: String?
    let fraction: Double?
    let tint: Color
}

/// 菜单栏文案的组合规则，单独抽出来便于回归测试。
enum MenuBarText {
    /// 按字符数估算宽度，测试和没有字体环境时用；应用侧传入按菜单栏字体实测的宽度。
    static func estimatedWidth(_ text: String) -> CGFloat { CGFloat(text.count) }

    /// 每个平台占位到「剩余」与「今日」两拍里较宽的一拍，多出来的空格按左右半分（字母钉在组左端，
    /// 数值在组内居中）：`Q 2,649` 换成 `Q ↓139  ` 时后面的平台不左右跳，整行宽度也不呼吸
    /// （菜单栏项靠右对齐，行宽一变整串文字就平移）。字符版按整数个空格取整，两拍仍可能差
    /// 半个空格；应用侧用 `compose(_:style:showsToday:font:)` 做逐像素等宽。
    static func compose(
        _ metrics: [MenuBarMetric],
        style: MenuBarStyle,
        showsToday: Bool,
        widthOf: (String) -> CGFloat = estimatedWidth
    ) -> String {
        guard !metrics.isEmpty else { return "AI" }
        let baseline = metrics.map { segment(for: $0, style: style, showsToday: false) }
        let rolled = metrics.map { segment(for: $0, style: style, showsToday: true) }
        let current = showsToday ? rolled : baseline
        let slots = zip(baseline, rolled).map { max(widthOf($0.lead + $0.value), widthOf($1.lead + $1.value)) }
        let separator = style == .classic ? "   " : " "
        let separatorWidth = widthOf(separator)
        let spaceWidth = max(widthOf(" "), 0.0001)
        var line = ""
        var cursor: CGFloat = 0
        var ideal: CGFloat = 0
        for (index, part) in current.enumerated() {
            if index > 0 {
                line += separator
                cursor += separatorWidth
                ideal += separatorWidth
            }
            ideal += slots[index]
            let text = part.lead + part.value
            let fill = max(0, Int(((ideal - cursor - widthOf(text)) / spaceWidth).rounded()))
            let head = fill / 2
            let tail = String(repeating: " ", count: fill - head)
            let padded = part.lead + String(repeating: " ", count: head) + part.value + tail
            line += padded
            cursor += widthOf(padded)
        }
        return line
    }

    /// 应用侧的逐像素等宽版：每个平台精确占 `slots[index]` 的实测宽度，空格只能整颗补，
    /// 不足一颗的零头用 kern 加在最后一颗空格上（不足一颗时给负 kern 收缩），两拍总宽逐像素一致。
    static func compose(
        _ metrics: [MenuBarMetric],
        style: MenuBarStyle,
        showsToday: Bool,
        font: NSFont
    ) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        func measure(_ text: String) -> CGFloat {
            NSAttributedString(string: text, attributes: attributes).size().width
        }
        guard !metrics.isEmpty else { return NSAttributedString(string: "AI", attributes: attributes) }
        let baseline = metrics.map { segment(for: $0, style: style, showsToday: false) }
        let rolled = metrics.map { segment(for: $0, style: style, showsToday: true) }
        let current = showsToday ? rolled : baseline
        let slots = zip(baseline, rolled).map { max(measure($0.lead + $0.value), measure($1.lead + $1.value)) }
        let separator = style == .classic ? "   " : " "
        let space = max(measure(" "), 0.0001)
        let line = NSMutableAttributedString()
        func plainSpaces(_ n: Int) {
            if n > 0 {
                line.append(NSAttributedString(string: String(repeating: " ", count: n), attributes: attributes))
            }
        }
        func spaceWithKern(_ kern: CGFloat) {
            line.append(NSAttributedString(string: " ", attributes: [.font: font, .kern: NSNumber(value: Double(kern))]))
        }
        for (index, part) in current.enumerated() {
            if index > 0 {
                line.append(NSAttributedString(string: separator, attributes: attributes))
            }
            line.append(NSAttributedString(string: part.lead, attributes: attributes))
            let pad = slots[index] - measure(part.lead + part.value)
            if pad >= space {
                let count = Int((pad / space).rounded(.down))
                let head = count / 2
                let tail = count - head
                plainSpaces(head)
                line.append(NSAttributedString(string: part.value, attributes: attributes))
                plainSpaces(tail - 1)
                // 零头补在最后一颗空格上：kern 加在字形之后，整组的实测宽度正好等于槽宽。
                let remainder = pad - CGFloat(count) * space
                if remainder > 0.05 {
                    spaceWithKern(remainder)
                } else {
                    plainSpaces(1)
                }
            } else {
                line.append(NSAttributedString(string: part.value, attributes: attributes))
                // 零头不足一颗空格：一颗空格加负 kern，步进正好等于零头。
                if pad > 0.05 {
                    spaceWithKern(pad - space)
                }
            }
        }
        // 所有段（含末段）都在槽内居中，整串可能以空格+kern 收尾。NSStatusBarButton 在真实
        // 菜单栏里会裁掉尾随空白，被裁的量随两拍不同而变 → 切换时宽度抖动。补一个零宽、非空白
        // 的 U+200B 收尾守卫：它不占宽、也不算空白，既挡住前面的尾随空格被裁，又让两拍逐像素等宽。
        line.append(NSAttributedString(string: "\u{200B}", attributes: attributes))
        return line
    }

    /// 滚动到「今日」时给一个下降标识；拿不到今日数据的平台继续显示剩余，两种含义靠箭头条区分。
    /// lead 与 value 分开返回，补位空格才插得进两者中间。
    private static func segment(
        for metric: MenuBarMetric,
        style: MenuBarStyle,
        showsToday: Bool
    ) -> (lead: String, value: String) {
        switch style {
        case .classic:
            return (lead: "\(metric.letter) ", value: showsToday ? metric.rolledValue : metric.value)
        case .compact:
            return (lead: metric.letter, value: showsToday ? metric.rolledCompact : metric.compact)
        case .bars:
            return (lead: "", value: metric.percent)
        }
    }
}

extension MenuBarMetric {
    var rolledValue: String { today.map { "↓\($0)" } ?? value }
    var rolledCompact: String { todayCompact.map { "↓\($0)" } ?? compact }
}

/// 条形样式左侧的小图：每个平台一列竖条，按品牌色从底部填充剩余比例。
/// 显式给 1x/2x 两种位图，避免菜单栏在 Retina 上放大糊掉。
enum MenuBarGlyph {
    static let size = NSSize(width: 15, height: 12)

    static func bars(_ metrics: [MenuBarMetric], dimmed: Bool) -> NSImage {
        let image = NSImage(size: size)
        for scale in [CGFloat(2), 1] {
            guard let rep = bitmap(metrics, dimmed: dimmed, scale: scale) else { continue }
            image.addRepresentation(rep)
        }
        return image
    }

    private static func bitmap(_ metrics: [MenuBarMetric], dimmed: Bool, scale: CGFloat) -> NSBitmapImageRep? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }
        rep.size = size
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = context
        draw(metrics, dimmed: dimmed)
        context.flushGraphics()
        NSGraphicsContext.current = previous
        return rep
    }

    private static func draw(_ metrics: [MenuBarMetric], dimmed: Bool) {
        let count = metrics.count
        guard count > 0 else { return }
        let rect = NSRect(origin: .zero, size: size)
        let gap: CGFloat = 2.25
        let columnWidth = (rect.width - gap * CGFloat(count - 1)) / CGFloat(count)
        let radius = min(columnWidth / 2, 1.4)
        let trackColor = NSColor.labelColor.withAlphaComponent(dimmed ? 0.10 : 0.20)
        for (index, metric) in metrics.enumerated() {
            let x = CGFloat(index) * (columnWidth + gap)
            trackColor.setFill()
            NSBezierPath(
                roundedRect: NSRect(x: x, y: 0, width: columnWidth, height: rect.height),
                xRadius: radius,
                yRadius: radius
            ).fill()
            guard let fraction = metric.fraction, fraction > 0 else { continue }
            NSColor(metric.tint)
                .withAlphaComponent(dimmed ? 0.25 : 1)
                .setFill()
            NSBezierPath(
                roundedRect: NSRect(x: x, y: 0, width: columnWidth, height: max(2.5, rect.height * fraction)),
                xRadius: radius,
                yRadius: radius
            ).fill()
        }
    }
}

/// 设置面板的折叠分组：默认只展开最常改的一组，其余按需点开，控制面板展开后的总高度。
