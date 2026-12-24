import Foundation

@main
struct SleepStatsCheck {
    static func main() {
        let hour: TimeInterval = 3600
        let day: TimeInterval = 86400
        let base = Date(timeIntervalSince1970: 0)
        let all = DateInterval(start: base.addingTimeInterval(-10 * day), end: base.addingTimeInterval(10 * day))
        func log(_ id: Int, _ start: TimeInterval, _ end: TimeInterval?) -> CareLog {
            CareLog(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", id))!,
                    kind: .sleep, date: base.addingTimeInterval(start), end: end.map { base.addingTimeInterval($0) }, timeZone: "UTC")
        }

        // 不重叠与首尾相接
        let separate = [log(1, 0, hour), log(2, 2 * hour, 3 * hour)]
        assert(separate.overlappingIDs.isEmpty)
        assert(SleepStats.totalSeconds(separate, in: all) == 2 * hour)
        assert(SleepStats.sleepCount(separate, in: all) == 2)

        let adjacent = [log(1, 0, hour), log(2, hour, 2 * hour)]
        assert(adjacent.overlappingIDs.isEmpty)
        assert(SleepStats.totalSeconds(adjacent, in: all) == 2 * hour)

        // 部分重叠：重叠 30 分钟对双方都不计入
        let partial = [log(1, 0, hour), log(2, 0.5 * hour, 1.5 * hour)]
        assert(partial.overlappingIDs.count == 2)
        assert(SleepStats.totalSeconds(partial, in: all) == hour)

        // 完全包含：被包含段整段不计
        let contained = [log(1, 0, 2 * hour), log(2, 0.5 * hour, hour)]
        assert(contained.overlappingIDs.count == 2)
        assert(SleepStats.totalSeconds(contained, in: all) == 1.5 * hour)
        assert(SleepStats.sleepCount(contained, in: all) == 1)

        // 跨午夜：按 UTC 自然日拆分
        let crossing = [log(1, -hour, hour)]
        assert(SleepStats.totalSeconds(crossing, in: all) == 2 * hour)
        let daily = SleepStats.dailySeconds(crossing, in: all)
        assert(daily[base.addingTimeInterval(-day)] == 3600)
        assert(daily[base] == 3600)
        assert(SleepStats.sleepCount(crossing, in: all) == 1)

        // 跨午夜重叠：重叠时段两天都不计
        let crossingOverlap = [log(1, -hour, hour), log(2, -0.5 * hour, 2 * hour)]
        // 有效：[-1h,-0.5h] 与 [1h,2h]，共 1.5h；午夜日各 1800s 与 3600s
        assert(crossingOverlap.overlappingIDs.count == 2)
        assert(SleepStats.totalSeconds(crossingOverlap, in: all) == 1.5 * hour)
        let overlapDaily = SleepStats.dailySeconds(crossingOverlap, in: all)
        assert(overlapDaily[base.addingTimeInterval(-day)] == 1800)
        assert(overlapDaily[base] == 3600)

        // 未结束记录不参与重叠与统计
        let ongoing = [log(1, 0, nil), log(2, 0.5 * hour, 2 * hour)]
        assert(ongoing.overlappingIDs.isEmpty)
        assert(SleepStats.totalSeconds(ongoing, in: all) == 1.5 * hour)
        assert(SleepStats.sleepCount(ongoing, in: all) == 1)

        // 统计区间裁剪
        let clipped = DateInterval(start: base, end: base.addingTimeInterval(hour))
        let full = [log(1, -hour, 2 * hour)]
        assert(SleepStats.totalSeconds(full, in: clipped) == hour)
        assert(SleepStats.sleepCount(full, in: clipped) == 0)

        print("SleepStatsCheck passed")
    }
}
