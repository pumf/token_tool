import Foundation

enum UsageProvider: String, Sendable, CaseIterable {
    case qoder
    case workbuddy
    case codex
    case claude
    case trae

    // 显示名、图标、颜色等静态信息见 Providers.swift 的注册表。
}

struct UsageWindow: Sendable {
    let minutes: Int
    let remainingPercent: Double
    let usedPercent: Double
    let resetsAt: Int?
}

struct UsageInput: Sendable {
    let remaining: Double?
    let total: Double?
    let remainingPercent: Double?
    /// Provider 直接上报的今日消耗绝对值（如 Trae API 的 consumed_amount）。
    /// 有这个值时优先用它算今日消耗，不再从 history 差分。
    let consumed: Double?
    let windows: [UsageWindow]

    init(remaining: Double?, total: Double?, remainingPercent: Double?, consumed: Double? = nil, windows: [UsageWindow]) {
        self.remaining = remaining
        self.total = total
        self.remainingPercent = remainingPercent
        self.consumed = consumed
        self.windows = windows
    }
}

struct WindowUsageSample: Codable, Sendable {
    let minutes: Int
    let remainingPercent: Double
    let usedPercent: Double
    let resetsAt: Int?
}

struct UsageSample: Codable, Sendable {
    let at: Int
    let remaining: Double?
    let total: Double?
    let remainingPercent: Double?
    let windows: [WindowUsageSample]?
}

struct WindowProjection: Sendable {
    let minutes: Int
    let remainingPercent: Double
    let ratePerHour: Double
    let exhaustAt: Date
    let resetsAt: Date?

    var exhaustsBeforeReset: Bool {
        guard let resetsAt else { return false }
        return exhaustAt < resetsAt.addingTimeInterval(-60)
    }
}

struct UsageForecast: Sendable {
    let values: [Double]
    let text: String
    let help: String
    let warning: Bool
    let remainingPercent: Double?
    let ratePerHour: Double?
    let windows: [WindowProjection]
}

struct UsageInsight: Sendable {
    let todayConsumed: Double?
    /// 昨天一整天（昨天 00:00 到今天 00:00）的消耗，用来判断今天用得多不多；昨天没采满时为 nil。
    let yesterdayConsumed: Double?
    let dailyAverage: Double?
    let netDailyAverage: Double?
    let observedDays: Int
    let isPercent: Bool
}

/// 月度预算前瞻结果（见 `UsageAnalytics.monthlyProjection`）。
struct MonthlyProjection: Sendable, Equatable {
    let monthToDate: Double
    let projectedMonthEnd: Double
    let budget: Int
    let daysInMonth: Int
    let dayOfMonth: Int
    let overBudget: Bool
}

struct WeeklyUsage: Sendable {
    /// 本周至今的消耗（额度或百分点）；领取/重置带来的增加不计入，跨周那一对按时间比例拆分。
    let thisWeek: Double?
    /// 上周消耗；上周完全没有采样覆盖时为 nil。周总量按端点差值折算，采样间隙不影响总数，
    /// 因此不像「昨日参照」那样要求高采样覆盖率。
    let lastWeek: Double?
    let isPercent: Bool
    let weekStart: Date
    let weekEnd: Date
}

enum UsageAnalytics {
    static let historyRetentionDays = 90
    static let chartDays = 7
    static let sampleInterval: TimeInterval = 300
    static let maxSamplesPerProvider = 26000
    static let defaultLowThreshold = 20.0
    static let lowRecoveryGap = 5.0
    static let lowCooldown: TimeInterval = 12 * 3600
    /// 新提醒出现后菜单栏闪动的时长。
    static let attentionBlinkDuration: TimeInterval = 60
    static let attentionBlinkInterval: TimeInterval = 0.6
    /// 菜单栏在剩余量与今日消耗之间滚动的间隔。
    static let menuBarRollInterval: TimeInterval = 5
    static let rampCooldown: TimeInterval = 6 * 3600
    static let rateWindow: TimeInterval = 3600
    static let minimumRateSpan: TimeInterval = 240
    static let rampShortWindow: TimeInterval = 900
    static let rampBaselineStart: TimeInterval = 4500
    static let rampRatio = 2.5
    static let rampMinimumRate = 1.5
    static let minimumInsightSpan: TimeInterval = 6 * 3600
    /// 每小时百分点低于该值视为「无明显消耗」（约 0.5%/天）。
    static let minimumForecastRate = 0.02
    /// 达到这个时长的窗口按日均口径估算，而不是近 1 小时速率。
    static let minutesPerDay = 1440

    private static let jumpThreshold = 0.75
    private static let day: TimeInterval = 86400

