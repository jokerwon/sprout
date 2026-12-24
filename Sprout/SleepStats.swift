import Foundation

extension Array where Element == CareLog {
    /// 完整睡眠区间与另一条不同 id 的睡眠区间重叠时，返回这些记录的 id。首尾相接不算重叠。
    var overlappingIDs: Set<UUID> {
        // ponytail: 睡眠日志量很小，O(n²) 两两比较；数据量变大再改扫描线。
        let spans = compactMap { log -> (id: UUID, start: Date, end: Date)? in
            guard log.kind == .sleep, let end = log.end, end > log.date else { return nil }
            return (log.id, log.date, end)
        }
        var result = Set<UUID>()
        for i in spans.indices {
            for j in spans.indices where j > i && spans[i].id != spans[j].id {
                if spans[i].start < spans[j].end && spans[j].start < spans[i].end {
                    result.insert(spans[i].id)
                    result.insert(spans[j].id)
                }
            }
        }
        return result
    }
}

enum SleepStats {
    struct Slice {
        var start: Date
        var end: Date
        var log: CareLog
    }

    /// 睡眠有效区间：截到统计范围内，且剔除与其他不同 id 睡眠重叠的部分。
    /// 重叠部分对双方都不计入，避免被按一次或两次累计。
    static func slices(_ logs: [CareLog], in interval: DateInterval) -> [Slice] {
        let spans = logs.compactMap { log -> (log: CareLog, start: Date, end: Date)? in
            guard log.kind == .sleep, let end = log.end, end > log.date else { return nil }
            let start = max(log.date, interval.start)
            let stop = min(end, interval.end)
            return stop > start ? (log, start, stop) : nil
        }
        var points = Set<Date>()
        for span in spans {
            points.insert(span.start)
            points.insert(span.end)
        }
        let sorted = points.sorted()
        guard sorted.count > 1 else { return [] }
        var result: [Slice] = []
        for index in 0..<(sorted.count - 1) {
            let start = sorted[index], end = sorted[index + 1]
            let covering = spans.filter { $0.start <= start && $0.end >= end }
            if covering.count == 1, let only = covering.first {
                result.append(Slice(start: start, end: end, log: only.log))
            }
        }
        return result
    }

    static func totalSeconds(_ logs: [CareLog], in interval: DateInterval) -> TimeInterval {
        slices(logs, in: interval).reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
    }

    /// 有有效睡眠时长且开始时间落在统计范围内的记录数。
    static func sleepCount(_ logs: [CareLog], in interval: DateInterval) -> Int {
        Set(slices(logs, in: interval).filter { $0.log.date >= interval.start }.map(\.log.id)).count
    }

    /// 跨午夜按自然日拆分，使用每条记录自己的时区。
    static func dailySeconds(_ logs: [CareLog], in interval: DateInterval) -> [Date: Int] {
        var result = [Date: Int]()
        for slice in slices(logs, in: interval) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: slice.log.timeZone) ?? .current
            var start = slice.start
            while start < slice.end {
                let day = calendar.dateInterval(of: .day, for: start)!
                let stop = min(day.end, slice.end)
                result[day.start, default: 0] += Int(stop.timeIntervalSince(start))
                start = stop
            }
        }
        return result
    }
}
