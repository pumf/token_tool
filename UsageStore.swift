import SwiftUI
import AppKit
import Combine
@preconcurrency import UserNotifications

/// Trae 自动跟随的放行规则。重启会关掉用户的 Trae，所以判定必须可测：
/// 开关、是否在途、熔断计数、是否确认过，四条都满足才允许动手。
enum TraeAutoFollowGate {
    /// 自动重启的放行条件：开关开着、没有重启在途、没触发连续失败熔断。
    static func allowsRestart(enabled: Bool, busy: Bool, failures: Int) -> Bool {
        enabled && !busy && failures < 2
    }

    /// 是否需要先问用户：开关开着但还没确认过。
    static func needsConfirmation(enabled: Bool, confirmed: Bool) -> Bool {
        enabled && !confirmed
    }
}

/// 采集失败后的指数退避规则（纯函数，便于单测）：
/// 第 n 次连续失败后等 base × 2^(n-1) 秒，封顶 15 分钟，避免卡死的通道每个周期都重开子进程。
enum CollectorBackoff {
    static let maximumInterval: TimeInterval = 900

    static func delay(base: TimeInterval, failures: Int) -> TimeInterval {
        let exponent = Double(min(max(failures, 1) - 1, 4))
        return min(base * pow(2, exponent), maximumInterval)
    }

    static func canRetry(now: Date, retryAt: Date?) -> Bool {
        guard let retryAt else { return true }
        return now >= retryAt
    }
}

/// 采集失败后的「怎么办」。错误原文来自 collector.py，这里把它归类成一句可执行建议 +
/// 一个动作。纯函数，便于穷举每条文案分支——Qoder 未登录只给红字、用户不知道要授权，
/// 就是以前缺了这一层。
enum ErrorAdvisor {
    enum Action: Equatable {
        case loginQoder
        case installQoder
        case openClient
        case openWebsite
        case openTerminal(String)
        case openDiagnostics
        case retry
    }

    struct Advice: Equatable {
        let hint: String
        let action: Action
        let title: String
    }

    static func advice(for provider: UsageProvider, message: String) -> Advice? {
        let lower = message.lowercased()
        func has(_ needle: String) -> Bool { lower.contains(needle.lowercased()) }

        switch provider {
        case .qoder:
            // 权限异常排在「未安装」前：qoder_cli_missing_message 会同时提到两者。
            if has(L("权限异常")) || has("permission denied") {
                return Advice(
                    hint: L("CLI 二进制没有执行权限，在终端修复后重试"),
                    action: .openTerminal("chmod +x ~/.local/bin/qoderclicn-*"),
                    title: L("终端修复")
                )
            }
            if has(L("未登录")) || has(L("未进入会话")) {
                return Advice(hint: L("在浏览器完成 Qoder CLI 授权后会自动恢复"), action: .loginQoder, title: L("去登录"))
            }
            if has(L("未安装")) || has(L("安装超时")) || has(L("安装脚本")) {
                return Advice(hint: L("需要官方 CLI 读取额度，安装后自动发起登录"), action: .installQoder, title: L("安装 CLI"))
            }
            if has(L("超时")) || has("timeout") || has("timed out") {
                return Advice(hint: L("CLI 响应慢，可立即重试或等下一轮自动采集"), action: .retry, title: L("重试"))
            }
        case .claude:
            if has(L("未登录")) {
                return Advice(
                    hint: L("在终端执行 claude /login 完成订阅登录"),
                    action: .openTerminal("claude /login"),
                    title: L("终端登录")
                )
            }
            if has(L("未安装")) || has(L("未找到")) {
                return Advice(hint: L("先安装 Claude Code CLI 并订阅登录"), action: .openWebsite, title: L("安装说明"))
            }
            if has(L("超时")) || has(L("返回错误")) || has("http") || has("connection") {
                return Advice(hint: L("服务暂时不可用，可立即重试"), action: .retry, title: L("重试"))
            }
        case .codex:
            if has(L("未找到")) || has(L("未安装")) {
                return Advice(hint: L("安装并登录 ChatGPT 桌面应用后才能读取额度"), action: .openClient, title: L("打开 ChatGPT"))
            }
            if has(L("超时")) || has("http") || has("connection") {
                return Advice(hint: L("网络或服务暂时不可用，可立即重试"), action: .retry, title: L("重试"))
            }
        case .trae:
            // 日志缺失与端口未就绪都指向「先把客户端开起来」，但落点不同：前者还要求登录。
            if has(L("日志")) {
                return Advice(hint: L("打开 Trae 并登录，再看一次额度面板即可产生积分记录"), action: .openClient, title: L("打开 Trae"))
            }
            if has(L("未找到")) || has(L("未能退出")) || has(L("无法启动")) || has(L("调试端口")) {
                return Advice(hint: L("确认 Trae 已正常启动后重试"), action: .openClient, title: L("打开 Trae"))
            }
        case .workbuddy:
            if has(L("超时")) || has(L("连接")) || has("connection") {
                return Advice(hint: L("本地服务暂时不可用，可立即重试"), action: .retry, title: L("重试"))
            }
        }
        return Advice(hint: L("采集失败原因已记入诊断日志，可查看或重试"), action: .openDiagnostics, title: L("诊断日志"))
    }
}

@MainActor
final class UsageStore: ObservableObject {
    /// 一家供应商的运行态。名称、口径、采集节奏、客户端等静态属性都在 Providers 注册表里，
    /// 这里只按供应商索引保存会随采集变化的数据。
    struct ProviderState {
        var result: ProviderResult?
        var error: String?
        var history: [UsageSample] = []
        var lastCollectedAt: Date?
        var isRefreshing = false
        /// 这一家对当前账号不适用时的说明（按 API 计费等）；非 nil 时卡片渲染中性空状态。
        var inapplicable: String?
    }

    @Published private var states: [UsageProvider: ProviderState] = [:]
    /// 菜单栏显示与领取提醒的开关；落盘键名由注册表登记，保持与旧版本一致。
    @Published private var menuBarVisibility: [UsageProvider: Bool] = [:]
    @Published private var reminderVisibility: [UsageProvider: Bool] = [:]
    /// 菜单栏当前显示的是剩余量还是今日消耗，由应用侧的滚动定时器翻转。
    /// 有意不做 @Published：滚动只影响菜单栏标题，由定时器自己重绘，避免每 5 秒触发一次面板测量。
    private(set) var menuBarShowsToday = false
    @Published private(set) var launchAtLogin = LaunchAtLogin.isEnabled
    @Published var alertLowBalance: Bool {
        didSet {
            UserDefaults.standard.set(alertLowBalance, forKey: "alert.low")
            prepareNotificationAuthorization()
            recomputeAttention(now: Date())
        }
    }
    @Published var alertExhaustion: Bool {
        didSet {
            UserDefaults.standard.set(alertExhaustion, forKey: "alert.exhaustion")
            prepareNotificationAuthorization()
            recomputeAttention(now: Date())
        }
    }
    @Published var alertAcceleration: Bool {
        didSet {
            UserDefaults.standard.set(alertAcceleration, forKey: "alert.acceleration")
            prepareNotificationAuthorization()
        }
    }
    @Published var lowBalanceThreshold: Int {
        didSet {
            UserDefaults.standard.set(lowBalanceThreshold, forKey: "alert.low.threshold")
            resetLowAlertState()
            recomputeAttention(now: Date())
        }
    }
    /// 额度制平台的月度预算（额度），本月消耗超过它时告警；0 表示关闭。
    @Published var monthlyBudget: Int {
        didSet {
            // 不能再无条件写回 monthlyBudget：didSet 里改自己是无限递归，会把栈跑爆直接崩溃。
            let clamped = max(0, monthlyBudget)
            if clamped != monthlyBudget {
                monthlyBudget = clamped
            }
            UserDefaults.standard.set(clamped, forKey: "alert.budget.monthly")
            recomputeAttention(now: Date())
        }
    }
    @Published var menuBarHighlight: Bool {
        didSet { UserDefaults.standard.set(menuBarHighlight, forKey: "attention.menuBar.highlight") }
    }
    @Published var menuBarBlink: Bool {
        didSet { UserDefaults.standard.set(menuBarBlink, forKey: "attention.menuBar.blink") }
    }
    /// 面板密度：常规 / 简单 / 极简。旧版本只有 ui.simpleMode 布尔，首次启动时迁移。
    @Published var density: PanelDensity {
        didSet { UserDefaults.standard.set(density.rawValue, forKey: "ui.density") }
    }
    /// 简单与极简都属于「收起来」，卡片外壳的紧凑排法沿用这个判断。
    var simpleMode: Bool { density != .full }
    var minimalMode: Bool { density == .minimal }
    /// 卡片顺序，用户拖动后写入 ui.card.order；注册表顺序是兜底默认值。
    @Published var cardOrder: [UsageProvider] {
        didSet { UserDefaults.standard.set(cardOrder.map(\.rawValue), forKey: "ui.card.order") }
    }
    /// 隐藏起来的卡片写入 ui.card.hidden：只是面板不占高度，采集、历史、菜单栏、提醒照常。
    @Published var hiddenCards: Set<UsageProvider> {
        didSet {
            UserDefaults.standard.set(hiddenCards.map(\.rawValue).sorted(), forKey: "ui.card.hidden")
        }
    }
    /// 完整顺序，含被隐藏的卡片：菜单栏文字、悬浮提示、设置页的开关都用它。
    var orderedProviders: [ProviderDescriptor] { cardOrder.map { $0.descriptor } }
    /// 面板、本周汇总只画没被隐藏的那几张，新接入的一家永远排在末尾。
    var panelProviders: [ProviderDescriptor] {
        Providers.visible(cardOrder, hidden: hiddenCards).map { $0.descriptor }
    }
    var hiddenCount: Int { hiddenCards.count }
    @Published var menuBarStyle: MenuBarStyle {
        didSet { UserDefaults.standard.set(menuBarStyle.rawValue, forKey: "menuBar.style") }
    }
    /// 全局快捷键 ⌥⇧T 展开/收起面板。
    @Published var hotKeyEnabled: Bool {
        didSet { UserDefaults.standard.set(hotKeyEnabled, forKey: "hotkey.enabled") }
    }
    @Published private(set) var attentionItems: [AttentionItem] = []
    @Published private(set) var attentionSince: Date?
    @Published private(set) var mutedUntil: Date?
    @Published private(set) var notificationsDenied = false

