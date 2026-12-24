import Foundation
import Observation

struct BabyProfile: Codable, Equatable {
    var nickname: String
    var birthDate: Date

    func age(at now: Date) -> String {
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.month, .day], from: calendar.startOfDay(for: birthDate), to: now)
        let m = parts.month ?? 0, d = parts.day ?? 0
        if m == 0 { return d == 0 ? "出生第一天" : "出生 \(d) 天" }
        return "\(m) 个月" + (d > 0 ? " \(d) 天" : "")
    }
}

enum LogKind: String, Codable, CaseIterable, Identifiable {
    case bottle = "奶瓶", nurse = "亲喂", stool = "排便", sleep = "睡眠", weight = "体重"
    var id: Self { self }
    var category: Self { self == .nurse ? .bottle : self }
    var categoryName: String { category == .bottle ? "喂养" : rawValue }
    var unit: String {
        switch self {
        case .bottle: "ml"
        case .nurse, .sleep: "分钟"
        case .weight: "kg"
        case .stool: ""
        }
    }
}

func minutesText(_ minutes: Int) -> String {
    if minutes < 60 { return "\(minutes) 分钟" }
    return "\(minutes / 60) 小时" + (minutes % 60 == 0 ? "" : " \(minutes % 60) 分")
}

extension Date {
    func label(_ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = pattern
        return f.string(from: self)
    }
    var time: String { label("HH:mm") }
    var day: String {
        if Calendar.current.isDateInToday(self) { return "今天" }
        if Calendar.current.isDateInYesterday(self) { return "昨天" }
        return label(Calendar.current.isDate(self, equalTo: .now, toGranularity: .year) ? "M月d日" : "yyyy年M月d日")
    }
    func ago(_ now: Date) -> String {
        let m = Int(now.timeIntervalSince(self) / 60)
        if m < 1 { return "刚刚" }
        if m >= 1440 { return day }
        return minutesText(m) + "前"
    }
}

struct CareLog: Codable, Identifiable, Equatable {
    var id = UUID()
    var kind: LogKind
    var date = Date.now
    var end: Date?
    var value: Double?
    var detail = ""
    var note = ""
    var created = Date.now
    var timeZone = TimeZone.current.identifier

    var moment: Date { end ?? date }
    var number: String {
        guard let value else { return "" }
        return kind == .weight ? String(format: "%.2f", value) : String(Int(value))
    }
    var summary: String {
        switch kind {
        case .sleep: return minutesText(Int(moment.timeIntervalSince(date) / 60))
        case .stool: return detail.isEmpty ? "已记录" : detail
        default: return "\(number) \(kind.unit)"
        }
    }
    func matches(_ interval: DateInterval) -> Bool {
        date < interval.end && (kind == .sleep ? moment > interval.start : date >= interval.start)
    }
    func sleepSeconds(in interval: DateInterval) -> TimeInterval {
        guard kind == .sleep, let end else { return 0 }
        return max(0, min(end, interval.end).timeIntervalSince(max(date, interval.start)))
    }
}

struct Journal: Codable {
    var profile: BabyProfile?
    var logs: [CareLog] = []
    var timer: Date?
    var version = 1

        otherSpaces = try c.decodeIfPresent([String: CloudJournal].self, forKey: .otherSpaces) ?? [:]
        if !otherSpaces.isEmpty { try c.encode(otherSpaces, forKey: .otherSpaces) }
    mutating func put(_ log: CareLog) {
        logs.removeAll { $0.id == log.id }
        logs.insert(log, at: 0)
        logs.sort { $0.moment > $1.moment }
    }
}

@Observable final class SproutStore {
    private(set) var book = Journal()
    private(set) var unreadable = false
    var notice: String?
    private let file = URL.applicationSupportDirectory.appending(path: "Meadow/journal.json")
    private var preview = false

    init() {
        self.startChosen = UserDefaults.standard.bool(forKey: "SproutStartChosen")
        #if DEBUG
        if CommandLine.arguments.contains("-demo") {
            preview = true
            book = .example
            return
        }
        #endif
        load()
    }

    func load() {
        do {
            book = try JSONDecoder().decode(Journal.self, from: Data(contentsOf: file))
            unreadable = book.version != 1
        } catch CocoaError.fileReadNoSuchFile {
            unreadable = false
        } catch { unreadable = true }
    }

    func completeStart() {
        startChosen = true
        UserDefaults.standard.set(true, forKey: "SproutStartChosen")
    }

    func resetStart() {
        startChosen = false
        UserDefaults.standard.removeObject(forKey: "SproutStartChosen")
    }

    // ponytail: 单宝宝日志整体原子写入；大数据量下保存出现卡顿再改用增量存储。
    func save(_ change: (inout Journal) -> Void) throws {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        var next = book
        change(&next)
        if !preview {
            var folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
        }
        book = next
    }
}

#if DEBUG
extension Journal {
    static var example: Journal {
        let now = Date.now
        var journal = Journal(profile: BabyProfile(nickname: "小芽", birthDate: Calendar.current.date(byAdding: .day, value: -104, to: now)!))
        for day in [0, 1, 2, 4, 5, 6, 10] {
            func ago(_ minutes: Int) -> Date { now.addingTimeInterval(-Double(1440 * day + minutes) * 60) }
            journal.put(CareLog(kind: .bottle, date: ago(83), value: 120, detail: "母乳"))
            journal.put(CareLog(kind: .sleep, date: ago(235), end: ago(105)))
            journal.put(CareLog(kind: .stool, date: ago(258), detail: "黄色 · 软糊状"))
            journal.put(CareLog(kind: .nurse, date: ago(301), value: 16, detail: "左侧"))
            if day.isMultiple(of: 2) { journal.put(CareLog(kind: .weight, date: ago(446), value: 6.35 - Double(day) * 0.025)) }
        }
        return journal
    }
}
#endif
