import Foundation

/// 命令行入口：`TokenTool --status` 输出本机缓存里的最新额度快照（JSON）。
/// 只读缓存文件，不启动界面、不发起采集，适合脚本 / 状态栏工具 / Stream Deck 调用。
enum TokenToolCommand: Equatable {
    case status
    case help

    static let usage = """
    用法：
      TokenTool --status    以 JSON 输出本机缓存里的最新额度快照
      TokenTool --help      显示本说明

    URL Scheme（open "tokentool://show" / "tokentool://refresh"）：
      tokentool://show      展开面板
      tokentool://refresh   立即刷新
      tokentool://settings  打开设置窗口
    """

    static func parse(_ arguments: [String]) -> TokenToolCommand? {
        guard let first = arguments.dropFirst().first else { return nil }
        switch first {
        case "--status": return .status
        case "--help", "-h": return .help
        default: return nil
        }
    }
}

/// `--status` 的输出结构与构造逻辑；纯函数便于回归测试。
enum StatusCLI {
    static let schemaVersion = 1

    struct WindowStatus: Codable, Equatable {
        var minutes: Int
        var remainingPercent: Double
        var resetsAt: Int?
    }

    struct ProviderStatus: Codable, Equatable {
        var ok: Bool?
        var error: String?
        var remaining: Double?
        var total: Double?
        var remainingPercent: Double?
        var used: Double?
        var updatedAt: Int?
        var collectedAt: Int?
        var windows: [WindowStatus]?
    }

    struct Report: Codable, Equatable {
        var schema: Int
        var generatedAt: Int
        var providers: [String: ProviderStatus]
    }

    static func report(cache: CacheSnapshot, generatedAt: Date = Date()) -> Report {
        var providers: [String: ProviderStatus] = [:]
        for descriptor in Providers.all {
            let id = descriptor.id
            guard let result = cache.results[id] else {
                providers[id.rawValue] = ProviderStatus()
                continue
            }
            providers[id.rawValue] = ProviderStatus(
                ok: result.ok,
                error: result.error,
                remaining: result.remaining,
                total: result.total,
                remainingPercent: result.remainingPercent,
                used: result.used,
                updatedAt: result.updatedAt,
                collectedAt: result.collectedAt
                    ?? cache.collectedAt[id].map { Int($0.timeIntervalSince1970) },
                windows: result.windows?.map {
                    WindowStatus(
                        minutes: $0.windowMinutes ?? 0,
                        remainingPercent: $0.remainingPercent ?? 0,
                        resetsAt: $0.resetsAt
                    )
                }
            )
        }
        return Report(
            schema: schemaVersion,
            generatedAt: Int(generatedAt.timeIntervalSince1970),
            providers: providers
        )
    }

    static func json(cache: CacheSnapshot, generatedAt: Date = Date()) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(report(cache: cache, generatedAt: generatedAt)),
              let text = String(data: data, encoding: .utf8) else {
            return "{}\n"
        }
        return text + "\n"
    }

    static var cacheURL: URL {
        LocalDataWriter.defaultDirectory.appendingPathComponent("cache.json")
    }

    static func render(cacheURL: URL = StatusCLI.cacheURL, generatedAt: Date = Date()) -> String {
        let data = try? Data(contentsOf: cacheURL)
        let cache = data.flatMap { LocalData.decodeCache($0) } ?? CacheSnapshot()
        return json(cache: cache, generatedAt: generatedAt)
    }
}

/// 自定义 URL Scheme：`tokentool://show` 展开面板，`tokentool://refresh` 立即刷新。
enum TokenToolURL: Equatable {
    case show
    case refresh
    case settings

    static func parse(_ url: URL) -> TokenToolURL? {
        guard url.scheme?.lowercased() == "tokentool" else { return nil }
        let host = url.host ?? url.pathComponents.first(where: { $0 != "/" }) ?? ""
        switch host.lowercased() {
        case "show", "open", "panel": return .show
        case "refresh": return .refresh
        case "settings", "preferences": return .settings
        default: return nil
        }
    }
}

extension Notification.Name {
    static let tokenToolIntentRefresh = Notification.Name("com.local.tokentool.intent.refresh")
    static let tokenToolIntentShow = Notification.Name("com.local.tokentool.intent.show")
    /// 进程内打开设置窗口（齿轮 / ⌘, / 右键菜单）。
    static let tokenToolOpenSettings = Notification.Name("com.local.tokentool.openSettings")
}
