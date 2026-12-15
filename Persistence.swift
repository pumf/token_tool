import Foundation

/// cache.json / history.json 的落盘格式。
///
/// v1 把三家供应商写成固定键，新增一家就要改结构；v2 改成「版本号 + 按供应商键的字典」，
/// 未注册的键读时被忽略。旧文件仍然可读，写出时只用 v2。
enum LocalDataFormat {
    static let currentVersion = 2
}

/// 一次读取 cache.json 的结果。
struct CacheSnapshot: Sendable {
    var results: [UsageProvider: ProviderResult] = [:]
    var collectedAt: [UsageProvider: Date] = [:]
}

/// 一次读取 history.json 的结果。
struct HistorySnapshot: Sendable {
    var samples: [UsageProvider: [UsageSample]] = [:]
}

/// 给桌面小组件（WidgetKit）的轻量快照：只留展示需要的字段，写进 widget.json。
/// 结构稳定、独立于 cache.json，小组件不需要理解 ProviderResult 的全部细节。
struct WidgetSnapshot: Codable, Sendable, Equatable {
    struct Item: Codable, Sendable, Equatable {
        var id: String
        var name: String
        var value: String
        var percentRemaining: Double?
        var low: Bool
        var updatedAt: Int?
    }

    var generatedAt: Int
    var items: [Item]
}

private struct CacheEnvelope: Decodable {
    var version: Int?
    var providers: [String: ProviderResult]?
    var lastAt: [String: Double]?
    // v1
    var codex: ProviderResult?
    var workbuddy: ProviderResult?
    var qoder: ProviderResult?
    var fastAt: Double?
    var qoderAt: Double?
}

private struct HistoryEnvelope: Decodable {
    var version: Int?
    var providers: [String: [UsageSample]]?
    // v1
    var qoder: [UsageSample]?
    var workbuddy: [UsageSample]?
    var codex: [UsageSample]?
}

private struct CacheRecord: Encodable {
    let version: Int
    let providers: [String: ProviderResult]
    let lastAt: [String: Double]
}

private struct HistoryRecord: Encodable {
    let version: Int
    let providers: [String: [UsageSample]]
}

enum LocalData {
    /// 读 cache.json：v2 按注册表取键，缺失的供应商就没有缓存；v1 用固定键并共享快刷时间。
    static func decodeCache(_ data: Data) -> CacheSnapshot? {
        guard let envelope = try? JSONDecoder().decode(CacheEnvelope.self, from: data) else { return nil }
        var snapshot = CacheSnapshot()
        if envelope.version != nil || envelope.providers != nil {
            for pair in envelope.providers ?? [:] {
                guard let id = providerID(forCollectorKey: pair.key) else {
                    Diagnostics.record("cache", "忽略未注册的供应商缓存：\(pair.key)")
                    continue
                }
                snapshot.results[id] = pair.value
            }
            for pair in envelope.lastAt ?? [:] {
                guard let id = providerID(forCollectorKey: pair.key) else { continue }
                snapshot.collectedAt[id] = Date(timeIntervalSince1970: pair.value)
            }
            return snapshot
        }
        // v1：三家固定键，Codex 与 WorkBuddy 共用一次快刷时间。
        let legacyResults = [
            "codex": envelope.codex,
            "workbuddy": envelope.workbuddy,
            "qoder": envelope.qoder,
        ].compactMapValues { $0 }
        let legacyLastAt = [
            "codex": envelope.fastAt,
            "workbuddy": envelope.fastAt,
            "qoder": envelope.qoderAt,
        ].compactMapValues { epoch in epoch.map { Date(timeIntervalSince1970: $0) } }
        for descriptor in Providers.all {
            if let result = legacyResults[descriptor.collectorKey] {
                snapshot.results[descriptor.id] = result
            }
            if let at = legacyLastAt[descriptor.collectorKey] {
                snapshot.collectedAt[descriptor.id] = at
            }
        }
        return snapshot
    }

    static func encodeCache(_ snapshot: CacheSnapshot) -> Data? {
        var providers: [String: ProviderResult] = [:]
        var lastAt: [String: Double] = [:]
        for descriptor in Providers.all {
            if let result = snapshot.results[descriptor.id] {
                providers[descriptor.collectorKey] = result
            }
            if let at = snapshot.collectedAt[descriptor.id] {
                lastAt[descriptor.collectorKey] = at.timeIntervalSince1970
            }
        }
        let record = CacheRecord(
            version: LocalDataFormat.currentVersion,
            providers: providers,
            lastAt: lastAt
        )
        return try? JSONEncoder().encode(record)
    }

    /// 读 history.json：只取注册表里认识的键，未注册供应商的历史被忽略。
    static func decodeHistory(_ data: Data) -> HistorySnapshot? {
        guard let envelope = try? JSONDecoder().decode(HistoryEnvelope.self, from: data) else { return nil }
        var snapshot = HistorySnapshot()
        if envelope.version != nil || envelope.providers != nil {
            for pair in envelope.providers ?? [:] {
                guard let id = providerID(forCollectorKey: pair.key) else {
                    Diagnostics.record("history", "忽略未注册的供应商历史：\(pair.key)")
                    continue
                }
                snapshot.samples[id] = pair.value
            }
            return snapshot
        }
        // v1：固定键写死三家，缺键按空历史处理。
        let legacySamples = [
            "qoder": envelope.qoder,
            "workbuddy": envelope.workbuddy,
            "codex": envelope.codex,
        ].compactMapValues { $0 }
        for descriptor in Providers.all {
            snapshot.samples[descriptor.id] = legacySamples[descriptor.collectorKey] ?? []
        }
        return snapshot
    }

