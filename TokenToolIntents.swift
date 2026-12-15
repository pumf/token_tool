import AppIntents
import Foundation

/// 快捷指令（Shortcuts）入口：通过分布式通知唤醒常驻的菜单栏进程。
/// 常驻进程监听同名通知后执行刷新或展开面板。
@available(macOS 13.0, *)
struct RefreshUsageIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新 AI 余量"
    static var description = IntentDescription("立即重新采集各平台的额度数据")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        DistributedNotificationCenter.default().postNotificationName(.tokenToolIntentRefresh, object: nil)
        return .result(dialog: "已通知 AI 余量立即刷新")
    }
}

@available(macOS 13.0, *)
struct ShowUsageIntent: AppIntent {
    static var title: LocalizedStringResource = "打开 AI 余量面板"
    static var description = IntentDescription("展开菜单栏里的额度面板")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        DistributedNotificationCenter.default().postNotificationName(.tokenToolIntentShow, object: nil)
        return .result()
    }
}

@available(macOS 13.0, *)
struct TokenToolShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RefreshUsageIntent(),
            phrases: ["刷新 \(.applicationName) 额度"],
            shortTitle: "刷新额度",
            systemImageName: "arrow.clockwise"
        )
    }
}
