import XCTest
@testable import TokenTool

/// SwiftPM 测试入口（swift test）：覆盖 TokenCore 里的关键纯函数。
/// 完整的 460+ 条断言仍由 `./test.sh` 的自带 harness 运行（无 Xcode 环境也能跑）。
final class TokenCoreTests: XCTestCase {
    func testMergeSamplesKeepsMemoryOnSameTimestamp() {
        let disk = [
            UsageSample(at: 100, remaining: 50, total: 100, remainingPercent: 50, windows: nil),
            UsageSample(at: 300, remaining: 20, total: 100, remainingPercent: 20, windows: nil),
        ]
        let memory = [
            UsageSample(at: 200, remaining: 35, total: 100, remainingPercent: 35, windows: nil),
            UsageSample(at: 300, remaining: 18, total: 100, remainingPercent: 18, windows: nil),
        ]
        let merged = LocalData.mergeSamples(disk: disk, memory: memory)
        XCTAssertEqual(merged.map(\.at), [100, 200, 300])
        XCTAssertEqual(merged.last?.remaining, 18)
    }

    func testPercentDetailedKeepsSmallValuesVisible() {
        XCTAssertEqual(Format.percentDetailed(0.4), "0.4%")
        XCTAssertEqual(Format.percentDetailed(42), "42%")
        // 无值时与 percent() 同口径返回 "--"（非可选 String）。
        XCTAssertEqual(Format.percentDetailed(nil), "--")
    }

    func testStatusCLIEmitsAllRegisteredProviders() {
        let result = LocalData.decodeCache(Data(
            #"{"version":2,"providers":{"qoder":{"ok":true,"remaining":12,"total":34}},"lastAt":{"qoder":99}}"#
                .utf8
        ))!
        let report = StatusCLI.report(cache: result, generatedAt: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(report.schema, StatusCLI.schemaVersion)
        XCTAssertEqual(report.providers.count, Providers.all.count)
        XCTAssertEqual(report.providers["qoder"]?.remaining, 12)
        XCTAssertEqual(report.providers["qoder"]?.collectedAt, 99)
    }

    func testTokenToolURLParsing() {
        XCTAssertEqual(TokenToolURL.parse(URL(string: "tokentool://show")!), .show)
        XCTAssertEqual(TokenToolURL.parse(URL(string: "tokentool://refresh")!), .refresh)
        XCTAssertNil(TokenToolURL.parse(URL(string: "https://example.com")!))
    }

    func testProviderRegistryStableOrder() {
        XCTAssertEqual(Providers.all.map(\.id), [.qoder, .workbuddy, .codex, .claude, .trae])
    }
}
