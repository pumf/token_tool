// swift-tools-version:5.9
import PackageDescription

// 工程化入口：`swift build` 增量编译，`swift test` 走 XCTest（需要 Xcode / 完整工具链）。
// 发布打包仍走 build.sh（swiftc 手动组装三架构 .app）；无 Xcode 的本机用 ./test.sh 跑全量断言。
let package = Package(
    name: "TokenTool",
    platforms: [.macOS(.v12)],
    targets: [
        .executableTarget(
            name: "TokenTool",
            path: ".",
            exclude: [
                "build",
                "Tests",
                "docs",
                "site",
                "Tools",
                ".github",
                "Widget",
                "collector.py",
                "Info.plist",
                "AppIcon.icns",
                "LICENSE",
                "README.md",
                "build.sh",
                "package.sh",
                "test.sh",
                "__pycache__",
                "en.lproj",
                "README.en.md",
                "CHANGELOG.md",
            ],
            sources: [
                "Localization.swift",
                "Analytics.swift",
                "Providers.swift",
                "Persistence.swift",
                "Diagnostics.swift",
                "Models.swift",
                "CollectorRunner.swift",
                "HotKey.swift",
                "UsageStore.swift",
                "Views.swift",
                "Export.swift",
                "Update.swift",
                "CLIStatus.swift",
                "TokenToolIntents.swift",
                "Theme.swift",
                "PanelChrome.swift",
                "SettingsWindow.swift",
                "TokenToolApp.swift",
            ]
        ),
        .testTarget(
            name: "TokenToolTests",
            dependencies: ["TokenTool"],
            path: "Tests/TokenCoreTests"
        ),
    ]
)
