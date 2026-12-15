import SwiftUI

/// 额度口径。分析、预测、告警与渲染都按口径分派，而不是按具体供应商，
/// 新增一家供应商时只要归进已有口径就不需要改这些逻辑。
enum QuotaKind: Sendable {
    /// 积分制：有剩余与总量的 Credits，可能带每日领取。
    case credits
    /// 窗口制：按滚动限额窗口计百分比，窗口到点重置。
    case percentWindow
}

/// 领取提醒的形态。
enum ClaimReminder: Sendable {
    /// 每天固定时刻可领取固定额度；body 是到点通知的正文。
    case daily(hour: Int, grant: String, body: String)
    /// 没有领取动作，按最近一个限额窗口的重置时间提醒。
    case windowReset
    /// 这家既没有每日领取、也没有可读的重置窗口：Trae 取消每日签到后就是这种。
    /// 提醒开关置灰，不排通知、不进关注摘要——挂着可点的开关却永远不响比没有开关更糟。
    case none
}

/// 积分制供应商卡片里的额度布局。两家的额度构成不一样，进度条不能共用一种排法。
enum CreditLayout: Sendable {
    /// 套餐额度 + 附加额度两段进度条。
    case planBreakdown
    /// 单一资源包进度条，附资源包数量。
    case resourcePackage
    /// 只有余额、查不到总额度的一家：画不出进度条，显示余额与数据时刻。
    case balanceOnly
}

/// 登录/安装类引导动作。实现仍是显式分支，但集中在一处，不再散落到界面代码。
enum ProviderSetup: Sendable {
    case none
    case qoderCLI
    /// Trae 实时采集：退出并以本机调试端口重启 Trae，让采集器直读内存余额。
    case traeLive
}

/// 一个供应商所需的全部静态信息。
struct ProviderDescriptor: Sendable {
    let id: UsageProvider
    let collectorKey: String
    let displayName: String
    let subtitle: String
    let icon: String
    let menuBarLetter: String
    let color: Color
    let quotaKind: QuotaKind
    /// 卡片脚注里的额度单位；窗口制不使用。
    let creditUnit: String
    /// 积分制的额度排布；窗口制传 nil。
    let creditLayout: CreditLayout?
    let refreshInterval: TimeInterval
    let collectorTimeout: TimeInterval
    let clientName: String
    let clientBundleID: String
    let clientAppPath: String
    let clientHelp: String
    let websiteURL: String
    let websiteHelp: String
    let claimReminder: ClaimReminder
    /// 既有的 UserDefaults 键名，重构不允许改动用户已保存的开关状态。
    let reminderDefaultsKey: String
    let menuBarDefaultsKey: String
    /// 面板展开时是否补采一次。采集节奏慢、又是用户点开面板最想立刻看到的一家才需要。
    let refreshOnPanelOpen: Bool
    let setup: ProviderSetup
    /// 首次在菜单栏是否显示。新接入的一家默认关掉，等用户自己去设置里打开，
    /// 避免一升级就多出几个菜单栏项挤占空间。
    let defaultInMenuBar: Bool

    var isPercent: Bool { quotaKind == .percentWindow }

    /// 这家是否真的能发出提醒。`.none` 的供应商在界面上置灰、恒为关闭。
    var supportsReminder: Bool {
        if case .none = claimReminder { return false }
        return true
    }
}