    static func currentPercent(provider: UsageProvider, input: UsageInput) -> Double? {
        switch provider.quotaKind {
        case .credits:
            if let percent = input.remainingPercent, percent.isFinite {
                return clamp(percent)
            }
            guard let remaining = input.remaining,
                  let total = input.total,
                  total > 0,
                  remaining.isFinite else { return nil }
            return clamp(remaining * 100 / total)
        case .percentWindow:
            return lowestWindow(of: input)?.remainingPercent
        }
    }

    static func lowestWindow(of input: UsageInput) -> UsageWindow? {
        input.windows.min { $0.remainingPercent < $1.remainingPercent }
    }

    static func sample(
        provider: UsageProvider,
        input: UsageInput,
        at date: Date = Date()
    ) -> UsageSample? {
        let windows = input.windows.map {
            WindowUsageSample(
                minutes: $0.minutes,
                remainingPercent: $0.remainingPercent,
                usedPercent: $0.usedPercent,
                resetsAt: $0.resetsAt
            )
        }
        let percent: Double?
        if provider.quotaKind == .percentWindow {
            percent = input.windows.first?.remainingPercent
        } else {
            percent = currentPercent(provider: provider, input: input)
        }
        // Trae 只有余额没有总额度，percent 恒为 nil：这类样本仍要入库，否则这家永远没有历史。
        guard percent != nil || !windows.isEmpty || input.remaining != nil else { return nil }
        return UsageSample(
            at: Int(date.timeIntervalSince1970),
            remaining: provider.isPercent ? nil : input.remaining,
            total: provider.isPercent ? nil : input.total,
            remainingPercent: percent,
            windows: windows.isEmpty ? nil : windows
        )
    }

    static func prune(_ samples: [UsageSample], now: Date = Date()) -> [UsageSample] {
        let cutoff = now.timeIntervalSince1970 - TimeInterval(historyRetentionDays) * day
        var result = samples
            .filter { Double($0.at) >= cutoff }
            .sorted { $0.at < $1.at }
        if result.count > maxSamplesPerProvider {
            result = Array(result.suffix(maxSamplesPerProvider))
        }
        return result
    }

    static func forecast(
        provider: UsageProvider,
        input: UsageInput,
        samples: [UsageSample],
        now: Date = Date(),
        lowThreshold: Double = defaultLowThreshold
    ) -> UsageForecast? {
        switch provider.quotaKind {
        case .credits:
            return creditForecast(
                provider: provider,
                input: input,
                samples: samples,
                now: now,
                lowThreshold: lowThreshold
            )
        case .percentWindow:
            return windowForecast(
                input: input,
                samples: samples,
                now: now,
                lowThreshold: lowThreshold
            )
        }
    }

    /// 剔除采样垃圾值，返回应保留的下标。差分前必须先剔除，否则假跌计入消耗、
    /// 假涨后的回吐也计入消耗，昨日/本周用量会被撑爆。
    /// - 假跌：连续若干拍跌破基线一半、随后又弹回九成以上 → 整段丢弃（页面重载
    ///   间隙兜底探针抓错的旧形态）；
    /// - 假涨：连续若干拍涨到基线 5 倍以上、随后又落回基线 1.5 倍以内 → 整段丢弃
    ///   （credits 采集层曾把页面文本里其他大数字误当余额，产生 7 位假值）。真实
    ///   的大额领取不受影响：48 拍（约 4 小时）内落不回基线附近就算真实，照常收下。
    static func glitchFreeIndices(_ values: [Double]) -> IndexSet {
        guard values.count >= 3 else { return IndexSet(values.indices) }
        var keep = IndexSet()
        var index = 0
        while index < values.count {
            let baseline = keep.last.map { values[$0] } ?? values[index]
            let value = values[index]
            if value < baseline * 0.5 {
                var end = index
                while end < values.count, values[end] < baseline * 0.5 { end += 1 }
                if end < values.count, values[end] > baseline * 0.9 {
                    index = end
                    continue
                }
            } else if value > baseline * 5 {
                var end = index
                while end < values.count,
                      values[end] > baseline * 1.5,
                      end - index < 48 {
                    end += 1
                }
                if end < values.count,
                   values[end] <= baseline * 1.5,
                   end - index < 48 {
                    index = end
                    continue
                }
            }
            keep.insert(index)
            index += 1
        }
        return keep
    }

    private static func dropGlitches<T>(_ points: [T], value: (T) -> Double) -> [T] {
        let keep = glitchFreeIndices(points.map(value))
        guard keep.count != points.count else { return points }
        return points.enumerated().filter { keep.contains($0.offset) }.map(\.element)
    }

    static func insight(
        provider: UsageProvider,
        input: UsageInput,
        samples: [UsageSample],
        now: Date = Date()
    ) -> UsageInsight? {
        let nowTs = now.timeIntervalSince1970
        let windowStart = nowTs - TimeInterval(chartDays) * day
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: now).timeIntervalSince1970
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        let yesterdayStart = calendar.startOfDay(for: yesterday).timeIntervalSince1970

