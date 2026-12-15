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
        guard let date else { return "从未" }
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(Int(seconds / 60)) 分钟前" }
        if seconds < 86400 { return "\(Int(seconds / 3600)) 小时前" }
        return "\(Int(seconds / 86400)) 天前"
    }

    static func window(_ minutes: Int?) -> String {
        window(minutes ?? 0)
    }

    static func window(_ minutes: Int) -> String {
        if minutes <= 0 { return "额度" }
        if minutes == 43200 { return "月度" }
        if minutes % 43200 == 0 { return "\(minutes / 43200) 月" }
        if minutes % 10080 == 0 { return "\(minutes / 10080) 周" }
        if minutes % 1440 == 0 { return "\(minutes / 1440) 天" }
        if minutes % 60 == 0 { return "\(minutes / 60) 小时" }
        return "\(minutes) 分钟"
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
        .accessibilityValue("\(detail)，剩余 \(Int((normalized * 100).rounded()))%")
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
        .accessibilityLabel("近 \(days) 天剩余趋势，虚线为今日起点")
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
                    .help("按住上下拖动改变卡片顺序；也可以在卡片上右键选择上移或下移，或选中卡片后按 ⌥↑ / ⌥↓")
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
                        Text("今日 \(secondaryValue)")
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                    }
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .help("今日为今天 0 点至今、昨天为昨天整天的消耗，按本机历史采样估算；领取或重置带来的增加不计入消耗")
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
            .frame(minHeight: compact || status != nil ? 0 : Token.detailMinHeight, alignment: .top)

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
                    .accessibilityLabel("下一步：\(advice.title)")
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
        case .full: return "常规"
        case .simple: return "简单"
        case .minimal: return "极简"
        }
    }

    var help: String {
        switch self {
        case .full: return "常规模式：进度条、洞察、耗尽预测与更新时间全部显示"
        case .simple: return "简单模式：各平台只显示主要用量与今日消耗，隐藏预测与更新时间"
        case .minimal: return "极简模式：一家一行，只显示色点、名称、数值与口径"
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
        case .classic: return "数字"
        case .compact: return "紧凑"
        case .bars: return "条形"
        }
    }

    var sample: String {
        switch self {
        case .classic: return "Q 1,870   W 1,208   C 58%"
        case .compact: return "Q1.9k W1.2k C58%"
        case .bars: return "条形 + 72% 40% 58%"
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
private enum SettingsGroup: String, CaseIterable, Identifiable {
    case alerts
    case interface
    case menuBar
    case reminders
    case collection

    var id: String { rawValue }

    var title: String {
        switch self {
        case .alerts: return "智能预警"
        case .interface: return "界面"
        case .menuBar: return "菜单栏"
        case .reminders: return "提醒"
        case .collection: return "采集"
        }
    }
}

struct MenuContent: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var updates: UpdateChecker
    @State private var settingsExpanded: Bool
    @State private var expandedGroups: Set<SettingsGroup> = [.alerts]
    /// 键盘排序的落点：Tab 选中哪张卡片，⌥↑ / ⌥↓ 就移动哪张。
    @FocusState private var focusedCard: UsageProvider?
    /// 「复制诊断」按钮的两秒反馈：复制完短暂显示「已复制」。
    @State private var copiedDiagnostics = false
    @State private var copiedReset: Task<Void, Never>?

    init(store: UsageStore, updates: UpdateChecker, settingsExpanded: Bool = false) {
        self.store = store
        self.updates = updates
        self._settingsExpanded = State(initialValue: settingsExpanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Token.spaceSection) {
            header
            cardReorderShortcuts
            attentionStrip
            updateBanner
            providerCards
            weeklySummary
            quickBar
            if settingsExpanded {
                settingsPanel
            }
            Divider()
            aboutRow
            footer
        }
        .padding(Token.spacePanel)
        .frame(width: Token.panelWidth)
        .onAppear {
            store.refreshNotificationStatus()
            updates.checkIfNeeded()
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI 余量")
                    .font(.system(size: 16, weight: .bold))
                if !store.minimalMode {
                    // 用不换行空格拼接：「Claude Code」「WorkBuddy」这类名字不允许被折行拆开。
                    Text(store.panelProviders.map { $0.displayName.replacingOccurrences(of: " ", with: "\u{00A0}") }
                            .joined(separator: " · "))
                        .font(Token.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if store.isRefreshing {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button {
                    store.refreshAll()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("刷新")
                    }
                    .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut("r", modifiers: .command)
                .help("立即重新采集五家数据（⌘R）")
            }
            Button {
                settingsExpanded.toggle()
            } label: {
                Image(systemName: settingsExpanded ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .keyboardShortcut(",", modifiers: .command)
            .help(settingsExpanded ? "收起设置（⌘,）" : "展开菜单栏显示、提醒与智能预警设置（⌘,）")
            .accessibilityLabel("设置")
        }
    }

    private var quickBar: some View {
        HStack(spacing: Token.spaceTight) {
            Image(systemName: "clock")
                .font(.system(size: 10, weight: .semibold))
            // 四组节奏逐项 fixedSize 会把这一行顶到 382 之外，整块面板居中溢出、左右各被切掉一截；
            // 合成一段文本后可以从中间截断，右侧的开关才不会被挤出去。
            Text(store.refreshSummaries.map { "\($0.label) \(Format.time($0.at))" }
                    .joined(separator: " · "))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: Token.spaceTight)
            settingChip(
                "预警 \(store.lowBalanceThreshold)%",
                isOn: $store.alertLowBalance,
                iconOn: "exclamationmark.triangle.fill",
                iconOff: "exclamationmark.triangle",
                help: "任一平台剩余低于 \(store.lowBalanceThreshold)% 时提醒"
            )
            densityMenu
            Button {
                settingsExpanded.toggle()
            } label: {
                HStack(spacing: 3) {
                    Text("设置")
                        .lineLimit(1)
                        .fixedSize()
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: settingsExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .hitTarget(minHeight: 24)
            .help(settingsExpanded ? "收起设置" : "展开更多设置")
        }
        .font(Token.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, Token.spaceTight + 2)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                .fill(Token.insetFill)
        )
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: Token.spaceTight) {
            ForEach(SettingsGroup.allCases) { group in
                settingsGroup(group)
                if group != SettingsGroup.allCases.last {
                    Divider()
                }
            }
            if store.notificationsDenied {
                HStack(spacing: 4) {
                    Image(systemName: "bell.slash.fill")
                        .font(.system(size: 10, weight: .semibold))
                    Text("系统通知未授权，提醒与预警不会弹出")
                    Spacer(minLength: 4)
                    Button("去开启") {
                        Apps.openURL("x-apple.systempreferences:com.apple.preference.notifications")
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Theme.warning)
                }
                .font(Token.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(Token.spaceTight + 2)
        .insetSurface()
        .transition(.opacity)
    }

    /// 单个折叠分组：标题行带箭头与当前值摘要，展开后才是原有的设置行。
    @ViewBuilder
    private func settingsGroup(_ group: SettingsGroup) -> some View {
        let isExpanded = expandedGroups.contains(group)
        VStack(alignment: .leading, spacing: Token.spaceRow) {
            Button {
                toggleSettingsGroup(group)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                    Text(group.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(groupSummary(group))
                        .font(Token.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isExpanded ? "收起\(group.title)设置" : "展开\(group.title)设置")
            if isExpanded {
                VStack(alignment: .leading, spacing: Token.spaceRow) {
                    settingsGroupBody(group)
                }
                .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }

    private func toggleSettingsGroup(_ group: SettingsGroup) {
        if expandedGroups.contains(group) {
            expandedGroups.remove(group)
        } else {
            expandedGroups.insert(group)
        }
    }

    @ViewBuilder
    private func settingsGroupBody(_ group: SettingsGroup) -> some View {
        switch group {
        case .alerts: alertSettings
        case .interface: interfaceSettings
        case .menuBar: menuBarSettings
        case .reminders: reminderSettings
        case .collection: collectionSettings
        }
    }

    /// 折叠时也让人看到当前值：每组标题右侧的一小段摘要。
    private func groupSummary(_ group: SettingsGroup) -> String {
        switch group {
        case .alerts:
            var parts: [String] = []
            if store.alertLowBalance { parts.append("低额度 \(store.lowBalanceThreshold)%") }
            if store.alertExhaustion { parts.append("重置前耗尽") }
            if store.alertAcceleration { parts.append("消耗加速") }
            return parts.isEmpty ? "全部关闭" : parts.joined(separator: " · ")
        case .interface:
            return "\(store.density.title) · \(store.hotKeyEnabled ? "⌥⇧T 开" : "⌥⇧T 关")"
        case .menuBar:
            var parts = [store.menuBarStyle.title]
            if store.menuBarHighlight { parts.append("高亮") }
            if store.menuBarBlink { parts.append("闪动") }
            return parts.joined(separator: " · ")
        case .reminders:
            let supported = store.orderedProviders.filter(\.supportsReminder)
            let enabled = supported.filter { store.isReminderEnabled($0.id) }.count
            return "\(enabled)/\(supported.count) 开"
        case .collection:
            var parts = ["Trae 自动跟随 \(store.traeAutoFollowEnabled ? "开" : "关")"]
            let disabled = store.orderedProviders.filter { store.isProviderDisabled($0.id) }
            if !disabled.isEmpty {
                parts.append("已停用 \(disabled.count) 家")
            }
            return parts.joined(separator: " · ")
        }
    }

    @ViewBuilder
    private var attentionStrip: some View {
        if store.isAttentionMuted {
            HStack(spacing: 4) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 10, weight: .semibold))
                Text(store.mutedDescription)
                    .font(Token.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("取消静音") {
                    store.unmuteAttention()
                }
                .buttonStyle(.plain)
                .font(Token.caption)
                .foregroundStyle(Theme.claim)
                .hitTarget(minHeight: 24)
            }
            .padding(.horizontal, Token.spaceTight + 2)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                    .fill(Token.insetFill)
            )
        } else if !store.attentionItems.isEmpty {
            if store.minimalMode {
                // 极简模式里这块不能比五行数字还高：每条只留标题，拼成一行。
                HStack(spacing: 6) {
                    Image(systemName: store.attentionItems.first?.icon ?? "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(attentionTint)
                    Text(store.attentionItems.map(\.title).joined(separator: " · "))
                        .font(Token.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(store.attentionItems.map { "\($0.title)：\($0.detail)" }.joined(separator: "\n"))
                    Spacer(minLength: 4)
                    Button("静音") {
                        store.muteAttention()
                    }
                    .buttonStyle(.plain)
                    .font(Token.caption)
                    .foregroundStyle(attentionTint.opacity(0.9))
                    .hitTarget(minHeight: 24)
                    .help("30 分钟内不再高亮菜单栏、也不再显示这条提示")
                }
                .padding(.horizontal, Token.spaceTight + 2)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                        .fill(attentionTint.opacity(0.10))
                )
            } else {
                VStack(alignment: .leading, spacing: Token.spaceTight) {
                    ForEach(store.attentionItems) { item in
                        attentionRow(item)
                    }
                    HStack(spacing: 6) {
                        Text("\(store.attentionItems.count) 项需要留意")
                            .font(Token.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        Button("静音 30 分钟") {
                            store.muteAttention()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(attentionTint.opacity(0.9))
                        .hitTarget(minHeight: 24)
                        .help("30 分钟内不再高亮菜单栏、也不再显示这条提示")
                    }
                }
                .padding(Token.spaceRow)
                .background(
                    RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                        .fill(attentionTint.opacity(0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                        .stroke(attentionTint.opacity(0.32), lineWidth: Token.hairline)
                )
            }
        }
    }

    private var attentionTint: Color {
        store.attentionKind == .warning ? Theme.danger : Theme.claim
    }

    private func attentionRow(_ item: AttentionItem) -> some View {
        HStack(alignment: .top, spacing: Token.spaceTight) {
            Image(systemName: item.icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(item.kind == .warning ? Theme.danger : Theme.claim)
                .frame(width: 14, alignment: .top)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(Token.title)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.detail)
                    .font(Token.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Token.spaceTight)
            VStack(alignment: .trailing, spacing: 3) {
                Button(item.actionTitle) {
                    store.openClient(item.provider)
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                if item.canDismiss {
                    Button("今天不再提醒") {
                        store.dismissClaimToday(item.provider)
                    }
                    .buttonStyle(.plain)
                    .font(Token.caption)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var updateBanner: some View {
        if let release = updates.pendingRelease {
            HStack(spacing: Token.spaceRow) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.qoder)
                VStack(alignment: .leading, spacing: 1) {
                    Text("新版本 \(release.version) 可用")
                        .font(.system(size: 11, weight: .semibold))
                    Text(updateSubtitle)
                        .font(Token.caption)
                        .foregroundStyle(updates.installFailure == nil ? Color.secondary : Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(2)
                }
                Spacer(minLength: Token.spaceTight)
                if let failure = updates.installFailure, let dmg = updates.readyInstallerURL {
                    Button("打开安装包") {
                        NSWorkspace.shared.open(dmg)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .font(.system(size: 10, weight: .medium))
                    .help("自动安装失败（\(failure)）。点这里直接打开已下载的安装包，把 TokenTool 拖进「应用程序」即可")
                }
                Button(updates.primaryActionTitle) {
                    updates.performPrimaryAction()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .font(.system(size: 10, weight: .medium))
                .disabled(!updates.canPerformPrimaryAction)
            }
            .padding(Token.spaceRow)
            .background(
                RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                    .fill(Theme.qoder.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                    .stroke(Theme.qoder.opacity(0.20), lineWidth: Token.hairline)
            )
            .help(releaseHelp(release))
        } else if updates.showsResult {
            resultBanner
        }
    }

    private var resultBanner: some View {
        let failure = updates.lastError
        return HStack(spacing: Token.spaceRow) {
            Image(systemName: failure == nil ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 16))
                .foregroundStyle(failure == nil ? Theme.workbuddy : Theme.warning)
            VStack(alignment: .leading, spacing: 1) {
                Text(failure == nil ? "已是最新版本 v\(updates.currentVersion)" : "检查更新失败")
                    .font(.system(size: 11, weight: .semibold))
                Text(
                    failure == nil
                        ? "上次检查 \(Format.time(updates.lastCheckAt)) · 启动时检查，常驻期间每 12 小时一次"
                        : failure!
                )
                .font(Token.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            }
            Spacer(minLength: Token.spaceTight)
            Button("知道了") {
                updates.dismissResult()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .font(.system(size: 10, weight: .medium))
        }
        .padding(Token.spaceRow)
        .background(
            RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                .fill((failure == nil ? Theme.workbuddy : Theme.warning).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                .stroke((failure == nil ? Theme.workbuddy : Theme.warning).opacity(0.20), lineWidth: Token.hairline)
        )
    }

    private var updateSubtitle: String {
        switch updates.state {
        case .downloading:
            return "正在下载安装包…"
        case .installing:
            return "正在挂载并替换 /Applications 里的 TokenTool…"
        case .ready(_, _, let verified):
            if let failure = updates.installFailure {
                return "自动安装失败：\(failure) · 可重试，或点「打开安装包」手动拖进「应用程序」"
            }
            guard verified else {
                return "未找到校验值，SHA-256 未校验 · 需确认后才会打开"
            }
            return updates.canAutoInstall
                ? "SHA-256 已校验 · 点「安装并重启」自动替换 /Applications 里的版本"
                : "SHA-256 已校验 · 当前跑的不是 /Applications 里的版本，点按只会打开安装包"
        default:
            return "当前 v\(updates.currentVersion)，可下载对应芯片安装包"
        }
    }

    private func releaseHelp(_ release: UpdateRelease) -> String {
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty else { return "当前 v\(updates.currentVersion)" }
        return String(notes.prefix(500))
    }

    /// 各家共用一套卡片外壳，内容按额度口径与额度布局分派，新增供应商不需要再加卡片。
    /// 顺序来自 store.cardOrder（拖动过的话会记住），极简模式换成行式列表。
    @ViewBuilder
    private var providerCards: some View {
        if store.panelProviders.isEmpty {
            hiddenCardsPlaceholder
        } else if store.minimalMode {
            minimalRows
        } else {
            ForEach(store.panelProviders, id: \.id) { descriptor in
                if store.isProviderDisabled(descriptor.id) {
                    disabledCard(descriptor)
                } else {
                    reorderableCard(descriptor)
                }
            }
        }
    }

    /// 一张都不留的时候面板不能空着，给一个一次全部恢复的入口。
    private var hiddenCardsPlaceholder: some View {
        HStack(spacing: Token.spaceRow) {
            Image(systemName: "eye.slash")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("全部卡片都已隐藏")
                    .font(Token.title)
                Text("在「设置 → 界面 → 卡片」逐家打开")
                    .font(Token.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Token.spaceRow)
            Button("全部显示") { store.showAllCards() }
                .controlSize(.small)
        }
        .padding(Token.spaceCard)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    /// 已停用的平台保留原槽位：说明状态并给一个恢复入口，不让面板凭空少一张。
    private func disabledCard(_ descriptor: ProviderDescriptor) -> some View {
        HStack(spacing: Token.spaceRow) {
            RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                .fill(descriptor.color.opacity(0.10))
                .frame(width: 28, height: 28)
                .overlay {
                    Image(systemName: "pause.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(descriptor.displayName)
                    .font(Token.title)
                Text("已停用：不采集、不提醒、不告警")
                    .font(Token.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Token.spaceRow)
            Button("恢复") { store.setProviderDisabled(descriptor.id, false) }
                .controlSize(.small)
        }
        .padding(Token.spaceCard)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardSurface()
    }

    /// 极简模式下的停用行：与正常行同高，只把数值区换成「已停用 + 恢复」。
    private func disabledRow(_ descriptor: ProviderDescriptor) -> some View {
        HStack(spacing: Token.spaceTight - 1) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(descriptor.color.opacity(0.35))
                .frame(width: 3, height: 15)
            Text(descriptor.displayName)
                .font(Token.label)
                .frame(width: 76, alignment: .leading)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text("已停用")
                .font(Token.caption)
                .foregroundStyle(.secondary)
            Button("恢复") { store.setProviderDisabled(descriptor.id, false) }
                .controlSize(.small)
        }
        .frame(height: 30)
        .padding(.horizontal, Token.spaceRow)
    }

    private func reorderableCard(_ descriptor: ProviderDescriptor) -> some View {
        providerCard(descriptor.id)
            .focusable()
            .focused($focusedCard, equals: descriptor.id)
            .onDrop(of: [.text], isTargeted: nil) { providers, _ in
                acceptCardDrop(providers, onto: descriptor.id)
            }
            .contextMenu { cardMenu(descriptor) }
    }

    /// ⌥↑ / ⌥↓ 移动当前焦点卡片（没有焦点时移动第一张）。
    /// 按钮本身零尺寸、不可点、不进无障碍树，只为把快捷键挂进视图层级。
    private var cardReorderShortcuts: some View {
        HStack(spacing: 0) {
            Button("") { shiftFocusedCard(by: -1) }
                .keyboardShortcut(.upArrow, modifiers: .option)
            Button("") { shiftFocusedCard(by: 1) }
                .keyboardShortcut(.downArrow, modifiers: .option)
        }
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func shiftFocusedCard(by offset: Int) {
        guard let target = focusedCard ?? store.panelProviders.first?.id else { return }
        store.shiftCard(target, by: offset)
    }

    /// 拖拽载荷只带供应商 id；异步取回时顺序可能已经变过，落点按取回那一刻的槽位算。
    private func acceptCardDrop(_ providers: [NSItemProvider], onto target: UsageProvider) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let raw = object as? String, let dragged = UsageProvider(rawValue: raw) else { return }
            Task { @MainActor in store.moveCard(dragged, onto: target) }
        }
        return true
    }

    /// 菜单栏面板里拖动可能被系统弹窗抢走焦点，所以再给一组菜单项兜底。
    @ViewBuilder
    private func cardMenu(_ descriptor: ProviderDescriptor) -> some View {
        Button("上移") { store.shiftCard(descriptor.id, by: -1) }
        Button("下移") { store.shiftCard(descriptor.id, by: 1) }
        Button("置顶") { store.shiftCard(descriptor.id, by: -store.cardOrder.count) }
        Divider()
        Button("隐藏此卡片", systemImage: "eye.slash") {
            store.setCardVisible(descriptor.id, false)
        }
        Button("恢复默认顺序") { store.resetCardOrder() }
    }

    private var minimalRows: some View {
        VStack(spacing: 0) {
            ForEach(Array(store.panelProviders.enumerated()), id: \.element.id) { offset, descriptor in
                if offset > 0 {
                    Rectangle()
                        .fill(Token.cardStroke.opacity(0.6))
                        .frame(height: Token.hairline)
                        .padding(.leading, 18)
                }
                if store.isProviderDisabled(descriptor.id) {
                    disabledRow(descriptor)
                } else {
                    minimalRow(descriptor)
                        .focusable()
                        .focused($focusedCard, equals: descriptor.id)
                        .onDrag { NSItemProvider(object: descriptor.id.rawValue as NSString) }
                        .onDrop(of: [.text], isTargeted: nil) { providers, _ in
                            acceptCardDrop(providers, onto: descriptor.id)
                        }
                        .contextMenu { cardMenu(descriptor) }
                }
            }
            minimalFooter
        }
        .padding(.vertical, Token.spaceRow - 2)
        .cardSurface()
    }

    /// 极简模式一家一行：色条导轨、名称、数值、剩余量、口径，明细与预测都不占高度。
    private func minimalRow(_ descriptor: ProviderDescriptor) -> some View {
        let provider = descriptor.id
        return HStack(spacing: Token.spaceTight - 1) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(descriptor.color)
                .frame(width: 3, height: 15)
            Text(descriptor.displayName)
                .font(Token.label)
                .frame(width: 76, alignment: .leading)
                .lineLimit(1)
            Spacer(minLength: 2)
            Text(cardValue(provider))
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(store.error(for: provider) != nil ? Theme.warning : Color.primary)
                .lineLimit(1)
            minimalGauge(provider, descriptor)
            Text(minimalCaption(provider))
                .font(Token.caption)
                .foregroundStyle(minimalIsLow(provider) ? Theme.warning : Color.secondary)
                // 11pt 下「34% 剩余」比原来的 48pt 宽，留 60pt 才不会被截成「34%…」。
                .frame(width: 60, alignment: .trailing)
                .lineLimit(1)
        }
        .frame(height: 30)
        .padding(.horizontal, Token.spaceRow)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            Apps.open(bundleID: descriptor.clientBundleID, fallback: descriptor.clientAppPath)
        }
        .help(minimalHelp(provider, descriptor))
    }

    /// 极简模式没有错误卡的位置，把「怎么办」并进悬停提示，至少让用户知道下一步。
    private func minimalHelp(_ provider: UsageProvider, _ descriptor: ProviderDescriptor) -> String {
        var parts = [descriptor.displayName, minimalCaption(provider), cardFooter(provider), "双击打开 \(descriptor.clientName)"]
        if let advice = store.advice(for: provider) {
            parts.append("怎么办：\(advice.hint)")
        }
        return parts.joined(separator: " · ")
    }

    /// 有分母的一家画剩余量胶囊；只有余额的一家（Trae）没有分母，改画迷你趋势。
    @ViewBuilder
    private func minimalGauge(_ provider: UsageProvider, _ descriptor: ProviderDescriptor) -> some View {
        if descriptor.creditLayout == .balanceOnly {
            Sparkline(values: store.trendValues(for: provider), tint: descriptor.color, days: store.chartRange)
                .frame(width: 60, height: 12)
        } else {
            let gaugeTint = minimalIsLow(provider) ? Theme.warning : descriptor.color
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(gaugeTint)
                    .frame(width: max(3, 60 * minimalFraction(provider)))
            }
            .frame(width: 60, height: 6)
            .animation(.easeOut(duration: 0.25), value: minimalFraction(provider))
        }
    }

    /// 极简模式下剩余低于阈值同样转告警橙；取不到数或出错时不着色。
    private func minimalIsLow(_ provider: UsageProvider) -> Bool {
        guard store.alertLowBalance, store.result(for: provider)?.ok == true else { return false }
        return minimalFraction(provider) * 100 <= store.lowThreshold
    }

    private func minimalFraction(_ provider: UsageProvider) -> CGFloat {
        guard let result = store.result(for: provider), result.ok == true else { return 0 }
        let percent: Double?
        switch provider.quotaKind {
        case .credits: percent = creditsRemainingPercent(result)
        case .percentWindow: percent = result.primaryWindow?.remainingPercent
        }
        return CGFloat(min(max((percent ?? 0) / 100, 0), 1))
    }

    /// 积分制剩余比例：接口直接给比例就用它，只给余额和总额（如 Trae）就折算，两者都缺才回 nil。
    private func creditsRemainingPercent(_ result: ProviderResult) -> Double? {
        if let percent = result.remainingPercent { return percent }
        guard let total = result.total, total > 0, let remaining = result.remaining else { return nil }
        return remaining * 100 / total
    }

    /// 页脚交代数据新鲜度和「还有几家被藏起来了」，免得数字少了一屏却找不到原因。
    private var minimalFooter: some View {
        HStack(spacing: Token.spaceTight) {
            Text("更新于 \(Format.time(minimalLatestUpdate))")
            Spacer(minLength: Token.spaceTight)
            Text(minimalCountText)
        }
        .font(Token.caption)
        .foregroundStyle(.tertiary)
        .padding(.horizontal, Token.spaceRow + 3)
        .padding(.top, Token.spaceTight - 1)
    }

    private var minimalLatestUpdate: Date? {
        store.panelProviders.compactMap { descriptor in
            store.result(for: descriptor.id)?.updatedDate ?? store.lastCollectedAt(for: descriptor.id)
        }.max()
    }

    private var minimalCountText: String {
        let visible = store.panelProviders.count
        guard store.hiddenCount > 0 else { return "\(visible) 张卡片" }
        return "\(visible) 张 · 已隐藏 \(store.hiddenCount)"
    }

    /// 右侧口径：积分制给剩余比例，窗口制给窗口长度，只有余额的一家给单位。
    private func minimalCaption(_ provider: UsageProvider) -> String {
        if store.inapplicableNote(for: provider) != nil { return "不适用" }
        guard let result = store.result(for: provider), result.ok == true else { return "等待采集" }
        switch provider.quotaKind {
        case .credits:
            guard let percent = creditsRemainingPercent(result), percent > 0 else { return provider.descriptor.creditUnit }
            return "\(Format.percent(percent)) 剩余"
        case .percentWindow:
            guard let window = result.primaryWindow else { return "等待采集" }
            return Format.window(window.windowMinutes)
        }
    }

    /// 本周汇总：各平台本周消耗与上周对比，细条是本周消耗占当前总额度的比例（平台分布）。
    /// 简单模式与完全没有本周数据时不占面板高度。
    @ViewBuilder
    private var weeklySummary: some View {
        if !store.simpleMode {
            let rows = store.panelProviders.compactMap { descriptor -> (ProviderDescriptor, WeeklyUsage)? in
                guard let weekly = store.weekly(for: descriptor.id), weekly.thisWeek != nil else { return nil }
                return (descriptor, weekly)
            }
            if let first = rows.first {
                VStack(alignment: .leading, spacing: Token.spaceRow) {
                    HStack(spacing: 6) {
                        Image(systemName: "calendar")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("本周汇总")
                            .font(Token.title)
                        Spacer()
                        Text(weekRangeText(first.1))
                            .font(Token.caption)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(rows, id: \.0.id) { descriptor, weekly in
                        weeklyRow(descriptor, weekly)
                    }
                }
                .padding(Token.spaceRow + 2)
                .background(
                    RoundedRectangle(cornerRadius: Token.radiusCard, style: .continuous)
                        .fill(Token.insetFill)
                )
                .help("只统计剩余量的下降，领取/重置带来的增加不计入；细条为本周消耗占当前总额度的比例。上周完全没有采样时不显示对比。")
            }
        }
    }

    private func weekRangeText(_ weekly: WeeklyUsage) -> String {
        let lastDay = weekly.weekEnd.addingTimeInterval(-86400)
        return "\(Format.monthDay(weekly.weekStart))–\(Format.monthDay(lastDay))"
    }

    private func weeklyRow(_ descriptor: ProviderDescriptor, _ weekly: WeeklyUsage) -> some View {
        let total = store.result(for: descriptor.id)?.total
        let fraction: Double = {
            guard let value = weekly.thisWeek else { return 0 }
            if weekly.isPercent { return min(1, value / 100) }
            if let total, total > 0 { return min(1, value / total) }
            // 只有余额的一家（Trae）没有总量可除，按本周/上周较大值折算，只表达趋势。
            let scale = max(value, weekly.lastWeek ?? 0)
            return scale > 0 ? min(1, value / scale) : 0
        }()
        return HStack(spacing: 8) {
            Circle()
                .fill(descriptor.color)
                .frame(width: 6, height: 6)
            Text(descriptor.displayName)
                .font(Token.label)
                .frame(width: 70, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(descriptor.color.opacity(0.15))
                    Capsule()
                        .fill(descriptor.color.opacity(0.75))
                        .frame(width: max(2, proxy.size.width * fraction))
                }
            }
            .frame(height: 3)
            VStack(alignment: .trailing, spacing: 1) {
                Text(weeklyValueText(weekly.thisWeek, isPercent: weekly.isPercent, unit: descriptor.creditUnit))
                    .font(Token.body)
                Text(weekly.lastWeek.map { "上周 \(weeklyValueText($0, isPercent: weekly.isPercent, unit: descriptor.creditUnit))" } ?? "上周 —")
                    .font(Token.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 96, alignment: .trailing)
        }
        .help(total != nil || weekly.isPercent
                  ? ""
                  : "\(descriptor.displayName) 查不到总额度，进度条按本周/上周较大值折算，只表示趋势。")
    }

    private func weeklyValueText(_ value: Double?, isPercent: Bool, unit: String) -> String {
        guard let value else { return "--" }
        return isPercent ? Format.percentDetailed(value) : "\(Format.credits(value)) \(unit)"
    }

    private func providerCard(_ provider: UsageProvider) -> some View {
        let descriptor = provider.descriptor
        return ProviderCard(
            title: descriptor.displayName,
            subtitle: descriptor.subtitle,
            icon: descriptor.icon,
            color: descriptor.color,
            isLow: cardIsLow(provider),
            plan: Format.plan(store.result(for: provider)?.plan),
            value: cardValue(provider),
            valueCaption: cardCaption(provider),
            secondaryValue: store.simpleMode ? cardTodayValue(provider) : nil,
            status: store.error(for: provider),
            advice: store.advice(for: provider),
            adviceAction: store.advice(for: provider).map { adviceClosure($0.action, for: provider) },
            note: store.inapplicableNote(for: provider),
            footer: cardFooter(provider),
            links: cardLinks(provider),
            compact: store.simpleMode,
            dragPayload: { NSItemProvider(object: provider.rawValue as NSString) },
            onDoubleClick: {
                Apps.open(bundleID: descriptor.clientBundleID, fallback: descriptor.clientAppPath)
            },
            doubleClickHint: "双击打开 \(descriptor.clientName)"
        ) {
            providerContent(provider)
        }
    }

    private func cardValue(_ provider: UsageProvider) -> String {
        guard let result = store.result(for: provider), result.ok == true else { return "--" }
        switch provider.quotaKind {
        case .credits:
            return Format.credits(result.remaining)
        case .percentWindow:
            guard let window = result.primaryWindow else { return "--" }
            return Format.percent(window.remainingPercent)
        }
    }

    private func cardCaption(_ provider: UsageProvider) -> String {
        if store.inapplicableNote(for: provider) != nil { return "不适用" }
        guard let result = store.result(for: provider), result.ok == true else { return "等待采集" }
        switch provider.quotaKind {
        case .credits:
            if provider.descriptor.creditLayout == .balanceOnly {
                // 这一家只有余额、没有周期总额度，不能谎报成「等待采集」。
                return "\(provider.descriptor.creditUnit)余额"
            }
            guard let total = result.total, total > 0 else { return "等待采集" }
            return "剩余 / 共 \(Format.credits(total)) \(provider.descriptor.creditUnit)"
        case .percentWindow:
            guard let window = result.primaryWindow else { return "等待采集" }
            return "\(Format.window(window.windowMinutes))窗口剩余"
        }
    }

    /// 简单模式更关心「今天用了多少」，今日消耗并进剩余量那一行；口径与常规模式的洞察行一致。
    /// 单看今日判断不了多不多，所以带上昨天全天做参照；昨天没采满时只显示今日。
    /// 参照是「昨天一整天」而不是「昨天同一时刻」：用量按工作时段成片出现，同时段对比会在
    /// 早上给出「今日 85 · 昨天 4」这种看着像坏数的数字。
    private func cardTodayValue(_ provider: UsageProvider) -> String? {
        guard let insight = store.insight(for: provider), let today = insight.todayConsumed else { return nil }
        let current = consumptionText(today, percent: insight.isPercent)
        guard let yesterday = insight.yesterdayConsumed else { return current }
        return "\(current) · 昨天 \(consumptionText(yesterday, percent: insight.isPercent))"
    }

    private func consumptionText(_ value: Double, percent: Bool) -> String {
        percent ? Format.percentDetailed(value) : Format.credits(value)
    }

    private func cardFooter(_ provider: UsageProvider) -> String {
        let result = store.result(for: provider)
        if store.error(for: provider) != nil, result != nil {
            return "上次成功 \(Format.time(result?.updatedDate))"
        }
        let updated = result?.updatedDate ?? store.lastCollectedAt(for: provider)
        // 采集器报告数据源太久没动过（Trae 3.4.17 起消耗后不再写积分日志）时明说，免得旧数被当成实时。
        if result?.stale == true {
            return "更新于 \(Format.time(updated)) · 数据可能过期"
        }
        return "更新于 \(Format.time(updated))"
    }

    private func cardLinks(_ provider: UsageProvider) -> [ProviderLink] {
        let descriptor = provider.descriptor
        var links = [
            ProviderLink(
                title: "打开",
                icon: "arrow.up.forward.app",
                help: descriptor.clientHelp
            ) {
                Apps.open(bundleID: descriptor.clientBundleID, fallback: descriptor.clientAppPath)
            },
            ProviderLink(
                title: "官网",
                icon: "globe",
                help: descriptor.websiteHelp
            ) {
                Apps.openURL(descriptor.websiteURL)
            },
        ]
        if descriptor.setup == .qoderCLI {
            links.append(contentsOf: qoderSetupLinks())
        }
        return links
    }

    /// 传给 UsageBar 的预警阈值：关闭低余额提醒时保持品牌色，不转语义色。
    private var barLowThreshold: Double? {
        store.alertLowBalance ? store.lowThreshold : nil
    }

    /// 卡片边框只在低余额提醒开启、且确实低于阈值时转告警色。
    private func cardIsLow(_ provider: UsageProvider) -> Bool {
        guard store.alertLowBalance,
              let result = store.result(for: provider),
              result.ok == true else { return false }
        let percent: Double?
        switch provider.quotaKind {
        case .credits: percent = creditsRemainingPercent(result)
        case .percentWindow: percent = result.primaryWindow?.remainingPercent
        }
        guard let percent else { return false }
        return percent <= store.lowThreshold
    }

    /// 把「怎么办」的动作枚举落到实际调用。动作只在错误态出现，所以这里不需要二次确认
    /// 之外的防护：安装/登录本身已有确认与互斥，打开类动作是纯 UI。
    private func adviceClosure(_ action: ErrorAdvisor.Action, for provider: UsageProvider) -> () -> Void {
        let descriptor = provider.descriptor
        switch action {
        case .loginQoder:
            return { store.loginQoderCLI() }
        case .installQoder:
            return { store.installQoderCLI() }
        case .openClient:
            return { Apps.open(bundleID: descriptor.clientBundleID, fallback: descriptor.clientAppPath) }
        case .openWebsite:
            return { Apps.openURL(descriptor.websiteURL) }
        case .openTerminal(let command):
            return { Apps.openTerminal(command) }
        case .openDiagnostics:
            return { Apps.revealDiagnostics() }
        case .retry:
            return { store.refresh([provider], force: true) }
        }
    }

    /// Qoder 走 CLI 采集，未安装/未登录时把安装与授权动作放进卡片链接里。
    @ViewBuilder
    private func providerContent(_ provider: UsageProvider) -> some View {
        switch provider.quotaKind {
        case .credits:
            creditsContent(provider)
        case .percentWindow:
            windowContent(provider)
        }
    }

    @ViewBuilder
    private func creditsContent(_ provider: UsageProvider) -> some View {
        let descriptor = provider.descriptor
        if store.simpleMode {
            simpleCreditsBar(provider)
        } else if let result = store.result(for: provider) {
            switch descriptor.creditLayout ?? .resourcePackage {
            case .planBreakdown:
                let addonTotal = result.addonTotal ?? 0
                let addonUsed = result.addonUsed ?? 0
                let planTotal = result.planTotal ?? 0
                let planUsed = result.planUsed ?? 0
                if addonTotal > 0 {
                    UsageBar(
                        label: "附加额度",
                        detail: "已用 \(Format.credits(addonUsed)) / \(Format.credits(addonTotal))",
                        fraction: addonUsed / addonTotal,
                        tint: descriptor.color,
                        lowThreshold: barLowThreshold
                    )
                }
                if planTotal > 0 {
                    UsageBar(
                        label: "套餐额度",
                        detail: "已用 \(Format.credits(planUsed)) / \(Format.credits(planTotal))",
                        fraction: planUsed / planTotal,
                        tint: descriptor.color,
                        lowThreshold: barLowThreshold
                    )
                }
                if addonTotal == 0 && planTotal == 0 {
                    Text("当前套餐未包含额度")
                        .font(Token.meta)
                        .foregroundStyle(.secondary)
                }
                if let expires = result.planExpiresAt, expires != "N/A", !expires.isEmpty {
                    Text("套餐到期 \(expires)")
                        .font(Token.caption)
                        .foregroundStyle(.secondary)
                }
                if let org = result.orgResourcePackage, org != "N/A", !org.isEmpty {
                    Text("组织资源包 \(org)")
                        .font(Token.caption)
                        .foregroundStyle(.secondary)
                }
                insightRow(provider)
                forecastRow(provider, tint: descriptor.color)
            case .resourcePackage:
                if let total = result.total, total > 0 {
                    UsageBar(
                        label: "额度",
                        detail: "已用 \(Format.credits(result.used)) / \(Format.credits(total))",
                        fraction: (result.usedPercent ?? 0) / 100,
                        tint: descriptor.color,
                        lowThreshold: barLowThreshold
                    )
                    if let packages = result.packages, packages > 0 {
                        Text("\(packages) 个资源包")
                            .font(Token.caption)
                            .foregroundStyle(.secondary)
                    }
                    insightRow(provider)
                    forecastRow(provider, tint: descriptor.color)
                } else {
                    Text("暂无可用的额度资源包")
                        .font(Token.meta)
                        .foregroundStyle(.secondary)
                }
            case .balanceOnly:
                if result.remaining != nil {
                    // 客户端只在积分变动时往日志里写一行，所以要说清数据可能滞后。
                    Text("余额取自 \(descriptor.clientName) 客户端日志，仅在积分变动时更新，可能滞后于客户端面板")
                        .font(Token.caption)
                        .foregroundStyle(.secondary)
                    insightRow(provider)
                    forecastRow(provider, tint: descriptor.color)
                } else {
                    Text("日志里还没有积分记录，请在 \(descriptor.clientName) 里打开一次额度面板")
                        .font(Token.meta)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            emptyContent
        }
    }

    /// 简单模式只保留最能代表当前余额的一条进度条。
    @ViewBuilder
    private func simpleCreditsBar(_ provider: UsageProvider) -> some View {
        let descriptor = provider.descriptor
        if let result = store.result(for: provider) {
            switch descriptor.creditLayout ?? .resourcePackage {
            case .planBreakdown:
                let planTotal = result.planTotal ?? 0
                let planUsed = result.planUsed ?? 0
                let addonTotal = result.addonTotal ?? 0
                let addonUsed = result.addonUsed ?? 0
                if planTotal > 0 {
                    UsageBar(
                        label: "套餐额度",
                        detail: "已用 \(Format.credits(planUsed)) / \(Format.credits(planTotal))",
                        fraction: planUsed / planTotal,
                        tint: descriptor.color,
                        lowThreshold: barLowThreshold
                    )
                } else if addonTotal > 0 {
                    UsageBar(
                        label: "附加额度",
                        detail: "已用 \(Format.credits(addonUsed)) / \(Format.credits(addonTotal))",
                        fraction: addonUsed / addonTotal,
                        tint: descriptor.color,
                        lowThreshold: barLowThreshold
                    )
                } else {
                    Text("当前套餐未包含额度")
                        .font(Token.meta)
                        .foregroundStyle(.secondary)
                }
            case .resourcePackage:
                if let total = result.total, total > 0 {
                    UsageBar(
                        label: "额度",
                        detail: "已用 \(Format.credits(result.used)) / \(Format.credits(total))",
                        fraction: (result.usedPercent ?? 0) / 100,
                        tint: descriptor.color,
                        lowThreshold: barLowThreshold
                    )
                } else {
                    Text("暂无可用的额度资源包")
                        .font(Token.meta)
                        .foregroundStyle(.secondary)
                }
            case .balanceOnly:
                Text(result.remaining != nil ? "余额取自客户端日志" : "日志里还没有积分记录")
                    .font(Token.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            emptyContent
        }
    }

    @ViewBuilder
    private func windowContent(_ provider: UsageProvider) -> some View {
        let descriptor = provider.descriptor
        if store.simpleMode {
            simpleWindowBar(provider)
        } else if let result = store.result(for: provider) {
            if let windows = result.windows, !windows.isEmpty {
                ForEach(windows) { window in
                    UsageBar(
                        label: "\(Format.window(window.windowMinutes))窗口",
                        detail: "已用 \(Format.percent(window.usedPercent)) · 剩余 \(Format.percent(window.remainingPercent))",
                        fraction: (window.usedPercent ?? 0) / 100,
                        tint: descriptor.color,
                        lowThreshold: barLowThreshold
                    )
                }
                if let reset = windows.first?.resetsAt {
                    Text("重置于 \(Format.reset(reset))")
                        .font(Token.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("当前账号没有限额窗口")
                    .font(Token.meta)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text("额外额度")
                Spacer()
                if let credits = result.credits, credits.hasCredits == true {
                    Text(credits.unlimited == true ? "无限" : "余额 \(Format.credits(credits.balance, digits: 2))")
                } else {
                    Text("无")
                }
            }
            .font(Token.caption)
            .foregroundStyle(.secondary)
            if let resetCredits = result.resetCredits, resetCredits > 0 {
                HStack(spacing: 8) {
                    Text("重置积分")
                    Spacer()
                    Text("\(resetCredits) 个")
                }
                .font(Token.caption)
                .foregroundStyle(.secondary)
            }
            insightRow(provider)
            forecastRow(provider, tint: descriptor.color)
        } else {
            emptyContent
        }
    }

    @ViewBuilder
    private func simpleWindowBar(_ provider: UsageProvider) -> some View {
        if let result = store.result(for: provider) {
            if let window = result.primaryWindow {
                UsageBar(
                    label: "\(Format.window(window.windowMinutes))窗口",
                    detail: "已用 \(Format.percent(window.usedPercent)) · 剩余 \(Format.percent(window.remainingPercent))",
                    fraction: (window.usedPercent ?? 0) / 100,
                    tint: provider.descriptor.color,
                    lowThreshold: barLowThreshold
                )
            } else {
                Text("当前账号没有限额窗口")
                    .font(Token.meta)
                    .foregroundStyle(.secondary)
            }
        } else {
            emptyContent
        }
    }

    private func qoderSetupLinks() -> [ProviderLink] {
        var links: [ProviderLink] = []
        switch store.qoderSetup {
        case .installing:
            links.append(ProviderLink(
                title: "安装中",
                icon: "arrow.down.circle",
                help: "正在下载并执行官方安装脚本，约需 1-2 分钟"
            ) {})
        case .preparing:
            links.append(ProviderLink(
                title: "准备授权",
                icon: "link",
                help: "正在获取登录授权链接"
            ) {})
        case .waitingAuth(let url):
            links.append(ProviderLink(
                title: "等待授权",
                icon: "link",
                help: "在浏览器完成登录后会自动刷新；点击可重新打开授权页"
            ) {
                NSWorkspace.shared.open(url)
            })
            links.append(ProviderLink(
                title: "取消",
                icon: "xmark",
                help: "取消本次登录"
            ) {
                store.cancelQoderSetup()
            })
        case .failed(let message):
            links.append(ProviderLink(
                title: "重试登录",
                icon: "arrow.clockwise",
                help: message
            ) {
                store.loginQoderCLI()
            })
            links.append(ProviderLink(
                title: "终端处理",
                icon: "terminal",
                help: "授权页无法完成时，在终端手动执行登录：" + message
            ) {
                Apps.openTerminal("~/.local/bin/qoderclicn login")
            })
        case .idle:
            // 未登录/未安装/权限异常的下一步统一走错误卡的「怎么办」行（ErrorAdvisor），
            // 不再在这里按错误文本塞重复按钮；安装/登录流程中的状态仍由上面的分支负责。
            break
        }
        return links
    }

    @ViewBuilder
    private func forecastRow(_ provider: UsageProvider, tint: Color) -> some View {
        if let forecast = store.forecast(for: provider) {
            HStack(spacing: 7) {
                Sparkline(values: store.trendValues(for: provider), tint: tint, days: store.chartRange)
                    .frame(width: 62, height: 18)
                Text(forecast.text)
                    .font(.system(size: 10, weight: forecast.warning ? .semibold : .regular))
                    .foregroundStyle(forecast.warning ? Theme.warning : Color.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .help(forecast.help)
        }
    }

    @ViewBuilder
    private func insightRow(_ provider: UsageProvider) -> some View {
        if let insight = store.insight(for: provider) {
            HStack(spacing: 5) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 10, weight: .semibold))
                Text(insightText(insight, unit: provider.descriptor.creditUnit))
                    .font(Token.meta)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .help("按本机历史采样估算，领取或重置带来的增加不计入消耗；日均需至少 6 小时样本，已观察 \(insight.observedDays) 天。")
        }
    }

    private func insightText(_ insight: UsageInsight, unit: String) -> String {
        let today = insight.todayConsumed.map {
            "今日消耗 \(insightValue($0, percent: insight.isPercent, unit: unit))"
        } ?? "今日消耗 --"
        let average = insight.dailyAverage.map {
            "近7日日均 \(insightValue($0, percent: insight.isPercent, unit: unit))/天"
        } ?? "近7日日均 --"
        return "\(today) · \(average)"
    }

    private func insightValue(_ value: Double, percent: Bool, unit: String) -> String {
        if percent {
            return Format.percentDetailed(value)
        }
        return "\(Format.credits(value)) \(unit)"
    }

    private var emptyContent: some View {
        Text("暂无数据")
            .font(Token.meta)
            .foregroundStyle(.secondary)
    }

    private func settingRow<Chips: View>(
        _ label: String,
        @ViewBuilder chips: () -> Chips
    ) -> some View {
        HStack(spacing: Token.spaceTight) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            chips()
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var interfaceSettings: some View {
        settingRow("界面") {
            ForEach(PanelDensity.allCases) { density in
                densityChip(density)
            }
        }
        settingRow("趋势") {
            ForEach(UsageAnalytics.chartRangeOptions, id: \.self) { days in
                rangeChip(days)
            }
        }
        // 隐藏只摘面板卡片，采集、历史、菜单栏、提醒都不受影响，所以这里给全量列表。
        settingWideRow("卡片") {
            ForEach(store.orderedProviders, id: \.id) { descriptor in
                settingChip(
                    descriptor.displayName,
                    isOn: store.cardVisibilityBinding(for: descriptor.id),
                    iconOn: "eye.fill",
                    iconOff: "eye.slash",
                    help: "在面板显示 \(descriptor.displayName) 卡片；隐藏后仍照常采集、提醒，也仍可进菜单栏"
                )
            }
        }
        settingRow("快捷键") {
            settingChip(
                "⌥⇧T 面板",
                isOn: $store.hotKeyEnabled,
                iconOn: "keyboard.fill",
                iconOff: "keyboard",
                help: "在任意应用中按 ⌥⇧T 展开或收起面板，无需辅助访问权限"
            )
        }
    }

    @ViewBuilder
    private var menuBarSettings: some View {
        settingRow("样式") {
            ForEach(MenuBarStyle.allCases) { style in
                styleChip(style)
            }
        }
        settingWideRow("菜单栏") {
            ForEach(store.orderedProviders, id: \.id) { descriptor in
                settingChip(
                    descriptor.displayName,
                    isOn: store.menuBarBinding(for: descriptor.id),
                    iconOn: "eye.fill",
                    iconOff: "eye.slash",
                    help: "在菜单栏显示 \(descriptor.displayName)"
                )
            }
        }
        settingRow("注意力") {
            settingChip(
                "高亮",
                isOn: $store.menuBarHighlight,
                iconOn: "paintbrush.pointed.fill",
                iconOff: "paintbrush.pointed",
                help: "有告警时菜单栏文字变红并加 ⚠，待领取时变橙色"
            )
            settingChip(
                "闪动",
                isOn: $store.menuBarBlink,
                iconOn: "lightbulb.fill",
                iconOff: "lightbulb",
                help: "新提醒出现后菜单栏闪动 60 秒，打开面板即停止"
            )
        }
    }

    /// 采集相关：Trae 实时采集的自动跟随与手动重启。重启会关掉 Trae，所以默认不静默动手。
    @ViewBuilder
    private var collectionSettings: some View {
        settingRow("Trae 实时") {
            settingChip(
                "自动跟随",
                isOn: $store.traeAutoFollowEnabled,
                iconOn: "bolt.horizontal.circle.fill",
                iconOff: "bolt.horizontal.circle",
                help: "Trae 刚启动且没带调试端口时，自动重启它以启用实时采集（首次会先询问）"
            )
            Button {
                store.startTraeLiveNow()
            } label: {
                chipSurface(active: false) {
                    HStack(spacing: 4) {
                        Image(systemName: store.traeLivePhase == .idle ? "arrow.clockwise" : "hourglass")
                        Text(store.traeLivePhase == .idle ? "立即重启" : "重启中")
                            .monospacedDigit()
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(store.traeLivePhase != .idle)
            .help("退出 Trae 并带调试端口重新启动，立即启用实时采集（会先询问）")
        }
        settingWideRow("平台") {
            ForEach(store.orderedProviders, id: \.id) { descriptor in
                settingChip(
                    descriptor.displayName,
                    isOn: store.providerEnabledBinding(for: descriptor.id),
                    iconOn: "power",
                    iconOff: "poweroff",
                    help: "停用后不采集、不提醒、不告警，菜单栏也不显示；Trae 不会再被自动重启"
                )
            }
        }
    }

    /// 逐平台的开关行：标签与普通行共用同一列 62pt 宽（顶对齐），开关在右侧按文字宽度铺开、流式换行。
    /// 小块之间只靠统一间隔（spacingTight）分隔，宽度不拉伸，谁也不挤谁。
    private func settingWideRow<Chips: View>(
        _ label: String,
        @ViewBuilder chips: () -> Chips
    ) -> some View {
        HStack(alignment: .top, spacing: Token.spaceTight) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .leading)
            if #available(macOS 13.0, *) {
                ChipFlow(spacing: Token.spaceTight) {
                    chips()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 110, maximum: 176), spacing: Token.spaceTight)],
                    alignment: .leading,
                    spacing: Token.spaceTight
                ) {
                    chips()
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var reminderSettings: some View {
        settingWideRow("提醒") {
            ForEach(store.orderedProviders, id: \.id) { descriptor in
                reminderChip(descriptor)
            }
        }
    }

    /// 不支持提醒的供应商（Trae 取消每日签到后）画成置灰的静态胶囊：
    /// 看得见、点不动，悬停说明为什么没有提醒。
    @ViewBuilder
    private func reminderChip(_ descriptor: ProviderDescriptor) -> some View {
        if descriptor.supportsReminder {
            settingChip(
                descriptor.displayName,
                isOn: store.reminderBinding(for: descriptor.id),
                iconOn: "bell.fill",
                iconOff: "bell.slash",
                help: reminderHelp(descriptor)
            )
        } else {
            chipSurface(active: false) {
                HStack(spacing: 4) {
                    Image(systemName: "bell.slash")
                    Text(descriptor.displayName)
                        .monospacedDigit()
                }
            }
            .opacity(0.45)
            .help(reminderHelp(descriptor))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(descriptor.displayName) 提醒不可用")
            .accessibilityHint(reminderHelp(descriptor))
        }
    }

    /// 提醒开关的说明文字直接由注册表里的提醒形态拼出来，避免两处文案各写一份。
    private func reminderHelp(_ descriptor: ProviderDescriptor) -> String {
        switch descriptor.claimReminder {
        case .daily(let hour, let grant, _):
            return "每天 \(String(format: "%02d", hour)):00 提醒领取 \(descriptor.displayName) \(grant)"
        case .windowReset:
            return "\(descriptor.displayName) 额度重置时提醒"
        case .none:
            return "\(descriptor.displayName) 已取消每日签到，也没有可读的额度重置窗口，因此没有提醒"
        }
    }

    @ViewBuilder
    private var alertSettings: some View {
        settingRow("智能预警") {
            settingChip(
                "低额度",
                isOn: $store.alertLowBalance,
                iconOn: "exclamationmark.triangle.fill",
                iconOff: "exclamationmark.triangle",
                help: "剩余低于 \(store.lowBalanceThreshold)% 时提醒"
            )
            settingChip(
                "重置前耗尽",
                isOn: $store.alertExhaustion,
                iconOn: "clock.fill",
                iconOff: "clock",
                help: "Codex 预计在额度重置前耗尽时提醒"
            )
            settingChip(
                "消耗加速",
                isOn: $store.alertAcceleration,
                iconOn: "bolt.fill",
                iconOff: "bolt",
                help: "近 15 分钟消耗速度明显高于此前 1 小时时提醒"
            )
        }
        if store.alertLowBalance {
            settingRow("低额度阈值") {
                ForEach([10, 20, 30], id: \.self) { value in
                    thresholdChip(value)
                }
            }
        }
        settingRow("月度预算") {
            TextField("0", value: $store.monthlyBudget, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 76)
                .font(.system(size: 10))
                .monospacedDigit()
            Text("额度")
                .font(Token.caption)
                .foregroundStyle(.secondary)
            Text("0 关闭")
                .font(Token.caption)
                .foregroundStyle(.tertiary)
        }
        .help("额度制平台本月消耗超过该值时提醒，每家独立计数；填 0 关闭。")
    }

    private func thresholdChip(_ value: Int) -> some View {
        Button {
            store.lowBalanceThreshold = value
        } label: {
            chipSurface(active: store.lowBalanceThreshold == value) {
                Text("\(value)%")
                    .monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .help("低于 \(value)% 时提醒，恢复至 \(value + Int(UsageAnalytics.lowRecoveryGap))% 以上后重新布防")
        .accessibilityLabel("低额度阈值 \(value)%")
        .accessibilityAddTraits(store.lowBalanceThreshold == value ? .isSelected : [])
    }

    /// 设置区 chip 的统一外观：选中/开启用系统强调色实底胶囊（跟随用户的系统外观设置），
    /// 与 Qoder 品牌蓝解耦；未选/关闭灰字 + inset 底 + 淡描边。
    /// 密度、样式、阈值与逐平台开关都共用这一套。
    @ViewBuilder
    private func chipSurface<LabelView: View>(
        active: Bool,
        @ViewBuilder label: () -> LabelView
    ) -> some View {
        label()
            .font(.system(size: 11, weight: active ? .semibold : .regular))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .frame(minHeight: 24)
            .fixedSize()
            .foregroundStyle(active ? Color(nsColor: .alternateSelectedControlTextColor) : Color.secondary)
            .background(
                Capsule().fill(active ? Color.accentColor : Token.insetFill)
            )
            .overlay(
                Capsule().stroke(
                    active ? Color.clear : Token.cardStroke.opacity(0.5),
                    lineWidth: Token.hairline
                )
            )
            .contentShape(Capsule())
    }

    /// 页脚那颗模式按钮：三档密度收进一个菜单，标签跟着当前档走。
    private var densityMenu: some View {
        Menu {
            ForEach(PanelDensity.allCases) { density in
                Button {
                    store.density = density
                } label: {
                    if store.density == density {
                        Label(density.title, systemImage: "checkmark")
                    } else {
                        Text(density.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "rectangle.compress.vertical")
                    .font(.system(size: 10, weight: .semibold))
                Text(store.density.title)
                    .font(.system(size: 11, weight: .medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .fixedSize()
            .foregroundStyle(store.density == .full ? Color.secondary : Color.primary)
            .background(
                RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                    .fill(store.density == .full ? Color.clear : Color.primary.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Token.radiusControl, style: .continuous)
                    .stroke(Token.cardStroke.opacity(store.density == .full ? 0.4 : 0.8), lineWidth: Token.hairline)
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .hitTarget(minHeight: 24)
        .help(store.density.help)
    }

    private func densityChip(_ density: PanelDensity) -> some View {
        Button {
            store.density = density
        } label: {
            chipSurface(active: store.density == density) {
                Text(density.title)
            }
        }
        .buttonStyle(.plain)
        .help(density.help)
        .accessibilityLabel("显示密度 \(density.title)")
        .accessibilityAddTraits(store.density == density ? .isSelected : [])
    }

    /// 趋势图范围：只改曲线画多久，预测与日均仍按近 7 天算。
    private func rangeChip(_ days: Int) -> some View {
        Button {
            store.chartRange = days
        } label: {
            chipSurface(active: store.chartRange == days) {
                Text("\(days) 天")
                    .monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .help("趋势图显示近 \(days) 天；耗尽预测与日均仍按近 7 天计算")
        .accessibilityLabel("趋势范围 \(days) 天")
        .accessibilityAddTraits(store.chartRange == days ? .isSelected : [])
    }

    private func styleChip(_ style: MenuBarStyle) -> some View {
        Button {
            store.menuBarStyle = style
        } label: {
            chipSurface(active: store.menuBarStyle == style) {
                Text(style.title)
                    .monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .help("菜单栏显示 \(style.sample)")
        .accessibilityLabel("菜单栏样式 \(style.title)")
        .accessibilityAddTraits(store.menuBarStyle == style ? .isSelected : [])
    }

    private func settingChip(
        _ title: String,
        isOn: Binding<Bool>,
        iconOn: String,
        iconOff: String,
        help: String
    ) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            chipSurface(active: isOn.wrappedValue) {
                HStack(spacing: 4) {
                    Image(systemName: isOn.wrappedValue ? iconOn : iconOff)
                        .font(.system(size: 10, weight: .semibold))
                    Text(title)
                        .monospacedDigit()
                }
            }
        }
        .buttonStyle(.plain)
        .help("\(help)（\(isOn.wrappedValue ? "已开启" : "已关闭")）")
        // 开关状态不能只靠图标和底色表达：补上标签、取值与选中态，VoiceOver 才读得出开没开。
        .accessibilityLabel(title)
        .accessibilityValue(isOn.wrappedValue ? "已开启" : "已关闭")
        .accessibilityHint(help)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    private var aboutRow: some View {
        HStack(spacing: 5) {
            Text("v\(updates.currentVersion)")
                .foregroundStyle(.secondary)
            Text("·")
                .foregroundStyle(.quaternary)
            Button("GitHub") {
                Apps.openURL("https://github.com/pumf/token_tool")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .hitTarget(minHeight: 24)
            .help("打开项目源码")
            Text("·")
                .foregroundStyle(.quaternary)
            Button("MIT") {
                if let license = Bundle.main.url(forResource: "LICENSE", withExtension: "txt") {
                    NSWorkspace.shared.open(license)
                } else {
                    Apps.openURL("https://opensource.org/license/mit")
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .hitTarget(minHeight: 24)
            .help("查看随应用附带的 MIT 许可证")
            if let lastCheckAt = updates.lastCheckAt {
                Text("·")
                    .foregroundStyle(.quaternary)
                Text("检查于 \(Format.ago(lastCheckAt))")
                    .foregroundStyle(.tertiary)
                    .help("GitHub Releases 检查节奏：每次启动查一次，常驻期间每 12 小时一次；也可点击右侧按钮立即检查")
            }
            Spacer(minLength: 4)
            updateControl
        }
        .font(Token.meta)
    }

    @ViewBuilder
    private var updateControl: some View {
        switch updates.state {
        case .checking:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("检查中")
            }
            .foregroundStyle(.secondary)
        case .downloading:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("下载中")
            }
            .foregroundStyle(.secondary)
        case .installing:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("安装中")
            }
            .foregroundStyle(.secondary)
        case .ready:
            Text("安装包已就绪")
                .foregroundStyle(.secondary)
        case .upToDate:
            Button("已是最新 · \(Format.time(updates.lastCheckAt))") {
                updates.checkFromUser()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .hitTarget(minHeight: 24)
            .help("上次检查 \(Format.ago(updates.lastCheckAt))；启动时自动检查，常驻期间每 12 小时一次，点击立即重新检查")
        case .failed(let message):
            Button("重试检查") {
                updates.checkFromUser()
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.warning)
            .hitTarget(minHeight: 24)
            .help(message)
        case .idle, .available:
            Button("检查更新") {
                updates.checkFromUser()
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .hitTarget(minHeight: 24)
            .help("从 GitHub Releases 检查新版本（当前 v\(updates.currentVersion)）")
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Toggle(
                isOn: Binding(
                    get: { store.launchAtLogin },
                    set: { store.setLaunchAtLogin($0) }
                )
            ) {
                Text("开机启动")
                    .font(.system(size: 11))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            Spacer()
            Menu {
                Button("近 7 天") { store.exportHistory(days: 7) }
                Button("近 14 天") { store.exportHistory(days: 14) }
                Button("近 30 天") { store.exportHistory(days: 30) }
                Button("近 90 天") { store.exportHistory(days: 90) }
            } label: {
                Text("导出")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .hitTarget()
            .help("按范围导出用量历史为 CSV")
            Button("诊断") {
                Apps.revealDiagnostics()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .hitTarget()
            .help("在 Finder 中显示本地诊断日志（已脱敏，不含凭据与账号信息）")
            Button(copiedDiagnostics ? "已复制" : "复制诊断") {
                Apps.copy(store.diagnosticsSummary())
                copiedDiagnostics = true
                copiedReset?.cancel()
                copiedReset = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    copiedDiagnostics = false
                }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(copiedDiagnostics ? Theme.workbuddy : Color.secondary)
            .hitTarget()
            .help("复制脱敏诊断摘要（版本、各平台采集状态与最近日志），提问题时直接粘贴")
            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .hitTarget()
        }
    }
}

struct MenuPanel: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var updates: UpdateChecker
    @ObservedObject var motion: PanelMotion
    let maxHeight: CGFloat
    var onHeightChange: ((CGFloat) -> Void)? = nil

    /// 内容自然高度（未裁剪）；为 0 表示还没量过，先按 maxHeight 撑开。
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            if motion.isVisible {
                WaveBackdrop(isActive: true)
                    .transition(.opacity)
            }
            ScrollView(.vertical, showsIndicators: contentHeight > maxHeight + 0.5) {
                MenuContent(store: store, updates: updates)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: PanelContentHeightKey.self, value: proxy.size.height)
                        }
                    )
            }
        }
        .frame(width: Token.panelWidth, height: panelHeight)
        .background(.ultraThinMaterial)
        .onPreferenceChange(PanelContentHeightKey.self) { height in
            let rounded = ceil(height)
            guard rounded > 0, abs(rounded - contentHeight) > 0.5 else { return }
            contentHeight = rounded
            onHeightChange?(rounded)
        }
    }

    private var panelHeight: CGFloat {
        guard contentHeight > 0 else { return maxHeight }
        return min(contentHeight, maxHeight)
    }
}

/// 面板可见性：弹窗关闭后暂停背景动效，避免常驻刷新占 CPU。
final class PanelMotion: ObservableObject {
    @Published var isVisible = false
}

/// 面板底层的三层正弦波背景。周期、振幅各不相同，透明度压得很低，只做氛围不抢读数。
struct WaveBackdrop: View {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private struct Layer {
        let color: Color
        let base: CGFloat
        let amplitude: CGFloat
        let waves: Double
        let speed: Double
        let opacity: Double
    }

    /// 深色下降低品牌色波形的不透明度，避免在深灰面板上过饱和刺眼。
    private var layers: [Layer] {
        let dimFactor: Double = colorScheme == .dark ? 0.55 : 1.0
        return [
            Layer(color: Theme.qoder, base: 0.52, amplitude: 12, waves: 1.6, speed: 0.09, opacity: 0.24 * dimFactor),
            Layer(color: Theme.trae, base: 0.65, amplitude: 16, waves: 1.25, speed: 0.14, opacity: 0.20 * dimFactor),
            Layer(color: Theme.qoder, base: 0.78, amplitude: 20, waves: 1.0, speed: 0.19, opacity: 0.16 * dimFactor)
        ]
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive || reduceMotion)) { timeline in
            Canvas { graphics, size in
                let seconds = reduceMotion ? 1.6 : timeline.date.timeIntervalSinceReferenceDate
                paint(in: &graphics, size: size, seconds: seconds)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func paint(in graphics: inout GraphicsContext, size: CGSize, seconds: Double) {
        guard size.width > 1, size.height > 1 else { return }
        for layer in layers {
            let phase = seconds * layer.speed * 2 * .pi
            let baseY = size.height * layer.base

            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            var x: CGFloat = 0
            while x <= size.width {
                let angle = Double(x / size.width) * 2 * .pi * layer.waves + phase
                let y = baseY + CGFloat(sin(angle)) * layer.amplitude
                path.addLine(to: CGPoint(x: x, y: y))
                x += 3
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()

            graphics.fill(
                path,
                with: .linearGradient(
                    Gradient(colors: [layer.color.opacity(layer.opacity), layer.color.opacity(0.01)]),
                    startPoint: CGPoint(x: 0, y: baseY - layer.amplitude),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
        }
    }
}

private struct PanelContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

enum Apps {
    static func open(bundleID: String, fallback: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: fallback),
                configuration: NSWorkspace.OpenConfiguration()
            )
        }
    }

    static func confirm(title: String, info: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        alert.addButton(withTitle: "继续")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func openURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }

    @discardableResult
    static func copy(_ string: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(string, forType: .string)
    }

    static func revealDiagnostics() {
        let log = Diagnostics.logURL
        let manager = FileManager.default
        try? manager.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: log.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            NSWorkspace.shared.open(log.deletingLastPathComponent())
        }
    }

    static func openTerminal(_ command: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "tell application \"Terminal\" to do script \"\(escaped)\"\ntell application \"Terminal\" to activate"
        NSAppleScript(source: source)?.executeAndReturnError(nil)
    }
}