enum Providers {
    static let all: [ProviderDescriptor] = [
        ProviderDescriptor(
            id: .qoder,
            collectorKey: "qoder",
            displayName: "Qoder",
            subtitle: L("官方 CLI · 账号额度"),
            icon: "curlybraces",
            menuBarLetter: "Q",
            color: Theme.qoder,
            quotaKind: .credits,
            creditUnit: L("额度"),
            creditLayout: .planBreakdown,
            refreshInterval: 60,
            collectorTimeout: 80,
            clientName: "Qoder",
            clientBundleID: "com.qodercn.app",
            clientAppPath: "/Applications/Qoder CN.app",
            clientHelp: L("打开 Qoder CN"),
            websiteURL: "https://qoder.com.cn",
            websiteHelp: L("打开 Qoder 官网"),
            claimReminder: .daily(hour: 10, grant: L("100 额度"), body: L("打开 Qoder 领取今日额度。")),
            reminderDefaultsKey: "reminder.qoder.claim",
            menuBarDefaultsKey: "menuBar.qoder",
            refreshOnPanelOpen: true,
            setup: .qoderCLI,
            defaultInMenuBar: true
        ),
        ProviderDescriptor(
            id: .workbuddy,
            collectorKey: "workbuddy",
            displayName: "WorkBuddy",
            subtitle: L("本机客户端 · 资源包"),
            icon: "briefcase.fill",
            menuBarLetter: "W",
            color: Theme.workbuddy,
            quotaKind: .credits,
            creditUnit: L("额度"),
            creditLayout: .resourcePackage,
            refreshInterval: 60,
            collectorTimeout: 25,
            clientName: "WorkBuddy",
            clientBundleID: "com.tencent.workbuddy.mac",
            clientAppPath: "/Applications/WorkBuddy.app",
            clientHelp: L("打开 WorkBuddy"),
            websiteURL: "https://www.workbuddy.cn",
            websiteHelp: L("打开 WorkBuddy 官网"),
            claimReminder: .daily(hour: 0, grant: L("100 额度"), body: L("打开 WorkBuddy 领取今日额度。")),
            reminderDefaultsKey: "reminder.workbuddy.claim",
            menuBarDefaultsKey: "menuBar.workbuddy",
            refreshOnPanelOpen: false,
            setup: .none,
            defaultInMenuBar: true
        ),
        ProviderDescriptor(
            id: .codex,
            collectorKey: "codex",
            displayName: "Codex",
            subtitle: L("ChatGPT 登录 · 限额窗口"),
            icon: "terminal.fill",
            menuBarLetter: "C",
            color: Theme.codex,
            quotaKind: .percentWindow,
            creditUnit: "",
            creditLayout: nil,
            refreshInterval: 60,
            collectorTimeout: 70,
            clientName: "ChatGPT",
            clientBundleID: "com.openai.codex",
            clientAppPath: "/Applications/ChatGPT.app",
            clientHelp: L("打开 ChatGPT"),
            websiteURL: "https://openai.com/codex/",
            websiteHelp: L("打开 Codex 官网"),
            claimReminder: .windowReset,
            reminderDefaultsKey: "reminder.codex.reset",
            menuBarDefaultsKey: "menuBar.codex",
            refreshOnPanelOpen: false,
            setup: .none,
            defaultInMenuBar: true
        ),
        ProviderDescriptor(
            id: .claude,
            collectorKey: "claude",
            displayName: "Claude Code",
            subtitle: L("官方 CLI · 限额窗口"),
            icon: "sparkles",
            menuBarLetter: "A",
            color: Theme.claude,
            quotaKind: .percentWindow,
            creditUnit: "",
            creditLayout: nil,
            refreshInterval: 60,
            collectorTimeout: 75,
            clientName: "Claude",
            clientBundleID: "com.anthropic.claudefordesktop",
            clientAppPath: "/Applications/Claude.app",
            clientHelp: L("打开 Claude"),
            websiteURL: "https://claude.com/claude-code",
            websiteHelp: L("打开 Claude Code 官网"),
            claimReminder: .windowReset,
            reminderDefaultsKey: "reminder.claude.reset",
            menuBarDefaultsKey: "menuBar.claude",
            refreshOnPanelOpen: false,
            setup: .none,
            defaultInMenuBar: false
        ),
        ProviderDescriptor(
            id: .trae,
            collectorKey: "trae",
            displayName: "Trae",
            subtitle: L("实时 API · 积分余额"),
            icon: "t.square.fill",
            menuBarLetter: "T",
            color: Theme.trae,
            quotaKind: .credits,
            creditUnit: L("额度"),
            creditLayout: .resourcePackage,
            refreshInterval: 60,
            collectorTimeout: 20,
            clientName: "Trae CN",
            clientBundleID: "cn.trae.app",
            clientAppPath: "/Applications/Trae CN.app",
            clientHelp: L("打开 Trae CN"),
            websiteURL: "https://www.trae.cn",
            websiteHelp: L("打开 Trae 官网"),
            claimReminder: .none,
            reminderDefaultsKey: "reminder.trae.claim",
            menuBarDefaultsKey: "menuBar.trae",
            refreshOnPanelOpen: false,
            setup: .traeLive,
            defaultInMenuBar: false
        ),
    ]

