import Foundation
import SwiftUI

// MARK: - 语言状态

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhCN
    case english

    var id: String { rawValue }

    /// 语言选项标签：用 L() 让选项本身也跟随当前界面语言（English 两种语言下都保持原文）。
    var label: String {
        switch self {
        case .system: return L("跟随系统")
        case .zhCN: return L("简体中文")
        case .english: return "English"
        }
    }

    /// 解析系统偏好语言：zh 开头用中文，其余用英文（与系统跟随策略一致）。
    var resolvedIsEnglish: Bool {
        switch self {
        case .english: return true
        case .zhCN: return false
        case .system:
            let pref = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return !pref.hasPrefix("zh")
        }
    }
}

/// 语言状态与译文查找。语言值存 UserDefaults，L() 在任意线程直接读——SwiftUI 视图、
/// 后台采集回调用的都是同一个入口，不需要切回主线程。视图侧通过 @EnvironmentObject
/// 订阅 language 变化，切换语言后重建视图树。
final class Localization: ObservableObject {
    static let shared = Localization()

    static let storeKey = "ui.language"
    static let changeNotification = Notification.Name("tokenToolLanguageDidChange")
    private var observer: NSObjectProtocol?

    /// 语言变更通过 objectWillChange 驱动 SwiftUI，同时发通知让菜单栏/窗口等非 SwiftUI 部分重建。
    var language: AppLanguage {
        get {
            let raw = UserDefaults.standard.string(forKey: Self.storeKey) ?? ""
            return AppLanguage(rawValue: raw) ?? .system
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.storeKey)
            objectWillChange.send()
            NotificationCenter.default.post(name: Self.changeNotification, object: newValue)
        }
    }

    private init() {
        // 外部进程（CLI / URL scheme）可能改动语言，监听跨进程通知同步刷新视图。
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("tokenToolLanguageDidChangeDistributed"),
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    var isEnglish: Bool { language.resolvedIsEnglish }

    /// 中文模式原样返回（key 即中文原文）；英文模式查表，缺译回退中文。
    static func text(_ key: String) -> String {
        let raw = UserDefaults.standard.string(forKey: storeKey) ?? ""
        let language = AppLanguage(rawValue: raw) ?? .system
        guard language.resolvedIsEnglish else { return key }
        return table[key] ?? key
    }
}