    /// Trae 自动跟随：Trae 刚启动且没带调试端口时，自动退出并带端口重启它。
    /// 关掉后不再探测、不再重启；手动「立即重启」不受这个开关影响。
    @Published var traeAutoFollowEnabled: Bool {
        didSet { UserDefaults.standard.set(traeAutoFollowEnabled, forKey: "trae.autoFollow.enabled") }
    }

    /// 趋势图范围（天）。只影响曲线画多久，预测与日均仍按近 7 天口径算。
    @Published var chartRange: Int {
        didSet { UserDefaults.standard.set(chartRange, forKey: "ui.chart.range") }
    }

    /// 面板底层的流动波形背景；关掉省电，也作为「减少动态」偏好之外的显式开关。
    @Published var waveBackdropEnabled: Bool {
        didSet { UserDefaults.standard.set(waveBackdropEnabled, forKey: "ui.wave.enabled") }
    }

    /// 彻底停用的供应商：不采集、不提醒、不告警、不进菜单栏，Trae 也不再自动跟随。
    /// 与「隐藏卡片」不同——隐藏只是面板不占高度，采集照旧；停用是真的不再碰这一家。
    @Published var disabledProviders: Set<UsageProvider> {
        didSet {
            UserDefaults.standard.set(
                Providers.disabledStorage(disabledProviders),
                forKey: "ui.provider.disabled"
            )
        }
    }

    /// 第一次自动重启前问过用户没有。问过一次就不再问，避免每次开 Trae 都弹窗。
    private static let traeAutoFollowConfirmedKey = "trae.autoFollow.confirmed"

    private lazy var notificationCenter = UNUserNotificationCenter.current()
    /// 历史与缓存的编码/写盘都交给它的串行后台队列，主线程只交出快照。
    private let writer = LocalDataWriter()

    nonisolated private static var cacheURL: URL { LocalDataWriter.defaultDirectory.appendingPathComponent("cache.json") }

    nonisolated private static var historyURL: URL { LocalDataWriter.defaultDirectory.appendingPathComponent("history.json") }

    /// 每次写入前轮换出来的上一份历史，主文件损坏时用它回退。
    nonisolated private static var historyBackupURL: URL {
        LocalDataWriter.defaultDirectory.appendingPathComponent("history.json.bak")
    }

    private var refreshTimers: [Timer] = []

    /// 首次升级到新版本时执行一次性迁移。用 UserDefaults 里的 lastRunVersion 标记
    /// 已执行过，避免每次启动都跑。迁移要放在任何依赖被迁移值的逻辑之前。
    private static func runMigrationsIfNeeded() {
        let defaults = UserDefaults.standard
        let lastRun = defaults.string(forKey: "migration.lastRunVersion") ?? ""
        let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
        // 只在 lastRun 早于当前版本时跑迁移，然后把 lastRun 记成当前。
        // 用简单字典按版本号升序排列判断先后（TokenTool 版本号一直是 x.y.z，够用）。
        let migrationHistory: [(version: String, block: () -> Void)] = [
            ("1.8.10", {
                // Trae 取消了每日签到活动：关掉 reminder.trae.claim 开关
                defaults.set(false, forKey: "reminder.trae.claim")
                // 同时清掉已经排出去的每日签到通知（如果有）
                UNUserNotificationCenter.current().removePendingNotificationRequests(
                    withIdentifiers: ["reminder.trae.claim"]
                )
            }),
        ]
        for entry in migrationHistory where compareVersion(entry.version, lastRun) > 0 {
            entry.block()
        }
        defaults.set(current, forKey: "migration.lastRunVersion")
    }