        var points: [(at: Double, value: Double, total: Double?, reset: Int?)] = []
        switch provider.quotaKind {
        case .credits:
            for sample in samples {
                guard Double(sample.at) >= windowStart, let remaining = sample.remaining else { continue }
                points.append((Double(sample.at), remaining, sample.total, nil))
            }
        case .percentWindow:
            guard let primary = input.windows.first else { return nil }
            for sample in samples {
                guard Double(sample.at) >= windowStart,
                      let item = sample.windows?.first(where: { $0.minutes == primary.minutes }) else { continue }
                if let currentReset = primary.resetsAt,
                   let sampleReset = item.resetsAt,
                   currentReset != sampleReset {
                    continue
                }
                points.append((Double(sample.at), item.remainingPercent, nil, item.resetsAt))
            }
        }
        points.sort { $0.at < $1.at }
        points = dropGlitches(points) { $0.value }

        // credits 类 provider（Trae 等）如果直接上报了今日消耗绝对值，
        // 直接用它当今日消耗——不依赖 history 差分，避免样本不足时不准。
        let providerTodayConsumed = (provider.quotaKind == .credits) ? input.consumed : nil

        guard points.count >= 2, let first = points.first, let last = points.last else {
            // 样本不够但 provider 给了 consumed，照样返回 todayConsumed
            if let value = providerTodayConsumed {
                return UsageInsight(
                    todayConsumed: value,
                    yesterdayConsumed: nil,
                    dailyAverage: nil,
                    netDailyAverage: nil,
                    observedDays: 0,
                    isPercent: provider.isPercent
                )
            }
            return nil
        }

