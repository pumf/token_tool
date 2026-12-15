import Foundation
import os.log

/// 本地诊断日志：把采集失败、持久化异常、告警触发这些「用户看不见但出问题时必须回溯」的事件
/// 落到 `Application Support/TokenTool/logs/diagnostics.log`。
/// 隐私边界：只写类别与截断后的原因，写盘前统一脱敏，绝不记录凭据、token、授权链接参数或账号标识。
enum Diagnostics {
    private static let directoryURL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("TokenTool/logs", isDirectory: true)
    private static let fileURL = directoryURL.appendingPathComponent("diagnostics.log")
    private static let queue = DispatchQueue(label: "com.local.tokentool.diagnostics", qos: .utility)
    private static let maximumBytes = 256 * 1024
    private static let osLog = Logger(subsystem: "com.local.tokentool", category: "diagnostics")

    /// 一条事件：`category` 是固定短词（collector/history/alert/update），`detail` 是自由文本。
    static func record(_ category: String, _ detail: String) {
        let clean = sanitize(detail)
        let line = "\(timestamp()) \(category) \(clean)\n"
        // 统一日志是系统级可读的，必须与文件行一样用脱敏后的文本，不能打原始 detail。
        osLog.log("\(clean, privacy: .public)")
        queue.async {
            append(line)
        }
    }

    static var logURL: URL { fileURL }

    private static func append(_ line: String) {
        let manager = FileManager.default
        if !manager.fileExists(atPath: directoryURL.path) {
            try? manager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        }
        guard let handle = try? FileHandle(forWritingTo: fileURL) else {
            guard manager.createFile(atPath: fileURL.path, contents: nil),
                  let created = try? FileHandle(forWritingTo: fileURL) else { return }
            defer { try? created.close() }
            write(created, line)
            return
        }
        defer { try? handle.close() }
        let startOffset = handle.seekToEndOfFile()
        write(handle, line)
        if startOffset + UInt64(line.utf8.count) > UInt64(maximumBytes) {
            rotate()
        }
    }

    private static func write(_ handle: FileHandle, _ line: String) {
        guard let data = line.data(using: .utf8) else { return }
        try? handle.write(contentsOf: data)
    }

    /// 超限就从中间往后的第一条完整行开始保留，等价于丢掉最旧的一半。
    private static func rotate() {
        guard let data = try? Data(contentsOf: fileURL), data.count > maximumBytes / 2,
              let text = String(data: data, encoding: .utf8) else { return }
        let lines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        let kept = Array(lines.suffix(max(lines.count / 2, 1)))
        let trimmed = (kept.joined(separator: "\n") + "\n").data(using: .utf8)
        try? trimmed?.write(to: fileURL, options: .atomic)
    }

    /// 每条日志都要打时间戳，formatter 预建一次；配置完成后多线程只读。
    private static let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    private static func timestamp() -> String {
        timestampFormatter.string(from: Date())
    }

    private static let sensitivePatterns = [
        // 关键词后面只吃掉「像凭据」的 ASCII 串。旧写法允许用空格分隔且值取 \\S+，
        // 「Claude Code 数据不可用」会整段被判成敏感值打码，日志反而看不懂了。
        // 「Bearer xxx」先整段吃掉：否则关键词规则只打掉前一个词，后面的真凭据反而留下。
        "(?i)\\b(bearer|basic)\\s+[A-Za-z0-9+/=_.-]{4,}",
        // 不加词首边界，refresh_token 这类带前缀的键名也要一起打码。
        // code 只在带显式分隔符时打码，产品名「Claude Code」后面的中文不再受影响。
        "(?i)(token|secret|password|passwd|api[_-]?key|authorization|code)\\s*[:=]\\s*[A-Za-z0-9+/=_.-]{4,}",
        "(?i)(token|secret|password|passwd|api[_-]?key|authorization)\\s+[A-Za-z0-9+/=_.-]{6,}",
        "[A-Za-z0-9+/=_-]{24,}",
        "\\?\\S+",
    ]

    static func sanitize(_ value: String) -> String {
        var result = value
        for pattern in sensitivePatterns {
            result = result.replacingOccurrences(
                of: pattern,
                with: "<redacted>",
                options: [.regularExpression, .caseInsensitive]
            )
        }
        return String(result.prefix(220)).replacingOccurrences(of: "\n", with: " ")
    }

    /// 日志文件最后若干条有效行（写入时已脱敏）。
    static func logTail(limit: Int = 20) -> [String] {
        guard let data = try? Data(contentsOf: fileURL),
              let text = String(data: data, encoding: .utf8) else { return [] }
        let lines = text.components(separatedBy: .newlines).filter { !$0.isEmpty }
        return Array(lines.suffix(limit))
    }

    /// 可一键复制的脱敏诊断摘要：版本、系统、采集通道状态与最近日志。
    /// 每行单独过一遍脱敏规则，粘贴到 issue / 聊天里不会带出凭据或账号信息。
    static func summary(
        appVersion: String,
        build: String,
        system: String,
        providers: [String],
        logTail: [String],
        generatedAt: Date = Date()
    ) -> String {
        var lines: [String] = [
            "AI 余量（TokenTool）诊断摘要",
            "版本：\(appVersion)（build \(build)）",
            "系统：\(system)",
            "时间：\(timestampFormatter.string(from: generatedAt))",
            "",
            "采集通道：",
        ]
        lines.append(contentsOf: providers.isEmpty ? ["- （无）"] : providers.map { "- \($0)" })
        lines.append("")
        lines.append("最近日志：")
        lines.append(contentsOf: logTail.isEmpty ? ["（暂无）"] : logTail)
        return lines.map(sanitize).joined(separator: "\n")
    }
}
