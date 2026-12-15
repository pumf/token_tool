import AppKit
import CryptoKit
import Foundation

// Analytics 纯函数、供应商注册表、本地数据格式与 CSV 导出的回归测试。
//
// 本机只有 CommandLineTools（没有 Xcode，XCTest 与 swift-testing 都不可用），
// 因此测试与源码一起用 swiftc 编译成可执行文件，由 ./test.sh 运行。
//
// 这里覆盖的都是历史上真实踩过的口径：领取/重置带来的增加不能算成消耗、
// 天级以上的 Codex 窗口不能用近 1 小时速率外推、跨重置周期的样本必须剔除。

private var failures = 0
private var checks = 0

private func check(_ condition: Bool, _ message: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    guard !condition else { return }
    failures += 1
    print("  ✗ 第 \(line) 行：\(message())")
}

private func expectEqual<T: Equatable>(_ actual: T, _ expected: T, line: Int = #line) {
    check(actual == expected, "期望 \(expected)，实际 \(actual)", line: line)
}

private func expectClose(
    _ actual: Double?,
    _ expected: Double,
    accuracy: Double = 0.01,
    line: Int = #line
) {
    let text = actual.map { String(format: "%g", $0) } ?? "nil"
    check(abs((actual ?? .nan) - expected) <= accuracy, "期望 \(expected)±\(accuracy)，实际 \(text)", line: line)
}

private func expectNil<T>(_ value: T?, line: Int = #line) {
    check(value == nil, "期望 nil，实际非空", line: line)
}

private func expectNotNil<T>(_ value: T?, line: Int = #line) {
    check(value != nil, "期望非空，实际 nil", line: line)
}

private func expectContains(_ text: String, _ needle: String, line: Int = #line) {
    check(text.contains(needle), "期望包含「\(needle)」，实际「\(text)」", line: line)
}

private func test(_ name: String, _ body: () -> Void) {
    let before = failures
    body()
    let line = failures == before ? "✓ \(name)" : "✗ \(name)"
    FileHandle.standardError.write(Data((line + "\n").utf8))
}

// MARK: - 固定时钟与样本构造

private let calendar = Calendar.current

/// 固定「现在」为当天 12:00（本地时区），断言不随运行时刻漂移。
private let noon: Date = {
    let start = calendar.startOfDay(for: Date())
    return calendar.date(byAdding: .hour, value: 12, to: start)!
}()

/// 当天 12:00 之前/之后若干小时（负数为之前）。
private func offset(_ hours: Double) -> Date {
    noon.addingTimeInterval(hours * 3600)
}

private func creditSample(at date: Date, remaining: Double, total: Double = 2600) -> UsageSample {
    UsageSample(
        at: Int(date.timeIntervalSince1970),
        remaining: remaining,
        total: total,
        remainingPercent: remaining * 100 / total,
        windows: nil
    )
}

private func creditInput(remaining: Double, total: Double = 2600) -> UsageInput {
    UsageInput(remaining: remaining, total: total, remainingPercent: nil, windows: [])
}

private func codexSample(
    at date: Date,
    minutes: Int,
    remainingPercent: Double,
    resetsAt: Int
) -> UsageSample {
    UsageSample(
        at: Int(date.timeIntervalSince1970),
        remaining: nil,
        total: nil,
        remainingPercent: remainingPercent,
        windows: [WindowUsageSample(
            minutes: minutes,
            remainingPercent: remainingPercent,
            usedPercent: 100 - remainingPercent,
            resetsAt: resetsAt
        )]
    )
}

private func codexInput(minutes: Int, remainingPercent: Double, resetsAt: Int) -> UsageInput {
    UsageInput(remaining: nil, total: nil, remainingPercent: remainingPercent, windows: [
        UsageWindow(
            minutes: minutes,
            remainingPercent: remainingPercent,
            usedPercent: 100 - remainingPercent,
            resetsAt: resetsAt
        ),
    ])
}

private func creditForecast(samples: [UsageSample], remaining: Double, total: Double = 2600) -> UsageForecast? {
    UsageAnalytics.forecast(
        provider: .qoder,
        input: creditInput(remaining: remaining, total: total),
        samples: samples,
        now: noon
    )
}

/// 本周一 00:00（随 Calendar.firstWeekday），周汇总测试以此为锚点构造样本。
private let weekStart: Date = Calendar.current.dateInterval(of: .weekOfYear, for: noon)!.start

/// 本周一之后若干天（负数为上周）。
private func weekOffset(_ days: Double) -> Date {
    weekStart.addingTimeInterval(days * 86400)
}

private func creditWeekly(samples: [UsageSample], remaining: Double, total: Double = 2600) -> WeeklyUsage? {
    UsageAnalytics.weekly(
        provider: .qoder,
        input: creditInput(remaining: remaining, total: total),
        samples: samples,
        now: noon
    )
}

/// 本月 1 号 00:00，月度预算测试以此为锚点。
private let monthStart: Date = Calendar.current.dateInterval(of: .month, for: noon)!.start

private func monthOffset(_ days: Double) -> Date {
    monthStart.addingTimeInterval(days * 86400)
}