        var totalConsumed: Double = 0
        var totalReclaimed: Double = 0
        var todayConsumed: Double = 0
        var hasTodayPair = false
        var yesterdayConsumed: Double = 0
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let span = current.at - previous.at
            guard span > 0 else { continue }
            if let previousTotal = previous.total,
               let currentTotal = current.total,
               abs(previousTotal - currentTotal) > 0.5 {
                continue
            }
            if provider.isPercent,
               let previousReset = previous.reset,
               let currentReset = current.reset,
               previousReset != currentReset {
                continue
            }
            let consumed = previous.value - current.value
            let endsToday = current.at >= todayStart
            if endsToday { hasTodayPair = true }
            // 与昨天整天有交集的这一对：按交集占比折算昨日消耗；跨零点那一对剩下的那半归今日，
            // 交集为 0 的对不算昨天。
            let yesterdayOverlap = min(current.at, todayStart) - max(previous.at, yesterdayStart)
            if yesterdayOverlap > 0, consumed > 0 {
                yesterdayConsumed += consumed * (yesterdayOverlap / span)
            }
            if consumed > 0 {
                totalConsumed += consumed
                guard endsToday else { continue }
                if previous.at < todayStart {
                    todayConsumed += consumed * min(1, (current.at - todayStart) / span)
                } else {
                    todayConsumed += consumed
                }
            } else if consumed < 0, !provider.isPercent {
                totalReclaimed -= consumed
            }
        }

        let observedDays = min(chartDays, max(1, Int(ceil((last.at - first.at) / day))))
        let hasSpan = last.at - first.at >= minimumInsightSpan
        let dailyAverage = hasSpan ? totalConsumed / Double(observedDays) : nil
        let netDailyAverage = hasSpan
            ? (totalConsumed - totalReclaimed) / Double(observedDays)
            : nil
        // 昨日参照的采信条件：昨天只要落在 [yesterdayStart, todayStart) 的采样点有首尾两个
        // （≥2），就认为这两天把昨天夹住了、差分可信。不再要求按时间覆盖率采满——常规「白天开、
        // 夜里关」的笔记本昨天只有白天有样本，旧覆盖率门槛会误伤成「无昨日参照」。只有昨天不足
        // 两个点（刚装机、长期合盖、整天没采到）才不给参照。
        let yesterdayPoints = points.filter { $0.at >= yesterdayStart && $0.at < todayStart }.count
        let hasYesterday = yesterdayPoints >= 2

        // credits 类 provider 给了 consumed 时，覆盖差分算出来的 todayConsumed。
        // dailyAverage/netDailyAverage 这类长期指标仍走 history 差分（provider 只给今日消耗）。
        let finalToday = providerTodayConsumed ?? (hasTodayPair ? todayConsumed : nil)

        return UsageInsight(
            todayConsumed: finalToday,
            yesterdayConsumed: hasYesterday ? yesterdayConsumed : nil,
            dailyAverage: dailyAverage,
            netDailyAverage: netDailyAverage,
            observedDays: observedDays,
            isPercent: provider.isPercent
        )
    }

    /// 本周与上周的消耗对比。与 insight 同一套口径：只累计剩余量的下降，套餐总量变化整对跳过；
    /// 窗口制跨重置周期的对也跳过，但一周内多个周期的消耗会累加（今日消耗只看当前周期）。
    static func weekly(
        provider: UsageProvider,
        input: UsageInput,
        samples: [UsageSample],
        now: Date = Date()
    ) -> WeeklyUsage? {
        let calendar = Calendar.current
        guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
              let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart),
              let lastWeekStart = calendar.date(byAdding: .day, value: -7, to: weekStart) else { return nil }
        let thisStart = weekStart.timeIntervalSince1970
        let thisEnd = weekEnd.timeIntervalSince1970
        let lastStart = lastWeekStart.timeIntervalSince1970

        var points: [(at: Double, value: Double, total: Double?, reset: Int?)] = []
        switch provider.quotaKind {
        case .credits:
            for sample in samples {
                guard Double(sample.at) >= lastStart, let remaining = sample.remaining else { continue }
                points.append((Double(sample.at), remaining, sample.total, nil))
            }
        case .percentWindow:
            guard let primary = input.windows.first else { return nil }
            for sample in samples {
                guard Double(sample.at) >= lastStart,
                      let item = sample.windows?.first(where: { $0.minutes == primary.minutes }) else { continue }
                points.append((Double(sample.at), item.remainingPercent, nil, item.resetsAt))
            }
        }
        points.sort { $0.at < $1.at }
        points = dropGlitches(points) { $0.value }
        guard points.count >= 2 else { return nil }

        var thisWeek = 0.0
        var lastWeek = 0.0
        var hasThisWeekPair = false
        var lastWeekCovered = 0.0
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            let span = current.at - previous.at
            guard span > 0 else { continue }
            if let previousTotal = previous.total,
               let currentTotal = current.total,
               abs(previousTotal - currentTotal) > 0.5 {
                continue
            }
            if provider.isPercent,
               let previousReset = previous.reset,
               let currentReset = current.reset,
               previousReset != currentReset {
                continue
            }
            let consumed = previous.value - current.value
            let thisOverlap = min(current.at, thisEnd) - max(previous.at, thisStart)
            if thisOverlap > 0 {
                hasThisWeekPair = true
                if consumed > 0 { thisWeek += consumed * (thisOverlap / span) }
            }
            let lastOverlap = min(current.at, thisStart) - max(previous.at, lastStart)
            if lastOverlap > 0 {
                lastWeekCovered += lastOverlap
                if consumed > 0 { lastWeek += consumed * (lastOverlap / span) }
            }
        }

        return WeeklyUsage(
            thisWeek: hasThisWeekPair ? thisWeek : nil,
            lastWeek: lastWeekCovered > 0 ? lastWeek : nil,
            isPercent: provider.isPercent,
            weekStart: weekStart,
            weekEnd: weekEnd
        )
    }

    /// 本月至今的消耗（额度或百分点），口径与 weekly 相同：只累计下降，套餐总量变化整对跳过，
    /// 窗口制跨重置周期的对也跳过。额度制平台用于月度预算告警；本月样本不足两个时为 nil。
    static func monthConsumed(
        provider: UsageProvider,
        input: UsageInput,
        samples: [UsageSample],
        now: Date = Date()
    ) -> Double? {
        guard let monthStart = Calendar.current.dateInterval(of: .month, for: now)?.start else { return nil }
        let start = monthStart.timeIntervalSince1970
        let nowTs = now.timeIntervalSince1970
        var points: [(at: Double, value: Double, total: Double?, reset: Int?)] = []
        switch provider.quotaKind {
        case .credits:
            for sample in samples {
                guard Double(sample.at) >= start, Double(sample.at) <= nowTs,
                      let remaining = sample.remaining else { continue }
                points.append((Double(sample.at), remaining, sample.total, nil))
            }
        case .percentWindow:
            guard let primary = input.windows.first else { return nil }
            for sample in samples {
                guard Double(sample.at) >= start, Double(sample.at) <= nowTs,
                      let item = sample.windows?.first(where: { $0.minutes == primary.minutes }) else { continue }
                points.append((Double(sample.at), item.remainingPercent, nil, item.resetsAt))
            }
        }
        points.sort { $0.at < $1.at }
        points = dropGlitches(points) { $0.value }
        guard points.count >= 2 else { return nil }
        var consumed = 0.0
        for index in 1..<points.count {
            let previous = points[index - 1]
            let current = points[index]
            guard current.at - previous.at > 0 else { continue }
            if let previousTotal = previous.total,
               let currentTotal = current.total,
               abs(previousTotal - currentTotal) > 0.5 {
                continue
            }
            if provider.isPercent,
               let previousReset = previous.reset,
               let currentReset = current.reset,
               previousReset != currentReset {
                continue
            }
            let delta = previous.value - current.value
            if delta > 0 { consumed += delta }
        }
        return consumed
    }

    /// 月度预算前瞻：按今日为止的日均外推整月消耗，判断预计是否超出预算。
    /// 口径与月度预算告警一致（只算净消耗，领取/重置不计），只对额度制平台有意义。
    static func monthlyProjection(
        provider: UsageProvider,
        input: UsageInput,
        samples: [UsageSample],
        now: Date = Date(),
        budget: Int
    ) -> MonthlyProjection? {
        guard budget > 0, provider.quotaKind == .credits else { return nil }
        guard let monthToDate = monthConsumed(provider: provider, input: input, samples: samples, now: now) else {
            return nil
        }
        let calendar = Calendar.current
        guard let daysRange = calendar.range(of: .day, in: .month, for: now) else { return nil }
        let daysInMonth = daysRange.count
        let dayOfMonth = max(calendar.component(.day, from: now), 1)
        let projected = monthToDate / Double(dayOfMonth) * Double(daysInMonth)
        return MonthlyProjection(
            monthToDate: monthToDate,
            projectedMonthEnd: projected,
            budget: budget,
            daysInMonth: daysInMonth,
            dayOfMonth: dayOfMonth,
            overBudget: projected > Double(budget)
        )
    }

    static func rampRates(
        provider: UsageProvider,
        input: UsageInput,
        samples: [UsageSample],
        now: Date = Date()
    ) -> (short: Double?, baseline: Double?) {
        let points = rateSeries(provider: provider, input: input, samples: samples)
        let nowTs = now.timeIntervalSince1970
        let short = rate(
            points.filter { $0.at >= nowTs - rampShortWindow && $0.at <= nowTs },
            minimumSpan: 480
        )
        let baseline = rate(
            points.filter { $0.at >= nowTs - rampBaselineStart && $0.at < nowTs - rampShortWindow },
            minimumSpan: 1200
        )
        return (short, baseline)
    }

    static func durationText(_ hours: Double) -> String {
        guard hours.isFinite, hours > 0 else { return L("不到 1 分钟") }
        if hours * 60 < 1 { return L("不到 1 分钟") }
        if hours < 1 {
            return L("%@ 分钟", max(1, Int((hours * 60).rounded())))
        }
        if hours < 24 {
            let digits = hours < 10 ? 1 : 0
            return String(format: "%.\(digits)f 小时", hours)
        }
        let days = hours / 24
        if days < 10 {
            return String(format: "%.1f 天", days)
        }
        return L("%@ 天", Int(days.rounded()))
    }

    static func windowText(_ minutes: Int) -> String {
        if minutes <= 0 { return L("额度") }
        if minutes == 43200 { return L("月度") }
        if minutes % 43200 == 0 { return L("%@ 月", minutes / 43200) }
        if minutes % 10080 == 0 { return L("周") }
        if minutes % 1440 == 0 { return L("%@ 天", minutes / 1440) }
        if minutes % 60 == 0 { return L("%@ 小时", minutes / 60) }
        return L("%@ 分钟", minutes)
    }

    private static func creditForecast(
        provider: UsageProvider,
        input: UsageInput,
        samples: [UsageSample],
        now: Date,
        lowThreshold: Double
    ) -> UsageForecast? {
        let nowTs = now.timeIntervalSince1970
        let chartStart = nowTs - TimeInterval(chartDays) * day
        let unit = provider.descriptor.creditUnit
        let chartPoints = samples.compactMap { sample -> (at: Double, value: Double)? in
            guard Double(sample.at) >= chartStart,
                  let remaining = sample.remaining,
                  remaining.isFinite else { return nil }
            return (Double(sample.at), remaining)
        }
        guard !chartPoints.isEmpty,
              let currentCredits = currentCredits(input: input),
              let insight = insight(provider: provider, input: input, samples: samples, now: now) else { return nil }
        // 只有余额、查不到总额度的一家（Trae）算不出百分比：按「不低」处理，
        // 让耗尽预测照常按余额/日均给出，而不是整行消失。
        let current = currentPercent(provider: provider, input: input)
        let isLow = (current ?? 100) <= lowThreshold

        let values = downsample(chartPoints.sorted { $0.at < $1.at }.map(\.value))
        guard let dailyAverage = insight.dailyAverage else {
            return UsageForecast(
                values: values,
                text: L("样本积累中"),
                help: L("信用额预测需要至少 6 小时历史样本；当前可参考今日消耗。"),
                warning: false,
                remainingPercent: current,
                ratePerHour: nil,
                windows: []
            )
        }

        if dailyAverage <= 0.5 {
            return UsageForecast(
                values: values,
                text: L("近期无明显消耗"),
                help: L("按已观察 %@ 天的日均消耗估算；当前消耗速度接近 0，暂无耗尽估算。", insight.observedDays),
                warning: false,
                remainingPercent: current,
                ratePerHour: 0,
                windows: []
            )
        }

        let netDaily = insight.netDailyAverage ?? dailyAverage
        let reclaimed = max(0, (dailyAverage - netDaily) * Double(insight.observedDays))
        let sampleNote = insight.observedDays < 3 ? L("样本较少，建议多观察几天。") : ""
        if netDaily <= 0.5 {
            var help = L("按已观察 %@ 天统计：日均消耗约 %@ %@，领取/重置增加约 %@ %@，净消耗已不大于 0，暂无耗尽估算。", insight.observedDays, creditText(dailyAverage), unit, creditText(reclaimed), unit)
            help += sampleNote
            return UsageForecast(
                values: values,
                text: L("按当前节奏不会耗尽"),
                help: help,
                warning: isLow,
                remainingPercent: current,
                ratePerHour: 0,
                windows: []
            )
        }

        let hours = currentCredits / netDaily * 24
        let exhaustAt = now.addingTimeInterval(hours * 3600)
        let warning = isLow || hours <= 2
        var help = L("按已观察 %@ 天的净消耗约 %@ %@/天 估算", insight.observedDays, creditText(netDaily), unit)
        if reclaimed > 0.5 {
            help += L("（已扣除领取/重置增加约 %@ %@）", creditText(reclaimed), unit)
        } else {
            help += L("（未记录到领取/重置增加）")
        }
        help += L("，预计 %@ 降至 0，仅供参考。", timeText(exhaustAt))
        help += sampleNote
        return UsageForecast(
            values: values,
            text: L("预计 %@后耗尽", durationText(hours)),
            help: help,
            warning: warning,
            remainingPercent: current,
            ratePerHour: netDaily / 24,
            windows: []
        )
    }

    private static func currentCredits(input: UsageInput) -> Double? {
        if let remaining = input.remaining, remaining.isFinite {
            return max(0, remaining)
        }
        guard let total = input.total,
              total > 0,
              let percent = input.remainingPercent,
              percent.isFinite else { return nil }
        return max(0, total * percent / 100)
    }

    private static func windowForecast(
        input: UsageInput,
        samples: [UsageSample],
        now: Date,
        lowThreshold: Double
    ) -> UsageForecast? {
        guard let primary = input.windows.first else { return nil }
        let nowTs = now.timeIntervalSince1970
        let chartStart = nowTs - TimeInterval(chartDays) * day
        let chartPoints = samples.compactMap { sample -> Double? in
            guard Double(sample.at) >= chartStart else { return nil }
            return sample.windows?.first(where: { $0.minutes == primary.minutes })?.remainingPercent
        }

        var projections: [WindowProjection] = []
        var basis: [Int: String] = [:]
        var sawRate = false
        var sawZeroRate = false
        for window in input.windows {
            var points: [(at: Double, value: Double)] = []
            for sample in samples {
                guard let item = sample.windows?.first(where: { $0.minutes == window.minutes }) else { continue }
                if let currentReset = window.resetsAt,
                   let sampleReset = item.resetsAt,
                   currentReset != sampleReset { continue }
                points.append((Double(sample.at), item.remainingPercent))
            }
            let hourly = rate(points.filter { $0.at >= nowTs - rateWindow })
            let netDaily = netDailyPercent(points.filter { $0.at >= chartStart })
            let dailyPerHour = (netDaily?.daily ?? 0) / 24
            if hourly != nil || netDaily != nil { sawRate = true }
            // 天级以上的窗口只认日均：把近 1 小时的一次扣减外推到整月会把剩余时间算得极短。
            let usesDailyBasis = window.minutes >= minutesPerDay && (netDaily?.daily ?? 0) > 0
            let ratePerHour = usesDailyBasis ? dailyPerHour : max(hourly ?? 0, dailyPerHour)
            if ratePerHour <= minimumForecastRate {
                sawZeroRate = true
                continue
            }
            guard window.remainingPercent > 0 else { continue }
            basis[window.minutes] = rateBasis(
                hourly: hourly,
                netDaily: netDaily,
                dailyPerHour: dailyPerHour,
                ratePerHour: ratePerHour,
                usesDailyBasis: usesDailyBasis
            )
            let hours = window.remainingPercent / ratePerHour
            projections.append(WindowProjection(
                minutes: window.minutes,
                remainingPercent: window.remainingPercent,
                ratePerHour: ratePerHour,
                exhaustAt: now.addingTimeInterval(hours * 3600),
                resetsAt: window.resetsAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            ))
        }

        let values = downsample(chartPoints)
        guard sawRate else { return nil }

        func basisText(_ minutes: Int, _ ratePerHour: Double) -> String {
            basis[minutes] ?? L("按近期速度约 %@%/小时", rateText(ratePerHour))
        }

        if let risk = projections
            .filter({ $0.exhaustsBeforeReset })
            .min(by: { $0.exhaustAt < $1.exhaustAt }) {
            let hours = max(0, risk.exhaustAt.timeIntervalSince(now) / 3600)
            var help = L("%@窗口预计 %@ 耗尽", windowText(risk.minutes), timeText(risk.exhaustAt))
            if let reset = risk.resetsAt {
                help += L("，早于重置时间 %@", timeText(reset))
            }
            help += "；" + basisText(risk.minutes, risk.ratePerHour) + "。"
            return UsageForecast(
                values: values,
                text: L("%@窗口预计 %@后耗尽", windowText(risk.minutes), durationText(hours)),
                help: help,
                warning: true,
                remainingPercent: risk.remainingPercent,
                ratePerHour: risk.ratePerHour,
                windows: projections
            )
        }

        if let primaryProjection = projections.first(where: { $0.minutes == primary.minutes }) {
            let hours = max(0, primaryProjection.exhaustAt.timeIntervalSince(now) / 3600)
            if let reset = primaryProjection.resetsAt {
                let remaining = primaryProjection.remainingPercent
                let resetText = L("按%@，窗口剩余 %@% 可撑到 %@ 的重置。", basisText(primary.minutes, primaryProjection.ratePerHour), rateText(remaining), timeText(reset))
                return UsageForecast(
                    values: values,
                    text: L("可撑到重置（%@）", windowText(primary.minutes)),
                    help: resetText,
                    warning: remaining <= lowThreshold,
                    remainingPercent: remaining,
                    ratePerHour: primaryProjection.ratePerHour,
                    windows: projections
                )
            }
            return UsageForecast(
                values: values,
                text: L("预计 %@后耗尽", durationText(hours)),
                help: basisText(primary.minutes, primaryProjection.ratePerHour) + L("，仅供参考。"),
                warning: primaryProjection.remainingPercent <= lowThreshold,
                remainingPercent: primaryProjection.remainingPercent,
                ratePerHour: primaryProjection.ratePerHour,
                windows: projections
            )
        }

        if let projection = projections.min(by: { $0.exhaustAt < $1.exhaustAt }) {
            let hours = max(0, projection.exhaustAt.timeIntervalSince(now) / 3600)
            return UsageForecast(
                values: values,
                text: L("%@窗口预计 %@后耗尽", windowText(projection.minutes), durationText(hours)),
                help: basisText(projection.minutes, projection.ratePerHour) + L("，仅供参考。"),
                warning: projection.remainingPercent <= lowThreshold,
                remainingPercent: projection.remainingPercent,
                ratePerHour: projection.ratePerHour,
                windows: projections
            )
        }

        if sawZeroRate {
            return UsageForecast(
                values: values,
                text: L("近期无明显消耗"),
                help: L("近 7 天剩余比例趋势；近 1 小时速率与近 7 天净消耗都接近 0，暂无耗尽估算。"),
                warning: false,
                remainingPercent: primary.remainingPercent,
                ratePerHour: 0,
                windows: []
            )
        }
        return nil
    }

    /// 近 7 天窗口内的净消耗（只累计剩余比例的下降，重置带来的上升不计入），折算成每天百分点。
    private static func netDailyPercent(
        _ points: [(at: Double, value: Double)]
    ) -> (daily: Double, days: Int)? {
        let sorted = points.sorted { $0.at < $1.at }
        guard sorted.count >= 2,
              let first = sorted.first,
              let last = sorted.last,
              last.at - first.at >= minimumInsightSpan else { return nil }
        var consumed: Double = 0
        for index in 1..<sorted.count {
            let delta = sorted[index - 1].value - sorted[index].value
            if delta > 0 { consumed += delta }
        }
        let days = min(chartDays, max(1, Int(ceil((last.at - first.at) / day))))
        return (consumed / Double(days), days)
    }

    private static func rateBasis(
        hourly: Double?,
        netDaily: (daily: Double, days: Int)?,
        dailyPerHour: Double,
        ratePerHour: Double,
        usesDailyBasis: Bool
    ) -> String {
        if usesDailyBasis, let netDaily {
            return L("近 %@ 天净消耗 %@%/天", netDaily.days, rateText(netDaily.daily))
        }
        let recent = hourly ?? 0
        if recent >= dailyPerHour, recent > 0 {
            if let netDaily, netDaily.daily > 0 {
                return L("近 1 小时约消耗 %@%/小时，近 %@ 天净消耗 %@%/天", rateText(recent), netDaily.days, rateText(netDaily.daily))
            }
            return L("近 1 小时约消耗 %@%/小时", rateText(recent))
        }
        if let netDaily, netDaily.daily > 0 {
            return L("近 %@ 天净消耗 %@%/天，折算约 %@%/小时", netDaily.days, rateText(netDaily.daily), rateText(dailyPerHour))
        }
        return L("按近期速度约 %@%/小时", rateText(ratePerHour))
    }

    private static func rateText(_ value: Double) -> String {
        value < 1 ? String(format: "%.2f", value) : String(format: "%.1f", value)
    }

    private static func rateSeries(
        provider: UsageProvider,
        input: UsageInput,
        samples: [UsageSample]
    ) -> [(at: Double, value: Double)] {
        switch provider.quotaKind {
        case .credits:
            return samples.compactMap { sample in
                guard let percent = sample.remainingPercent else { return nil }
                return (Double(sample.at), percent)
            }
        case .percentWindow:
            guard let primary = input.windows.first else { return [] }
            var points: [(at: Double, value: Double)] = []
            for sample in samples {
                guard let item = sample.windows?.first(where: { $0.minutes == primary.minutes }) else { continue }
                if let currentReset = primary.resetsAt,
                   let sampleReset = item.resetsAt,
                   currentReset != sampleReset { continue }
                points.append((Double(sample.at), item.remainingPercent))
            }
            return points
        }
    }

    private static func rate(
        _ points: [(at: Double, value: Double)],
        minimumSpan: TimeInterval = minimumRateSpan
    ) -> Double? {
        let sorted = points.sorted { $0.at < $1.at }
        guard sorted.count >= 2,
              let first = sorted.first,
              let last = sorted.last,
              last.at - first.at >= minimumSpan else { return nil }

        var start = 0
        for index in 1..<sorted.count where sorted[index].value - sorted[index - 1].value > jumpThreshold {
            start = index
        }
        let slice = Array(sorted[start...])
        guard slice.count >= 2,
              let sliceFirst = slice.first,
              let sliceLast = slice.last,
              sliceLast.at - sliceFirst.at >= minimumSpan else { return nil }

        let base = sliceFirst.at
        let xs = slice.map { ($0.at - base) / 3600 }
        let ys = slice.map(\.value)
        let count = Double(xs.count)
        let sumX = xs.reduce(0, +)
        let sumY = ys.reduce(0, +)
        let sumXX = xs.map { $0 * $0 }.reduce(0, +)
        let sumXY = zip(xs, ys).map { $0 * $1 }.reduce(0, +)
        let denominator = count * sumXX - sumX * sumX
        guard abs(denominator) > 1e-9 else { return nil }
        let slope = (count * sumXY - sumX * sumY) / denominator
        return max(0, -slope)
    }

    /// 趋势图可选范围（天）。历史保留 90 天，所以最多给到 90。
    static let chartRangeOptions = [7, 30, 90]

    /// 趋势范围归一：只认登记的档位，存错或旧值一律回落到默认的近 7 天。
    static func normalizedChartRange(_ value: Int) -> Int {
        chartRangeOptions.contains(value) ? value : chartDays
    }

    /// 趋势图序列：按天数窗口取样，与预测口径解耦——预测仍固定看近 7 天，
    /// 图表范围由用户选。额度制取剩余额度，窗口制取主窗口剩余百分比。
    static func trendValues(
        provider: UsageProvider,
        input: UsageInput,
        samples: [UsageSample],
        days: Int,
        now: Date = Date()
    ) -> [Double] {
        let nowTs = now.timeIntervalSince1970
        let start = nowTs - TimeInterval(max(1, days)) * day
        let ordered = samples.sorted { $0.at < $1.at }
        let points: [Double]
        if provider.isPercent {
            guard let primary = input.windows.first else { return [] }
            points = ordered.compactMap { sample in
                guard Double(sample.at) >= start else { return nil }
                return sample.windows?.first(where: { $0.minutes == primary.minutes })?.remainingPercent
            }
        } else {
            points = ordered.compactMap { sample in
                guard Double(sample.at) >= start,
                      let remaining = sample.remaining,
                      remaining.isFinite else { return nil }
                return remaining
            }
        }
        return downsample(points)
    }

    private static func downsample(_ values: [Double], limit: Int = 64) -> [Double] {
        guard values.count > limit, limit > 1 else { return values }
        let step = Double(values.count - 1) / Double(limit - 1)
        return (0..<limit).map { index in
            values[Int((Double(index) * step).rounded())]
        }
    }

    private static func creditText(_ value: Double) -> String {
        String(format: "%.0f", value)
    }

    /// 文案里带日期时间；预测/洞察每次重算都会走，formatter 只建一次。
    private static let timeTextFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()

    private static func timeText(_ date: Date) -> String {
        timeTextFormatter.string(from: date)
    }

    private static func clamp(_ value: Double) -> Double {
        min(max(value, 0), 100)
    }
}