    /// 版本号比较：a > b 返回正数，相等返回 0，a < b 返回负数。
    private static func compareVersion(_ a: String, _ b: String) -> Int {
        let pa = a.split(separator: ".").compactMap { Int($0) }
        let pb = b.split(separator: ".").compactMap { Int($0) }
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va - vb }
        }
        return 0
    }

    private static func storedFlag(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    private static func storedLowThreshold() -> Int {
        let value = UserDefaults.standard.integer(forKey: "alert.low.threshold")
        return [10, 20, 30].contains(value) ? value : 20
    }

    private static func storedDensity() -> PanelDensity {
        PanelDensity.stored(
            raw: UserDefaults.standard.string(forKey: "ui.density"),
            legacySimple: UserDefaults.standard.object(forKey: "ui.simpleMode") as? Bool
        )
    }

    private static func storedCardOrder() -> [UsageProvider] {
        Providers.order(stored: UserDefaults.standard.stringArray(forKey: "ui.card.order") ?? [])
    }

    private static func storedHiddenCards() -> Set<UsageProvider> {
        Providers.hidden(stored: UserDefaults.standard.stringArray(forKey: "ui.card.hidden") ?? [])
    }

    /// 注册表里的刷新节奏分组，间隔小的排在前面。
    private static let groups = Providers.groups

    init(refreshOnStart: Bool = true) {
        alertLowBalance = Self.storedFlag("alert.low")
        alertExhaustion = Self.storedFlag("alert.exhaustion")
        alertAcceleration = Self.storedFlag("alert.acceleration")
        lowBalanceThreshold = Self.storedLowThreshold()
        monthlyBudget = max(0, UserDefaults.standard.integer(forKey: "alert.budget.monthly"))
        menuBarHighlight = Self.storedFlag("attention.menuBar.highlight")
        menuBarBlink = Self.storedFlag("attention.menuBar.blink")
        density = Self.storedDensity()
        cardOrder = Self.storedCardOrder()
        hiddenCards = Self.storedHiddenCards()
        menuBarStyle = MenuBarStyle(rawValue: UserDefaults.standard.string(forKey: "menuBar.style") ?? "") ?? .classic
        hotKeyEnabled = Self.storedFlag("hotkey.enabled")
        traeAutoFollowEnabled = Self.storedFlag("trae.autoFollow.enabled")
        chartRange = UsageAnalytics.normalizedChartRange(
            UserDefaults.standard.integer(forKey: "ui.chart.range")
        )
        waveBackdropEnabled = UserDefaults.standard.object(forKey: "ui.wave.enabled") as? Bool ?? true
        disabledProviders = Providers.disabled(
            stored: UserDefaults.standard.stringArray(forKey: "ui.provider.disabled") ?? []
        )
        let muteEpoch = UserDefaults.standard.double(forKey: "attention.mute.until")
        mutedUntil = muteEpoch > 0 ? Date(timeIntervalSince1970: muteEpoch) : nil
        for descriptor in Providers.all {
            states[descriptor.id] = ProviderState()
            menuBarVisibility[descriptor.id] = UserDefaults.standard.object(forKey: descriptor.menuBarDefaultsKey) as? Bool ?? descriptor.defaultInMenuBar
            reminderVisibility[descriptor.id] = descriptor.supportsReminder
                && Self.storedFlag(descriptor.reminderDefaultsKey)
        }
        Self.runMigrationsIfNeeded()
        loadCache()
        // 历史解码量随天数增长（10 万样本 ~170ms），挪到后台；解码完成后再回填并补种缓存样本。
        startHistoryLoad()
        recomputeAttention(now: Date())
        guard refreshOnStart else { return }
        refreshReminders()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.prepareNotificationAuthorization()
        }
        // 采集器都是子进程，启动时按分组错峰开跑，避免几家的 python3 同时抢 CPU。
        for (index, group) in Self.groups.enumerated() {
            let delay = Double(index) * 1.2
            if delay == 0 {
                refresh(group.providers)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.refresh(group.providers)
                }
            }
        }
        scheduleTimers()
        startTraeAutoWatch()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAll(force: false) }
        }
        // 正常退出时把节流中的 history 立即落盘，避免白丢最后几分钟的样本。
        DistributedNotificationCenter.default().addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // 闭包明确跑在 .main 队列，用 assumeIsolated 满足主 actor 隔离检查。
            MainActor.assumeIsolated {
                guard let self else { return }
                self.flushHistoryNow()
                // 写入已挪到后台串行队列：退出前等它把在途的历史与缓存写完。
                self.writer.flushSync()
            }
        }
    }

    // MARK: 按供应商索引的运行态

    func result(for provider: UsageProvider) -> ProviderResult? { states[provider]?.result }
    func error(for provider: UsageProvider) -> String? { states[provider]?.error }

    /// 错误卡的「怎么办」：只在确实处于错误态时给建议，避免给不适用/正常态乱配动作。
    func advice(for provider: UsageProvider) -> ErrorAdvisor.Advice? {
        guard let message = error(for: provider) else { return nil }
        return ErrorAdvisor.advice(for: provider, message: message)
    }
    /// 非 nil 表示这一家对当前账号不适用（按 API 计费等），不是采集失败。
    func inapplicableNote(for provider: UsageProvider) -> String? { states[provider]?.inapplicable }
    func history(for provider: UsageProvider) -> [UsageSample] { states[provider]?.history ?? [] }
    func lastCollectedAt(for provider: UsageProvider) -> Date? { states[provider]?.lastCollectedAt }
    func isRefreshing(_ provider: UsageProvider) -> Bool { states[provider]?.isRefreshing ?? false }
    func isShownInMenuBar(_ provider: UsageProvider) -> Bool { menuBarVisibility[provider] ?? true }
    /// 不支持提醒的供应商恒为关闭：旧版本可能已经把开关存成 true，但那种形态根本发不出通知。
    /// 停用的供应商同样不再提醒。
    func isReminderEnabled(_ provider: UsageProvider) -> Bool {
        guard provider.descriptor.supportsReminder, !isProviderDisabled(provider) else { return false }
        return reminderVisibility[provider] ?? true
    }

    func menuBarBinding(for provider: UsageProvider) -> Binding<Bool> {
        Binding(
            get: { self.isShownInMenuBar(provider) },
            set: { value in
                self.menuBarVisibility[provider] = value
                UserDefaults.standard.set(value, forKey: provider.descriptor.menuBarDefaultsKey)
            }
        )
    }

    func reminderBinding(for provider: UsageProvider) -> Binding<Bool> {
        // 不支持提醒的供应商给一个恒为 false 的绑定：界面置灰，点不动，也不会把 true 写回默认项。
        guard provider.descriptor.supportsReminder else {
            return Binding(get: { false }, set: { _ in })
        }
        return Binding(
            get: { self.isReminderEnabled(provider) },
            set: { value in
                self.reminderVisibility[provider] = value
                UserDefaults.standard.set(value, forKey: provider.descriptor.reminderDefaultsKey)
                self.reminderSettingChanged()
            }
        )
    }

    /// 拖到另一张卡片上：拖动的那张落到目标当前的槽位，其余依次补位。
    func moveCard(_ dragged: UsageProvider, onto target: UsageProvider) {
        cardOrder = Providers.moved(cardOrder, dragged, onto: target)
    }

    /// 右键菜单的兜底通道：菜单栏面板里拖动不一定稳，上移/下移/置顶总能用。
    func shiftCard(_ provider: UsageProvider, by offset: Int) {
        cardOrder = Providers.shifted(cardOrder, provider, by: offset)
    }

    func resetCardOrder() {
        cardOrder = Providers.all.map(\.id)
    }

    func setCardVisible(_ provider: UsageProvider, _ visible: Bool) {
        if visible {
            hiddenCards.remove(provider)
        } else {
            hiddenCards.insert(provider)
        }
    }

    func showAllCards() { hiddenCards = [] }

    func cardVisibilityBinding(for provider: UsageProvider) -> Binding<Bool> {
        Binding(
            get: { !self.hiddenCards.contains(provider) },
            set: { self.setCardVisible(provider, $0) }
        )
    }

    func isProviderDisabled(_ provider: UsageProvider) -> Bool { disabledProviders.contains(provider) }

    /// 停用/恢复一家平台。停用后立刻重排提醒与关注摘要，不等下一个采集周期。
    func setProviderDisabled(_ provider: UsageProvider, _ disabled: Bool) {
        if disabled {
            guard !disabledProviders.contains(provider) else { return }
            disabledProviders.insert(provider)
            // 清掉这一家的告警冷却与残留错误，重新启用时从干净状态开始布防。
            UserDefaults.standard.removeObject(forKey: "alert.low.\(provider.rawValue).last")
            states[provider]?.error = nil
        } else {
            guard disabledProviders.contains(provider) else { return }
            disabledProviders.remove(provider)
        }
        refreshReminders()
        recomputeAttention(now: Date())
    }

    /// 设置区开关的语义是「这家还在采集吗」，所以对停用状态取反。
    func providerEnabledBinding(for provider: UsageProvider) -> Binding<Bool> {
        Binding(
            get: { !self.isProviderDisabled(provider) },
            set: { self.setProviderDisabled(provider, !$0) }
        )
    }

    /// 页脚的采集时间戳：节奏最快的一组沿用的是「刷新」这个叫法，其余按组内供应商名。
    var refreshSummaries: [(label: String, at: Date?)] {
        Self.groups.enumerated().map { index, group in
            let label = index == 0
                ? L("刷新")
                : group.providers.map(\.displayName).joined(separator: "/")
            let at = group.providers.compactMap { states[$0]?.lastCollectedAt }.max()
            return (label, at)
        }
    }

    var isRefreshing: Bool { Providers.all.contains { self.isRefreshing($0.id) } }
    var lowThreshold: Double { Double(lowBalanceThreshold) }
    var lowRecovery: Double { lowThreshold + UsageAnalytics.lowRecoveryGap }

    var attentionKind: AttentionKind { attentionItems.map(\.kind).max() ?? .none }
    var isAttentionMuted: Bool {
        guard let mutedUntil else { return false }
        return mutedUntil > Date()
    }
    var mutedDescription: String {
        guard let mutedUntil else { return "" }
        return L("静音中，%@ 自动恢复提醒", Format.time(mutedUntil))
    }

    private(set) var attentionIdentity: String = ""

    /// 菜单栏是否需要闪动：新出现的提醒在 60 秒内、且用户还没打开过面板。
    func attentionBlinkActive(now: Date) -> Bool {
        guard menuBarHighlight, menuBarBlink, !isAttentionMuted, attentionKind != .none else {
            return false
        }
        guard let since = attentionSince, acknowledgedAt < since else { return false }
        return now.timeIntervalSince(since) <= UsageAnalytics.attentionBlinkDuration
    }

    func markAttentionSeen() {
        acknowledgedAt = Date()
    }

    private var acknowledgedAt = Date.distantPast

    func muteAttention(minutes: Int = 30) {
        let until = Date().addingTimeInterval(TimeInterval(minutes * 60))
        mutedUntil = until
        UserDefaults.standard.set(until.timeIntervalSince1970, forKey: "attention.mute.until")
        recomputeAttention(now: Date())
    }

    func unmuteAttention() {
        mutedUntil = nil
        UserDefaults.standard.removeObject(forKey: "attention.mute.until")
        recomputeAttention(now: Date())
    }

    func dismissClaimToday(_ provider: UsageProvider) {
        UserDefaults.standard.set(
            Self.dayKey(Date()),
            forKey: "attention.claim.dismiss.\(provider.rawValue)"
        )
        recomputeAttention(now: Date())
    }

    func openClient(_ provider: UsageProvider) {
        let descriptor = provider.descriptor
        Apps.open(bundleID: descriptor.clientBundleID, fallback: descriptor.clientAppPath)
    }

    private static func dayKey(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private static func monthKey(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", components.year ?? 0, components.month ?? 0)
    }

    private func recomputeAttention(now: Date) {
        if let mutedUntil, mutedUntil <= now {
            self.mutedUntil = nil
            UserDefaults.standard.removeObject(forKey: "attention.mute.until")
        }
        var items: [AttentionItem] = []
        if mutedUntil == nil {
            for provider in UsageProvider.allCases {
                guard !isProviderDisabled(provider) else { continue }
                guard let result = availableResult(for: provider) else { continue }
                let input = usageInput(result)
                if let item = warningItem(provider: provider, input: input) {
                    items.append(item)
                } else if let item = claimItem(provider: provider, input: input, now: now) {
                    items.append(item)
                }
            }
        }
        let ordered = items.filter { $0.kind == .warning } + items.filter { $0.kind == .claim }
        applyAttention(ordered)
    }

    private func applyAttention(_ items: [AttentionItem]) {
        attentionItems = items
        let identity = items.map { "\($0.id):\($0.kind.rawValue)" }.joined(separator: ",")
        guard identity != attentionIdentity else { return }
        attentionIdentity = identity
        attentionSince = identity.isEmpty ? nil : Date()
    }

    private func warningItem(provider: UsageProvider, input: UsageInput) -> AttentionItem? {
        let percent = UsageAnalytics.currentPercent(provider: provider, input: input)
        if alertLowBalance, let percent, percent <= lowThreshold {
            return AttentionItem(
                id: "low.\(provider.rawValue)",
                provider: provider,
                kind: .warning,
                icon: "exclamationmark.triangle.fill",
                title: L("%@ 剩余 %@%", provider.displayName, Int(percent.rounded())),
                detail: L("已低于 %@% 阈值，请留意消耗或等待额度重置。", Int(lowThreshold)),
                actionTitle: L("打开 %@", provider.descriptor.clientName),
                canDismiss: false
            )
        }
        if alertExhaustion,
           let forecast = forecast(for: provider),
           forecast.warning,
           forecast.text.hasSuffix(L("后耗尽")) {
            let detail: String
            if provider.isPercent,
               let risk = forecast.windows.filter({ $0.exhaustsBeforeReset })
                   .min(by: { $0.exhaustAt < $1.exhaustAt }),
               let reset = risk.resetsAt {
                detail = L("预计 %@ 耗尽，早于重置时间 %@。", Format.reset(Int(risk.exhaustAt.timeIntervalSince1970)), Format.reset(Int(reset.timeIntervalSince1970)))
            } else {
                detail = L("按近期净消耗速度估算，剩余额度撑不到下一次领取或重置。")
            }
            return AttentionItem(
                id: "exhaust.\(provider.rawValue)",
                provider: provider,
                kind: .warning,
                icon: "hourglass",
                title: "\(provider.displayName) \(forecast.text)",
                detail: detail,
                actionTitle: L("打开 %@", provider.descriptor.clientName),
                canDismiss: false
            )
        }
        return budgetWarningItem(provider: provider, input: input)
    }

    /// 月度预算超支：额度制平台本月消耗超过设定值时常驻提示，随月初消耗清零自动消失。
    private func budgetWarningItem(provider: UsageProvider, input: UsageInput) -> AttentionItem? {
        guard monthlyBudget > 0, !provider.isPercent,
              let consumed = UsageAnalytics.monthConsumed(
                  provider: provider, input: input, samples: history(for: provider)
              ),
              consumed > Double(monthlyBudget) else { return nil }
        return AttentionItem(
            id: "budget.\(provider.rawValue)",
            provider: provider,
            kind: .warning,
            icon: "chart.line.uptrend.xyaxis",
            title: L("%@ 本月消耗超预算", provider.displayName),
            detail: L("本月已消耗 %@ 额度，超出 %@ 额度预算。", Format.credits(consumed), Format.credits(Double(monthlyBudget))),
            actionTitle: L("打开 %@", provider.descriptor.clientName),
            canDismiss: false
        )
    }

    private func claimItem(provider: UsageProvider, input: UsageInput, now: Date) -> AttentionItem? {
        guard isReminderEnabled(provider) else { return nil }
        switch provider.descriptor.claimReminder {
        case let .daily(hour, grant, _):
            return dailyClaimItem(
                provider: provider,
                claimHour: hour,
                grant: grant,
                input: input,
                now: now
            )
        case .windowReset:
            return windowResetClaimItem(provider: provider, input: input, now: now)
        case .none:
            return nil
        }
    }

    /// 窗口制没有「领取」动作，改在最近一个限额窗口即将重置时提醒。
    private func windowResetClaimItem(provider: UsageProvider, input: UsageInput, now: Date) -> AttentionItem? {
        let nowTs = now.timeIntervalSince1970
        let upcoming = input.windows.compactMap { item -> (UsageWindow, Int)? in
            guard let reset = item.resetsAt,
                  Double(reset) - nowTs > 0,
                  Double(reset) - nowTs <= 20 * 60 else {
                return nil
            }
            return (item, reset)
        }
        guard let (window, reset) = upcoming.min(by: { $0.1 < $1.1 }) else { return nil }
        let key = "attention.claim.dismiss.\(provider.rawValue)"
        if UserDefaults.standard.string(forKey: key) == Self.dayKey(now) { return nil }
        return AttentionItem(
            id: "claim.\(provider.rawValue)",
            provider: provider,
            kind: .claim,
            icon: "clock.arrow.circlepath",
            title: L("%@ %@窗口即将重置", provider.displayName, UsageAnalytics.windowText(window.minutes)),
            detail: L("%@ 刷新额度，重置后可继续使用。", Format.reset(reset)),
            actionTitle: L("打开 %@", provider.descriptor.clientName),
            canDismiss: true
        )
    }

    private func dailyClaimItem(
        provider: UsageProvider,
        claimHour: Int,
        grant: String,
        input: UsageInput,
        now: Date
    ) -> AttentionItem? {
        guard input.remaining != nil, let total = input.total, total > 0 else { return nil }
        guard let claimAt = Calendar.current.date(
            bySettingHour: claimHour, minute: 0, second: 0, of: now
        ), now >= claimAt else { return nil }
        let key = "attention.claim.dismiss.\(provider.rawValue)"
        if UserDefaults.standard.string(forKey: key) == Self.dayKey(now) { return nil }
        guard !receivedClaimToday(provider: provider, input: input, now: now) else { return nil }
        return AttentionItem(
            id: "claim.\(provider.rawValue)",
            provider: provider,
            kind: .claim,
            icon: "gift.fill",
            title: L("%@ 今日 %@待领取", provider.displayName, grant),
            detail: L("领取成功后此提示会自动消失；今天不需要可先忽略。"),
            actionTitle: L("打开 %@", provider.descriptor.clientName),
            canDismiss: true
        )
    }

    /// 今天是否已经领到过量：领取会把剩余与总量同时抬高，消耗只让剩余下降，
    /// 资源包过期则让总量下降，因此「任一相邻样本出现增加」就是已领取的可靠信号。
    /// 判定从当天 00:00 起算而不是从领取时点起算，提前或延后领取都不会误报。
    /// 历史是 5 分钟一个采样点，所以还要把最新一次采集值当作相邻点再比一次。
    private func receivedClaimToday(
        provider: UsageProvider,
        input: UsageInput,
        now: Date
    ) -> Bool {
        let dayStart = Int(Calendar.current.startOfDay(for: now).timeIntervalSince1970)
        let samples = history(for: provider).sorted { $0.at < $1.at }
        guard var baseline = samples.last(where: { $0.at < dayStart }) ?? samples.first else { return false }
        for sample in samples where sample.at >= dayStart {
            if Self.grew(from: baseline, to: sample) { return true }
            baseline = sample
        }
        return Self.grew(
            from: baseline,
            to: UsageSample(
                at: 0,
                remaining: input.remaining,
                total: input.total,
                remainingPercent: nil,
                windows: nil
            )
        )
    }

    private static func grew(from previous: UsageSample, to current: UsageSample) -> Bool {
        if let value = previous.remaining, let next = current.remaining, next > value + 0.5 { return true }
        if let value = previous.total, let next = current.total, next > value + 0.5 { return true }
        return false
    }

    /// 一次采集的目标：名称、超时预算与退避基准全部来自注册表。
    /// Codex 需要等本机 app-server 应答，WorkBuddy 走本机 socket，分开给预算，
    /// 一家挂死不会把另一家已经采好的数据一起超时掉。
    private struct CollectionTarget: Sendable {
        let provider: UsageProvider

        var name: String { provider.descriptor.collectorKey }
        var title: String { provider.displayName }
        var timeout: TimeInterval { provider.descriptor.collectorTimeout }
        var baseInterval: TimeInterval { provider.descriptor.refreshInterval }
    }

    /// 环境类失败（超时、python3 缺失、输出不可解析）按指数退避，避免每个周期反复重开子进程。
    private var collectorFailures: [UsageProvider: Int] = [:]
    private var collectorRetryAt: [UsageProvider: Date] = [:]

    private func canCollect(_ provider: UsageProvider) -> Bool {
        CollectorBackoff.canRetry(now: Date(), retryAt: collectorRetryAt[provider])
    }

    private func registerFailure(_ target: CollectionTarget, message: String) {
        let failures = (collectorFailures[target.provider] ?? 0) + 1
        collectorFailures[target.provider] = failures
        let interval = CollectorBackoff.delay(base: target.baseInterval, failures: failures)
        collectorRetryAt[target.provider] = Date().addingTimeInterval(interval)
        Diagnostics.record(
            "collector",
            L("%@ 连续 %@ 次采集失败，%@ 秒后重试：%@", target.name, failures, Int(interval), message)
        )
    }

    private func resetFailures(_ target: CollectionTarget) {
        guard collectorFailures[target.provider] != nil else { return }
        Diagnostics.record("collector", L("%@ 采集恢复", target.name))
        collectorFailures[target.provider] = nil
        collectorRetryAt[target.provider] = nil
    }

    private func setError(_ message: String?, for provider: UsageProvider) {
        states[provider]?.error = message
    }

    private func consume(_ run: CollectorRunner.RunResult, from target: CollectionTarget) {
        // 采集在途时用户可能刚把这家停用：结果直接丢弃，不再写回状态。
        guard !isProviderDisabled(target.provider) else { return }
        guard let output = run.output else {
            let message = run.error ?? L("采集器运行失败")
            registerFailure(target, message: message)
            setError(message, for: target.provider)
            return
        }
        resetFailures(target)
        if let fatal = output.providerErrors["all"] {
            setError(fatal, for: target.provider)
            Diagnostics.record("collector", "\(target.name)：\(fatal)")
            return
        }
        guard let result = output.providers?[target.name] else {
            let message = output.providerErrors[target.name] ?? L("采集器未返回 %@ 数据", target.title)
            setError(message, for: target.provider)
            Diagnostics.record("collector", "\(target.name)：\(message)")
            return
        }
        apply(result, to: target.provider)
    }

    /// 手动刷新强制采集一次；唤醒默认尊重退避窗口——环境类故障（python3 缺失等）
    /// 若已被退避，每次唤醒都强开五个必败子进程只会白烧 CPU。
    func refreshAll(force: Bool = true) {
        for group in Self.groups {
            refresh(group.providers, force: force)
        }
    }

    /// 一批采集目标：跳过停用、在途与仍在退避窗口里的供应商。
    private func targets(_ providers: [UsageProvider], force: Bool) -> [CollectionTarget] {
        providers
            .filter {
                !self.isProviderDisabled($0)
                    && !self.isRefreshing($0)
                    && (force || self.canCollect($0))
            }
            .map { CollectionTarget(provider: $0) }
    }

    func refresh(_ providers: [UsageProvider], force: Bool = false) {
        let batch = targets(providers, force: force)
        guard !batch.isEmpty else { return }
        for target in batch { states[target.provider]?.isRefreshing = true }
        Task.detached(priority: .utility) { [weak self] in
            guard let store = self else { return }
            // 组内并行采集、谁先采完谁先回主线程更新：慢的一家（最多等满自己的超时）
            // 不会压着已经采好的一家让面板等到最后才刷新。
            await withTaskGroup(of: (CollectorRunner.RunResult, CollectionTarget).self) { group in
                for target in batch {
                    group.addTask {
                        (CollectorRunner.run(provider: target.name, timeout: target.timeout), target)
                    }
                }
                for await (run, target) in group {
                    await MainActor.run { store.consume(run, from: target) }
                }
            }
            await MainActor.run {
                let finished = Date()
                for target in batch {
                    store.states[target.provider]?.isRefreshing = false
                    store.states[target.provider]?.lastCollectedAt = finished
                }
                store.saveCache()
                store.recomputeAttention(now: finished)
            }
        }
    }

    enum QoderSetupPhase: Equatable {
        case idle
        case installing
        case preparing
        case waitingAuth(URL)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .installing, .preparing, .waitingAuth:
                return true
            default:
                return false
            }
        }
    }

    enum TraeLivePhase: Equatable {
        case idle
        case restarting
    }

    @Published private(set) var qoderSetup: QoderSetupPhase = .idle
    private var loginPoll: Task<Void, Never>?

    /// Trae 重启流程的互斥标记：进行中不允许再触发第二次重启（内部状态，不直接驱动 UI）。
    @Published private(set) var traeLivePhase: TraeLivePhase = .idle

    func installQoderCLI() {
        guard !qoderSetup.isBusy else { return }
        guard Apps.confirm(
            title: L("安装 Qoder CLI"),
            info: L("将从 Qoder 官方地址下载并执行安装脚本，完成后自动在浏览器发起登录授权。")
        ) else { return }
        qoderSetup = .installing
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = CollectorRunner.action("qoder-install", timeout: 320)
            guard let self else { return }
            await MainActor.run {
                if let error = result.error {
                    self.qoderSetup = .failed(error)
                    self.setError(error, for: .qoder)
                    return
                }
                self.qoderSetup = .idle
                self.loginQoderCLI()
            }
        }
    }

    func loginQoderCLI() {
        guard !qoderSetup.isBusy else { return }
        qoderSetup = .preparing
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = CollectorRunner.action("qoder-login", timeout: 45)
            guard let self else { return }
            await MainActor.run {
                if let error = result.error {
                    self.qoderSetup = .failed(error)
                    return
                }
                guard let string = result.action?.url, let url = URL(string: string) else {
                    self.qoderSetup = .failed(L("未获取到授权链接，请稍后重试"))
                    return
                }
                NSWorkspace.shared.open(url)
                self.qoderSetup = .waitingAuth(url)
                self.pollQoderLogin()
            }
        }
    }

    func cancelQoderSetup() {
        loginPoll?.cancel()
        loginPoll = nil
        qoderSetup = .idle
    }

    // MARK: - Trae 实时采集自动跟随

    /// 已处理过的 Trae 主进程 PID：无论端口是否带上，一个进程只自动处理一次，防止反复重启。
    private var handledTraePid: Int?

    /// 自动重启连续失败的熔断计数：重启失败后新 PID 又满足条件会形成循环重启，
    /// 连续失败 2 次就停用自动跟随，等下次「带端口启动成功」再复位。
    private var traeAutoFailures = 0

    private func startTraeAutoWatch() {
        let persisted = UserDefaults.standard.integer(forKey: "trae.autoHandledPid")
        handledTraePid = persisted == 0 ? nil : persisted
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Timer 挂在主 RunLoop 上，闭包已在主线程；跳回 MainActor 消除隔离警告
            Task { @MainActor [weak self] in await self?.checkTraeAutoLive() }
        }
        RunLoop.main.add(timer, forMode: .common)
        Task { @MainActor [weak self] in await self?.checkTraeAutoLive() }
    }

    /// Trae 刚启动（<60 秒）且未带调试端口时自动重启补上端口；
    /// 已运行较久的进程不动——那时用户可能正跑着 agent 会话，留给手动处理。
    private func checkTraeAutoLive() async {
        // 关掉自动跟随就不再探测：省掉每 15 秒一次的 ps，也绝不会再动用户的 Trae。
        guard TraeAutoFollowGate.allowsRestart(
            enabled: traeAutoFollowEnabled && !isProviderDisabled(.trae),
            busy: traeLivePhase != .idle,
            failures: traeAutoFailures
        ) else { return }
        // ps 探测放后台线程：readDataToEndOfFile 是同步阻塞调用，主线程跑会卡 UI
        let probe = Task.detached(priority: .utility) { () -> TraeProcess? in
            Self.traeMainProcess()
        }
        guard let trae = await probe.value else { return }
        let pid = trae.pid
        guard pid != handledTraePid else { return }
        handledTraePid = pid
        UserDefaults.standard.set(pid, forKey: "trae.autoHandledPid")
        if trae.command.contains("--remote-debugging-port") {
            traeAutoFailures = 0
            Diagnostics.record("trae-live", L("Trae（PID %@）已带调试端口，实时采集可用", pid))
            return
        }
        guard trae.uptimeSeconds < 60 else {
            Diagnostics.record("trae-live", L("Trae（PID %@）已运行较久未带调试端口，跳过自动重启", pid))
            return
        }
        guard confirmTraeAutoFollowIfNeeded() else { return }
        runTraeRestart(reason: L("检测到 Trae 刚启动未带调试端口，自动跟随"), auto: true)
    }

    /// 第一次自动重启前问一次：重启会关掉 Trae，未保存的会话会丢。
    /// 拒绝就直接关掉自动跟随，不在每次开 Trae 时反复弹窗。
    private func confirmTraeAutoFollowIfNeeded() -> Bool {
        let defaults = UserDefaults.standard
        guard TraeAutoFollowGate.needsConfirmation(
            enabled: traeAutoFollowEnabled,
            confirmed: defaults.bool(forKey: Self.traeAutoFollowConfirmedKey)
        ) else { return true }
        guard Apps.confirm(
            title: L("允许 TokenTool 自动重启 Trae？"),
            info: """
            实时采集需要 Trae 带调试端口启动。TokenTool 会在 Trae 刚启动时退出并重新打开它，\
            未保存的会话可能丢失。

            可以随时在「设置 → 采集」里关闭自动跟随，或改用「立即重启」。
            """
        ) else {
            traeAutoFollowEnabled = false
            Diagnostics.record("trae-live", L("用户拒绝自动重启 Trae，已关闭自动跟随"))
            return false
        }
        defaults.set(true, forKey: Self.traeAutoFollowConfirmedKey)
        return true
    }

    /// 手动启用实时采集：带确认，不受自动跟随开关影响；停用 Trae 时不提供这个动作。
    func startTraeLiveNow() {
        guard !isProviderDisabled(.trae) else { return }
        guard traeLivePhase == .idle else { return }
        guard Apps.confirm(
            title: L("重启 Trae 以启用实时采集？"),
            info: L("TokenTool 会退出 Trae 并带调试端口重新启动它，未保存的会话可能丢失。")
        ) else { return }
        runTraeRestart(reason: L("手动启用实时采集"), auto: false)
    }

    private func runTraeRestart(reason: String, auto: Bool) {
        guard traeLivePhase == .idle else { return }
        traeLivePhase = .restarting
        Diagnostics.record("trae-live", L("开始重启 Trae：%@", reason))
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = CollectorRunner.action("trae-cdp-restart", timeout: 90)
            guard let self else { return }
            await MainActor.run {
                self.traeLivePhase = .idle
                if let error = result.error {
                    if auto {
                        self.traeAutoFailures += 1
                        if self.traeAutoFailures >= 2 {
                            Diagnostics.record("trae-live", L("自动跟随连续失败 %@ 次，已暂停（%@）", self.traeAutoFailures, error))
                        }
                    }
                    self.setError(error, for: .trae)
                    return
                }
                self.traeAutoFailures = 0
                self.refresh([.trae])
            }
        }
    }

    private struct TraeProcess {
        let pid: Int
        let command: String
        let uptimeSeconds: Int
    }

    /// Trae 主进程（过滤掉带 --type= 的 Electron 子进程）。nonisolated：ps 探测
    /// 在后台线程跑，不碰任何实例状态。
    nonisolated private static func traeMainProcess() -> TraeProcess? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["axo", "pid=,etime=,command="]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.components(separatedBy: "\n") {
            guard line.contains("Trae CN.app/Contents/MacOS/Electron"),
                  !line.contains("--type=") else { continue }
            let parts = line.trimmingCharacters(in: .whitespaces)
                .components(separatedBy: .whitespaces)
            guard parts.count >= 3,
                  let pid = Int(parts[0]) else { continue }
            // etime 形如 mm:ss / hh:mm:ss / dd-hh:mm:ss
            var seconds = 0
            let etime = parts[1]
            let daySplit = etime.split(separator: "-")
            if daySplit.count == 2, let days = Int(daySplit[0]) {
                seconds += days * 86400
            }
            let chunks = (daySplit.last ?? Substring(etime)).split(separator: ":")
            for chunk in chunks {
                seconds = seconds * 60 + (Int(chunk) ?? 0)
            }
            let command = parts[2...].joined(separator: " ")
            return TraeProcess(pid: pid, command: command, uptimeSeconds: seconds)
        }
        return nil
    }

    private func pollQoderLogin() {
        loginPoll?.cancel()
        loginPoll = Task { @MainActor [weak self] in
            let deadline = Date().addingTimeInterval(300)
            while Date() < deadline {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, !Task.isCancelled else { return }
                guard self.qoderSetup.isBusy else { return }
                let result = await Task.detached(priority: .utility) {
                    CollectorRunner.action("qoder-login-status", timeout: 20)
                }.value
                guard self.qoderSetup.isBusy, !Task.isCancelled else { return }
                switch result.action?.status {
                case "done":
                    self.qoderSetup = .idle
                    self.setError(nil, for: .qoder)
                    self.refresh([.qoder])
                    return
                case "failed":
                    self.qoderSetup = .failed(result.action?.message ?? L("登录未完成"))
                    return
                default:
                    continue
                }
            }
            self?.qoderSetup = .failed(L("登录等待超时，请重新发起"))
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        LaunchAtLogin.setEnabled(enabled)
        launchAtLogin = LaunchAtLogin.isEnabled
    }

    func refreshNotificationStatus() {
        let center = notificationCenter
        center.getNotificationSettings { [weak self] settings in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let denied = settings.authorizationStatus == .denied
                let recovered = self.notificationsDenied && !denied
                self.notificationsDenied = denied
                if recovered {
                    self.refreshReminders()
                }
            }
        }
    }

    private func reminderSettingChanged() {
        refreshReminders()
        prepareNotificationAuthorization()
        recomputeAttention(now: Date())
    }

    private func prepareNotificationAuthorization() {
        guard Providers.all.contains(where: { self.isReminderEnabled($0.id) })
                || alertLowBalance || alertExhaustion || alertAcceleration else { return }
        let center = notificationCenter
        center.getNotificationSettings { [weak self] settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.notificationsDenied = !granted
                        if granted {
                            self.refreshReminders()
                        }
                    }
                }
            case .denied:
                Task { @MainActor [weak self] in
                    self?.notificationsDenied = true
                }
            default:
                break
            }
        }
    }

    /// 到点通知的标识沿用注册表里登记的提醒键名，与旧版本写死的三个 id 一致。
    private func refreshReminders() {
        notificationCenter.removePendingNotificationRequests(
            withIdentifiers: Providers.all.map(\.reminderDefaultsKey)
        )
        for descriptor in Providers.all where isReminderEnabled(descriptor.id) {
            switch descriptor.claimReminder {
            case let .daily(hour, grant, body):
                addDailyReminder(
                    id: descriptor.reminderDefaultsKey,
                    title: L("%@ 今日 %@可领取", descriptor.displayName, grant),
                    body: body,
                    hour: hour,
                    minute: 0,
                    category: NotificationCategory.forProvider(descriptor.id)
                )
            case .windowReset:
                scheduleWindowResetReminder(for: descriptor.id)
            case .none:
                break
            }
        }
    }

    private func addDailyReminder(
        id: String,
        title: String,
        body: String,
        hour: Int,
        minute: Int,
        category: String
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        notificationCenter.add(
            UNNotificationRequest(identifier: id, content: content, trigger: trigger),
            withCompletionHandler: nil
        )
    }

    /// 窗口制没有每日领取，改成在最长窗口的重置点之后立刻通知一次。
    private func scheduleWindowResetReminder(for provider: UsageProvider) {
        let id = provider.descriptor.reminderDefaultsKey
        notificationCenter.removePendingNotificationRequests(withIdentifiers: [id])
        guard isReminderEnabled(provider),
              let windows = result(for: provider)?.windows,
              let window = windows.max(by: { ($0.windowMinutes ?? 0) < ($1.windowMinutes ?? 0) }),
              let minutes = window.windowMinutes,
              let reset = window.resetsAt else { return }
        let now = Int(Date().timeIntervalSince1970)
        guard reset > now else { return }
        let content = UNMutableNotificationContent()
        content.title = L("%@ %@额度已重置", provider.displayName, Format.window(minutes))
        content.body = L("额度窗口已刷新，可以继续使用。")
        content.sound = .default
        content.categoryIdentifier = NotificationCategory.forProvider(provider)
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: TimeInterval(reset - now) + 30,
            repeats: false
        )
        notificationCenter.add(
            UNNotificationRequest(identifier: id, content: content, trigger: trigger),
            withCompletionHandler: nil
        )
    }

    private func apply(_ result: ProviderResult, to provider: UsageProvider) {
        // 锁竞争让位（transient）：同名上一轮还没采完，本轮主动跳过。
        // 保留上次数据、不当错误展示、不记失败退避，下一个周期自然会再采。
        if result.ok == false, result.transient == true {
            collectorFailures[provider] = nil
            collectorRetryAt[provider] = nil
            return
        }
        if result.ok == false, result.inapplicable == true {
            // 不是采集失败：这一家对当前账号本来就不适用（按 API 计费、没有订阅额度窗口）。
            // 清掉旧数据与错误、渲染成中性空状态；不记退避、不写历史、不触发告警。
            let note = result.note ?? L("当前账号不适用")
            if states[provider]?.inapplicable != note {
                Diagnostics.record("collector", L("%@ 当前账号不适用：%@", provider.displayName, note))
            }
            states[provider]?.result = nil
            states[provider]?.error = nil
            states[provider]?.inapplicable = note
            return
        }
        guard result.ok == true else {
            let message = result.error
                ?? (result.ok == nil ? L("采集结果缺少状态字段，请升级应用") : L("未知错误"))
            // 只在状态变化时记一行，否则「未登录」这类稳定状态会被每个周期刷满日志。
            if error(for: provider) != message {
                Diagnostics.record("collector", L("%@ 数据不可用：%@", provider.displayName, message))
            }
            setError(message, for: provider)
            return
        }
        if error(for: provider) != nil {
            Diagnostics.record("collector", L("%@ 数据恢复", provider.displayName))
        }
        // 降级结果合并：新采集只有 remaining（source="trae-cdp" 或 DOM 探针）但
        // 缓存里有完整数据（total/usedPercent）时，保留旧的完整字段，避免瞬态
        // 失败把总额度和进度条冲掉。下一轮 fetch 成功会自然恢复。
        if let prev = states[provider]?.result,
           result.remaining != nil,
           result.total == nil, result.used == nil, result.usedPercent == nil,
           (prev.total != nil || prev.usedPercent != nil) {
            var merged = result
            merged.total = merged.total ?? prev.total
            merged.used = merged.used ?? prev.used
            merged.usedPercent = merged.usedPercent ?? prev.usedPercent
            merged.remainingPercent = merged.remainingPercent ?? prev.remainingPercent
            merged.plan = merged.plan ?? prev.plan
            states[provider]?.result = merged
            Diagnostics.record("collector", L("%@ 降级结果合并：保留旧的总额度/进度", provider.displayName))
        } else {
            states[provider]?.result = result
        }
        states[provider]?.error = nil
        states[provider]?.inapplicable = nil
        if case .windowReset = provider.descriptor.claimReminder {
            scheduleWindowResetReminder(for: provider)
        }
        recordHistory(provider: provider, result: result)
        evaluateAlerts(provider: provider, result: result)
    }

    func forecast(for provider: UsageProvider) -> UsageForecast? {
        guard let result = result(for: provider), result.ok == true else { return nil }
        return UsageAnalytics.forecast(
            provider: provider,
            input: usageInput(result),
            samples: history(for: provider),
            lowThreshold: lowThreshold
        )
    }

    func insight(for provider: UsageProvider) -> UsageInsight? {
        guard let result = result(for: provider), result.ok == true else { return nil }
        return UsageAnalytics.insight(
            provider: provider,
            input: usageInput(result),
            samples: history(for: provider)
        )
    }

    func weekly(for provider: UsageProvider) -> WeeklyUsage? {
        guard let result = result(for: provider), result.ok == true else { return nil }
        return UsageAnalytics.weekly(
            provider: provider,
            input: usageInput(result),
            samples: history(for: provider)
        )
    }

    /// 趋势图序列：范围跟着用户选的档位走，预测与日均的口径不变。
    func trendValues(for provider: UsageProvider) -> [Double] {
        guard let result = result(for: provider), result.ok == true else { return [] }
        return UsageAnalytics.trendValues(
            provider: provider,
            input: usageInput(result),
            samples: history(for: provider),
            days: chartRange
        )
    }

    /// 采集成功且可用的供应商。
    func availableResult(for provider: UsageProvider) -> ProviderResult? {
        guard let result = result(for: provider), result.ok == true else { return nil }
        return result
    }

    private func usageInput(_ result: ProviderResult) -> UsageInput {
        UsageInput(
            remaining: result.remaining,
            total: result.total,
            remainingPercent: result.remainingPercent,
            // 采集器给的 used 都是累计口径（Trae/WorkBuddy/Qoder API 无今日分解），
            // 今日消耗一律交给 history 差分推导。
            consumed: result.usedScope == "today" ? result.used : nil,
            windows: (result.windows ?? []).compactMap { window in
                guard let minutes = window.windowMinutes,
                      let remaining = window.remainingPercent else { return nil }
                return UsageWindow(
                    minutes: minutes,
                    remainingPercent: remaining,
                    usedPercent: window.usedPercent ?? (100 - remaining),
                    resetsAt: window.resetsAt
                )
            }
        )
    }

    private func setHistory(_ samples: [UsageSample], for provider: UsageProvider) {
        states[provider]?.history = samples
    }

    private struct HistoryDiskLoad: Sendable {
        var snapshot: HistorySnapshot?
        var logs: [String] = []
    }

    /// 后台解码历史文件（含损坏回退），返回结果与要写进诊断日志的说明。
    /// 不碰 states：所有状态更新留到主线程，避免与首次采集竞争。
    nonisolated private static func readHistoryFromDisk() -> HistoryDiskLoad {
        let manager = FileManager.default
        guard manager.fileExists(atPath: historyURL.path) else { return HistoryDiskLoad() }
        if let file = decodeHistory(at: historyURL) { return HistoryDiskLoad(snapshot: file) }
        // 主文件读不出：先确认备份能不能救，再把坏文件改名留证。
        let fallback = decodeHistory(at: historyBackupURL)
        moveMainHistoryAsideOnDisk()
        if let file = fallback {
            return HistoryDiskLoad(snapshot: file, logs: [L("history.json 无法解析，已回退到上一份备份")])
        }
        // 备份也读不出：坏文件已经改名保留，重新开始积累不会覆盖唯一证据。
        try? manager.removeItem(at: historyBackupURL)
        return HistoryDiskLoad(snapshot: nil, logs: [L("历史文件与备份均无法解析，已改名保留后重新开始积累")])
    }

    private func startHistoryLoad() {
        Task.detached(priority: .utility) { [weak self] in
            let loaded = Self.readHistoryFromDisk()
            await MainActor.run { [weak self] in
                guard let self else { return }
                for line in loaded.logs { Diagnostics.record("history", line) }
                if let snapshot = loaded.snapshot { self.mergeLoadedHistory(snapshot) }
                self.seedHistoryFromCache()
                self.recomputeAttention(now: Date())
            }
        }
    }

    /// 把磁盘历史与内存里已有样本按时间合并：解码期间若先完成了采集，采样不丢也不重复。
    private func mergeLoadedHistory(_ snapshot: HistorySnapshot) {
        let now = Date()
        for provider in UsageProvider.allCases {
            let disk = snapshot.samples[provider] ?? []
            let memory = states[provider]?.history ?? []
            let merged = memory.isEmpty ? disk : LocalData.mergeSamples(disk: disk, memory: memory)
            states[provider]?.history = UsageAnalytics.prune(merged, now: now)
        }
    }

    nonisolated private static func decodeHistory(at url: URL) -> HistorySnapshot? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return LocalData.decodeHistory(data)
    }

    /// 把读不出的主文件改名留证；备份是否删除由调用方决定。后台线程也会调，保持纯静态。
    nonisolated private static func moveMainHistoryAsideOnDisk() {
        let manager = FileManager.default
        let stamp = Int(Date().timeIntervalSince1970)
        let kept = Self.historyURL.deletingPathExtension()
            .appendingPathExtension("corrupt-\(stamp)")
            .appendingPathExtension("json")
        try? manager.removeItem(at: kept)
        try? manager.moveItem(at: Self.historyURL, to: kept)
        // 只留最近两份取证文件，避免长期故障把目录塞满。
        let directory = Self.historyURL.deletingLastPathComponent()
        guard let names = try? manager.contentsOfDirectory(atPath: directory.path) else { return }
        let corrupt = names.filter { $0.hasPrefix("history.corrupt-") }.sorted()
        for name in corrupt.dropLast(2) {
            try? manager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// history 落盘节流：满采样时 history.json 约 20MB，每个样本都备份+全量重写
    /// 意味着每分钟一次 20MB 写盘（SSD 磨损）。改为最多 5 分钟落一次盘；
    /// 采集每分钟都在进行，下一轮 recordHistory 会自然触发到期的 flush，
    /// 崩溃场景最多丢最近几分钟的样本，可接受。
    private var historyDirty = false
    private var historyNextFlushAt = Date.distantPast

    private func requestHistoryFlush() {
        historyDirty = true
        guard Date() >= historyNextFlushAt else { return }
        flushHistoryNow()
    }

    private func flushHistoryNow() {
        guard historyDirty else { return }
        historyDirty = false
        historyNextFlushAt = Date().addingTimeInterval(300)
        let snapshot = HistorySnapshot(
            samples: Providers.all.reduce(into: [:]) { partial, descriptor in
                partial[descriptor.id] = history(for: descriptor.id)
            }
        )
        // 主线程序列化快照（数组写时复制，后台只读这份快照），编码与写盘在后台队列完成。
        writer.writeHistory(snapshot)
    }

    private func seedHistoryFromCache() {
        for provider in Providers.all {
            guard let result = result(for: provider.id), result.ok == true,
                  let date = result.updatedDate else { continue }
            recordHistory(provider: provider.id, result: result, at: date)
        }
    }

    private func recordHistory(provider: UsageProvider, result: ProviderResult, at date: Date? = nil) {
        let timestamp = date ?? result.updatedDate ?? Date()
        let input = usageInput(result)
        guard let sample = UsageAnalytics.sample(provider: provider, input: input, at: timestamp) else {
            return
        }
        var samples = history(for: provider)
        if let last = samples.last,
           sample.at - last.at < Int(UsageAnalytics.sampleInterval) {
            return
        }
        samples.append(sample)
        samples = UsageAnalytics.prune(samples)
        setHistory(samples, for: provider)
        requestHistoryFlush()
    }

    func exportHistory(days: Int) {
        let cutoff = Int(Date().timeIntervalSince1970) - days * 86400
        UsageExport.save(Providers.all.reduce(into: [:]) { partial, descriptor in
            partial[descriptor.id] = history(for: descriptor.id).filter { $0.at >= cutoff }
        }, days: days)
    }

    /// 当前额度制平台的月度预算前瞻（预算为 0 时返回 nil）。
    func monthlyProjection(for provider: UsageProvider) -> MonthlyProjection? {
        guard let result = result(for: provider), result.ok == true else { return nil }
        return UsageAnalytics.monthlyProjection(
            provider: provider,
            input: usageInput(result),
            samples: history(for: provider),
            now: Date(),
            budget: monthlyBudget
        )
    }

    /// 一键复制的脱敏诊断摘要：版本、系统、各通道状态与最近日志，提问题时直接粘贴。
    func diagnosticsSummary() -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "0.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "0"
        let system = "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        var providerLines: [String] = []
        for descriptor in Providers.ordered {
            let id = descriptor.id
            if isProviderDisabled(id) {
                providerLines.append(L("%@：已停用", descriptor.displayName))
                continue
            }
            let state = states[id]
            if let error = state?.error, !error.isEmpty {
                providerLines.append(L("%@：失败（%@）", descriptor.displayName, error))
            } else if let note = state?.inapplicable, !note.isEmpty {
                providerLines.append(L("%@：不适用（%@）", descriptor.displayName, note))
            } else if let result = state?.result {
                var text = L("%@：正常", descriptor.displayName)
                if result.stale == true { text += L("，数据过期") }
                if let updated = result.updatedDate { text += L("，数据时间 %@", Format.time(updated)) }
                if let collected = state?.lastCollectedAt { text += L("，采集于 %@", Format.time(collected)) }
                providerLines.append(text)
            } else {
                providerLines.append(L("%@：暂无数据", descriptor.displayName))
            }
        }
        providerLines.append(L("界面：%@，卡片顺序 %@", density.title, cardOrder.map(\.displayName).joined(separator: " > ")))
        return Diagnostics.summary(
            appVersion: version,
            build: build,
            system: system,
            providers: providerLines,
            logTail: Diagnostics.logTail()
        )
    }

    private func evaluateAlerts(provider: UsageProvider, result: ProviderResult) {
        guard !notificationsDenied else { return }
        let input = usageInput(result)
        let now = Date()
        evaluateLowAlert(provider: provider, input: input, now: now)
        if provider.isPercent {
            evaluateExhaustionAlert(provider: provider, input: input, now: now)
        } else {
            evaluateBudgetAlert(provider: provider, input: input, now: now)
        }
        evaluateAccelerationAlert(provider: provider, input: input, now: now)
    }

    private func evaluateLowAlert(provider: UsageProvider, input: UsageInput, now: Date) {
        guard alertLowBalance else { return }
        guard let percent = UsageAnalytics.currentPercent(provider: provider, input: input) else {
            return
        }
        let key = "alert.low.\(provider.rawValue).last"
        let defaults = UserDefaults.standard
        if percent > lowRecovery {
            defaults.removeObject(forKey: key)
            return
        }
        guard percent <= lowThreshold else { return }
        let epoch = now.timeIntervalSince1970
        let last = defaults.double(forKey: key)
        guard last == 0 || epoch - last >= UsageAnalytics.lowCooldown else { return }

        let threshold = Int(lowThreshold)
        let rounded = Int(percent.rounded())
        let title: String
        let body: String
        if provider.isPercent, let window = UsageAnalytics.lowestWindow(of: input) {
            title = L("%@ %@窗口低于 %@%", provider.displayName, UsageAnalytics.windowText(window.minutes), threshold)
            body = L("当前剩余 %@%，请留意额度消耗或等待重置。", rounded)
        } else {
            title = L("%@ 剩余低于 %@%", provider.displayName, threshold)
            if let remaining = input.remaining {
                body = L("当前剩余 %@ 额度（%@%），请及时领取或调整使用。", Format.credits(remaining), rounded)
            } else {
                body = L("当前剩余 %@%，请及时领取或调整使用。", rounded)
            }
        }
        deliverAlert(
            id: "alert.low.\(provider.rawValue)",
            title: title,
            body: body,
            provider: provider
        ) {
            defaults.set(epoch, forKey: key)
        }
    }

    /// 窗口制的耗尽风险：按窗口「可能在重置前耗尽」逐一判定，去重键沿用既有的
    /// `alert.<provider>.exhaust.<minutes>`，写入的是该窗口的重置时间。
    private func evaluateExhaustionAlert(provider: UsageProvider, input: UsageInput, now: Date) {
        guard alertExhaustion else { return }
        guard let forecast = UsageAnalytics.forecast(
            provider: provider,
            input: input,
            samples: history(for: provider),
            now: now,
            lowThreshold: lowThreshold
        ) else { return }
        guard let risk = forecast.windows
            .filter({ $0.exhaustsBeforeReset })
            .min(by: { $0.exhaustAt < $1.exhaustAt }) else { return }
        if alertLowBalance && risk.remainingPercent <= lowThreshold {
            return
        }
        guard let reset = risk.resetsAt else { return }

        let defaults = UserDefaults.standard
        let key = "alert.\(provider.rawValue).exhaust.\(risk.minutes)"
        let resetEpoch = Int(reset.timeIntervalSince1970)
        guard defaults.integer(forKey: key) != resetEpoch else { return }

        let title = L("%@ %@窗口可能在重置前耗尽", provider.displayName, UsageAnalytics.windowText(risk.minutes))
        let body = L("剩余 %@%，按近期速度预计 %@ 耗尽，早于重置时间 %@。", Int(risk.remainingPercent.rounded()), Format.reset(Int(risk.exhaustAt.timeIntervalSince1970)), Format.reset(resetEpoch))
        deliverAlert(
            id: key,
            title: title,
            body: body,
            provider: provider
        ) {
            defaults.set(resetEpoch, forKey: key)
        }
    }

    private func evaluateAccelerationAlert(provider: UsageProvider, input: UsageInput, now: Date) {
        guard alertAcceleration else { return }
        guard let percent = UsageAnalytics.currentPercent(provider: provider, input: input) else {
            return
        }
        if alertLowBalance && percent <= lowThreshold { return }

        let rates = UsageAnalytics.rampRates(
            provider: provider,
            input: input,
            samples: history(for: provider),
            now: now
        )
        guard let short = rates.short,
              let baseline = rates.baseline,
              baseline >= 0.2,
              short >= UsageAnalytics.rampMinimumRate,
              short >= baseline * UsageAnalytics.rampRatio else { return }

        let defaults = UserDefaults.standard
        let key = "alert.ramp.\(provider.rawValue).last"
        let epoch = now.timeIntervalSince1970
        let last = defaults.double(forKey: key)
        guard last == 0 || epoch - last >= UsageAnalytics.rampCooldown else { return }

        let ratio = short / baseline
        let body = L("近 15 分钟消耗速度约为此前 1 小时的 %@ 倍，当前剩余 %@%，请留意额度消耗。", String(format: "%.1f", ratio), Int(percent.rounded()))
        deliverAlert(
            id: "alert.ramp.\(provider.rawValue)",
            title: L("%@ 消耗速度明显加快", provider.displayName),
            body: body,
            provider: provider
        ) {
            defaults.set(epoch, forKey: key)
        }
    }

    /// 月度预算告警：每家额度制平台独立计数，本月消耗超预算时通知一次，按月去重，
    /// 月初消耗清零后自然重新布防。
    private func evaluateBudgetAlert(provider: UsageProvider, input: UsageInput, now: Date) {
        guard monthlyBudget > 0,
              let consumed = UsageAnalytics.monthConsumed(
                  provider: provider, input: input, samples: history(for: provider), now: now
              ),
              consumed > Double(monthlyBudget) else { return }
        let defaults = UserDefaults.standard
        let key = "alert.budget.\(provider.rawValue).month"
        let monthKey = Self.monthKey(now)
        guard defaults.string(forKey: key) != monthKey else { return }
        deliverAlert(
            id: "alert.budget.\(provider.rawValue)",
            title: L("%@ 本月消耗超出预算", provider.displayName),
            body: L("本月已消耗 %@ 额度，超过设定的 %@ 额度预算。", Format.credits(consumed), Format.credits(Double(monthlyBudget))),
            provider: provider
        ) {
            defaults.set(monthKey, forKey: key)
        }
    }

    private func deliverAlert(
        id: String,
        title: String,
        body: String,
        provider: UsageProvider,
        onDelivered: (() -> Void)? = nil
    ) {
        let center = notificationCenter
        center.getNotificationSettings { settings in
            let allowed = settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
            Diagnostics.record(
                "alert",
                allowed
                    ? "\(provider.displayName) \(title)｜\(body)"
                    : L("%@ %@｜通知未授权，只保留面板提示", provider.displayName, title)
            )
            guard allowed else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.categoryIdentifier = NotificationCategory.forProvider(provider)
            content.threadIdentifier = "alerts.\(provider.rawValue)"
            let request = UNNotificationRequest(
                identifier: "\(id).\(Int(Date().timeIntervalSince1970))",
                content: content,
                trigger: nil
            )
            center.add(request) { error in
                if let error {
                    Diagnostics.record("notify", L("通知投递失败：%@", error.localizedDescription))
                } else {
                    onDelivered?()
                }
            }
        }
    }

    private func resetLowAlertState() {
        for provider in UsageProvider.allCases {
            UserDefaults.standard.removeObject(forKey: "alert.low.\(provider.rawValue).last")
        }
    }

    /// 一个刷新节奏一组一个定时器：快组照常 60 秒，走 CLI 的 Qoder 单独按自己的间隔跑。
    private func scheduleTimers() {
        for group in Self.groups {
            let timer = Timer(timeInterval: group.interval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh(group.providers) }
            }
            RunLoop.main.add(timer, forMode: .common)
            refreshTimers.append(timer)
        }
    }

    /// 面板展开时补采注册表里标记的供应商：领取、消耗都要等下一个定时周期才反映太慢。
    /// 采集耗时约 5 秒且异步进行，面板先显示缓存值，回来后自动就地更新。
    func refreshStaleForPanel() {
        let now = Date()
        for provider in Providers.panelRefreshProviders {
            guard !isProviderDisabled(provider) else { continue }
            guard let at = lastCollectedAt(for: provider),
                  now.timeIntervalSince(at) >= provider.descriptor.refreshInterval else { continue }
            refresh([provider])
        }
    }

    private func loadCache() {
        guard FileManager.default.fileExists(atPath: Self.cacheURL.path) else { return }
        guard let data = try? Data(contentsOf: Self.cacheURL),
              let snapshot = LocalData.decodeCache(data) else {
            Diagnostics.record("cache", L("cache.json 无法解析，本次启动从空白状态开始"))
            return
        }
        for descriptor in Providers.all {
            states[descriptor.id]?.result = snapshot.results[descriptor.id]
            states[descriptor.id]?.lastCollectedAt = snapshot.collectedAt[descriptor.id]
        }
    }

    private func saveCache() {
        var snapshot = CacheSnapshot()
        for descriptor in Providers.all {
            snapshot.results[descriptor.id] = states[descriptor.id]?.result
            if let at = states[descriptor.id]?.lastCollectedAt {
                snapshot.collectedAt[descriptor.id] = at
            }
        }
        writer.writeCache(snapshot)
        writer.writeWidget(widgetSnapshot(now: Date()))
    }

    /// 给桌面小组件的轻量快照：只列采到正常数据的平台，按卡片顺序；低余量阈值跟随设置。
    func widgetSnapshot(now: Date = Date()) -> WidgetSnapshot {
        var items: [WidgetSnapshot.Item] = []
        for descriptor in Providers.ordered {
            let id = descriptor.id
            guard !isProviderDisabled(id),
                  !hiddenCards.contains(id),
                  let result = states[id]?.result, result.ok == true else { continue }
            let percent = UsageAnalytics.currentPercent(provider: id, input: usageInput(result))
            let value: String
            switch descriptor.quotaKind {
            case .credits:
                value = Format.credits(result.remaining)
            case .percentWindow:
                value = Format.percent(result.primaryWindow?.remainingPercent)
            }
            let low = alertLowBalance && (percent ?? 100) <= Double(lowBalanceThreshold)
            items.append(WidgetSnapshot.Item(
                id: id.rawValue,
                name: descriptor.displayName,
                value: value,
                percentRemaining: percent,
                low: low,
                updatedAt: result.updatedAt ?? states[id]?.lastCollectedAt.map { Int($0.timeIntervalSince1970) }
            ))
        }
        return WidgetSnapshot(generatedAt: Int(now.timeIntervalSince1970), items: items)
    }
}