@main
struct AnalyticsSuite {
    static func main() {
        // 断言里的中文期望值依赖 L() 输出原文，锁定中文避免英文系统下误报。
        UserDefaults.standard.set(AppLanguage.zhCN.rawValue, forKey: Localization.storeKey)
        runLocalization()
        runCurrentPercent()
        runPrune()
        runInsight()
        runWeekly()
        runMonthConsumed()
        runCreditForecast()
        runCodexForecast()
        runRampRates()
        runFormatting()
        runSample()
        runChartRange()
        runRegistry()
        runTraeAutoFollow()
        runErrorAdvice()
        runCardOrder()
        runPersistence()
        runCLI()
        runExport()
        runMenuBar()
        runUpdate()
        runDiagnostics()

        print("\n\(checks) 项断言，\(failures) 项失败")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: 本地化

    static func runLocalization() {
        test("中文模式返回原文，不查表") {
            UserDefaults.standard.set(AppLanguage.zhCN.rawValue, forKey: Localization.storeKey)
            check(L("额度") == "额度", "中文模式不应翻译")
            check(L("余额 %@", 42) == "余额 42", "中文插值未正确替换")
        }
        test("英文模式查表并替换占位符") {
            UserDefaults.standard.set(AppLanguage.english.rawValue, forKey: Localization.storeKey)
            check(L("额度") == "Credits", "英文模式应查表，实际 \(L("额度"))")
            check(L("余额 %@", 42) == "Balance 42", "英文插值模板错误，实际 \(L("余额 %@", 42))")
            check(L("设置") == "Settings", "设置未翻译")
        }
        test("缺译回退中文，参数仍替换") {
            UserDefaults.standard.set(AppLanguage.english.rawValue, forKey: Localization.storeKey)
            check(L("不存在的文案键 %@", "X") == "不存在的文案键 X", "缺译应回退原文")
        }
        test("跟随系统按偏好语言判定") {
            check(AppLanguage.system.resolvedIsEnglish == !Locale.preferredLanguages.first!.lowercased().hasPrefix("zh"),
                  "系统语言判定不一致")
            check(AppLanguage.english.resolvedIsEnglish, "English 应为英文")
            check(!AppLanguage.zhCN.resolvedIsEnglish, "简体中文不应为英文")
        }
        test("译文表覆盖所有已接入文案且占位符数量一致") {
            // 逐条校验表项：value 的 %@ 数量必须等于 key，否则运行时会错位。
            var bad: [String] = []
            for (key, value) in Localization.table {
                let keySlots = key.components(separatedBy: "%@").count - 1
                let valueSlots = value.components(separatedBy: "%@").count - 1
                if keySlots != valueSlots { bad.append("\(key) → \(value)") }
            }
            check(bad.isEmpty, "占位符数量不匹配：\(bad.prefix(3).joined(separator: "; "))")
            check(Localization.table.count >= 400, "译文表条目过少：\(Localization.table.count)")
        }
        // 恢复中文，避免影响后续断言里的中文期望值。
        UserDefaults.standard.set(AppLanguage.zhCN.rawValue, forKey: Localization.storeKey)
    }

    // MARK: currentPercent

    static func runCurrentPercent() {
        test("积分制优先用上报的百分比") {
            let input = UsageInput(remaining: 100, total: 1000, remainingPercent: 71.9, windows: [])
            expectEqual(UsageAnalytics.currentPercent(provider: .qoder, input: input), 71.9)
        }
        test("积分制缺百分比时按剩余/总量折算") {
            let input = UsageInput(remaining: 250, total: 1000, remainingPercent: nil, windows: [])
            expectClose(UsageAnalytics.currentPercent(provider: .workbuddy, input: input), 25)
        }
        test("百分比越界被夹回 0...100") {
            let input = UsageInput(remaining: nil, total: nil, remainingPercent: 140, windows: [])
            expectEqual(UsageAnalytics.currentPercent(provider: .qoder, input: input), 100)
        }
        test("Codex 取最紧张的窗口") {
            let input = UsageInput(remaining: nil, total: nil, remainingPercent: 58, windows: [
                UsageWindow(minutes: 300, remainingPercent: 58, usedPercent: 42, resetsAt: nil),
                UsageWindow(minutes: 10080, remainingPercent: 12, usedPercent: 88, resetsAt: nil),
            ])
            expectEqual(UsageAnalytics.currentPercent(provider: .codex, input: input), 12)
        }
    }

    // MARK: prune

    static func runPrune() {
        test("保留期内之外的样本被裁掉") {
            let samples = [
                creditSample(at: offset(-100 * 24), remaining: 100),
                creditSample(at: offset(-10 * 24), remaining: 200),
                creditSample(at: offset(-1), remaining: 300),
            ]
            let pruned = UsageAnalytics.prune(samples, now: noon)
            expectEqual(pruned.count, 2)
            expectEqual(pruned.first?.remaining, 200)
            expectEqual(pruned.last?.remaining, 300)
        }
        test("超量时保留最新的样本") {
            let samples = (0...UsageAnalytics.maxSamplesPerProvider).map {
                creditSample(at: noon.addingTimeInterval(Double($0)), remaining: Double($0))
            }
            let pruned = UsageAnalytics.prune(samples, now: noon)
            expectEqual(pruned.count, UsageAnalytics.maxSamplesPerProvider)
            expectEqual(pruned.last?.remaining, Double(samples.count - 1))
        }
    }

    // MARK: insight

    static func runInsight() {
        test("样本不足 6 小时时不给日均，只给今日消耗") {
            let samples = [
                creditSample(at: offset(10), remaining: 1000),
                creditSample(at: offset(12), remaining: 950),
            ]
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 950), samples: samples, now: noon
            )
            expectNotNil(insight)
            expectClose(insight?.todayConsumed, 50)
            expectNil(insight?.dailyAverage)
            expectNil(insight?.netDailyAverage)
            expectNil(insight?.yesterdayConsumed)
            expectEqual(insight?.observedDays, 1)
            expectEqual(insight?.isPercent, false)
        }
        test("昨日全天只算昨天 00:00 到今天 00:00 那段") {
            // 昨天每小时掉 50（24 小时共 1200），今天每小时掉 10（00:00→12:00 共 120）。
            let samples = (0...36).map { hour -> UsageSample in
                let consumed = Double(hour) <= 24
                    ? Double(hour) * 50
                    : 1200 + (Double(hour) - 24) * 10
                return creditSample(at: offset(-36 + Double(hour)), remaining: 2600 - consumed)
            }
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 1280), samples: samples, now: noon
            )
            expectClose(insight?.yesterdayConsumed, 1200)
            expectClose(insight?.todayConsumed, 120)
        }
        test("昨日全天里领取回补不计入，跨零点的样本对不再丢") {
            let samples = [
                creditSample(at: offset(-36), remaining: 1000),
                creditSample(at: offset(-30), remaining: 400),
                creditSample(at: offset(-24), remaining: 900),   // 昨天中午领取回补 500
                creditSample(at: offset(-12), remaining: 800),   // 正好落在今天 00:00
                creditSample(at: offset(0), remaining: 700),
            ]
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 700), samples: samples, now: noon
            )
            // 昨天 00:00→24:00 一共掉 700，回补的 500 不算消耗，跨零点对归昨天不归今日。
            expectClose(insight?.yesterdayConsumed, 700)
            expectClose(insight?.todayConsumed, 100)
        }
        test("连续假跌段不计入昨日消耗") {
            if ProcessInfo.processInfo.environment["SKIP_DIP_TEST"] == "1" { return }
            // 昨天每小时掉 50，中间混进三拍抓错的垃圾样本（remaining=58），
            // 随后弹回正常水位——整段假跌不该算消耗，弹回也不该算回补。
            var samples = (0...36).map { hour -> UsageSample in
                let consumed = Double(hour) <= 24
                    ? Double(hour) * 50
                    : 1200 + (Double(hour) - 24) * 10
                return creditSample(at: offset(-36 + Double(hour)), remaining: 2600 - consumed)
            }
            for minute in [17.5, 17.2, 16.9] {
                samples.append(creditSample(at: offset(-minute), remaining: 58))
            }
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 1280), samples: samples, now: noon
            )
            expectClose(insight?.yesterdayConsumed, 1200)
            expectClose(insight?.todayConsumed, 120)
        }
        test("连续假涨段不计入，随后的回吐也不算消耗") {
            // credits 采集层曾把页面文本里的大数字误当余额（7 位假值连着几拍），
            // 随后落回正常水位——假涨段整段丢弃，假值→真值的回吐不该算消耗。
            var samples = (0...36).map { hour -> UsageSample in
                let consumed = Double(hour) <= 24
                    ? Double(hour) * 50
                    : 1200 + (Double(hour) - 24) * 10
                return creditSample(at: offset(-36 + Double(hour)), remaining: 2600 - consumed)
            }
            samples.append(creditSample(at: offset(-19.6), remaining: 5_000_000))
            samples.append(creditSample(at: offset(-19.2), remaining: 5_000_000))
            samples.append(creditSample(at: offset(-18.8), remaining: 5_000_000))
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 1280), samples: samples, now: noon
            )
            expectClose(insight?.yesterdayConsumed, 1200)
            expectClose(insight?.todayConsumed, 120)
        }
        test("持续维持高位的大额领取不被假涨规则误伤") {
            // 48 拍（约 4 小时）内落不回基线附近就算真实充值，照常收下。
            let values: [Double] = [1000, 1100, 1200] + Array(repeating: 8000, count: 50)
            expectEqual(UsageAnalytics.glitchFreeIndices(values).count, values.count)
        }
        test("假涨段在落回基线附近时被剔除") {
            let values: [Double] = [1000, 1100, 5_000_000, 5_000_000, 1150]
            expectEqual(UsageAnalytics.glitchFreeIndices(values).count, 3)
        }
        test("昨天只有白天有样本也给出昨日参照（首尾两点即采信）") {
            // 昨天 15:00 才开机到 24:00（下午 9 个点），旧的时间覆盖率门槛会误伤成「无参照」；
            // 新规则只要昨天有首尾两个采样点就采信，给出下午这段的消耗。
            let samples = (0...20).map { hour -> UsageSample in
                creditSample(at: offset(-21 + Double(hour)), remaining: 2000 - Double(hour) * 30)
            }
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 1400), samples: samples, now: noon
            )
            expectNotNil(insight?.yesterdayConsumed)
            // 昨天 15:00→24:00 共 9 小时、每小时掉 30 → 270。
            expectClose(insight?.yesterdayConsumed, 270)
            expectClose(insight?.todayConsumed, 330)
        }
        test("昨天不足两个采样点时不给昨日参照") {
            // 昨天只有中午一个点（其余都在今天），夹不住昨天，不给参照。
            let samples = [
                creditSample(at: offset(-24), remaining: 1000),   // 昨天 12:00，唯一一个昨日点
                creditSample(at: offset(-6), remaining: 900),     // 今天 06:00
                creditSample(at: offset(0), remaining: 800),      // 今天 12:00
            ]
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 800), samples: samples, now: noon
            )
            expectNil(insight?.yesterdayConsumed)
        }
        test("没有样本时不给洞察") {
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 950), samples: [], now: noon
            )
            expectNil(insight)
        }
        test("领取回补不计入消耗，净日均低于毛日均") {
            // 6 小时里消耗 180，其中 07:00 领取回补 100 → 净消耗 80。
            let samples = [
                creditSample(at: offset(5), remaining: 500),
                creditSample(at: offset(6), remaining: 400),
                creditSample(at: offset(7), remaining: 500),
                creditSample(at: offset(8), remaining: 450),
                creditSample(at: offset(9), remaining: 440),
                creditSample(at: offset(10), remaining: 430),
                creditSample(at: offset(11), remaining: 420),
            ]
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 420), samples: samples, now: noon
            )
            expectClose(insight?.todayConsumed, 180)
            expectClose(insight?.dailyAverage, 180)
            expectClose(insight?.netDailyAverage, 80)
        }
        test("套餐总量变化带来的增加整对跳过") {
            // 04:00→05:00 是升级套餐（2600→6000），这 1000 的增加不能被当成消耗或回补。
            let samples = [
                creditSample(at: offset(4), remaining: 500, total: 2600),
                creditSample(at: offset(5), remaining: 1500, total: 6000),
                creditSample(at: offset(6), remaining: 1400, total: 6000),
                creditSample(at: offset(7), remaining: 1300, total: 6000),
                creditSample(at: offset(8), remaining: 1200, total: 6000),
                creditSample(at: offset(9), remaining: 1100, total: 6000),
                creditSample(at: offset(10), remaining: 1000, total: 6000),
            ]
            let insight = UsageAnalytics.insight(
                provider: .qoder, input: creditInput(remaining: 1000, total: 6000), samples: samples, now: noon
            )
            expectClose(insight?.todayConsumed, 500)
            expectClose(insight?.netDailyAverage, 500)
        }
        test("跨零点的消耗按时间比例折算进今日") {
            // 昨天 23:00 → 今天 01:00 掉 10 个百分点，只有 00:00 之后的那一半算今日。
            let reset = Int(offset(20).timeIntervalSince1970)
            let samples = [
                codexSample(at: offset(-15), minutes: 300, remainingPercent: 65, resetsAt: reset),
                codexSample(at: offset(-13), minutes: 300, remainingPercent: 60, resetsAt: reset),
                codexSample(at: offset(-11), minutes: 300, remainingPercent: 50, resetsAt: reset),
            ]
            let insight = UsageAnalytics.insight(
                provider: .codex,
                input: codexInput(minutes: 300, remainingPercent: 50, resetsAt: reset),
                samples: samples,
                now: noon
            )
            expectClose(insight?.todayConsumed, 5)
            expectEqual(insight?.isPercent, true)
        }
        test("另一个重置周期的样本被剔除") {
            // 窗口重置后剩余比例会跳回 100%，与当前周期不可比（README 演示数据曾因此算不出今日消耗）。
            let currentReset = Int(offset(20).timeIntervalSince1970)
            let samples = [
                codexSample(at: offset(-3), minutes: 300, remainingPercent: 60, resetsAt: currentReset - 18000),
                codexSample(at: offset(-1), minutes: 300, remainingPercent: 50, resetsAt: currentReset - 18000),
            ]
            let insight = UsageAnalytics.insight(
                provider: .codex,
                input: codexInput(minutes: 300, remainingPercent: 40, resetsAt: currentReset),
                samples: samples,
                now: noon
            )
            expectNil(insight)
        }
    }

    // MARK: 每周汇总

    static func runWeekly() {
        test("本周消耗只算下降，领取回补不计入") {
            let samples = [
                creditSample(at: weekOffset(0), remaining: 1000),
                creditSample(at: weekOffset(1.0 / 24), remaining: 900),
                creditSample(at: weekOffset(2.0 / 24), remaining: 1000),   // 领取回补 100
                creditSample(at: weekOffset(3.0 / 24), remaining: 950),
            ]
            let weekly = creditWeekly(samples: samples, remaining: 950)
            expectClose(weekly?.thisWeek, 150)
            expectNil(weekly?.lastWeek)
            expectEqual(weekly?.isPercent, false)
        }
        test("上周满采时给对比，跨周那一对按时间比例拆分") {
            // 上周每小时掉 1（周一 00:00 到周日 23:00 共 167），跨周对 2 小时掉 20 → 各分 10。
            var samples = (0...167).map { hour in
                creditSample(at: weekOffset(-7 + Double(hour) / 24), remaining: 2000 - Double(hour))
            }
            samples.append(creditSample(at: weekOffset(1.0 / 24), remaining: 1813))
            let weekly = creditWeekly(samples: samples, remaining: 1813)
            expectClose(weekly?.thisWeek, 10)
            expectClose(weekly?.lastWeek, 177)
        }
        test("上周有采样即给对比，间隙按端点差值折算") {
            // 上周只采到两天，但端点差值仍能给出周总量（间隙里剩余没掉就是没消耗）。
            var samples = [
                creditSample(at: weekOffset(-7), remaining: 1000),
                creditSample(at: weekOffset(-6), remaining: 900),
            ]
            samples.append(creditSample(at: weekOffset(0), remaining: 900))
            samples.append(creditSample(at: weekOffset(1.0 / 24), remaining: 880))
            let weekly = creditWeekly(samples: samples, remaining: 880)
            expectClose(weekly?.thisWeek, 20)
            expectClose(weekly?.lastWeek, 100)
        }
        test("套餐总量变化带来的增加整对跳过") {
            let samples = [
                creditSample(at: weekOffset(0), remaining: 500, total: 2600),
                creditSample(at: weekOffset(1.0 / 24), remaining: 1500, total: 6000),
                creditSample(at: weekOffset(2.0 / 24), remaining: 1400, total: 6000),
            ]
            let weekly = creditWeekly(samples: samples, remaining: 1400, total: 6000)
            expectClose(weekly?.thisWeek, 100)
        }
        test("Codex 一周内多个重置周期的消耗累加，跨重置对跳过") {
            let resetA = Int(weekOffset(1).timeIntervalSince1970)
            let resetB = Int(weekOffset(2).timeIntervalSince1970)
            let samples = [
                codexSample(at: weekOffset(0), minutes: 300, remainingPercent: 80, resetsAt: resetA),
                codexSample(at: weekOffset(1.0 / 24), minutes: 300, remainingPercent: 60, resetsAt: resetA),
                codexSample(at: weekOffset(2.0 / 24), minutes: 300, remainingPercent: 100, resetsAt: resetB),
                codexSample(at: weekOffset(3.0 / 24), minutes: 300, remainingPercent: 70, resetsAt: resetB),
            ]
            let weekly = UsageAnalytics.weekly(
                provider: .codex,
                input: codexInput(minutes: 300, remainingPercent: 70, resetsAt: resetB),
                samples: samples,
                now: noon
            )
            expectClose(weekly?.thisWeek, 50)
            expectEqual(weekly?.isPercent, true)
        }
        test("只有上周样本时本周为空") {
            let samples = (0...168).map { hour in
                creditSample(at: weekOffset(-7 + Double(hour) / 24), remaining: 2000 - Double(hour))
            }
            let weekly = creditWeekly(samples: samples, remaining: 1832)
            expectNil(weekly?.thisWeek)
            expectClose(weekly?.lastWeek, 168)
        }
    }

    // MARK: 月度消耗

    static func runMonthConsumed() {
        func consumed(_ samples: [UsageSample], remaining: Double, total: Double = 2600) -> Double? {
            UsageAnalytics.monthConsumed(
                provider: .qoder,
                input: creditInput(remaining: remaining, total: total),
                samples: samples,
                now: noon
            )
        }
        test("本月消耗只算下降，领取回补不计入") {
            let samples = [
                creditSample(at: monthOffset(0), remaining: 1000),
                creditSample(at: monthOffset(1.0 / 24), remaining: 900),
                creditSample(at: monthOffset(2.0 / 24), remaining: 1000),
                creditSample(at: monthOffset(3.0 / 24), remaining: 950),
            ]
            expectClose(consumed(samples, remaining: 950), 150)
        }
        test("套餐总量变化带来的增加整对跳过") {
            let samples = [
                creditSample(at: monthOffset(0), remaining: 500, total: 2600),
                creditSample(at: monthOffset(1.0 / 24), remaining: 1500, total: 6000),
                creditSample(at: monthOffset(2.0 / 24), remaining: 1400, total: 6000),
            ]
            expectClose(consumed(samples, remaining: 1400, total: 6000), 100)
        }
        test("本月样本不足两个时不给消耗") {
            expectNil(consumed([creditSample(at: monthOffset(0), remaining: 1000)], remaining: 1000))
        }
        test("上月样本不计入本月") {
            let samples = [
                creditSample(at: monthOffset(-1), remaining: 2000),
                creditSample(at: monthOffset(0), remaining: 1000),
                creditSample(at: monthOffset(1.0 / 24), remaining: 950),
            ]
            expectClose(consumed(samples, remaining: 950), 50)
        }
        test("月度预算前瞻：按截至今日的日均外推整月，并与预算比较") {
            let samples = [
                creditSample(at: monthOffset(0), remaining: 1000),
                creditSample(at: monthOffset(2.0 / 24), remaining: 900),
            ]
            let calendar = Calendar.current
            let day = max(calendar.component(.day, from: noon), 1)
            let daysInMonth = calendar.range(of: .day, in: .month, for: noon)?.count ?? 30
            let input = creditInput(remaining: 900, total: 2600)
            let over = UsageAnalytics.monthlyProjection(
                provider: .qoder, input: input, samples: samples, now: noon, budget: 50
            )
            expectClose(over?.monthToDate, 100)
            expectClose(over?.projectedMonthEnd, 100.0 / Double(day) * Double(daysInMonth))
            expectEqual(over?.overBudget, true)
            expectEqual(over?.dayOfMonth, day)
            expectEqual(over?.daysInMonth, daysInMonth)
            let within = UsageAnalytics.monthlyProjection(
                provider: .qoder, input: input, samples: samples, now: noon, budget: 100_000
            )
            expectEqual(within?.overBudget, false)
            expectNil(UsageAnalytics.monthlyProjection(
                provider: .qoder, input: input, samples: samples, now: noon, budget: 0
            ))
            expectNil(UsageAnalytics.monthlyProjection(
                provider: .codex, input: input, samples: samples, now: noon, budget: 500
            ))
        }
    }

    // MARK: 积分制预测

    static func runCreditForecast() {
        test("样本积累中：不足 6 小时不下结论") {
            let forecast = creditForecast(samples: [
                creditSample(at: offset(11), remaining: 1000),
                creditSample(at: offset(12), remaining: 990),
            ], remaining: 990)
            expectEqual(forecast?.text, "样本积累中")
            expectEqual(forecast?.warning, false)
        }
        test("近期无明显消耗") {
            let samples = stride(from: 4.0, through: 12.0, by: 1).map {
                creditSample(at: offset($0), remaining: 1000)
            }
            expectEqual(creditForecast(samples: samples, remaining: 1000)?.text, "近期无明显消耗")
        }
        test("领取覆盖消耗时回答不会耗尽") {
            // 消耗 100、领取回补 100 → 净日均约 0，不该给出耗尽时刻。
            let samples = [
                creditSample(at: offset(5), remaining: 500),
                creditSample(at: offset(6), remaining: 400),
                creditSample(at: offset(7), remaining: 500),
                creditSample(at: offset(8), remaining: 500),
                creditSample(at: offset(9), remaining: 500),
                creditSample(at: offset(10), remaining: 500),
                creditSample(at: offset(11), remaining: 500),
            ]
            let forecast = creditForecast(samples: samples, remaining: 500)
            expectEqual(forecast?.text, "按当前节奏不会耗尽")
            expectContains(forecast?.help ?? "", "领取/重置")
        }
        test("按净日均外推剩余天数") {
            // 净日均 80 Credits、剩余 420 → 420/80 = 5.25 天。
            let samples = [
                creditSample(at: offset(5), remaining: 500),
                creditSample(at: offset(6), remaining: 400),
                creditSample(at: offset(7), remaining: 500),
                creditSample(at: offset(8), remaining: 450),
                creditSample(at: offset(9), remaining: 440),
                creditSample(at: offset(10), remaining: 430),
                creditSample(at: offset(11), remaining: 420),
            ]
            let forecast = creditForecast(samples: samples, remaining: 420)
            expectEqual(forecast?.text, "预计 5.2 天后耗尽")
            expectEqual(forecast?.warning, true)   // 420/2600 ≈ 16%，低于默认 20% 阈值
            expectClose(forecast?.ratePerHour, 80 / 24)
        }
    }

    // MARK: Codex 窗口制预测

    static func runCodexForecast() {
        test("天级以上窗口不用近 1 小时速率外推") {
            // 月度窗口 7 天净掉 10 个百分点，最后 1 小时又突降 3 个。
            // 按小时速率外推会得到「23 小时后耗尽」，正确口径是按日均 → 可撑到 20 天后的重置。
            let reset = Int(noon.addingTimeInterval(20 * 86400).timeIntervalSince1970)
            var samples = (1...168).map { hour in
                codexSample(
                    at: noon.addingTimeInterval(-Double(hour) * 3600),
                    minutes: 43200,
                    remainingPercent: 73 + Double(hour - 1) * 7.0 / 167.0,
                    resetsAt: reset
                )
            }
            samples.append(codexSample(at: noon, minutes: 43200, remainingPercent: 70, resetsAt: reset))
            let forecast = UsageAnalytics.forecast(
                provider: .codex,
                input: codexInput(minutes: 43200, remainingPercent: 70, resetsAt: reset),
                samples: samples,
                now: noon
            )
            expectEqual(forecast?.text, "可撑到重置（月度）")
            expectEqual(forecast?.warning, false)
            // 日均口径约 0.06%/小时；若误用小时速率会是 3%/小时。
            expectEqual((forecast?.ratePerHour ?? 1) < 1.0, true)
        }
        test("短窗口按近 1 小时速率给出耗尽风险") {
            // 5 小时窗口剩 40%，近 1 小时掉 11 个百分点 → 约 3.3 小时后耗尽，早于 5 小时后的重置。
            let reset = Int(noon.addingTimeInterval(5 * 3600).timeIntervalSince1970)
            var samples = (2...168).map { hour in
                codexSample(
                    at: noon.addingTimeInterval(-Double(hour) * 3600),
                    minutes: 300,
                    remainingPercent: 50,
                    resetsAt: reset
                )
            }
            for minute in stride(from: 55, through: 0, by: -5) {
                samples.append(codexSample(
                    at: noon.addingTimeInterval(-Double(minute) * 60),
                    minutes: 300,
                    remainingPercent: 40 + Double(minute) * 0.2,
                    resetsAt: reset
                ))
            }
            let forecast = UsageAnalytics.forecast(
                provider: .codex,
                input: codexInput(minutes: 300, remainingPercent: 40, resetsAt: reset),
                samples: samples,
                now: noon
            )
            expectEqual(forecast?.text, "5 小时窗口预计 3.3 小时后耗尽")
            expectEqual(forecast?.warning, true)
            expectContains(forecast?.help ?? "", "早于重置时间")
        }
        test("完全没有速率时不给耗尽估算") {
            let reset = Int(noon.addingTimeInterval(5 * 86400).timeIntervalSince1970)
            let samples = (1...168).map { hour in
                codexSample(
                    at: noon.addingTimeInterval(-Double(hour) * 3600),
                    minutes: 10080,
                    remainingPercent: 82,
                    resetsAt: reset
                )
            }
            let forecast = UsageAnalytics.forecast(
                provider: .codex,
                input: codexInput(minutes: 10080, remainingPercent: 82, resetsAt: reset),
                samples: samples,
                now: noon
            )
            expectEqual(forecast?.text, "近期无明显消耗")
        }
    }

    // MARK: 消耗加速

    static func runRampRates() {
        test("短窗口速率与基线速率分开统计") {
            // 前两小时每小时 1 个百分点，最后 15 分钟掉 8 个 → 短速率应显著高于基线。
            let samples = stride(from: 2.0, through: 0.0, by: -0.25).map { hoursAgo in
                UsageSample(
                    at: Int(offset(-hoursAgo).timeIntervalSince1970),
                    remaining: 1000,
                    total: 2600,
                    remainingPercent: hoursAgo < 0.01 ? 90 : 100 - (2.0 - hoursAgo),
                    windows: nil
                )
            }
            let rates = UsageAnalytics.rampRates(
                provider: .qoder, input: creditInput(remaining: 1000), samples: samples, now: noon
            )
            expectClose(rates.baseline, 1.0)
            expectClose(rates.short, 33.0)
            expectEqual((rates.short ?? 0) > (rates.baseline ?? 0) * 3, true)
        }
    }

    // MARK: 文案

    static func runFormatting() {
        test("时长文案分档") {
            expectEqual(UsageAnalytics.durationText(0.004), "不到 1 分钟")
            expectEqual(UsageAnalytics.durationText(0.5), "30 分钟")
            expectEqual(UsageAnalytics.durationText(3.5), "3.5 小时")
            expectEqual(UsageAnalytics.durationText(36), "1.5 天")
            expectEqual(UsageAnalytics.durationText(24 * 12.4), "12 天")
        }
        test("窗口时长文案") {
            expectEqual(UsageAnalytics.windowText(300), "5 小时")
            expectEqual(UsageAnalytics.windowText(1440), "1 天")
            expectEqual(UsageAnalytics.windowText(10080), "周")
            expectEqual(UsageAnalytics.windowText(43200), "月度")
            expectEqual(UsageAnalytics.windowText(45), "45 分钟")
            expectEqual(UsageAnalytics.windowText(0), "额度")
        }
        test("积分千分位与小数位互不影响") {
            expectEqual(Format.credits(1234.6), "1,235")
            expectEqual(Format.credits(1234.5678, digits: 2), "1,234.57")
            // 上一次 digits: 2 不能污染下一次默认取整（旧实现改共享 NumberFormatter 的状态）。
            expectEqual(Format.credits(1234.2), "1,234")
            expectEqual(Format.credits(nil), "--")
            expectEqual(Format.credits(.nan), "--")
            expectEqual(Format.credits(.infinity), "--")
        }
        test("时间与重置时间格式稳定") {
            let calendar = Calendar.current
            let now = Date()
            let currentYear = calendar.component(.year, from: now)
            let sameYear = calendar.date(from: DateComponents(year: currentYear, month: 6, day: 1, hour: 8, minute: 30))!
            expectEqual(Format.time(sameYear), "08:30")
            expectEqual(Format.time(nil), "--")
            expectEqual(Format.monthDay(sameYear), "6/1")
            expectEqual(Format.reset(Int(sameYear.timeIntervalSince1970)), "6月1日 08:30")
            let otherYear = calendar.date(from: DateComponents(year: currentYear - 1, month: 6, day: 1, hour: 8, minute: 30))!
            expectEqual(Format.reset(Int(otherYear.timeIntervalSince1970)), "\(currentYear - 1)年6月1日 08:30")
            expectEqual(Format.reset(nil), "--")
            expectEqual(Format.reset(0), "--")
        }
    }

    // MARK: 采样

    static func runSample() {
        test("积分制样本记录剩余与总量") {
            let input = UsageInput(remaining: 1870, total: 2600, remainingPercent: 71.92, windows: [])
            let sample = UsageAnalytics.sample(provider: .qoder, input: input, at: noon)
            expectEqual(sample?.remaining, 1870)
            expectEqual(sample?.total, 2600)
            expectNil(sample?.windows)
        }
        test("Codex 样本以首个窗口为准并保留全部窗口") {
            let reset = Int(noon.addingTimeInterval(4 * 3600).timeIntervalSince1970)
            let input = UsageInput(remaining: nil, total: nil, remainingPercent: nil, windows: [
                UsageWindow(minutes: 300, remainingPercent: 58, usedPercent: 42, resetsAt: reset),
                UsageWindow(minutes: 10080, remainingPercent: 82, usedPercent: 18, resetsAt: reset),
            ])
            let sample = UsageAnalytics.sample(provider: .codex, input: input, at: noon)
            expectNil(sample?.remaining)
            expectEqual(sample?.remainingPercent, 58)
            expectEqual(sample?.windows?.count, 2)
        }
        test("无可用数据时不产生样本") {
            let input = UsageInput(remaining: nil, total: nil, remainingPercent: nil, windows: [])
            expectNil(UsageAnalytics.sample(provider: .qoder, input: input, at: noon))
        }
        test("只有余额的一家也要留下样本") {
            let input = UsageInput(remaining: 1286, total: nil, remainingPercent: nil, windows: [])
            let sample = UsageAnalytics.sample(provider: .trae, input: input, at: noon)
            expectEqual(sample?.remaining, 1286)
            expectNil(sample?.total)
            expectNil(sample?.remainingPercent)
        }
        test("采集器的过期标注与采集时刻被宽容解码") {
            let json = Data(#"{"ok":true,"remaining":4600,"updatedAt":1794379722,"collectedAt":1794391121,"stale":true}"#.utf8)
            let result = try? JSONDecoder().decode(ProviderResult.self, from: json)
            expectEqual(result?.stale, true)
            expectEqual(result?.collectedAt, 1794391121)
            expectEqual(result?.updatedDate, Date(timeIntervalSince1970: 1_794_379_722))
            expectEqual(result?.collectedDate, Date(timeIntervalSince1970: 1_794_391_121))
            // 旧版采集器没有这两个字段时不炸，也不标过期。
            let legacy = try? JSONDecoder().decode(ProviderResult.self, from: Data(#"{"ok":true,"remaining":100}"#.utf8))
            expectNil(legacy?.stale)
            expectNil(legacy?.collectedAt)
        }
        test("锁竞争让位结果被解码并带 transient 标记") {
            // collector.py 拿不到同名锁时放进 providers 的跳过载荷。
            let json = Data(
                #"{"version":1,"updatedAt":1794793280,"providers":{"workbuddy":{"ok":false,"error":"上一轮采集仍在进行，本轮跳过","updatedAt":1794793280,"transient":true}}}"#
                    .utf8
            )
            let output = try? JSONDecoder().decode(CollectorOutput.self, from: json)
            expectNil(output?.providerErrors["workbuddy"])
            expectEqual(output?.providers?["workbuddy"]?.ok, false)
            expectEqual(output?.providers?["workbuddy"]?.transient, true)
            expectEqual(output?.providers?["workbuddy"]?.error, "上一轮采集仍在进行，本轮跳过")
            // 普通失败不带 transient，旧版采集器输出也不炸。
            let plain = try? JSONDecoder().decode(ProviderResult.self, from: Data(#"{"ok":false,"error":"未登录"}"#.utf8))
            expectNil(plain?.transient)
        }
        test("不适用与失败能分开：带 inapplicable 与 note，不带 error") {
            let json = #"{"ok":false,"inapplicable":true,"note":"Claude Code 按 API 计费，没有订阅额度窗口"}"#
            let result = try? JSONDecoder().decode(ProviderResult.self, from: Data(json.utf8))
            expectEqual(result?.ok, false)
            expectEqual(result?.inapplicable, true)
            expectEqual(result?.note, "Claude Code 按 API 计费，没有订阅额度窗口")
            expectNil(result?.error)
            // 真失败不带 inapplicable，界面不会把它误渲染成「不适用」。
            let failed = try? JSONDecoder().decode(ProviderResult.self, from: Data(#"{"ok":false,"error":"未登录"}"#.utf8))
            expectNil(failed?.inapplicable)
            expectNil(failed?.note)
        }
    }

    // MARK: 供应商注册表

    /// 注册表承担的是「行为等价的旧代码」这件事，所以断言写的都是重构前已经存在的
    /// 顺序、节奏与键名，而不是注册表自创的约定。
    static func runRegistry() {
        test("枚举里的供应商都有注册条目") {
            expectEqual(Providers.all.count, UsageProvider.allCases.count)
            for provider in UsageProvider.allCases {
                expectEqual(Providers.descriptor(provider).id, provider)
            }
        }
        test("采集键与开关键名互不重复") {
            expectEqual(Set(Providers.all.map(\.collectorKey)).count, Providers.all.count)
            expectEqual(Set(Providers.all.map(\.menuBarDefaultsKey)).count, Providers.all.count)
            expectEqual(Set(Providers.all.map(\.reminderDefaultsKey)).count, Providers.all.count)
        }
        test("面板展示顺序仍是 Qoder / WorkBuddy / Codex / Claude Code / Trae") {
            expectEqual(Providers.ordered.map(\.id), [.qoder, .workbuddy, .codex, .claude, .trae])
        }
        test("额度口径归属") {
            expectEqual(Providers.descriptor(.qoder).quotaKind, .credits)
            expectEqual(Providers.descriptor(.workbuddy).quotaKind, .credits)
            expectEqual(Providers.descriptor(.codex).quotaKind, .percentWindow)
            expectEqual(Providers.descriptor(.claude).quotaKind, .percentWindow)
            expectEqual(Providers.descriptor(.trae).quotaKind, .credits)
            expectEqual(Providers.all.filter(\.isPercent).map(\.id), [.codex, .claude])
        }
        test("既有的 UserDefaults 键名保持不变") {
            expectEqual(Providers.descriptor(.qoder).menuBarDefaultsKey, "menuBar.qoder")
            expectEqual(Providers.descriptor(.workbuddy).menuBarDefaultsKey, "menuBar.workbuddy")
            expectEqual(Providers.descriptor(.codex).menuBarDefaultsKey, "menuBar.codex")
            expectEqual(Providers.descriptor(.claude).menuBarDefaultsKey, "menuBar.claude")
            expectEqual(Providers.descriptor(.trae).menuBarDefaultsKey, "menuBar.trae")
            expectEqual(Providers.descriptor(.qoder).reminderDefaultsKey, "reminder.qoder.claim")
            expectEqual(Providers.descriptor(.workbuddy).reminderDefaultsKey, "reminder.workbuddy.claim")
            expectEqual(Providers.descriptor(.codex).reminderDefaultsKey, "reminder.codex.reset")
            expectEqual(Providers.descriptor(.claude).reminderDefaultsKey, "reminder.claude.reset")
            expectEqual(Providers.descriptor(.trae).reminderDefaultsKey, "reminder.trae.claim")
        }
        test("新接入的 Claude Code 与 Trae 首次不进菜单栏，旧三家保持显示") {
            expectEqual(Providers.descriptor(.claude).defaultInMenuBar, false)
            expectEqual(Providers.descriptor(.trae).defaultInMenuBar, false)
            expectEqual(Providers.all.filter(\.defaultInMenuBar).map(\.id), [.qoder, .workbuddy, .codex])
        }
        test("全部平台统一 60 秒刷新分组") {
            let groups = Providers.groups
            expectEqual(groups.count, 1)
            expectEqual(groups[0].interval, 60.0)
            expectEqual(groups[0].providers.count, Providers.all.count)
            expectEqual(Set(groups[0].providers), Set(Providers.all.map(\.id)))
        }
        test("只有采集最慢的 Qoder 在面板展开时补采") {
            expectEqual(Providers.panelRefreshProviders, [UsageProvider.qoder])
        }
        test("登录引导只挂在需要 CLI 的供应商上") {
            let needingSetup = Providers.all.filter { descriptor in
                if case .qoderCLI = descriptor.setup { return true }
                return false
            }
            expectEqual(needingSetup.map(\.id), [UsageProvider.qoder])
        }
        test("每日领取提醒的时间与额度") {
            let daily = Providers.all.filter { descriptor in
                if case .daily = descriptor.claimReminder { return true }
                return false
            }
            expectEqual(daily.map(\.id), [.qoder, .workbuddy])
            for descriptor in daily {
                guard case let .daily(hour, grant, _) = descriptor.claimReminder else { continue }
                switch descriptor.id {
                case .qoder:
                    expectEqual(hour, 10)
                    expectEqual(grant, "100 额度")
                case .workbuddy:
                    expectEqual(hour, 0)
                    expectEqual(grant, "100 额度")
                default:
                    check(false, "\(descriptor.displayName) 不该有每日领取提醒")
                }
            }
        }
        test("窗口重置提醒只挂在有限额窗口的两家") {
            let windowReset = Providers.all.filter { descriptor in
                if case .windowReset = descriptor.claimReminder { return true }
                return false
            }
            expectEqual(windowReset.map(\.id), [.codex, .claude])
        }
        test("Trae 已取消每日签到：提醒不可用，不再挂着永远不响的开关") {
            expectEqual(Providers.all.filter { !$0.supportsReminder }.map(\.id), [.trae])
            switch Providers.descriptor(.trae).claimReminder {
            case .none:
                break
            default:
                check(false, "Trae 的提醒形态应是 .none")
            }
            expectEqual(Providers.descriptor(.qoder).supportsReminder, true)
        }
        test("停用名单过滤掉下架或改名的 id，落盘顺序按注册表") {
            expectEqual(Providers.disabled(stored: []), [])
            expectEqual(Providers.disabled(stored: ["trae", "已下架的旧平台"]), [.trae])
            expectEqual(Providers.disabledStorage([.trae, .qoder]), ["qoder", "trae"])
            expectEqual(Providers.disabledStorage([]), [])
        }
        test("通知分类标识保持旧字符串") {
            expectEqual(NotificationCategory.forProvider(.qoder), "provider.qoder")
            expectEqual(NotificationCategory.forProvider(.workbuddy), "provider.workbuddy")
            expectEqual(NotificationCategory.forProvider(.codex), "provider.codex")
            expectEqual(NotificationCategory.forProvider(.claude), "provider.claude")
            expectEqual(NotificationCategory.forProvider(.trae), "provider.trae")
            expectEqual(NotificationCategory.openAction(for: .codex), "open.codex")
            expectEqual(NotificationCategory.all.count, Providers.ordered.count)
        }
    }

    // MARK: 趋势图范围

    static func runChartRange() {
        test("趋势范围只认 7 / 30 / 90，存错值回落到 7 天") {
            expectEqual(UsageAnalytics.chartRangeOptions, [7, 30, 90])
            expectEqual(UsageAnalytics.normalizedChartRange(7), 7)
            expectEqual(UsageAnalytics.normalizedChartRange(30), 30)
            expectEqual(UsageAnalytics.normalizedChartRange(90), 90)
            expectEqual(UsageAnalytics.normalizedChartRange(0), 7)
            expectEqual(UsageAnalytics.normalizedChartRange(14), 7)
            expectEqual(UsageAnalytics.normalizedChartRange(-30), 7)
        }
        test("趋势序列按所选天数截窗口，超出范围的样本不进曲线") {
            let samples = [
                creditSample(at: offset(-24 * 20), remaining: 1000),
                creditSample(at: offset(-24 * 10), remaining: 1500),
                creditSample(at: offset(-24 * 2), remaining: 2000),
                creditSample(at: offset(-1), remaining: 2400),
            ]
            let input = creditInput(remaining: 2400)
            let week = UsageAnalytics.trendValues(
                provider: .qoder, input: input, samples: samples, days: 7, now: noon
            )
            expectEqual(week, [2000, 2400])
            let month = UsageAnalytics.trendValues(
                provider: .qoder, input: input, samples: samples, days: 30, now: noon
            )
            expectEqual(month, [1000, 1500, 2000, 2400])
        }
        test("窗口制趋势取主窗口的剩余百分比") {
            let reset = Int(noon.timeIntervalSince1970) + 3600
            let samples = [
                codexSample(at: offset(-24 * 3), minutes: 300, remainingPercent: 80, resetsAt: reset),
                codexSample(at: offset(-2), minutes: 300, remainingPercent: 40, resetsAt: reset),
            ]
            let input = codexInput(minutes: 300, remainingPercent: 40, resetsAt: reset)
            let values = UsageAnalytics.trendValues(
                provider: .codex, input: input, samples: samples, days: 7, now: noon
            )
            expectEqual(values, [80, 40])
        }
        test("没有可用窗口或样本时趋势为空，不画没有依据的折线") {
            let input = creditInput(remaining: 100)
            expectEqual(
                UsageAnalytics.trendValues(
                    provider: .codex, input: input, samples: [], days: 7, now: noon
                ),
                []
            )
            expectEqual(
                UsageAnalytics.trendValues(
                    provider: .qoder, input: input, samples: [], days: 90, now: noon
                ),
                []
            )
        }
    }

    // MARK: Trae 自动跟随的放行规则

    static func runTraeAutoFollow() {
        test("关掉自动跟随就绝不再重启 Trae") {
            check(!TraeAutoFollowGate.allowsRestart(enabled: false, busy: false, failures: 0), "开关关闭仍放行")
            check(!TraeAutoFollowGate.allowsRestart(enabled: false, busy: false, failures: 5), "开关关闭仍放行")
        }
        test("重启在途或已熔断时不再叠加第二次") {
            check(!TraeAutoFollowGate.allowsRestart(enabled: true, busy: true, failures: 0), "在途仍放行")
            check(!TraeAutoFollowGate.allowsRestart(enabled: true, busy: false, failures: 2), "熔断后仍放行")
            check(TraeAutoFollowGate.allowsRestart(enabled: true, busy: false, failures: 1), "未熔断却拦下")
            check(TraeAutoFollowGate.allowsRestart(enabled: true, busy: false, failures: 0), "正常情况被拦下")
        }
        test("首次自动重启前必须先问用户") {
            check(TraeAutoFollowGate.needsConfirmation(enabled: true, confirmed: false), "首次没问")
            check(!TraeAutoFollowGate.needsConfirmation(enabled: true, confirmed: true), "已确认还重复问")
            check(!TraeAutoFollowGate.needsConfirmation(enabled: false, confirmed: false), "开关关闭还去问")
        }
    }

    // MARK: 采集失败后的「怎么办」

    static func runErrorAdvice() {
        func advice(_ provider: UsageProvider, _ message: String) -> ErrorAdvisor.Advice {
            ErrorAdvisor.advice(for: provider, message: message)!
        }
        test("Qoder 按未登录/未安装/权限/超时分流，不混到一处") {
            expectEqual(advice(.qoder, "Qoder CLI 未登录，请在终端运行 qoderclicn login").action, .loginQoder)
            expectEqual(advice(.qoder, "Qoder CLI 未进入会话（可能未登录或版本不兼容）").action, .loginQoder)
            expectEqual(advice(.qoder, "未安装 Qoder CLI；curl -fsSL ... | bash").action, .installQoder)
            expectEqual(advice(.qoder, "Qoder CLI 安装超时，请在终端手动执行安装命令").action, .installQoder)
            // 权限异常的消息里同时含「未安装」，必须优先给终端修复。
            if case .openTerminal(let cmd) = advice(.qoder, "未安装可用的 Qoder CLI；权限异常：/x/qoderclicn").action {
                expectContains(cmd, "chmod +x")
            } else {
                check(false, "权限异常没给终端修复动作")
            }
            expectEqual(advice(.qoder, "Qoder 用量读取超时").action, .retry)
            expectContains(advice(.qoder, "Qoder 用量读取超时").hint, "重试")
        }
        test("Claude 未登录给终端命令，未装 CLI 给官网，服务错误给重试") {
            if case .openTerminal(let cmd) = advice(.claude, "Claude Code 未登录，请在终端执行 claude /login").action {
                expectEqual(cmd, "claude /login")
            } else {
                check(false, "Claude 未登录没给终端命令")
            }
            expectEqual(advice(.claude, "未找到 Claude Code CLI，请先安装 claude 命令").action, .openWebsite)
            expectEqual(advice(.claude, "Claude Code: /usage 返回错误").action, .retry)
            expectEqual(advice(.claude, "Claude Code: 登录状态查询超时").action, .retry)
        }
        test("Codex 未装客户端给打开动作，网络问题给重试") {
            expectEqual(advice(.codex, "未找到 Codex CLI，请先安装并登录 ChatGPT 应用").action, .openClient)
            expectEqual(advice(.codex, "HTTPSConnectionPool: connection timed out").action, .retry)
        }
        test("Trae 日志缺失与端口未就绪分别给对应动作") {
            expectEqual(advice(.trae, "未找到 Trae 日志，请先打开 Trae 并登录").action, .openClient)
            expectContains(advice(.trae, "Trae 日志里还没有积分记录，请在 Trae 里打开一次额度面板").hint, "登录")
            expectEqual(advice(.trae, "Trae 已重启，但调试端口未就绪；请确认 Trae 正常启动后重试").action, .openClient)
            expectEqual(advice(.trae, "未找到 Trae（Trae CN.app / Trae.app 都不在 /Applications）").action, .openClient)
        }
        test("WorkBuddy 连接问题给重试，未知错误统一落到诊断日志") {
            expectEqual(advice(.workbuddy, "WBIPC 连接超时").action, .retry)
            for provider in UsageProvider.allCases {
                check(advice(provider, "某个从没见过的错误").action == .openDiagnostics, "\(provider) 兜底动作不对")
            }
        }
        test("每条建议都有非空文案与按钮标题") {
            for provider in UsageProvider.allCases {
                for message in ["未登录", "未安装", "超时", "未知"] {
                    let item = advice(provider, message)
                    check(!item.hint.isEmpty, "\(provider)/\(message) 建议为空")
                    check(!item.title.isEmpty, "\(provider)/\(message) 按钮标题为空")
                }
            }
        }
    }

    // MARK: 卡片顺序与显示密度

    static func runCardOrder() {
        let base: [UsageProvider] = [.qoder, .workbuddy, .codex, .claude, .trae]
        test("没有存过顺序时用注册表顺序") {
            expectEqual(Providers.order(stored: []), base)
        }
        test("存过的顺序丢弃下架项并把新接入的排到末尾") {
            expectEqual(Providers.order(stored: ["trae", "qoder", "removed"]), [.trae, .qoder, .workbuddy, .codex, .claude])
        }
        test("往下拖落到目标的槽位") {
            expectEqual(Providers.moved(base, .qoder, onto: .claude), [.workbuddy, .codex, .qoder, .claude, .trae])
        }
        test("往上拖落到目标的槽位") {
            expectEqual(Providers.moved(base, .trae, onto: .workbuddy), [.qoder, .trae, .workbuddy, .codex, .claude])
        }
        test("拖给自己或不存在的位置不改顺序") {
            expectEqual(Providers.moved(base, .codex, onto: .codex), base)
            expectEqual(Providers.moved(base, .codex, onto: .claude).count, base.count)
        }
        test("上移下移越界停在两端") {
            expectEqual(Providers.shifted(base, .codex, by: -1), [.qoder, .codex, .workbuddy, .claude, .trae])
            expectEqual(Providers.shifted(base, .codex, by: 1), [.qoder, .workbuddy, .claude, .codex, .trae])
            expectEqual(Providers.shifted(base, .claude, by: -base.count).first, .claude)
            expectEqual(Providers.shifted(base, .workbuddy, by: base.count).last, .workbuddy)
            expectEqual(Providers.shifted(base, .codex, by: 0), base)
        }
        test("换位与移动后顺序始终是完整五家") {
            let moved = Providers.shifted(Providers.moved(base, .trae, onto: .qoder), .claude, by: 1)
            expectEqual(Set(moved).count, 5)
            expectEqual(moved.count, 5)
        }
        test("密度从旧的 simpleMode 布尔迁移") {
            expectEqual(PanelDensity.stored(raw: nil, legacySimple: true), .simple)
            expectEqual(PanelDensity.stored(raw: nil, legacySimple: false), .full)
            expectEqual(PanelDensity.stored(raw: nil, legacySimple: nil), .full)
            expectEqual(PanelDensity.stored(raw: "minimal", legacySimple: true), .minimal)
            expectEqual(PanelDensity.stored(raw: "bogus", legacySimple: true), .simple)
        }
        test("三档密度都有标题与说明") {
            expectEqual(PanelDensity.allCases.map(\.title), ["常规", "简单", "极简"])
            for density in PanelDensity.allCases {
                check(!density.help.isEmpty, "密度 \(density.title) 缺少说明")
            }
        }
        test("隐藏名单只认注册表里的供应商") {
            expectEqual(Providers.hidden(stored: ["trae", "removed"]), [.trae])
            expectEqual(Providers.hidden(stored: []).count, 0)
        }
        test("隐藏是从面板摘掉，顺序本身不动") {
            expectEqual(Providers.visible(base, hidden: [.qoder, .codex]), [.workbuddy, .claude, .trae])
            expectEqual(Providers.visible(base, hidden: Set(base)).count, 0)
        }
        test("重新显示回到原来的槽位") {
            var hidden = Providers.hidden(stored: ["codex"])
            expectEqual(Providers.visible(base, hidden: hidden), [.qoder, .workbuddy, .claude, .trae])
            hidden.remove(.codex)
            expectEqual(Providers.visible(base, hidden: hidden), base)
        }
        test("拖动过的顺序不受隐藏影响") {
            let dragged = Providers.moved(base, .trae, onto: .qoder)
            expectEqual(Providers.visible(dragged, hidden: [.claude]), [.trae, .qoder, .workbuddy, .codex])
        }
    }

    // MARK: 本地数据格式

    static func runPersistence() {
        test("v1 缓存：固定三家键，Codex 与 WorkBuddy 共用快刷时间") {
            let snapshot = LocalData.decodeCache(data("""
            {"codex":{"ok":true,"updatedAt":100},"workbuddy":{"ok":true,"updatedAt":100},
             "qoder":{"ok":true,"updatedAt":90,"remaining":1870,"total":2600},
             "fastAt":100,"qoderAt":90}
            """))
            expectEqual(snapshot?.results[.qoder]?.remaining, 1870)
            expectEqual(snapshot?.collectedAt[.codex], Date(timeIntervalSince1970: 100))
            expectEqual(snapshot?.collectedAt[.workbuddy], Date(timeIntervalSince1970: 100))
            expectEqual(snapshot?.collectedAt[.qoder], Date(timeIntervalSince1970: 90))
        }
        test("v1 缓存：缺某一家就只读到有的几家") {
            let snapshot = LocalData.decodeCache(data(#"{"qoder":{"ok":true,"total":500},"qoderAt":90}"#))
            expectEqual(snapshot?.results.count, 1)
            expectEqual(snapshot?.results[.qoder]?.total, 500)
            expectEqual(snapshot?.collectedAt.count, 1)
        }
        test("v2 缓存：按供应商键读取结果与采集时间") {
            let snapshot = LocalData.decodeCache(data("""
            {"version":2,"providers":{"qoder":{"ok":true,"remaining":120}},
             "lastAt":{"qoder":1600,"codex":1700}}
            """))
            expectEqual(snapshot?.results[.qoder]?.remaining, 120)
            expectEqual(snapshot?.collectedAt[.qoder], Date(timeIntervalSince1970: 1600))
            expectEqual(snapshot?.collectedAt[.codex], Date(timeIntervalSince1970: 1700))
        }
        test("v2 缓存：未注册的供应商键被忽略") {
            // 这条会往诊断日志里落一行「忽略未注册的供应商缓存」，属于预期行为。
            let snapshot = LocalData.decodeCache(data(
                #"{"version":2,"providers":{"someone":{"ok":true,"remaining":1}}"#
                    + #","lastAt":{"someone":1600}}"#
            ))
            expectEqual(snapshot?.results.count, 0)
            expectEqual(snapshot?.collectedAt.count, 0)
        }
        test("v2 缓存：写出带版本号，读回来数值不变") {
            let original = LocalData.decodeCache(data(
                #"{"version":2,"providers":{"workbuddy":{"ok":true,"remaining":42,"total":100}}"#
                    + #","lastAt":{"workbuddy":1600}}"#
            ))!
            let encoded = LocalData.encodeCache(original)!
            expectContains(String(data: encoded, encoding: .utf8)!, #""version":2"#)
            let restored = LocalData.decodeCache(encoded)
            expectEqual(restored?.results[.workbuddy]?.remaining, 42)
            expectEqual(restored?.collectedAt[.workbuddy], Date(timeIntervalSince1970: 1600))
        }
        test("v1 历史：固定三家键") {
            let snapshot = LocalData.decodeHistory(data("""
            {"qoder":[{"at":100,"remaining":1870,"total":2600,"remainingPercent":71.9}],
             "codex":[{"at":120,"remainingPercent":58,"windows":[{"minutes":300,
                "remainingPercent":58,"usedPercent":42,"resetsAt":130}]}]}
            """))
            expectEqual(snapshot?.samples[.qoder]?.count, 1)
            expectEqual(snapshot?.samples[.qoder]?.first?.remaining, 1870)
            expectEqual(snapshot?.samples[.codex]?.first?.windows?.first?.minutes, 300)
            expectEqual(snapshot?.samples[.workbuddy]?.count, 0)
        }
        test("v2 历史：未注册的供应商键被忽略，其余照常读出") {
            let snapshot = LocalData.decodeHistory(data(
                #"{"version":2,"providers":{"qoder":[{"at":100,"remaining":10,"total":20,"remainingPercent":50}],"someone":[]}}"#
            ))
            expectEqual(snapshot?.samples.count, 1)
            expectEqual(snapshot?.samples[.qoder]?.first?.total, 20)
        }
        test("v2 历史：写出带版本号并按注册表补齐每一家") {
            let original = LocalData.decodeHistory(data(
                #"{"version":2,"providers":{"codex":[{"at":100,"remainingPercent":30}]}}"#
            ))!
            let encoded = LocalData.encodeHistory(original)!
            let text = String(data: encoded, encoding: .utf8)!
            expectContains(text, #""version":2"#)
            for key in ["qoder", "workbuddy", "codex"] {
                expectContains(text, "\"\(key)\":")
            }
            expectEqual(LocalData.decodeHistory(encoded)?.samples[.codex]?.first?.remainingPercent, 30)
        }
        test("读不出来的文件返回 nil，交给上层回退备份") {
            expectNil(LocalData.decodeCache(data("not json at all")))
            expectNil(LocalData.decodeHistory(data("{")))
        }
        test("LocalDataWriter：写入历史并轮换备份") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("tokentool-tests-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let writer = LocalDataWriter(directory: dir)
            let mainURL = dir.appendingPathComponent("history.json")
            let backupURL = dir.appendingPathComponent("history.json.bak")

            let first = HistorySnapshot(samples: [.qoder: [
                UsageSample(at: 100, remaining: 10, total: 20, remainingPercent: 50, windows: nil),
            ]])
            writer.writeHistory(first)
            writer.flushSync()
            check(FileManager.default.fileExists(atPath: mainURL.path), "首次写入后主文件不存在")
            check(!FileManager.default.fileExists(atPath: backupURL.path), "首次写入不该凭空生出备份")

            let second = HistorySnapshot(samples: [.qoder: [
                UsageSample(at: 200, remaining: 7, total: 20, remainingPercent: 35, windows: nil),
            ]])
            writer.writeHistory(second)
            writer.flushSync()
            let main = LocalData.decodeHistory((try? Data(contentsOf: mainURL)) ?? Data())
            let backup = LocalData.decodeHistory((try? Data(contentsOf: backupURL)) ?? Data())
            expectEqual(main?.samples[.qoder]?.last?.at, 200)
            expectEqual(main?.samples[.qoder]?.last?.remainingPercent, 35)
            expectEqual(backup?.samples[.qoder]?.last?.at, 100)
        }
        test("LocalDataWriter：连续写入按调用顺序落盘，最终文件是最后一次快照") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("tokentool-tests-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let writer = LocalDataWriter(directory: dir)
            for at in 1...3 {
                let snapshot = HistorySnapshot(samples: [.workbuddy: [
                    UsageSample(at: at, remaining: Double(at), total: 10, remainingPercent: nil, windows: nil),
                ]])
                writer.writeHistory(snapshot)
            }
            writer.flushSync()
            let mainURL = dir.appendingPathComponent("history.json")
            let backupURL = dir.appendingPathComponent("history.json.bak")
            let main = LocalData.decodeHistory((try? Data(contentsOf: mainURL)) ?? Data())
            let backup = LocalData.decodeHistory((try? Data(contentsOf: backupURL)) ?? Data())
            expectEqual(main?.samples[.workbuddy]?.last?.at, 3)
            expectEqual(backup?.samples[.workbuddy]?.last?.at, 2)
        }
        test("LocalDataWriter：缓存写入可被读回，目录不可写时不崩溃") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("tokentool-tests-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let writer = LocalDataWriter(directory: dir)
            let snapshot = CacheSnapshot(
                results: [.qoder: LocalData.decodeCache(data(
                    #"{"version":2,"providers":{"qoder":{"ok":true,"remaining":12,"total":34,"updatedAt":99}},"lastAt":{"qoder":99}}"#
                ))!.results[.qoder]!],
                collectedAt: [.qoder: Date(timeIntervalSince1970: 99)]
            )
            writer.writeCache(snapshot)
            writer.flushSync()
            let cacheURL = dir.appendingPathComponent("cache.json")
            let decoded = LocalData.decodeCache((try? Data(contentsOf: cacheURL)) ?? Data())
            expectEqual(decoded?.results[.qoder]?.remaining, 12)
            expectEqual(decoded?.collectedAt[.qoder], Date(timeIntervalSince1970: 99))

            // 用一个普通文件占住「目录」路径：写入失败只该记诊断日志，不能崩。
            let blocked = FileManager.default.temporaryDirectory
                .appendingPathComponent("tokentool-tests-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: blocked) }
            try? Data("x".utf8).write(to: blocked)
            let failing = LocalDataWriter(directory: blocked)
            failing.writeHistory(HistorySnapshot())
            failing.flushSync()
            check(!FileManager.default.fileExists(atPath: blocked.appendingPathComponent("history.json").path),
                  "目录不可写时不该写出文件")
        }
        test("LocalDataWriter：大快照的编码写盘不占主线程") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("tokentool-tests-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            // 4 家 × 25,000 样本 ≈ 10 万条（5 分钟采样跑满 90 天的量级）。
            let samples = (0..<25_000).map { index in
                UsageSample(
                    at: index * 300,
                    remaining: Double(index % 1000),
                    total: 1000,
                    remainingPercent: Double(index % 100) / 100,
                    windows: nil
                )
            }
            let big = HistorySnapshot(samples: [.qoder: samples, .workbuddy: samples, .codex: samples, .trae: samples])
            let writer = LocalDataWriter(directory: dir)
            let started = Date()
            writer.writeHistory(big)
            let callElapsed = Date().timeIntervalSince(started)
            check(callElapsed < 0.05, "writeHistory 调用耗时 \(Int(callElapsed * 1000)) ms，仍在主线程做了同步工作")
            writer.flushSync()
            let mainURL = dir.appendingPathComponent("history.json")
            let size = (try? FileManager.default.attributesOfItem(atPath: mainURL.path)[.size] as? Int) ?? nil
            check((size ?? 0) > 1_000_000, "大快照写出的 history.json 仅 \(size ?? 0) 字节")
            let decodeStart = Date()
            let decoded = LocalData.decodeHistory((try? Data(contentsOf: mainURL)) ?? Data())
            let decodeElapsed = Date().timeIntervalSince(decodeStart)
            expectEqual(decoded?.samples[.qoder]?.count, 25_000)
            print("  · 10 万样本历史：异步调用 \(Int(callElapsed * 1000)) ms，解码 \(Int(decodeElapsed * 1000)) ms")
        }
        test("LocalData.mergeSamples：按时间合并、去重、同一时刻内存优先") {
            let disk = [
                UsageSample(at: 100, remaining: 50, total: 100, remainingPercent: 50, windows: nil),
                UsageSample(at: 300, remaining: 20, total: 100, remainingPercent: 20, windows: nil),
            ]
            let memory = [
                UsageSample(at: 200, remaining: 35, total: 100, remainingPercent: 35, windows: nil),
                UsageSample(at: 300, remaining: 18, total: 100, remainingPercent: 18, windows: nil),
            ]
            let merged = LocalData.mergeSamples(disk: disk, memory: memory)
            expectEqual(merged.map(\.at), [100, 200, 300])
            expectEqual(merged.last?.remaining, 18)
            expectEqual(LocalData.mergeSamples(disk: disk, memory: []).count, 2)
            expectEqual(LocalData.mergeSamples(disk: [], memory: memory).count, 2)
            expectEqual(LocalData.mergeSamples(disk: [], memory: []).count, 0)
        }
        test("本地敏感文件权限收紧到 0600，缺失文件不报错") {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("tokentool-tests-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let login = dir.appendingPathComponent("qoder-login.json")
            try? Data("{}".utf8).write(to: login)
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: login.path)
            LocalData.tightenSensitivePermissions(in: dir)
            let perms = (try? FileManager.default.attributesOfItem(atPath: login.path)[.posixPermissions] as? NSNumber)?.intValue
            expectEqual(perms, 0o600)
            // 目录里没有敏感文件时静默跳过，不能抛错或崩溃。
            let empty = dir.appendingPathComponent("empty")
            try? FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
            LocalData.tightenSensitivePermissions(in: empty)
            check(FileManager.default.fileExists(atPath: empty.path), "空目录被误删")
        }
    }

    // MARK: CLI / URL Scheme

    static func runCLI() {
        test("命令行参数只认 --status / --help，普通启动不受影响") {
            expectEqual(TokenToolCommand.parse(["/Applications/TokenTool.app/Contents/MacOS/TokenTool"]), nil)
            expectEqual(TokenToolCommand.parse(["TokenTool", "--status"]), .status)
            expectEqual(TokenToolCommand.parse(["TokenTool", "--help"]), .help)
            expectEqual(TokenToolCommand.parse(["TokenTool", "-h"]), .help)
            expectEqual(TokenToolCommand.parse(["TokenTool", "--unknown"]), nil)
            expectContains(TokenToolCommand.usage, "--status")
            expectContains(TokenToolCommand.usage, "tokentool://refresh")
        }
        test("URL Scheme 解析 show / refresh，其它一律拒绝") {
            expectEqual(TokenToolURL.parse(URL(string: "tokentool://show")!), .show)
            expectEqual(TokenToolURL.parse(URL(string: "tokentool://refresh")!), .refresh)
            expectEqual(TokenToolURL.parse(URL(string: "tokentool://open")!), .show)
            expectEqual(TokenToolURL.parse(URL(string: "tokentool://settings")!), .settings)
            expectEqual(TokenToolURL.parse(URL(string: "tokentool://preferences")!), .settings)
            expectNil(TokenToolURL.parse(URL(string: "tokentool://quit")!))
            expectNil(TokenToolURL.parse(URL(string: "https://show")!))
            expectNil(TokenToolURL.parse(URL(string: "tokentool://")!))
        }
        test("--status JSON 含 schema、生成时间与各平台最新快照") {
            let cache = LocalData.decodeCache(data(
                #"{"version":2,"providers":{"qoder":{"ok":true,"remaining":1770,"total":2600,"remainingPercent":68.1,"updatedAt":1700},"codex":{"ok":true,"windows":[{"id":"w1","windowMinutes":300,"remainingPercent":58,"usedPercent":42,"resetsAt":1900}]}},"lastAt":{"qoder":1710}}"#
            ))!
            let text = StatusCLI.json(cache: cache, generatedAt: Date(timeIntervalSince1970: 1800))
            guard let payload = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                check(false, "输出不是合法 JSON：\(text)")
                return
            }
            expectEqual(payload["schema"] as? Int, StatusCLI.schemaVersion)
            expectEqual(payload["generatedAt"] as? Int, 1800)
            let providers = payload["providers"] as? [String: [String: Any]] ?? [:]
            // 注册表里每家都要出现（没缓存的给空对象），脚本不用猜键是否存在。
            expectEqual(providers.count, Providers.all.count)
            expectEqual(providers["qoder"]?["remaining"] as? Double, 1770)
            expectEqual(providers["qoder"]?["collectedAt"] as? Int, 1710)
            let windows = providers["codex"]?["windows"] as? [[String: Any]]
            expectEqual(windows?.first?["minutes"] as? Int, 300)
            expectEqual(windows?.first?["remainingPercent"] as? Double, 58)
            expectEqual(windows?.first?["resetsAt"] as? Int, 1900)
            check(providers["trae"] != nil, "没有缓存的平台也应输出占位键")
        }
    }

    // MARK: CSV 导出

    static func runExport() {
        test("表头与列结构保持不变") {
            let text = UsageExport.csv([:])
            expectEqual(
                text.split(separator: "\n").map(String.init)[0],
                "provider,timestamp,remaining,total,remaining_percent,"
                    + "window_minutes,window_remaining_percent,window_used_percent,resets_at"
            )
            expectEqual(text, "provider,timestamp,remaining,total,remaining_percent,"
                + "window_minutes,window_remaining_percent,window_used_percent,resets_at\n")
        }
        test("按注册表顺序导出，字典顺序不影响行序") {
            let samples: [UsageProvider: [UsageSample]] = [
                .codex: [UsageSample(
                    at: 1_700_000_000,
                    remaining: nil,
                    total: nil,
                    remainingPercent: 58,
                    windows: [WindowUsageSample(
                        minutes: 300,
                        remainingPercent: 58,
                        usedPercent: 42,
                        resetsAt: 1_700_001_800
                    )]
                )],
                .qoder: [UsageSample(
                    at: 1_700_000_000,
                    remaining: 1870,
                    total: 2600,
                    remainingPercent: 71.92,
                    windows: nil
                )],
            ]
            let rows = UsageExport.csv(samples).split(separator: "\n").map(String.init)
            expectEqual(rows.count, 3)
            check(rows[1].hasPrefix("qoder,"), "第二行应是 Qoder，实际「\(rows[1])」")
            expectContains(rows[1], "1870.00")
            expectContains(rows[1], "2600.00")
            check(rows[2].hasPrefix("codex,"), "第三行应是 Codex，实际「\(rows[2])」")
            expectContains(rows[2], ",300,58.00,42.00,")
        }
    }

    static func runMenuBar() {
        let credits = MenuBarMetric(
            letter: "Q",
            value: "1,870",
            compact: "1.9k",
            percent: "94%",
            today: "320",
            todayCompact: "320",
            fraction: 0.94,
            tint: Theme.qoder
        )
        let noToday = MenuBarMetric(
            letter: "C",
            value: "58%",
            compact: "58%",
            percent: "58%",
            today: nil,
            todayCompact: nil,
            fraction: 0.58,
            tint: Theme.codex
        )
        test("数字样式滚动到今日时加下降标识，没有今日数据的平台继续显示剩余") {
            expectEqual(MenuBarText.compose([credits, noToday], style: .classic, showsToday: false), "Q 1,870   C 58%")
            expectEqual(MenuBarText.compose([credits, noToday], style: .classic, showsToday: true), "Q ↓320    C 58%")
        }
        test("紧凑样式滚动时用缩写") {
            expectEqual(MenuBarText.compose([credits, noToday], style: .compact, showsToday: true), "Q↓320 C58%")
        }
        test("滚动两拍的整行宽度一致，菜单栏不会因切拍左右跳") {
            // 模拟菜单栏字体宽度：数字与逗号 6pt、箭头 10pt、空格 3pt。
            let widthOf: (String) -> CGFloat = { text in
                text.reduce(CGFloat(0)) { sum, ch in sum + (ch == "↓" ? 10 : ch == " " ? 3 : 6) }
            }
            let remaining = MenuBarText.compose([credits, noToday], style: .classic, showsToday: false, widthOf: widthOf)
            let today = MenuBarText.compose([credits, noToday], style: .classic, showsToday: true, widthOf: widthOf)
            // 补位空格落在字母与数值之间：`Q 1,870`(39pt) 和 `Q ↓320`(40pt) 各占同一格，
            // 差值只可能来自一个空格的取整，而不是原来 5pt 的整段位移。
            expectEqual(today, "Q ↓320    C 58%")
            check(abs(widthOf(today) - widthOf(remaining)) <= 3,
                  "两拍行宽相差 \(abs(widthOf(today) - widthOf(remaining)))pt，超过一个空格")
            // 差得多的时候左右各补一半：字母钉在组左端，数值居中，组宽仍等于「W 12,345」。
            let wide = MenuBarMetric(
                letter: "W",
                value: "12,345",
                compact: "12.3k",
                percent: "50%",
                today: "3",
                todayCompact: "3",
                fraction: 0.5,
                tint: Theme.qoder
            )
            expectEqual(
                MenuBarText.compose([wide], style: .classic, showsToday: true, widthOf: widthOf),
                "W" + String(repeating: " ", count: 4) + "↓3" + String(repeating: " ", count: 4)
            )
        }
        test("条形样式不参与滚动，仍是剩余比例") {
            expectEqual(MenuBarText.compose([credits, noToday], style: .bars, showsToday: true), "94% 58%")
        }
        test("kern 补零头后两拍实测宽度逐像素一致") {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: NSFont.Weight.semibold)
            func width(_ text: NSAttributedString) -> CGFloat { text.size().width }
            let wide = MenuBarMetric(
                letter: "W",
                value: "12,345",
                compact: "12.3k",
                percent: "50%",
                today: "3",
                todayCompact: "3",
                fraction: 0.5,
                tint: Theme.qoder
            )
            for style in [MenuBarStyle.classic, .compact] {
                let remaining = MenuBarText.compose([credits, wide, noToday], style: style, showsToday: false, font: font)
                let today = MenuBarText.compose([credits, wide, noToday], style: style, showsToday: true, font: font)
                let gap = abs(width(today) - width(remaining))
                check(gap < 0.05, "\(style) 两拍实测宽度相差 \(gap)pt，补零头没有补齐")
                // 末段与其余段一样在槽内居中，整串以零宽、非空白的 U+200B 收尾守卫结束：
                // 它挡住尾随空格被 NSStatusBarButton 裁掉，又保证两拍按钮宽度逐像素一致、切换不抖。
                check(remaining.string.last == "\u{200B}", "\(style) 剩余拍缺少零宽收尾守卫")
                check(today.string.last == "\u{200B}", "\(style) 今日拍缺少零宽收尾守卫")
            }
        }
        test("末段今日值更窄时也在槽内居中") {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: NSFont.Weight.semibold)
            func width(_ s: NSAttributedString) -> CGFloat { s.size().width }
            // 单独一家、且它是末段：今日「↓3」远窄于剩余「12,345」，居中应让数值两侧补位相近。
            let only = MenuBarMetric(
                letter: "T",
                value: "12,345",
                compact: "12.3k",
                percent: "50%",
                today: "3",
                todayCompact: "3",
                fraction: 0.5,
                tint: Theme.trae
            )
            let remaining = MenuBarText.compose([only], style: .classic, showsToday: false, font: font)
            let today = MenuBarText.compose([only], style: .classic, showsToday: true, font: font)
            // 两拍整串等宽（槽宽由较宽的剩余拍定死），今日拍把多出来的补位左右平分 → 数值居中。
            check(abs(width(today) - width(remaining)) < 0.05, "末段两拍宽度不等：\(width(remaining)) vs \(width(today))")
            // 今日拍在 "T " 之后、"↓3" 之前应有一段左补位（居中而非右对齐的零左补位）。
            let head = today.string.dropFirst(2).prefix { $0 == " " }.count
            check(head >= 1, "末段今日值左补位为 \(head)，仍是右对齐未居中")
        }
        test("全部平台算不出今日消耗时滚动不改变文案") {
            let metrics = [credits, noToday].map {
                MenuBarMetric(
                    letter: $0.letter,
                    value: $0.value,
                    compact: $0.compact,
                    percent: $0.percent,
                    today: nil,
                    todayCompact: nil,
                    fraction: $0.fraction,
                    tint: $0.tint
                )
            }
            expectEqual(MenuBarText.compose(metrics, style: .classic, showsToday: true), "Q 1,870   C 58%")
        }
        test("没有可见平台时显示占位文案") {
            expectEqual(MenuBarText.compose([], style: .classic, showsToday: true), "AI")
        }
        test("今日消耗不足 1% 保留小数，避免显示成 0%") {
            expectEqual(Format.percentDetailed(0.4), "0.4%")
            expectEqual(Format.percentDetailed(9.96), "10.0%")
            expectEqual(Format.percentDetailed(42), "42%")
            expectEqual(Format.percentDetailed(nil), "--")
        }
    }

    // MARK: 升级：安装包挑选、校验值解析与自动替换门槛

    static func runUpdate() {
        func remoteAsset(_ name: String, scheme: String = "https") -> UpdateRelease.Asset {
            UpdateRelease.Asset(
                name: name,
                url: URL(string: "\(scheme)://github.com/pumf/token_tool/releases/download/v9.9.9/\(name)")!
            )
        }
        let dmg = "TokenTool-9.9.9.dmg"
        let arm64DMG = "TokenTool-9.9.9-arm64.dmg"
        let x86DMG = "TokenTool-9.9.9-x86_64.dmg"
        let arm64ZIP = "TokenTool-9.9.9-arm64.zip"
        let release = UpdateRelease(
            version: "9.9.9",
            tag: "v9.9.9",
            pageURL: URL(string: "https://github.com/pumf/token_tool/releases/tag/v9.9.9")!,
            notes: "\(arm64ZIP) 的校验值 \(String(repeating: "c", count: 64))",
            assets: [dmg, arm64DMG, x86DMG, "TokenTool-9.9.9.zip", arm64ZIP].map { remoteAsset($0) },
            checksums: UpdateRelease.checksums(fromSHA256SUMS: """
                \(String(repeating: "a", count: 64))  \(dmg)
                \(String(repeating: "b", count: 64)) *\(arm64DMG)
                short \(arm64ZIP)
                """)
        )

        test("按当前芯片挑对应的 DMG") {
            expectEqual(release.installerURL(for: "arm64")?.lastPathComponent, arm64DMG)
            expectEqual(release.installerURL(for: "x86_64")?.lastPathComponent, x86DMG)
        }
        test("缺芯片专属包时退回通用包，而不是抓错另一颗芯片") {
            let legacy = UpdateRelease(version: "9.9.9", tag: "v9.9.9", pageURL: release.pageURL, notes: "",
                                       assets: [remoteAsset(dmg), remoteAsset(x86DMG), remoteAsset("TokenTool-9.9.9.zip")])
            expectEqual(legacy.installerURL(for: "arm64")?.lastPathComponent, dmg)
        }
        test("ZIP 与明文清单都不会被当成安装包") {
            let tricky = UpdateRelease(version: "9.9.9", tag: "v9.9.9", pageURL: release.pageURL, notes: "",
                                       assets: [remoteAsset("TokenTool-9.9.9.zip"), remoteAsset("SHA256SUMS")])
            expectNil(tricky.installerURL(for: "arm64"))
        }
        test("SHA256SUMS 键统一小写，兼容二进制标记与残行") {
            expectEqual(release.checksums.count, 2)
            expectEqual(release.checksum(for: arm64DMG), String(repeating: "b", count: 64))
            expectEqual(release.checksum(for: dmg.lowercased()), String(repeating: "a", count: 64))
            expectNil(release.checksum(for: "TokenTool-9.9.9.zip"))
        }
        test("发布说明里的明文校验值不再被采信（未签名，谁都能改）") {
            expectNil(release.checksum(for: arm64ZIP))
        }
        test("Ed25519：验签通过，篡改清单 / 换密钥 / 坏签名都被拒") {
            let key = Curve25519.Signing.PrivateKey()
            let pub = key.publicKey.rawRepresentation.base64EncodedString()
            let manifest = Data("\(String(repeating: "a", count: 64))  TokenTool-9.9.9.dmg\n".utf8)
            let signature = (try? key.signature(for: manifest))?.base64EncodedString() ?? ""
            check(!signature.isEmpty, "测试签名生成失败")
            check(
                UpdateSigning.verify(manifest: manifest, signatureBase64: signature, publicKeyBase64: pub),
                "合法签名没通过验签"
            )
            check(
                UpdateSigning.verify(
                    manifest: manifest,
                    signatureBase64: signature + "\n",
                    publicKeyBase64: pub
                ),
                "带尾换行的签名文件应被接受"
            )
            var tampered = manifest
            tampered.append(Data("extra\n".utf8))
            check(
                !UpdateSigning.verify(manifest: tampered, signatureBase64: signature, publicKeyBase64: pub),
                "清单被追加内容仍通过验签"
            )
            let other = Curve25519.Signing.PrivateKey()
            check(
                !UpdateSigning.verify(
                    manifest: manifest,
                    signatureBase64: signature,
                    publicKeyBase64: other.publicKey.rawRepresentation.base64EncodedString()
                ),
                "换一把公钥仍通过验签"
            )
            check(
                !UpdateSigning.verify(manifest: manifest, signatureBase64: "not-base64!!", publicKeyBase64: pub),
                "坏签名 base64 仍通过验签"
            )
            check(
                !UpdateSigning.verify(
                    manifest: manifest,
                    signatureBase64: Data([1, 2, 3]).base64EncodedString(),
                    publicKeyBase64: pub
                ),
                "长度不对的签名仍通过验签"
            )
            // 内置发布公钥必须是合法的 32 字节 Ed25519 公钥（写错一个字符会让所有更新失去自动安装）。
            let embedded = Data(base64Encoded: UpdateSigning.publicKeyBase64)
            check(embedded?.count == 32, "内置更新公钥不是 32 字节")
            check(
                embedded.flatMap { try? Curve25519.Signing.PublicKey(rawRepresentation: $0) } != nil,
                "内置更新公钥无法解析"
            )
        }
        test("Release 页面的相对链接补全成 github.com，非 https 直接丢弃") {
            let html = """
                <a href="/pumf/token_tool/releases/download/v9.9.9/\(dmg)">\(dmg)</a>
                <a href="/pumf/token_tool/releases/download/v9.9.9/SHA256SUMS">SHA256SUMS</a>
                <a href="https://github.com/pumf/token_tool/releases/download/v9.9.9/\(arm64DMG)">\(arm64DMG)</a>
                <a href="http://example.com/releases/download/v9.9.9/TokenTool-9.9.9.dmg">明文下载</a>
                <a href="/pumf/token_tool/releases/expanded_assets/v9.9.9">本 releases 页面</a>
                """
            let parsed = UpdateRelease.assets(fromExpandedHTML: html, tag: "v9.9.9")
            // 清单本身也是 release 资产，会一起枚举到；挑安装包时只认 .dmg。
            expectEqual(parsed.map(\.name), [dmg, "SHA256SUMS", arm64DMG])
            check(parsed.allSatisfy { $0.url.scheme == "https" }, "解析出了非 https 的地址")
            check(parsed.allSatisfy { $0.url.host == "github.com" }, "相对链接没有补全成 github.com")
            expectEqual(
                UpdateRelease(version: "9.9.9", tag: "v9.9.9", pageURL: release.pageURL, notes: "", assets: parsed)
                    .installerURL(for: "arm64")?.lastPathComponent,
                arm64DMG
            )
        }
        test("只有已校验且跑在 /Applications 才自动替换") {
            let installed = URL(fileURLWithPath: "/Applications/TokenTool.app")
            check(UpdateInstaller.canInstall(bundleURL: installed, verified: true), "正式安装 + 已校验应允许自动替换")
            check(!UpdateInstaller.canInstall(bundleURL: installed, verified: false), "没有校验值不能自动替换")
            check(
                !UpdateInstaller.canInstall(
                    bundleURL: URL(fileURLWithPath: "/Users/dev/Project/token_tool/build/TokenTool.app"),
                    verified: true
                ),
                "开发实例不能覆盖自己的 build 目录"
            )
            check(
                !UpdateInstaller.canInstall(bundleURL: URL(fileURLWithPath: "/Applications/Other.app"), verified: true),
                "只认 TokenTool.app"
            )
        }
        test("版本号按数字段比较，补齐缺失的尾段") {
            check(UpdateVersion.isNewer("1.7.0", than: "1.6.9"), "1.7.0 应比 1.6.9 新")
            check(UpdateVersion.isNewer("1.10.0", than: "1.9.0"), "按字典序会误判 1.10 更旧")
            check(UpdateVersion.isNewer("1.7.1", than: "1.7"), "缺省尾段按 0 补齐")
            check(!UpdateVersion.isNewer("1.7", than: "1.7.0"), "1.7 与 1.7.0 视为同一个版本")
            check(!UpdateVersion.isNewer("v1.6.5", than: "1.6.5"), "同一个版本不算新版")
            check(!UpdateVersion.isNewer("1.6.5", than: "1.7.0"), "旧版本不算新版")
        }
    }

    // MARK: 诊断日志脱敏

    static func runDiagnostics() {
        test("凭据类关键词后面的值被打码") {
            check(Diagnostics.sanitize("qoder token: abcdef123456").contains("<redacted>"), "token 冒号形式没打码")
            check(Diagnostics.sanitize("refresh_token=abcdefghijklmnop").contains("<redacted>"), "等号形式没打码")
            check(Diagnostics.sanitize("authorization Bearer abcdef123456").contains("<redacted>"), "Bearer 头没打码")
            check(!Diagnostics.sanitize("authorization Bearer abcdef123456").contains("abcdef123456"), "Bearer 后面的凭据残留")
            check(Diagnostics.sanitize("WBIPC 返回 code: -32001").contains("<redacted>"), "错误码没打码")
            check(Diagnostics.sanitize("https://x.com/cb?code=abc12345&state=1").contains("<redacted>"), "查询参数没打码")
            check(!Diagnostics.sanitize("https://x.com/cb?code=abc12345&state=1").contains("abc12345"), "查询参数残留原文")
        }
        test("长随机串一律打码") {
            let leaked = Diagnostics.sanitize("异常输出 \(String(repeating: "K", count: 40)) 已丢弃")
            check(leaked.contains("<redacted>"), "40 位串没打码")
            check(!leaked.contains(String(repeating: "K", count: 40)), "长串残留原文")
        }
        test("中文文案与产品名不被误伤") {
            // 「Claude Code 数据不可用」这类句子必须原样留在日志里，否则排查时读不懂。
            let message = "Claude Code 数据不可用：Claude Code 按 API 计费，没有订阅额度窗口"
            expectEqual(Diagnostics.sanitize(message), message)
            let hotKey = "⌥⇧T 注册失败（-17368），组合键可能被其他应用占用"
            expectEqual(Diagnostics.sanitize(hotKey), hotKey)
            let http = "GitHub 返回 HTTP 403"
            expectEqual(Diagnostics.sanitize(http), http)
        }
        test("采集退避：指数增长并封顶 15 分钟，首次失败用基准间隔") {
            expectEqual(CollectorBackoff.delay(base: 60, failures: 1), 60)
            expectEqual(CollectorBackoff.delay(base: 60, failures: 2), 120)
            expectEqual(CollectorBackoff.delay(base: 60, failures: 3), 240)
            expectEqual(CollectorBackoff.delay(base: 60, failures: 4), 480)
            expectEqual(CollectorBackoff.delay(base: 60, failures: 5), 900)
            expectEqual(CollectorBackoff.delay(base: 60, failures: 9), 900)
            expectEqual(CollectorBackoff.delay(base: 60, failures: 0), 60)
            let now = Date(timeIntervalSince1970: 1000)
            check(CollectorBackoff.canRetry(now: now, retryAt: nil), "没有退避记录时应放行")
            check(CollectorBackoff.canRetry(now: now, retryAt: now.addingTimeInterval(-1)), "到期应放行")
            check(!CollectorBackoff.canRetry(now: now, retryAt: now.addingTimeInterval(1)), "未到期不该放行")
        }
        test("更新检查：仅发现新版本才拉签名清单，自动检查 30 秒冷却") {
            check(UpdateCheckPolicy.needsChecksums(candidate: "9.9.9", current: "1.8.14"), "新版本应拉清单")
            check(!UpdateCheckPolicy.needsChecksums(candidate: "1.8.14", current: "1.8.14"), "已是最新不该拉清单")
            check(!UpdateCheckPolicy.needsChecksums(candidate: "1.8.13", current: "1.8.14"), "旧版本不该拉清单")
            let now = Date(timeIntervalSince1970: 10_000)
            check(!UpdateCheckPolicy.shouldSkipAutomaticCheck(lastAttemptAt: nil, now: now), "首次检查不该跳过")
            check(
                UpdateCheckPolicy.shouldSkipAutomaticCheck(lastAttemptAt: now.addingTimeInterval(-5), now: now),
                "冷却期内重复触发应跳过"
            )
            check(
                !UpdateCheckPolicy.shouldSkipAutomaticCheck(lastAttemptAt: now.addingTimeInterval(-31), now: now),
                "冷却期外应允许检查"
            )
        }
        test("超长详情截断到 220 字以内") {
            check(Diagnostics.sanitize(String(repeating: "说", count: 400)).count <= 220, "详情没有截断")
        }
        test("诊断摘要带版本、通道状态与日志，且逐行脱敏") {
            let summary = Diagnostics.summary(
                appVersion: "1.8.14",
                build: "38",
                system: "macOS Version 15.2",
                providers: [
                    "Qoder：正常，数据时间 10:45",
                    "Trae：失败（token: abcdef123456 已过期）",
                ],
                logTail: ["2026-12-15 10:45:54 hotkey ⌥⇧T 全局快捷键已注册"],
                generatedAt: Date(timeIntervalSince1970: 0)
            )
            expectContains(summary, "1.8.14（build 38）")
            expectContains(summary, "macOS Version 15.2")
            expectContains(summary, "Qoder：正常，数据时间 10:45")
            expectContains(summary, "hotkey ⌥⇧T 全局快捷键已注册")
            check(!summary.contains("abcdef123456"), "摘要里残留了凭据原文")
            check(summary.contains("<redacted>"), "摘要里的凭据没打码")
            // 行数不被合并：每行一条，便于直接贴进 issue。
            check(summary.components(separatedBy: "\n").count >= 8, "摘要被压成了少数几行")
        }
        test("诊断摘要允许没有通道与日志") {
            let summary = Diagnostics.summary(
                appVersion: "0.0.0", build: "0", system: "macOS", providers: [], logTail: []
            )
            expectContains(summary, "（无）")
            expectContains(summary, "（暂无）")
        }
    }

    private static func data(_ text: String) -> Data {
        Data(text.utf8)
    }
}