    static func encodeHistory(_ snapshot: HistorySnapshot) -> Data? {
        var providers: [String: [UsageSample]] = [:]
        for descriptor in Providers.all {
            providers[descriptor.collectorKey] = snapshot.samples[descriptor.id] ?? []
        }
        let record = HistoryRecord(version: LocalDataFormat.currentVersion, providers: providers)
        return try? JSONEncoder().encode(record)
    }

    private static func providerID(forCollectorKey key: String) -> UsageProvider? {
        Providers.all.first { $0.collectorKey == key }?.id
    }

    /// 按时间戳合并磁盘历史与内存样本：同一时刻以内存（本次新采）为准，结果按时间升序去重。
    /// 启动时后台解码历史期间若先完成了采集，两份样本靠它合并，不丢不重。
    static func mergeSamples(disk: [UsageSample], memory: [UsageSample]) -> [UsageSample] {
        guard !disk.isEmpty else { return memory }
        guard !memory.isEmpty else { return disk }
        var byTime: [Int: UsageSample] = [:]
        byTime.reserveCapacity(disk.count + memory.count)
        for sample in disk { byTime[sample.at] = sample }
        for sample in memory { byTime[sample.at] = sample }
        return byTime.values.sorted { $0.at < $1.at }
    }

    /// 收紧旧版本留下的敏感文件权限。`qoder-login.json` 可能带一次性授权 URL：
    /// 新写入已是 0600，这里兜底把历史上按默认 umask（常见 644）落盘的同名文件收回来。
    static func tightenSensitivePermissions(in directory: URL = LocalDataWriter.defaultDirectory) {
        let manager = FileManager.default
        for name in ["qoder-login.json"] {
            let path = directory.appendingPathComponent(name).path
            guard manager.fileExists(atPath: path) else { continue }
            let current = (try? manager.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue
            if current != 0o600 {
                try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            }
        }
    }
}

/// 本地数据写入器：编码、备份轮换与写盘都在一条串行后台队列上完成，
/// 主线程只负责交出一份 Sendable 快照后立即返回。串行队列同时保证写入顺序与调用顺序一致。
final class LocalDataWriter {
    /// 默认数据目录：Application Support/TokenTool；测试可注入临时目录。
    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TokenTool", isDirectory: true)
    }

    private let queue = DispatchQueue(label: "com.local.tokentool.localdata", qos: .utility)
    private let directory: URL
    private let historyURL: URL
    private let historyBackupURL: URL
    private let cacheURL: URL
    private let widgetURL: URL

    init(directory: URL? = nil) {
        let base = directory ?? Self.defaultDirectory
        self.directory = base
        self.historyURL = base.appendingPathComponent("history.json")
        self.historyBackupURL = base.appendingPathComponent("history.json.bak")
        self.cacheURL = base.appendingPathComponent("cache.json")
        self.widgetURL = base.appendingPathComponent("widget.json")
    }

    /// 异步落盘历史：编码、备份轮换、原子写都在后台队列。
    func writeHistory(_ snapshot: HistorySnapshot) {
        queue.async { [self] in persistHistory(snapshot) }
    }

    /// 异步落盘缓存：体积小，但与历史共用串行队列，顺序可控。
    func writeCache(_ snapshot: CacheSnapshot) {
        queue.async { [self] in persistCache(snapshot) }
    }

    /// 写桌面小组件快照（widget.json）：与缓存同队列，小组件按需读取。
    func writeWidget(_ snapshot: WidgetSnapshot) {
        queue.async { [self] in
            guard let data = try? JSONEncoder().encode(snapshot) else {
                Diagnostics.record("widget", "小组件快照编码失败")
                return
            }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: widgetURL, options: .atomic)
            } catch {
                Diagnostics.record("widget", "小组件快照写入失败：\(error.localizedDescription)")
            }
        }
    }

    /// 等待队列里已排队的写入全部完成（退出前调用，保证最后几分钟样本不丢）。
    func flushSync() {
        queue.sync {}
    }

    private func persistHistory(_ snapshot: HistorySnapshot) {
        guard let data = LocalData.encodeHistory(snapshot) else {
            Diagnostics.record("history", "历史编码失败，本轮未写入")
            return
        }
        let manager = FileManager.default
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            // 每次覆盖前先轮换一份备份：写入被中断时最多退回上一份，不会两个文件一起坏。
            if manager.fileExists(atPath: historyURL.path) {
                try? manager.removeItem(at: historyBackupURL)
                try manager.copyItem(at: historyURL, to: historyBackupURL)
            }
            try data.write(to: historyURL, options: .atomic)
        } catch {
            Diagnostics.record("history", "历史写入失败：\(error.localizedDescription)")
        }
    }

    private func persistCache(_ snapshot: CacheSnapshot) {
        guard let data = LocalData.encodeCache(snapshot) else {
            Diagnostics.record("cache", "缓存编码失败")
            return
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: cacheURL, options: .atomic)
        } catch {
            Diagnostics.record("cache", "缓存写入失败：\(error.localizedDescription)")
        }
    }
}
