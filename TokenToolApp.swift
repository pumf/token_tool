import SwiftUI
import AppKit
import Combine
@preconcurrency import UserNotifications

@main
struct TokenToolApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        // 命令行入口：--status / --help 只读本机缓存并立刻退出，不启动菜单栏界面。
        if let command = TokenToolCommand.parse(CommandLine.arguments) {
            switch command {
            case .status:
                FileHandle.standardOutput.write(Data(StatusCLI.render().utf8))
                exit(0)
            case .help:
                print(TokenToolCommand.usage)
                exit(0)
            }
        }
    }

    var body: some Scene {
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: UsageStore?
    private var updates: UpdateChecker?
    private var menuBar: MenuBarController?
    private var settingsWindow: SettingsWindowController?
    private var intentObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        configureNotificationCategories(center)
        // 旧版本留下的 qoder-login.json 可能还是 644，启动时统一收紧到 0600。
        LocalData.tightenSensitivePermissions()
        let store = UsageStore()
        let updates = UpdateChecker()
        self.store = store
        self.updates = updates
        self.menuBar = MenuBarController(store: store, updates: updates)
        self.settingsWindow = SettingsWindowController(store: store, updates: updates)
        updates.startAutoChecks()
        observeExternalTriggers()
    }

    /// 外部入口：URL Scheme（`open "tokentool://show"`）与快捷指令 Intent 发来的分布式通知。
    private func observeExternalTriggers() {
        let center = DistributedNotificationCenter.default()
        intentObservers.append(center.addObserver(
            forName: .tokenToolIntentRefresh, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.store?.refreshAll() }
        })
        intentObservers.append(center.addObserver(
            forName: .tokenToolIntentShow, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.menuBar?.showPopoverFromExternal() }
        })
        // 进程内打开设置窗口：齿轮按钮 / ⌘, / 菜单栏右键「设置…」。
        intentObservers.append(NotificationCenter.default.addObserver(
            forName: .tokenToolOpenSettings, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.settingsWindow?.show() }
        })
        // 语言切换：重建通知分类（action 标题）/菜单栏图标。视图侧由 @ObservedObject 自行刷新。
        intentObservers.append(NotificationCenter.default.addObserver(
            forName: Localization.changeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.configureNotificationCategories(UNUserNotificationCenter.current())
                self.menuBar?.updateTitle()
            }
        })
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            switch TokenToolURL.parse(url) {
            case .show:
                menuBar?.showPopoverFromExternal()
            case .refresh:
                store?.refreshAll()
            case .settings:
                settingsWindow?.show()
            case nil:
                break
            }
        }
    }

    private func configureNotificationCategories(_ center: UNUserNotificationCenter) {
        center.setNotificationCategories(Set(Providers.ordered.map { descriptor in
            UNNotificationCategory(
                identifier: NotificationCategory.forProvider(descriptor.id),
                actions: [
                    UNNotificationAction(
                        identifier: NotificationCategory.openAction(for: descriptor.id),
                        title: L("打开 %@", descriptor.clientName),
                        options: []
                    ),
                ],
                intentIdentifiers: [],
                options: []
            )
        }))
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let category = response.notification.request.content.categoryIdentifier
        DispatchQueue.main.async {
            if let descriptor = Providers.ordered.first(where: {
                NotificationCategory.forProvider($0.id) == category
            }) {
                Apps.open(bundleID: descriptor.clientBundleID, fallback: descriptor.clientAppPath)
            }
        }
        completionHandler()
    }
}