extension UsageStore {
    var menuBarMetrics: [MenuBarMetric] {
        orderedProviders.compactMap { menuBarMetric(for: $0) }
    }

    private func menuBarMetric(for descriptor: ProviderDescriptor) -> MenuBarMetric? {
        guard isShownInMenuBar(descriptor.id), !isProviderDisabled(descriptor.id) else { return nil }
        let result = result(for: descriptor.id)
        let ok = result?.ok == true
        let value: String
        let compact: String
        let percent: Double?
        if descriptor.isPercent {
            percent = ok ? result?.primaryWindow?.remainingPercent : nil
            value = Format.percent(percent)
            compact = value
        } else {
            let remaining: Double? = ok ? result?.remaining : nil
            percent = percentOf(remaining, over: ok ? (result?.total ?? 0) : 0)
            value = Format.credits(remaining)
            compact = Format.compact(remaining)
        }
        let consumed = insight(for: descriptor.id)?.todayConsumed
        let today = consumed.map { descriptor.isPercent ? Format.percentDetailed($0) : Format.credits($0) }
        // 紧凑样式里今日消耗取整：136.9 这种小数在菜单栏那么小的字号上没有意义。
        let todayCompact = consumed.map { descriptor.isPercent ? Format.percentDetailed($0) : Format.compact($0.rounded()) }
        return MenuBarMetric(
            letter: descriptor.menuBarLetter,
            value: value,
            compact: compact,
            percent: Format.percent(percent),
            today: today,
            todayCompact: todayCompact,
            fraction: fractionOf(percent),
            tint: descriptor.color
        )
    }

