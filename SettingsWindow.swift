import SwiftUI
import AppKit

/// 独立设置窗口的内容：完整沿用 popover 里的设置区块（界面 / 菜单栏 / 提醒 / 预警 / 采集），
/// 改成更宽的窗口布局后不再挤在 382pt 面板里纵向滚动。
struct SettingsView: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var updates: UpdateChecker
    /// 语言切换时 body 重算，所有 L() 文案随之更新。
    @ObservedObject var localization = Localization.shared
    @State private var copiedDiagnostics = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Token.spaceSection) {
                // 语言切换触发 body 重算，L() 文案刷新。
                Color.clear.frame(height: 0).id(localization.language)
                ForEach(SettingsGroup.allCases) { group in
                    VStack(alignment: .leading, spacing: Token.spaceRow) {
                        Text(group.title)
                            .font(.system(size: 13, weight: .semibold))
                        VStack(alignment: .leading, spacing: Token.spaceRow) {
                            settingsGroupBody(group)
                        }
                        .padding(Token.spaceCard)
                        .insetSurface()
                    }
                }
                aboutSection
            }
            .padding(20)
        }
        .frame(width: 480, height: 600)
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

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: Token.spaceRow) {
            Text(L("关于"))
                .font(.system(size: 13, weight: .semibold))
            VStack(alignment: .leading, spacing: Token.spaceRow) {
                HStack(spacing: 10) {
                    Text(L("AI 余量 v%@", updates.currentVersion))
                    Spacer()
                    Button(updates.isWorking ? L("检查中…") : L("检查更新")) { updates.checkFromUser() }
                        .disabled(updates.isWorking)
                    Button(copiedDiagnostics ? L("已复制") : L("复制诊断")) {
                        Apps.copy(store.diagnosticsSummary())
                        copiedDiagnostics = true
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            copiedDiagnostics = false
                        }
                    }
                }
                .font(Token.meta)
                Text(L("数据只保存在本机；诊断摘要已逐行脱敏，可直接粘贴到 issue。"))
                    .font(Token.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(Token.spaceCard)
            .insetSurface()
        }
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
        settingRow(L("界面")) {
            ForEach(PanelDensity.allCases) { density in
                densityChip(density)
            }
        }
        settingRow(L("语言")) {
            ForEach(AppLanguage.allCases) { lang in
                languageChip(lang)
            }
        }
        settingRow(L("趋势")) {
            ForEach(UsageAnalytics.chartRangeOptions, id: \.self) { days in
                rangeChip(days)
            }
        }
        // 隐藏只摘面板卡片，采集、历史、菜单栏、提醒都不受影响，所以这里给全量列表。
        settingWideRow(L("卡片")) {
            ForEach(store.orderedProviders, id: \.id) { descriptor in
                settingChip(
                    descriptor.displayName,
                    isOn: store.cardVisibilityBinding(for: descriptor.id),
                    iconOn: "eye.fill",
                    iconOff: "eye.slash",
                    help: L("在面板显示 %@ 卡片；隐藏后仍照常采集、提醒，也仍可进菜单栏", descriptor.displayName)
                )
            }
        }
        settingRow(L("快捷键")) {
            settingChip(
                L("⌥⇧T 面板"),
                isOn: $store.hotKeyEnabled,
                iconOn: "keyboard.fill",
                iconOff: "keyboard",
                help: L("在任意应用中按 ⌥⇧T 展开或收起面板，无需辅助访问权限")
            )
        }
        settingRow(L("动效")) {
            settingChip(
                L("背景波形"),
                isOn: $store.waveBackdropEnabled,
                iconOn: "sparkles",
                iconOff: "sparkles",
                help: L("面板底层缓慢流动的波形背景；关掉更省电，系统开启「减弱透明度」时自动隐藏")
            )
        }
    }

    @ViewBuilder
    private var menuBarSettings: some View {
        settingRow(L("样式")) {
            ForEach(MenuBarStyle.allCases) { style in
                styleChip(style)
            }
        }
        settingWideRow(L("菜单栏")) {
            ForEach(store.orderedProviders, id: \.id) { descriptor in
                settingChip(
                    descriptor.displayName,
                    isOn: store.menuBarBinding(for: descriptor.id),
                    iconOn: "eye.fill",
                    iconOff: "eye.slash",
                    help: L("在菜单栏显示 %@", descriptor.displayName)
                )
            }
        }
        settingRow(L("注意力")) {
            settingChip(
                L("高亮"),
                isOn: $store.menuBarHighlight,
                iconOn: "paintbrush.pointed.fill",
                iconOff: "paintbrush.pointed",
                help: L("有告警时菜单栏文字变红并加 ⚠，待领取时变橙色")
            )
            settingChip(
                L("闪动"),
                isOn: $store.menuBarBlink,
                iconOn: "lightbulb.fill",
                iconOff: "lightbulb",
                help: L("新提醒出现后菜单栏闪动 60 秒，打开面板即停止")
            )
        }
    }

    /// 采集相关：Trae 实时采集的自动跟随与手动重启。重启会关掉 Trae，所以默认不静默动手。
    @ViewBuilder
    private var collectionSettings: some View {
        settingRow(L("Trae 实时")) {
            settingChip(
                L("自动跟随"),
                isOn: $store.traeAutoFollowEnabled,
                iconOn: "bolt.horizontal.circle.fill",
                iconOff: "bolt.horizontal.circle",
                help: L("Trae 刚启动且没带调试端口时，自动重启它以启用实时采集（首次会先询问）")
            )
            Button {
                store.startTraeLiveNow()
            } label: {
                chipSurface(active: false) {
                    HStack(spacing: 4) {
                        Image(systemName: store.traeLivePhase == .idle ? "arrow.clockwise" : "hourglass")
                        Text(store.traeLivePhase == .idle ? L("立即重启") : L("重启中"))
                            .monospacedDigit()
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(store.traeLivePhase != .idle)
            .help(L("退出 Trae 并带调试端口重新启动，立即启用实时采集（会先询问）"))
        }
        settingWideRow(L("平台")) {
            ForEach(store.orderedProviders, id: \.id) { descriptor in
                settingChip(
                    descriptor.displayName,
                    isOn: store.providerEnabledBinding(for: descriptor.id),
                    iconOn: "power",
                    iconOff: "poweroff",
                    help: L("停用后不采集、不提醒、不告警，菜单栏也不显示；Trae 不会再被自动重启")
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
        settingWideRow(L("提醒")) {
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
            .accessibilityLabel(L("%@ 提醒不可用", descriptor.displayName))
            .accessibilityHint(reminderHelp(descriptor))
        }
    }

    /// 提醒开关的说明文字直接由注册表里的提醒形态拼出来，避免两处文案各写一份。
    private func reminderHelp(_ descriptor: ProviderDescriptor) -> String {
        switch descriptor.claimReminder {
        case .daily(let hour, let grant, _):
            return L("每天 %@:00 提醒领取 %@ %@", String(format: "%02d", hour), descriptor.displayName, grant)
        case .windowReset:
            return L("%@ 额度重置时提醒", descriptor.displayName)
        case .none:
            return L("%@ 已取消每日签到，也没有可读的额度重置窗口，因此没有提醒", descriptor.displayName)
        }
    }

    @ViewBuilder
    private var alertSettings: some View {
        settingRow(L("智能预警")) {
            settingChip(
                L("低额度"),
                isOn: $store.alertLowBalance,
                iconOn: "exclamationmark.triangle.fill",
                iconOff: "exclamationmark.triangle",
                help: L("剩余低于 %@% 时提醒", store.lowBalanceThreshold)
            )
            settingChip(
                L("重置前耗尽"),
                isOn: $store.alertExhaustion,
                iconOn: "clock.fill",
                iconOff: "clock",
                help: L("Codex 预计在额度重置前耗尽时提醒")
            )
            settingChip(
                L("消耗加速"),
                isOn: $store.alertAcceleration,
                iconOn: "bolt.fill",
                iconOff: "bolt",
                help: L("近 15 分钟消耗速度明显高于此前 1 小时时提醒")
            )
        }
        if store.alertLowBalance {
            settingRow(L("低额度阈值")) {
                ForEach([10, 20, 30], id: \.self) { value in
                    thresholdChip(value)
                }
            }
        }
        settingRow(L("月度预算")) {
            TextField("0", value: $store.monthlyBudget, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 76)
                .font(.system(size: 10))
                .monospacedDigit()
            Text(L("额度"))
                .font(Token.caption)
                .foregroundStyle(.secondary)
            Text(L("0 关闭"))
                .font(Token.caption)
                .foregroundStyle(.tertiary)
        }
        .help(L("额度制平台本月消耗超过该值时提醒，每家独立计数；填 0 关闭。"))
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
        .help(L("低于 %@% 时提醒，恢复至 %@% 以上后重新布防", value, value + Int(UsageAnalytics.lowRecoveryGap)))
        .accessibilityLabel(L("低额度阈值 %@%", value))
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

    /// 语言单选：切换后写 UserDefaults 并触发 localization.objectWillChange，
    /// 两个根视图订阅后重算 body，所有 L() 文案立即刷新；菜单栏/通知标题也重建。
    private func languageChip(_ lang: AppLanguage) -> some View {
        let selected = localization.language == lang
        return Button {
            localization.language = lang
            NotificationCenter.default.post(name: Localization.changeNotification, object: lang)
            // 供应商注册表（Providers.all）等是启动时求值的静态数据，重启应用确保所有文案一致切换。
            // 历史/缓存已后台落盘，重启不会丢数据。延时启动让当前进程先退干净。
            let appPath = Bundle.main.bundleURL.path
            DispatchQueue.global().async {
                let task = Process()
                task.launchPath = "/bin/sh"
                task.arguments = ["-c", "sleep 1; open \"\(appPath)\""]
                try? task.run()
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        } label: {
            chipSurface(active: selected) {
                Text(lang.label)
                    .fixedSize()
            }
        }
        .buttonStyle(.plain)
        .help(L("切换界面语言为 %@；应用会重启以让全部文案生效，数据不会丢失", lang.label))
        .accessibilityLabel(L("语言 %@", lang.label))
        .accessibilityAddTraits(selected ? .isSelected : [])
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
        .accessibilityLabel(L("显示密度 %@", density.title))
        .accessibilityAddTraits(store.density == density ? .isSelected : [])
    }

    /// 趋势图范围：只改曲线画多久，预测与日均仍按近 7 天算。
    private func rangeChip(_ days: Int) -> some View {
        Button {
            store.chartRange = days
        } label: {
            chipSurface(active: store.chartRange == days) {
                Text(L("%@ 天", days))
                    .monospacedDigit()
            }
        }
        .buttonStyle(.plain)
        .help(L("趋势图显示近 %@ 天；耗尽预测与日均仍按近 7 天计算", days))
        .accessibilityLabel(L("趋势范围 %@ 天", days))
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
        .help(L("菜单栏显示 %@", style.sample))
        .accessibilityLabel(L("菜单栏样式 %@", style.title))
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
        .accessibilityValue(isOn.wrappedValue ? L("已开启") : L("已关闭"))
        .accessibilityHint(help)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }
}

/// 独立设置窗口的 AppKit 控制器：不依赖 SwiftUI `Settings` 场景的 `showSettingsWindow:`
/// 选择器（在 LSUIElement 菜单栏应用上不可靠，且闭包里可能捕获到尚未初始化的 store）。
/// 由 AppDelegate 持有，点击齿轮 / ⌘, / 「设置…」菜单 / `tokentool://settings` 都走它。
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let store: UsageStore
    private let updates: UpdateChecker
    private var window: NSWindow?

    init(store: UsageStore, updates: UpdateChecker) {
        self.store = store
        self.updates = updates
        super.init()
    }

    func show() {
        if window == nil {
            let hosting = NSHostingView(rootView: SettingsView(store: store, updates: updates))
            let win = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 600),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false
            )
            win.title = L("AI 余量设置")
            win.contentView = hosting
            win.isReleasedWhenClosed = false
            win.center()
            win.delegate = self
            // 切换空间或隐藏应用时设置窗口跟着走，避免再点一次找不到窗口。
            win.collectionBehavior = [.moveToActiveSpace]
            window = win
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