@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate, NSMenuDelegate {
    private let store: UsageStore
    private let updates: UpdateChecker
    private let motion: PanelMotion
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let hostingView: NSHostingView<MenuPanel>
    private var cancellables = Set<AnyCancellable>()
    private var lastCloseAt = Date.distantPast
    private var appliedMaxHeight: CGFloat = 0
    private var measuredPanelHeight: CGFloat = 0
    private var blinkTimer: Timer?
    private var blinkDimmed = false
    private var rollTimer: Timer?
    private var hotKey: GlobalHotKey?

    init(store: UsageStore, updates: UpdateChecker) {
        let motion = PanelMotion()
        self.store = store
        self.updates = updates
        self.motion = motion
        self.hostingView = NSHostingView(
            rootView: MenuPanel(store: store, updates: updates, motion: motion, maxHeight: 700)
        )
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        hostingView.frame = NSRect(x: 0, y: 0, width: Token.panelWidth, height: 1)
        let controller = NSViewController()
        controller.view = hostingView
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        store.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateTitle()
                    self?.syncBlink()
                    self?.syncRoll()
                    self?.resizeIfNeeded()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if self.applyMaxHeightIfNeeded() {
                        self.updateContentSize()
                    }
                }
            }
            .store(in: &cancellables)

        hotKey = GlobalHotKey { [weak self] in self?.togglePopoverFromHotKey() }
        store.$hotKeyEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.syncHotKey() }
            }
            .store(in: &cancellables)

        applyMaxHeightIfNeeded()
        updateTitle()
        syncBlink()
        syncRoll()
        updateContentSize()
    }

    @objc private func togglePopover(_ sender: Any?) {
        // 右键（或 ⌃ 点击）不展开面板，弹菜单：菜单栏 App 的常规预期，
        // 刷新、看日志、退出都不必先展开面板再找按钮。
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp
            || (event.type == .leftMouseUp && event.modifierFlags.contains(.control)) {
            showStatusMenu()
            return
        }
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        openPopover()
    }

    private func openPopover() {
        guard Date().timeIntervalSince(lastCloseAt) > 0.2 else { return }
        guard let button = statusItem.button else { return }
        markAttentionSeen()
        applyMaxHeightIfNeeded()
        updateTitle()
        updateContentSize()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        motion.isVisible = true
        installOutsideClickMonitors()
        installKeyMonitor()
        // 应用是 accessory 身份，不激活的话弹窗永远拿不到 key 窗口：
        // 1）面板接不住键盘（预算输入框等）；
        // 2）transient 的「点外面关闭」靠「失焦」触发，窗口没成为 key 就永远等不到。
        // 激活并抢 key 的时机放在 popoverDidShow 里：show() 刚返回时弹窗窗口
        // 可能仍在展示动画中，此刻 makeKey 偶发失败，之后点哪里都不会失焦。
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in
            self?.resizeIfNeeded()
        }
        store.refreshStaleForPanel()
    }

    /// 右键菜单：临时把菜单挂到状态项上再 performClick，菜单关闭时摘掉，
    /// 否则挂着菜单期间左键也会变成弹菜单。
    private func showStatusMenu() {
        let menu = NSMenu()
        let refresh = NSMenuItem(title: L("立即刷新"), action: #selector(menuRefresh), keyEquivalent: "r")
        refresh.target = self
        menu.addItem(refresh)
        let panel = NSMenuItem(title: L("展开面板"), action: #selector(menuTogglePanel), keyEquivalent: "")
        panel.target = self
        menu.addItem(panel)
        let settings = NSMenuItem(title: L("设置…"), action: #selector(menuOpenSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        let diagnostics = NSMenuItem(
            title: L("打开诊断日志"),
            action: #selector(menuRevealDiagnostics),
            keyEquivalent: ""
        )
        diagnostics.target = self
        menu.addItem(diagnostics)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: L("退出 TokenTool"), action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    @objc private func menuRefresh() {
        store.refreshAll()
    }

    @objc private func menuOpenSettings() {
        NotificationCenter.default.post(name: .tokenToolOpenSettings, object: nil)
    }

    @objc private func menuTogglePanel() {
        if popover.isShown {
            popover.performClose(nil)
        } else {
            openPopover()
        }
    }

    @objc private func menuRevealDiagnostics() {
        Apps.revealDiagnostics()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    /// 兜底关闭：transient 失焦链路偶发失效（key 竞态），用鼠标事件监听保证
    /// 「点击弹窗之外一定关闭」。全局监听收其他应用的点击，本地监听收自家
    /// 应用内落在弹窗与状态栏图标之外的点击。展示期间安装，关闭即拆。
    private var outsideClickMonitors: [Any] = []

    private func installOutsideClickMonitors() {
        guard outsideClickMonitors.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.closePopoverIfShown()
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.closePopoverIfClickOutside(event)
            return event
        }
        if let global { outsideClickMonitors.append(global) }
        if let local { outsideClickMonitors.append(local) }
    }

    private func removeOutsideClickMonitors() {
        outsideClickMonitors.forEach { NSEvent.removeMonitor($0) }
        outsideClickMonitors.removeAll()
    }

    /// Esc 关闭面板。NSPopover 的 transient 行为只管失焦，不保证响应 Esc，
    /// 面板里又常有输入框（预算）会吃掉按键，所以用本地监听统一收。
    private var keyMonitor: Any?

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.popover.isShown else { return event }
            // kVK_Escape = 53；其余按键原样交给 SwiftUI（⌘R / ⌘, / ⌥↑↓ 都走各自的快捷键）。
            guard event.keyCode == 53 else { return event }
            self.closePopoverIfShown()
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func closePopoverIfShown() {
        guard popover.isShown else { return }
        popover.performClose(nil)
    }

    private func closePopoverIfClickOutside(_ event: NSEvent) {
        guard popover.isShown else { return }
        // 弹窗内容与状态栏图标各有正常处理路径；点自家其余区域视为外部点击。
        if let popoverWindow = popover.contentViewController?.view.window,
           event.window === popoverWindow {
            return
        }
        if let buttonWindow = statusItem.button?.window,
           event.window === buttonWindow {
            return
        }
        closePopoverIfShown()
    }

    /// 热键展开时应用可能不在前台；激活逻辑已统一进 togglePopover，这里只做转发。
    private func togglePopoverFromHotKey() {
        togglePopover(nil)
    }

    /// 外部入口（URL Scheme / Shortcuts Intent）展开面板；已展开时只激活自身。
    func showPopoverFromExternal() {
        if popover.isShown {
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        lastCloseAt = .distantPast
        openPopover()
    }

    private func syncHotKey() {
        if store.hotKeyEnabled {
            hotKey?.register()
        } else {
            hotKey?.unregister()
        }
    }

    func popoverDidShow(_ notification: Notification) {
        // 窗口真正挂出来之后再抢 key，避开 show() 期间的展示竞态。
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        lastCloseAt = Date()
        motion.isVisible = false
        removeOutsideClickMonitors()
        removeKeyMonitor()
    }

    func updateTitle() {
        guard let button = statusItem.button else { return }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
        let title = NSMutableAttributedString(attributedString: store.menuBarText(for: store.menuBarStyle, font: font))
        var color = NSColor.labelColor
        let kind = store.attentionKind
        if store.menuBarHighlight, !store.isAttentionMuted, kind != .none {
            title.insert(NSAttributedString(string: kind == .warning ? "⚠ " : "＋ ", attributes: [.font: font]), at: 0)
            color = kind == .warning ? .systemRed : .systemOrange
            if blinkDimmed { color = color.withAlphaComponent(0.25) }
        }
        if store.menuBarStyle == .bars, !store.menuBarMetrics.isEmpty {
            button.image = MenuBarGlyph.bars(store.menuBarMetrics, dimmed: blinkDimmed)
            button.imagePosition = .imageLeading
            button.imageScaling = .scaleNone
        } else {
            button.image = nil
            button.imagePosition = .noImage
        }
        title.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: title.length))
        button.attributedTitle = title
        button.toolTip = store.menuBarTooltip
        // 菜单栏那串「Q 1,770 W 12,480」对读屏毫无意义，直接给一句人话。
        button.setAccessibilityLabel(store.menuBarTooltip.isEmpty ? L("AI 余量") : store.menuBarTooltip)
    }

    private func syncBlink() {
        if store.attentionBlinkActive(now: Date()) {
            guard blinkTimer == nil else { return }
            let timer = Timer(timeInterval: UsageAnalytics.attentionBlinkInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    guard self.store.attentionBlinkActive(now: Date()) else {
                        self.stopBlink()
                        return
                    }
                    self.blinkDimmed.toggle()
                    self.updateTitle()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            blinkTimer = timer
        } else {
            stopBlink()
        }
    }

    private func stopBlink() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        if blinkDimmed {
            blinkDimmed = false
            updateTitle()
        }
    }

    /// 菜单栏在剩余量与今日消耗之间滚动；今日数据或样式不满足条件时回到只显示剩余。
    private func syncRoll() {
        if store.menuBarRollAvailable {
            guard rollTimer == nil else { return }
            let timer = Timer(timeInterval: UsageAnalytics.menuBarRollInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    guard self.store.menuBarRollAvailable else {
                        self.stopRoll()
                        return
                    }
                    self.store.setMenuBarShowsToday(!self.store.menuBarShowsToday)
                    self.updateTitle()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            rollTimer = timer
        } else {
            stopRoll()
        }
    }

    private func stopRoll() {
        rollTimer?.invalidate()
        rollTimer = nil
        if store.menuBarShowsToday {
            store.setMenuBarShowsToday(false)
            updateTitle()
        }
    }

    private func markAttentionSeen() {
        store.markAttentionSeen()
        stopBlink()
    }

    private var maxPanelHeight: CGFloat {
        let screen = statusItem.button?.window?.screen ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return 700 }
        return max(240, visible.height - 36)
    }

    @discardableResult
    private func applyMaxHeightIfNeeded() -> Bool {
        let height = maxPanelHeight
        guard abs(height - appliedMaxHeight) > 0.5 else { return false }
        appliedMaxHeight = height
        hostingView.rootView = makePanel(maxHeight: height)
        return true
    }

    private func makePanel(maxHeight: CGFloat) -> MenuPanel {
        MenuPanel(store: store, updates: updates, motion: motion, maxHeight: maxHeight) { [weak self] height in
            guard let self else { return }
            self.measuredPanelHeight = height
            // 回调发生在 SwiftUI 布局中，等这一轮布局结束再改弹窗尺寸。
            DispatchQueue.main.async { [weak self] in
                self?.resizeIfNeeded()
            }
        }
    }

    /// 面板高度跟随内容：内容变矮就收，不留下方空白；超过上限才滚动。
    private func applyPanelHeight() {
        guard measuredPanelHeight > 0 else { return }
        let height = max(1, min(measuredPanelHeight, appliedMaxHeight))
        guard abs(popover.contentSize.height - height) > 0.5 else { return }
        popover.contentSize = NSSize(width: Token.panelWidth, height: height)
    }

    private func updateContentSize() {
        hostingView.layoutSubtreeIfNeeded()
        let fitting = hostingView.fittingSize
        let natural = measuredPanelHeight > 0 ? measuredPanelHeight : ceil(fitting.height)
        popover.contentSize = NSSize(
            width: max(Token.panelWidth, ceil(fitting.width)),
            height: max(1, min(ceil(natural), appliedMaxHeight))
        )
    }

    private func resizeIfNeeded() {
        guard popover.isShown else { return }
        hostingView.layoutSubtreeIfNeeded()
        if measuredPanelHeight > 0 {
            applyPanelHeight()
            return
        }
        let height = max(1, min(ceil(hostingView.fittingSize.height), appliedMaxHeight))
        guard abs(popover.contentSize.height - height) > 0.5 else { return }
        popover.contentSize = NSSize(width: popover.contentSize.width, height: height)
    }

    // MARK: - 右键菜单

    /// 菜单收起后立刻把菜单从状态项上摘掉，左键才能继续展开面板。
    func menuDidClose(_ menu: NSMenu) {
        statusItem.menu = nil
    }
}