/// 视图树里所有 L() 调用的统一入口。参数用 String(describing:) 保底，避免格式化崩溃。
func L(_ key: String, _ args: Any...) -> String {
    let template = Localization.text(key)
    // 按 %@ 顺序替换参数；参数比占位多时忽略多余项。
    var result = ""
    var argIndex = 0
    var i = template.startIndex
    while i < template.endIndex {
        if template[i] == "%" {
            let next = template.index(after: i)
            if next < template.endIndex, template[next] == "@" {
                if argIndex < args.count {
                    result += String(describing: args[argIndex])
                    argIndex += 1
                } else {
                    result += "%@"
                }
                i = template.index(after: next)
                continue
            }
        }
        result.append(template[i])
        i = template.index(after: i)
    }
    return result
}
// 自动生成的英文译文表：key 为中文模板（含 %@ 占位），value 为英文模板。
// 缺译项运行时回退中文原文。生成脚本见 Tools。
extension Localization {
    static let table: [String: String] = [
        "%@ %@窗口低于 %@%": "%@ %@ window below %@%",
        "%@ %@窗口剩余 %@": "%@ %@ window %@ left",
        "%@ %@窗口即将重置": "%@ %@ window resetting soon",
        "%@ %@窗口可能在重置前耗尽": "%@ %@ window may run out before reset",
        "%@ %@额度已重置": "%@ %@ credits reset",
        "%@ %@｜通知未授权，只保留面板提示": "%@ %@ | notifications unauthorized, panel only",
        "%@ · 昨天 %@": "%@ · Yesterday %@",
        "%@ 不可用": "%@ unavailable",
        "%@ 个": "%@",
        "%@ 个资源包": "%@ packages",
        "%@ 今日 %@可领取": "%@ Today %@ claimable",
        "%@ 今日 %@待领取": "%@ Today %@ to claim",
        "%@ 分钟": "%@ min",
        "%@ 分钟前": "%@ min ago",
        "%@ 刷新额度，重置后可继续使用。": "%@ refreshed credits; available again after reset.",
        "%@ 剩余": "%@ left",
        "%@ 剩余 %@ / %@ %@": "%@ %@ / %@ %@ left",
        "%@ 剩余 %@%": "%@ %@% left",
        "%@ 剩余低于 %@%": "%@ below %@% left",
        "%@ 启动失败": "%@ failed to launch",
        "%@ 周": "%@ weeks",
        "%@ 天": "%@ days",
        "%@ 天前": "%@ days ago",
        "%@ 失败（%@）%@": "%@ failed (%@)%@",
        "%@ 小时": "%@ hours",
        "%@ 小时前": "%@ hours ago",
        "%@ 已停用": "%@ disabled",
        "%@ 已取消每日签到，也没有可读的额度重置窗口，因此没有提醒": "%@ has no daily check-in or readable reset window, so no reminders",
        "%@ 张 · 已隐藏 %@": "%@ cards · %@ hidden",
        "%@ 张卡片": "%@ cards",
        "%@ 当前账号不适用：%@": "%@ not applicable to this account: %@",
        "%@ 提醒不可用": "%@ reminders unavailable",
        "%@ 数据不可用：%@": "%@ data unavailable: %@",
        "%@ 数据恢复": "%@ data recovered",
        "%@ 月": "%@ months",
        "%@ 本月消耗超出预算": "%@ over monthly budget",
        "%@ 本月消耗超预算": "%@ over monthly budget",
        "%@ 查不到总额度，进度条按本周/上周较大值折算，只表示趋势。": "%@ has no total credits; bar scaled by the larger of this/last week, trend only.",
        "%@ 消耗速度明显加快": "%@ usage spiked",
        "%@ 超时": "%@ timed out",
        "%@ 连续 %@ 次采集失败，%@ 秒后重试：%@": "%@ failed %@ times in a row, retry in %@s: %@",
        "%@ 采集恢复": "%@ collection recovered",
        "%@ 降级结果合并：保留旧的总额度/进度": "%@ degraded result merged: keeping previous total/progress",
        "%@ 项需要留意": "%@ items need attention",
        "%@ 额度重置时提醒": "Remind on %@ credit reset",
        "%@余额": "%@ balance",
        "%@窗口": "%@ window",
        "%@窗口剩余": "%@ window left",
        "%@窗口预计 %@ 耗尽": "%@ window expected to run out at %@",
        "%@窗口预计 %@后耗尽": "%@ window expected to run out in %@",
        "%@，剩余 %@%": "%@, %@% left",
        "%@：不适用（%@）": "%@: not applicable (%@)",
        "%@：失败（%@）": "%@: failed (%@)",
        "%@：已停用": "%@: disabled",
        "%@：暂无数据": "%@: no data yet",
        "%@：正常": "%@: OK",
        "0 关闭": "0 = off",
        "100 额度": "100 credits",
        "30 分钟内不再高亮菜单栏、也不再显示这条提示": "No menu bar highlight or this notice for 30 minutes",
        "AI 余量": "AI Quota",
        "AI 余量 v%@": "AI Quota v%@",
        "AI 余量设置": "AI Quota Settings",
        "CLI 二进制没有执行权限，在终端修复后重试": "CLI binary lacks execute permission; fix in Terminal and retry",
        "CLI 响应慢，可立即重试或等下一轮自动采集": "CLI is slow; retry now or wait for the next collection",
        "ChatGPT 登录 · 限额窗口": "ChatGPT Login · Quota Window",
        "Codex 预计在额度重置前耗尽时提醒": "Remind if Codex is projected to run out before reset",
        "GitHub Releases 检查节奏：每次启动查一次，常驻期间每 12 小时一次；也可点击右侧按钮立即检查": "GitHub Releases check: on launch and every 12 hours; use the button to check now",
        "GitHub 访问受限，请稍后重试": "GitHub access restricted; retry later",
        "GitHub 返回 HTTP %@": "GitHub returned HTTP %@",
        "GitHub 返回了无法识别的版本信息": "GitHub returned unrecognized version info",
        "SHA-256 已校验 · 当前跑的不是 /Applications 里的版本，点按只会打开安装包": "SHA-256 verified · not running from /Applications; clicking only opens the installer",
        "SHA-256 已校验 · 点「安装并重启」自动替换 /Applications 里的版本": "SHA-256 verified · click Install & Restart to replace the /Applications build",
        "TokenTool 会退出 Trae 并带调试端口重新启动它，未保存的会话可能丢失。": "TokenTool will quit Trae and relaunch it with a debug port; unsaved sessions may be lost.",
        "Trae 刚启动且没带调试端口时，自动重启它以启用实时采集（首次会先询问）": "Auto-relaunch Trae without a debug port to enable live collection (asks first)",
        "Trae 实时": "Trae Live",
        "Trae（PID %@）已带调试端口，实时采集可用": "Trae (PID %@) has a debug port; live collection available",
        "Trae（PID %@）已运行较久未带调试端口，跳过自动重启": "Trae (PID %@) has run a while without a debug port; skipping auto-relaunch",
        "cache.json 无法解析，本次启动从空白状态开始": "cache.json unreadable; starting empty",
        "history.json 无法解析，已回退到上一份备份": "history.json unreadable; fell back to the previous backup",
        "⌥⇧T 全局快捷键已注册": "⌥⇧T global hotkey registered",
        "⌥⇧T 注册失败（%@），组合键可能被其他应用占用": "⌥⇧T registration failed (%@); shortcut may be used by another app",
        "⌥⇧T 面板": "⌥⇧T panel",
        "上周 %@": "Last week %@",
        "上周 —": "Last week —",
        "上次成功 %@": "Last success %@",
        "上次检查 %@ · 启动时检查，常驻期间每 12 小时一次": "Last checked %@ · on launch and every 12 hours",
        "上次检查 %@；启动时自动检查，常驻期间每 12 小时一次，点击立即重新检查": "Last checked %@; auto check on launch and every 12 hours; click to check now",
        "上移": "Move Up",
        "下一步：%@": "Next: %@",
        "下移": "Move Down",
        "下载中": "Downloading",
        "下载更新": "Download Update",
        "下载更新失败：%@": "Download failed: %@",
        "下载的安装包无效": "Downloaded installer is invalid",
        "不到 1 分钟": "under 1 minute",
        "不适用": "N/A",
        "今天不再提醒": "Don't remind today",
        "今日 %@": "Today %@",
        "今日为今天 0 点至今、昨天为昨天整天的消耗，按本机历史采样估算；领取或重置带来的增加不计入消耗": "Today = since midnight, yesterday = full day; estimated from local samples; claims/resets excluded",
        "今日消耗 %@": "Today used %@",
        "今日消耗 --": "Today used --",
        "仍要打开": "Open Anyway",
        "从 GitHub Releases 检查新版本（当前 v%@）": "Check GitHub Releases for updates (current v%@)",
        "从未": "never",
        "任一平台剩余低于 %@% 时提醒": "Remind when any provider drops below %@%",
        "低于 %@% 时提醒，恢复至 %@% 以上后重新布防": "Remind below %@%, re-arm above %@%",
        "低额度": "Low Balance",
        "低额度阈值": "Low Threshold",
        "低额度阈值 %@%": "Low threshold %@%",
        "余额 %@": "Balance %@",
        "余额取自 %@ 客户端日志，仅在积分变动时更新，可能滞后于客户端面板": "Balance from %@ client logs, updated on credit changes; may lag the client panel",
        "余额取自客户端日志": "Balance from client logs",
        "供应商 %@ 缺少注册表条目": "Provider %@ missing registry entry",
        "信用额预测需要至少 6 小时历史样本；当前可参考今日消耗。": "Credit projection needs 6+ hours of samples; today's usage is available.",
        "停用后不采集、不提醒、不告警，菜单栏也不显示；Trae 不会再被自动重启": "Disabled: no collection, reminders, alerts, or menu bar display; Trae won't auto-relaunch",
        "允许 TokenTool 自动重启 Trae？": "Allow TokenTool to auto-relaunch Trae?",
        "先安装 Claude Code CLI 并订阅登录": "Install the Claude Code CLI and sign in with a subscription",
        "全部卡片都已隐藏": "All cards are hidden",
        "全部显示": "Show All",
        "关于": "About",
        "写入 /Applications 失败，请手动拖拽安装": "Failed to write /Applications; install manually by dragging",
        "准备授权": "Preparing authorization",
        "刚刚": "just now",
        "刷新": "Refresh",
        "剩余 %@%，按近期速度预计 %@ 耗尽，早于重置时间 %@。": "%@% left, projected to run out at %@, before reset at %@.",
        "剩余 / 共 %@ %@": "%@ / %@ left",
        "剩余低于 %@% 时提醒": "Remind when below %@%",
        "动效": "Motion",
        "卡片": "Cards",
        "历史文件与备份均无法解析，已改名保留后重新开始积累": "History and backup unreadable; renamed and kept, restarting collection",
        "去登录": "Sign In",
        "双击打开 %@": "Double-click to open %@",
        "取消": "Cancel",
        "取消本次登录": "Cancel this sign-in",
        "取消静音": "Unmute",
        "只统计剩余量的下降，领取/重置带来的增加不计入；细条为本周消耗占当前总额度的比例。上周完全没有采样时不显示对比。": "Only decreases count; claims/resets excluded. Thin bar = this week's usage vs current total. No comparison without last week's samples.",
        "可撑到重置（%@）": "Can last until reset (%@)",
        "后耗尽": "then runs out",
        "周": "weeks",
        "在 Finder 中显示本地诊断日志（已脱敏，不含凭据与账号信息）": "Show local diagnostics in Finder (redacted, no credentials or account info)",
        "在「设置 → 界面 → 卡片」逐家打开": "Enable providers in Settings → Interface → Cards",
        "在任意应用中按 ⌥⇧T 展开或收起面板，无需辅助访问权限": "Press ⌥⇧T in any app to toggle the panel; no accessibility permission needed",
        "在桌面查看各平台剩余额度。": "See remaining credits for all providers on your desktop.",
        "在浏览器完成 Qoder CLI 授权后会自动恢复": "Resumes automatically after Qoder CLI authorization in the browser",
        "在浏览器完成登录后会自动刷新；点击可重新打开授权页": "Refreshes after browser sign-in; click to reopen the authorization page",
        "在终端执行 claude /login 完成订阅登录": "Run claude /login in Terminal to sign in with your subscription",
        "在菜单栏显示 %@": "Show %@ in menu bar",
        "在面板显示 %@ 卡片；隐藏后仍照常采集、提醒，也仍可进菜单栏": "Show %@ card in panel; hidden cards still collect, remind, and appear in menu bar",
        "复制后的应用无法识别": "Copied app not recognized",
        "复制脱敏诊断摘要（版本、各平台采集状态与最近日志），提问题时直接粘贴": "Copy redacted diagnostics (version, provider status, recent logs) to paste into an issue",
        "复制诊断": "Copy Diagnostics",
        "套餐到期 %@": "Plan expires %@",
        "套餐额度": "Plan credits",
        "安装 CLI": "Install CLI",
        "安装 Qoder CLI": "Install Qoder CLI",
        "安装中": "Installing",
        "安装包 SHA-256 校验失败，请重试或从 Release 页面手动下载": "Installer SHA-256 check failed; retry or download manually from Releases",
        "安装包已就绪": "Installer ready",
        "安装包未通过签名校验": "Installer failed signature verification",
        "安装包版本是 %@，与发布标记 %@ 不一致": "Installer version %@ does not match release tag %@",
        "安装包里找不到 TokenTool.app": "TokenTool.app not found in installer",
        "安装并登录 ChatGPT 桌面应用后才能读取额度": "Install and sign in to the ChatGPT desktop app to read credits",
        "安装并重启": "Install & Restart",
        "安装脚本": "Install script",
        "安装说明": "Install Guide",
        "安装超时": "Install timed out",
        "官方 CLI · 账号额度": "Official CLI · Account Credits",
        "官方 CLI · 限额窗口": "Official CLI · Quota Window",
        "官网": "Website",
        "实时 API · 积分余额": "Live API · Credit Balance",
        "导出": "Export",
        "导出失败": "Export failed",
        "导出用量历史": "Export Usage History",
        "将从 Qoder 官方地址下载并执行安装脚本，完成后自动在浏览器发起登录授权。": "Downloads and runs the official Qoder install script, then starts browser authorization.",
        "展开面板": "Show Panel",
        "已下载但没有可信校验值（缺验签通过的清单）：%@": "Downloaded but no trusted checksum (missing signed manifest): %@",
        "已下载：签名清单验签通过且 SHA-256 一致：%@": "Downloaded: signed manifest verified and SHA-256 matches: %@",
        "已低于 %@% 阈值，请留意消耗或等待额度重置。": "Below %@% threshold; watch usage or wait for reset.",
        "已停用": "Disabled",
        "已停用：不采集、不提醒、不告警": "Disabled: no collection, reminders, or alerts",
        "已关闭": "Off",
        "已复制": "Copied",
        "已开启": "On",
        "已是最新 · %@": "Up to date · %@",
        "已是最新版本 v%@": "Already on latest v%@",
        "已用 %@ / %@": "Used %@ / %@",
        "已用 %@ · 剩余 %@": "Used %@ · %@ left",
        "已自动安装 %@，正在重启": "Auto-installed %@, restarting",
        "常规": "Full",
        "常规模式：进度条、洞察、耗尽预测与更新时间全部显示": "Full mode: bars, insights, projections, and update times all shown",
        "平台": "Providers",
        "开始重启 Trae：%@": "Restarting Trae: %@",
        "开机启动": "Launch at Login",
        "当前 v%@": "Current v%@",
        "当前 v%@，可下载对应芯片安装包": "Current v%@; installer for your chip is available",
        "当前剩余 %@ 额度（%@%），请及时领取或调整使用。": "%@ credits left (%@%); claim soon or adjust usage.",
        "当前剩余 %@%，请及时领取或调整使用。": "%@% left; claim soon or adjust usage.",
        "当前剩余 %@%，请留意额度消耗或等待重置。": "%@% left; watch usage or wait for reset.",
        "当前套餐未包含额度": "Current plan includes no credits",
        "当前账号不适用": "Not applicable to this account",
        "当前账号没有限额窗口": "No quota windows for this account",
        "待处理：%@": "Pending: %@",
        "快捷键": "Shortcut",
        "快捷键事件安装失败（%@）": "Hotkey event install failed (%@)",
        "怎么办：%@": "What to do: %@",
        "恢复": "Restore",
        "恢复默认顺序": "Reset Order",
        "手动启用实时采集": "Enable live collection manually",
        "打开": "Open",
        "打开 %@": "Open %@",
        "打开 ChatGPT": "Open ChatGPT",
        "打开 Claude": "Open Claude",
        "打开 Claude Code 官网": "Open Claude Code Website",
        "打开 Codex 官网": "Open Codex Website",
        "打开 Qoder CN": "Open Qoder CN",
        "打开 Qoder 官网": "Open Qoder Website",
        "打开 Qoder 领取今日额度。": "Open Qoder to claim today's credits.",
        "打开 Trae": "Open Trae",
        "打开 Trae CN": "Open Trae CN",
        "打开 Trae 官网": "Open Trae Website",
        "打开 Trae 并登录，再看一次额度面板即可产生积分记录": "Open and sign in to Trae, then view the credits panel once to generate records",
        "打开 WorkBuddy": "Open WorkBuddy",
        "打开 WorkBuddy 官网": "Open WorkBuddy Website",
        "打开 WorkBuddy 领取今日额度。": "Open WorkBuddy to claim today's credits.",
        "打开安装包": "Open Installer",
        "打开设置窗口（⌘,）": "Open Settings (⌘,)",
        "打开设置窗口（⌘,）：菜单栏显示、提醒、智能预警与平台开关": "Open Settings (⌘,): menu bar, reminders, alerts, and provider toggles",
        "打开诊断日志": "Open Diagnostics Log",
        "打开项目源码": "Open Project Source",
        "按%@，窗口剩余 %@% 可撑到 %@ 的重置。": "At %@, the %@% left in the window can last until %@ resets.",
        "按住上下拖动改变卡片顺序；也可以在卡片上右键选择上移或下移，或选中卡片后按 ⌥↑ / ⌥↓": "Drag up/down to reorder; right-click a card to move it, or press ⌥↑ / ⌥↓",
        "按已观察 %@ 天的净消耗约 %@ %@/天 估算": "Estimated from %@ days of net usage, about %@ %@/day",
        "按已观察 %@ 天的日均消耗估算；当前消耗速度接近 0，暂无耗尽估算。": "Estimated from %@ days of daily usage; current rate near zero, no projection yet.",
        "按已观察 %@ 天统计：日均消耗约 %@ %@，领取/重置增加约 %@ %@，净消耗已不大于 0，暂无耗尽估算。": "Over %@ days: daily use ~%@ %@, claims/resets +%@ %@, net usage ≤ 0, no projection yet.",
        "按当前节奏不会耗尽": "Not running out at this pace",
        "按本机历史采样估算，领取或重置带来的增加不计入消耗；日均需至少 6 小时样本，已观察 %@ 天。": "Estimated from local samples; claims/resets excluded. Daily average needs 6+ hours; observed %@ days.",
        "按范围导出用量历史为 CSV": "Export usage history for the range as CSV",
        "按近期净消耗速度估算，剩余额度撑不到下一次领取或重置。": "At the recent net pace, remaining credits won't last until the next claim or reset.",
        "按近期速度约 %@%/小时": "At recent pace ~%@%/hour",
        "授权页无法完成时，在终端手动执行登录：": "If the authorization page won't complete, sign in manually in Terminal:",
        "提醒": "Reminders",
        "数字": "Numbers",
        "数据只保存在本机；诊断摘要已逐行脱敏，可直接粘贴到 issue。": "Data stays on this Mac. The diagnostics summary is redacted line by line and safe to paste into an issue.",
        "新提醒出现后菜单栏闪动 60 秒，打开面板即停止": "Menu bar blinks 60s on new reminders; opens panel to stop",
        "新版本 %@ 可用": "Version %@ available",
        "无": "None",
        "无法启动": "Failed to start",
        "无法收集 %@ 的输出": "Cannot collect %@ output",
        "无法访问 GitHub，请检查网络或代理": "Cannot reach GitHub; check network or proxy",
        "无限": "Unlimited",
        "日志": "Logs",
        "日志里还没有积分记录": "No credit records in logs yet",
        "日志里还没有积分记录，请在 %@ 里打开一次额度面板": "No credit records in logs yet; open the credits panel once in %@",
        "显示密度 %@": "Display density %@",
        "智能预警": "Alerts",
        "暂无可用的额度资源包": "No credit packages available",
        "暂无数据": "No data yet",
        "暂无数据，打开应用刷新一次": "No data yet; open the app to refresh",
        "更新于 %@": "Updated %@",
        "更新于 %@ · 数据可能过期": "Updated %@ · data may be stale",
        "更新清单 SHA256SUMS 签名校验失败，已忽略": "Update manifest signature check failed; ignored",
        "更新清单缺少 SHA256SUMS.sig 签名，拒绝作为可信校验值": "Update manifest missing SHA256SUMS.sig; refusing as untrusted",
        "更新请求失败": "Update request failed",
        "月度": "monthly",
        "月度预算": "Monthly Budget",
        "有告警时菜单栏文字变红并加 ⚠，待领取时变橙色": "Menu bar text turns red with ⚠ on alerts, orange when credits are claimable",
        "服务暂时不可用，可立即重试": "Service temporarily unavailable; retry now",
        "未取到 SHA256SUMS 清单": "SHA256SUMS manifest not retrieved",
        "未安装": "Not installed",
        "未找到": "Not found",
        "未找到校验值，SHA-256 未校验 · 需确认后才会打开": "No checksum found, SHA-256 not verified · opens only after confirmation",
        "未登录": "Not signed in",
        "未知错误": "Unknown error",
        "未能退出": "Failed to quit",
        "未获取到授权链接，请稍后重试": "No authorization link obtained; retry later",
        "未进入会话": "No active session",
        "本周汇总": "This Week",
        "本地服务暂时不可用，可立即重试": "Local service temporarily unavailable; retry now",
        "本月已消耗 %@ %@，按第 %@/%@ 天的日均外推到月底；领取/重置带来的增加不计入。": "Used %@ %@ this month; projected to month end from day %@/%@ average; claims/resets excluded.",
        "本月已消耗 %@ 额度，超出 %@ 额度预算。": "Used %@ credits this month, over the %@ budget.",
        "本月已消耗 %@ 额度，超过设定的 %@ 额度预算。": "Used %@ credits this month, over the set %@ budget.",
        "本机客户端 · 资源包": "Local Client · Packages",
        "权限异常": "Permission Error",
        "条形": "Bars",
        "条形 + 72% 40% 58%": "Bars + 72% 40% 58%",
        "极简": "Minimal",
        "极简模式：一家一行，只显示色点、名称、数值与口径": "Minimal mode: one line per provider, dot/name/value/window only",
        "查看随应用附带的 MIT 许可证": "View the bundled MIT license",
        "样式": "Style",
        "样本积累中": "Collecting samples",
        "样本较少，建议多观察几天。": "Few samples; check back in a few days.",
        "检查中": "Checking",
        "检查中…": "Checking…",
        "检查于 %@": "Checked %@",
        "检查更新": "Check for Updates",
        "检查更新失败": "Update check failed",
        "检查更新失败：%@": "Update check failed: %@",
        "检测到 Trae 刚启动未带调试端口，自动跟随": "Trae just launched without a debug port; auto-following",
        "正在下载安装包…": "Downloading installer…",
        "正在下载并执行官方安装脚本，约需 1-2 分钟": "Downloading and running the official install script, about 1-2 minutes",
        "正在挂载并替换 /Applications 里的 TokenTool…": "Mounting and replacing TokenTool in /Applications…",
        "正在获取登录授权链接": "Getting authorization link",
        "每天 %@:00 提醒领取 %@ %@": "Remind daily at %@:00 to claim %@ %@",
        "注意力": "Attention",
        "消耗加速": "Usage Spike",
        "用户取消了未校验的安装包": "User canceled the unverified installer",
        "用户拒绝自动重启 Trae，已关闭自动跟随": "User declined auto-relaunch of Trae; auto-follow disabled",
        "界面": "Interface",
        "界面：%@，卡片顺序 %@": "Interface: %@, card order %@",
        "登录未完成": "Sign-in incomplete",
        "登录等待超时，请重新发起": "Sign-in timed out; please retry",
        "知道了": "Got it",
        "确认 Trae 已正常启动后重试": "Confirm Trae launched properly, then retry",
        "立即刷新": "Refresh Now",
        "立即重启": "Restart Now",
        "立即重新采集五家数据（⌘R）": "Recollect all five providers now (⌘R)",
        "等待授权": "Waiting for authorization",
        "等待采集": "Awaiting collection",
        "简单": "Simple",
        "简单模式：各平台只显示主要用量与今日消耗，隐藏预测与更新时间": "Simple mode: main usage and today's use only; hides projections and update times",
        "紧凑": "Compact",
        "组织资源包 %@": "Organization package %@",
        "终端修复": "Fix in Terminal",
        "终端处理": "Terminal",
        "终端登录": "Sign in via Terminal",
        "网络或服务暂时不可用，可立即重试": "Network or service temporarily unavailable; retry now",
        "置顶": "Move to Top",
        "背景波形": "Wave Background",
        "自动安装失败（%@）。点这里直接打开已下载的安装包，把 TokenTool 拖进「应用程序」即可": "Auto-install failed (%@). Click to open the downloaded installer and drag TokenTool into Applications.",
        "自动安装失败：%@": "Auto-install failed: %@",
        "自动安装失败：%@ · 可重试，或点「打开安装包」手动拖进「应用程序」": "Auto-install failed: %@ · retry, or open the installer and drag into Applications",
        "自动跟随": "Auto Follow",
        "自动跟随连续失败 %@ 次，已暂停（%@）": "Auto-follow failed %@ times in a row, paused (%@)",
        "菜单栏": "Menu Bar",
        "菜单栏显示 %@": "Show %@ in menu bar",
        "菜单栏样式 %@": "Menu bar style %@",
        "设置": "Settings",
        "设置…": "Settings…",
        "诊断": "Diagnostics",
        "诊断日志": "Diagnostics Log",
        "调试端口": "Debug port",
        "超时": "Timed out",
        "语言": "Language",
        "跟随系统": "Follow System",
        "简体中文": "Simplified Chinese",
        "切换界面语言为 %@": "Switch interface language to %@",
        "切换界面语言为 %@；应用会重启以让全部文案生效，数据不会丢失": "Switch interface language to %@; the app restarts to apply all text, no data is lost",
        "语言 %@": "Language %@",
        "趋势": "Trend Range",
        "趋势图显示近 %@ 天；耗尽预测与日均仍按近 7 天计算": "Chart shows last %@ days; projection and daily average still use 7 days",
        "趋势范围 %@ 天": "Trend range %@ days",
        "近 %@ 天净消耗 %@%/天": "Last %@ days net %@%/day",
        "近 %@ 天净消耗 %@%/天，折算约 %@%/小时": "Last %@ days net %@%/day, ~%@%/hour",
        "近 %@ 天剩余趋势，虚线为今日起点": "Last %@ days remaining trend; dashed line marks today's start",
        "近 1 小时约消耗 %@%/小时": "Last hour ~%@%/hour",
        "近 1 小时约消耗 %@%/小时，近 %@ 天净消耗 %@%/天": "Last hour ~%@%/hour, last %@ days net %@%/day",
        "近 14 天": "Last 14 Days",
        "近 15 分钟消耗速度明显高于此前 1 小时时提醒": "Remind when the last 15 min pace is well above the previous hour",
        "近 15 分钟消耗速度约为此前 1 小时的 %@ 倍，当前剩余 %@%，请留意额度消耗。": "Last 15 min pace is ~%@x the previous hour; %@% left, watch usage.",
        "近 30 天": "Last 30 Days",
        "近 7 天": "Last 7 Days",
        "近 7 天剩余比例趋势；近 1 小时速率与近 7 天净消耗都接近 0，暂无耗尽估算。": "7-day remaining trend; last-hour and 7-day net rates near zero, no projection yet.",
        "近 90 天": "Last 90 Days",
        "近7日日均 %@/天": "7-day avg %@/day",
        "近7日日均 --": "7-day avg --",
        "近期无明显消耗": "No notable recent usage",
        "返回错误": "Returned error",
        "连接": "Connection",
        "退出": "Quit",
        "退出 TokenTool": "Quit TokenTool",
        "退出 Trae 并带调试端口重新启动，立即启用实时采集（会先询问）": "Quit Trae and relaunch with a debug port to enable live collection (asks first)",
        "通知投递失败：%@": "Notification delivery failed: %@",
        "采集": "Collection",
        "采集器未返回 %@ 数据": "Collector returned no %@ data",
        "采集器运行失败": "Collector failed",
        "采集失败原因已记入诊断日志，可查看或重试": "Failure logged to diagnostics; view or retry",
        "采集结果缺少状态字段，请升级应用": "Collection result missing status field; please update",
        "重启 Trae 以启用实时采集？": "Relaunch Trae to enable live collection?",
        "重启中": "Restarting",
        "重启助手启动失败，直接打开新包": "Relaunch helper failed; opening the new build directly",
        "重置于 %@": "Resets at %@",
        "重置前耗尽": "Runs Out Before Reset",
        "重置积分": "Reset credits",
        "重试": "Retry",
        "重试检查": "Retry",
        "重试登录": "Retry Sign-in",
        "闪动": "Blink",
        "附加额度": "Add-on credits",
        "隐藏此卡片": "Hide This Card",
        "需要关注：%@": "Needs attention: %@",
        "需要官方 CLI 读取额度，安装后自动发起登录": "Official CLI required to read credits; sign-in starts after install",
        "静音": "Mute",
        "静音 30 分钟": "Mute 30 min",
        "静音中，%@ 自动恢复提醒": "Muted; reminders resume at %@",
        "面板底层缓慢流动的波形背景；关掉更省电，系统开启「减弱透明度」时自动隐藏": "Slow wave background; turning off saves power, auto-hidden when Reduce Transparency is on",
        "预警 %@%": "Alert %@%",
        "预计 %@ 耗尽，早于重置时间 %@。": "Projected to run out at %@, before reset at %@.",
        "预计 %@后耗尽": "Projected to run out in %@",
        "预计月末 %@ %@ · 预算 %@": "Month-end projection %@ %@ · budget %@",
        "领取成功后此提示会自动消失；今天不需要可先忽略。": "This notice clears after a successful claim; ignore if not needed today.",
        "额外额度": "Extra credits",
        "额度": "Credits",
        "额度制平台本月消耗超过该值时提醒，每家独立计数；填 0 关闭。": "Remind when a credit-based provider exceeds this monthly spend; per-provider; 0 disables.",
        "额度窗口已刷新，可以继续使用。": "Credit window refreshed; ready to use.",
        "高亮": "Highlight",
        "（已扣除领取/重置增加约 %@ %@）": "(after subtracting ~%@ %@ from claims/resets)",
        "（未记录到领取/重置增加）": "(no claims/resets recorded)",
        "（预计超出）": "(projected over)",
        "，仅供参考。": ", for reference only.",
        "，数据时间 %@": ", data as of %@",
        "，数据过期": ", data stale",
        "，早于重置时间 %@": ", earlier than reset at %@",
        "，采集于 %@": ", collected at %@",
        "，预计 %@ 降至 0，仅供参考。": ", projected to hit 0 at %@, for reference only.",
    ]
}
