import SwiftUI
import AppKit

struct MenuPanel: View {
    @ObservedObject var store: UsageStore
    @ObservedObject var updates: UpdateChecker
    @ObservedObject var motion: PanelMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    let maxHeight: CGFloat
    var onHeightChange: ((CGFloat) -> Void)? = nil

    /// 内容自然高度（未裁剪）；为 0 表示还没量过，先按 maxHeight 撑开。
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            if motion.isVisible && store.waveBackdropEnabled && !reduceTransparency {
                WaveBackdrop(isActive: true)
                    // 波形只留在中部卡片背后：顶部标题、底部版本/页脚处渐隐，
                    // 免得淡色小字被波纹衬糊（三层基线原本正好压在「检查于 / 更新于」那一带）。
                    .mask(
                        LinearGradient(
                            gradient: Gradient(stops: [
                                .init(color: .clear, location: 0),
                                .init(color: .black, location: 0.12),
                                .init(color: .black, location: 0.70),
                                .init(color: .clear, location: 0.84),
                            ]),
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .transition(.opacity)
            }
            ScrollView(.vertical, showsIndicators: contentHeight > maxHeight + 0.5) {
                MenuContent(store: store, updates: updates)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: PanelContentHeightKey.self, value: proxy.size.height)
                        }
                    )
            }
        }
        .frame(width: Token.panelWidth, height: panelHeight)
        .background(.ultraThinMaterial)
        .onPreferenceChange(PanelContentHeightKey.self) { height in
            let rounded = ceil(height)
            guard rounded > 0, abs(rounded - contentHeight) > 0.5 else { return }
            contentHeight = rounded
            onHeightChange?(rounded)
        }
    }

    private var panelHeight: CGFloat {
        guard contentHeight > 0 else { return maxHeight }
        return min(contentHeight, maxHeight)
    }
}

/// 面板可见性：弹窗关闭后暂停背景动效，避免常驻刷新占 CPU。
final class PanelMotion: ObservableObject {
    @Published var isVisible = false
}

/// 面板底层的三层正弦波背景。周期、振幅各不相同，透明度压得很低，只做氛围不抢读数。
struct WaveBackdrop: View {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private struct Layer {
        let color: Color
        let base: CGFloat
        let amplitude: CGFloat
        let waves: Double
        let speed: Double
        let opacity: Double
    }

    /// 深色下降低品牌色波形的不透明度，避免在深灰面板上过饱和刺眼。
    private var layers: [Layer] {
        let dimFactor: Double = colorScheme == .dark ? 0.55 : 1.0
        return [
            Layer(color: Theme.qoder, base: 0.52, amplitude: 12, waves: 1.6, speed: 0.09, opacity: 0.24 * dimFactor),
            Layer(color: Theme.trae, base: 0.65, amplitude: 16, waves: 1.25, speed: 0.14, opacity: 0.20 * dimFactor),
            Layer(color: Theme.qoder, base: 0.78, amplitude: 20, waves: 1.0, speed: 0.19, opacity: 0.16 * dimFactor)
        ]
    }

    var body: some View {
        // 15fps 对缓慢波形足够，比 30fps 省一半绘制开销。
        TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !isActive || reduceMotion)) { timeline in
            Canvas { graphics, size in
                let seconds = reduceMotion ? 1.6 : timeline.date.timeIntervalSinceReferenceDate
                paint(in: &graphics, size: size, seconds: seconds)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func paint(in graphics: inout GraphicsContext, size: CGSize, seconds: Double) {
        guard size.width > 1, size.height > 1 else { return }
        for layer in layers {
            let phase = seconds * layer.speed * 2 * .pi
            let baseY = size.height * layer.base

            var path = Path()
            path.move(to: CGPoint(x: 0, y: size.height))
            var x: CGFloat = 0
            while x <= size.width {
                let angle = Double(x / size.width) * 2 * .pi * layer.waves + phase
                let y = baseY + CGFloat(sin(angle)) * layer.amplitude
                path.addLine(to: CGPoint(x: x, y: y))
                x += 3
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height))
            path.closeSubpath()

            graphics.fill(
                path,
                with: .linearGradient(
                    Gradient(colors: [layer.color.opacity(layer.opacity), layer.color.opacity(0.01)]),
                    startPoint: CGPoint(x: 0, y: baseY - layer.amplitude),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )
        }
    }
}

private struct PanelContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

enum Apps {
    static func open(bundleID: String, fallback: String) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.openApplication(
                at: URL(fileURLWithPath: fallback),
                configuration: NSWorkspace.OpenConfiguration()
            )
        }
    }

    static func confirm(title: String, info: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        alert.addButton(withTitle: "继续")
        alert.addButton(withTitle: "取消")
        return alert.runModal() == .alertFirstButtonReturn
    }

    static func openURL(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }

    @discardableResult
    static func copy(_ string: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(string, forType: .string)
    }

    static func revealDiagnostics() {
        let log = Diagnostics.logURL
        let manager = FileManager.default
        try? manager.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
        if manager.fileExists(atPath: log.path) {
            NSWorkspace.shared.activateFileViewerSelecting([log])
        } else {
            NSWorkspace.shared.open(log.deletingLastPathComponent())
        }
    }

    static func openTerminal(_ command: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "tell application \"Terminal\" to do script \"\(escaped)\"\ntell application \"Terminal\" to activate"
        NSAppleScript(source: source)?.executeAndReturnError(nil)
    }
}
