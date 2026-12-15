import SwiftUI
import WidgetKit

/// 桌面小组件的数据契约，与 App 侧 `WidgetSnapshot` 保持一致（widget.json）。
struct WidgetItem: Codable {
    var id: String
    var name: String
    var value: String
    var percentRemaining: Double?
    var low: Bool
    var updatedAt: Int?
}

struct WidgetSnapshot: Codable {
    var generatedAt: Int
    var items: [WidgetItem]
}

struct TokenToolEntry: TimelineEntry {
    let date: Date
    let items: [WidgetItem]
    let updatedAt: Date?
}

struct TokenToolTimelineProvider: TimelineProvider {
    private static func snapshotURL() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TokenTool/widget.json")
    }

    private static func load() -> TokenToolEntry {
        guard let data = try? Data(contentsOf: snapshotURL()),
              let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return TokenToolEntry(date: Date(), items: [], updatedAt: nil)
        }
        return TokenToolEntry(
            date: Date(),
            items: snapshot.items,
            updatedAt: Date(timeIntervalSince1970: TimeInterval(snapshot.generatedAt))
        )
    }

    private static let samples: [WidgetItem] = [
        WidgetItem(id: "qoder", name: "Qoder", value: "1,770", percentRemaining: 68, low: false, updatedAt: nil),
        WidgetItem(id: "workbuddy", name: "WorkBuddy", value: "12,480", percentRemaining: 82, low: false, updatedAt: nil),
        WidgetItem(id: "codex", name: "Codex", value: "58%", percentRemaining: 58, low: false, updatedAt: nil),
    ]

    func placeholder(in context: Context) -> TokenToolEntry {
        TokenToolEntry(date: Date(), items: Self.samples, updatedAt: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (TokenToolEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : Self.load())
    }

    /// App 每分钟左右会重写 widget.json；小组件本身 5 分钟刷新一次时间线即可。
    func getTimeline(in context: Context, completion: @escaping (Timeline<TokenToolEntry>) -> Void) {
        let entry = Self.load()
        let next = Calendar.current.date(byAdding: .minute, value: 5, to: Date())
            ?? Date().addingTimeInterval(300)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct TokenToolWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TokenToolEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("AI 余量")
                    .font(.headline)
                Spacer(minLength: 4)
                if let updatedAt = entry.updatedAt {
                    Text(updatedAt, style: .time)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if entry.items.isEmpty {
                Spacer(minLength: 0)
                Text("暂无数据，打开应用刷新一次")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            } else {
                ForEach(Array(entry.items.prefix(family == .systemSmall ? 3 : 5)), id: \.id) { item in
                    row(item)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(family == .systemSmall ? 10 : 12)
    }

    private func row(_ item: WidgetItem) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(item.low ? Color.orange : Color.accentColor)
                .frame(width: 3, height: 14)
            Text(item.name)
                .font(.caption)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(item.value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
            if let percent = item.percentRemaining {
                Text("\(Int(percent.rounded()))%")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(item.low ? Color.orange : Color.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
        }
    }
}

@main
struct TokenToolWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TokenToolWidget", provider: TokenToolTimelineProvider()) { entry in
            TokenToolWidgetView(entry: entry)
        }
        .configurationDisplayName("AI 余量")
        .description("在桌面查看各平台剩余额度。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