    /// 只有数字类样式能滚动：条形样式画的是剩余比例，换成今日消耗会让竖条和文案含义分家。
    var menuBarRollAvailable: Bool {
        menuBarStyle != .bars && menuBarMetrics.contains { $0.today != nil }
    }

    func setMenuBarShowsToday(_ showsToday: Bool) {
        menuBarShowsToday = showsToday && menuBarRollAvailable
    }

    func menuBarText(for style: MenuBarStyle, font: NSFont) -> NSAttributedString {
        MenuBarText.compose(menuBarMetrics, style: style, showsToday: menuBarShowsToday, font: font)
    }

    private func percentOf(_ remaining: Double?, over total: Double) -> Double? {
        guard let remaining, total > 0 else { return nil }
        return remaining / total * 100
    }

    private func fractionOf(_ percent: Double?) -> Double? {
        percent.map { min(max($0 / 100, 0), 1) }
    }

    var menuBarTooltip: String {
        var parts: [String] = []
        if !isAttentionMuted, let item = attentionItems.first {
            parts.append(item.kind == .warning ? L("需要关注：%@", item.title) : L("待处理：%@", item.title))
        }
        parts.append(contentsOf: orderedProviders.map { tooltipLine(for: $0) })
        return parts.joined(separator: " · ")
    }

    private func tooltipLine(for descriptor: ProviderDescriptor) -> String {
        if isProviderDisabled(descriptor.id) { return L("%@ 已停用", descriptor.displayName) }
        let result = result(for: descriptor.id)
        if descriptor.isPercent {
            guard result?.ok == true, let window = result?.primaryWindow else {
                return L("%@ 不可用", descriptor.displayName)
            }
            var line = L("%@ %@窗口剩余 %@", descriptor.displayName, Format.window(window.windowMinutes), Format.percent(window.remainingPercent))
            if let suffix = forecastSuffix(for: descriptor.id) { line += " · \(suffix)" }
            return line
        }
        guard let result, result.ok == true else { return L("%@ 不可用", descriptor.displayName) }
        var line = L("%@ 剩余 %@ / %@ %@", descriptor.displayName, Format.credits(result.remaining), Format.credits(result.total), descriptor.creditUnit)
        if let suffix = forecastSuffix(for: descriptor.id) { line += " · \(suffix)" }
        return line
    }

    private func forecastSuffix(for provider: UsageProvider) -> String? {
        guard let forecast = forecast(for: provider), forecast.text != L("样本积累中") else {
            return nil
        }
        return forecast.text
    }

}