    /// 面板与菜单栏的固定展示顺序。
    static let ordered: [ProviderDescriptor] = all

    static func descriptor(_ id: UsageProvider) -> ProviderDescriptor {
        guard let found = all.first(where: { $0.id == id }) else {
            preconditionFailure(L("供应商 %@ 缺少注册表条目", id.rawValue))
        }
        return found
    }
}

extension UsageProvider {
    var descriptor: ProviderDescriptor { Providers.descriptor(self) }
    var quotaKind: QuotaKind { descriptor.quotaKind }
    var displayName: String { descriptor.displayName }
    var menuBarLetter: String { descriptor.menuBarLetter }
    var isPercent: Bool { descriptor.isPercent }
}

/// 一组共用同一个定时器的供应商。
struct RefreshGroup: Sendable {
    let interval: TimeInterval
    let providers: [UsageProvider]
}

extension Providers {
    /// 按刷新节奏分组；组内按超时预算从大到小排，慢的一家先开始采集，
    /// 与重构前 Codex 先、WorkBuddy 后的顺序一致。
    static let groups: [RefreshGroup] = {
        let grouped = Dictionary(grouping: all, by: \.refreshInterval)
        return grouped
            .map { interval, items in
                RefreshGroup(
                    interval: interval,
                    providers: items
                        .sorted { $0.collectorTimeout > $1.collectorTimeout }
                        .map(\.id)
                )
            }
            .sorted { $0.interval < $1.interval }
    }()

    /// 面板展开时补采的供应商：采集节奏慢、又是点开面板最想立刻看到的那几家。
    static let panelRefreshProviders: [UsageProvider] = all
        .filter(\.refreshOnPanelOpen)
        .map(\.id)

    // MARK: 用户自定义顺序（纯函数，方便测试）

    /// 已存顺序里可能残留下架的供应商，也可能缺新接入的一家：都按注册表纠正回来。
    static func order(stored: [String]) -> [UsageProvider] {
        let known = stored.compactMap(UsageProvider.init(rawValue:))
        let missing = all.map(\.id).filter { !known.contains($0) }
        return known + missing
    }

    /// 拖动换位：拖过来的那张落到目标当前的槽位，其余依次补位。
    static func moved(_ order: [UsageProvider], _ dragged: UsageProvider, onto target: UsageProvider) -> [UsageProvider] {
        guard dragged != target,
              let from = order.firstIndex(of: dragged),
              let to = order.firstIndex(of: target) else { return order }
        var result = order
        result.remove(at: from)
        result.insert(dragged, at: to > from ? to - 1 : to)
        return result
    }

    /// 菜单里的上移/下移/置顶：越界就停在两端。
    static func shifted(_ order: [UsageProvider], _ provider: UsageProvider, by offset: Int) -> [UsageProvider] {
        guard let from = order.firstIndex(of: provider) else { return order }
        let to = min(max(0, from + offset), order.count - 1)
        guard to != from else { return order }
        var result = order
        result.remove(at: from)
        result.insert(provider, at: to)
        return result
    }

    // MARK: 卡片显示/隐藏（纯函数，方便测试）

    /// 隐藏名单里可能留着下架或改名前的供应商 id，过滤掉再入库。
    static func hidden(stored: [String]) -> Set<UsageProvider> {
        Set(stored.compactMap(UsageProvider.init(rawValue:)))
    }

    /// 隐藏只从面板里摘掉这一张，顺序本身不动，重新显示时回到原来的槽位。
    static func visible(_ order: [UsageProvider], hidden: Set<UsageProvider>) -> [UsageProvider] {
        order.filter { !hidden.contains($0) }
    }

    // MARK: 彻底停用（纯函数，方便测试）

    /// 停用名单里可能留着下架或改名前的供应商 id，过滤掉再入库。
    static func disabled(stored: [String]) -> Set<UsageProvider> {
        Set(stored.compactMap(UsageProvider.init(rawValue:)))
    }

    /// 停用名单落盘成字符串数组；顺序按注册表走，避免集合顺序让默认值来回抖。
    static func disabledStorage(_ disabled: Set<UsageProvider>) -> [String] {
        all.map(\.id).filter { disabled.contains($0) }.map(\.rawValue)
    }
}
