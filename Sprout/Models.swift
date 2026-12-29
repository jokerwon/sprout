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

enum FamilyKind: String, Codable, Equatable {
    case personal, shared
}

struct Child: Decodable, Equatable {
    var id: String
    var nickname: String
    var birthDate: Date

    var profile: BabyProfile { BabyProfile(nickname: nickname, birthDate: birthDate) }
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
}

struct SleepTimer: Codable, Equatable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date?
    var startedAt = Date.now
    var endedAt: Date?
    var startedBy: String?
    var endedBy: String?
    var revision = 0
}

struct Journal: Codable {
    private enum CodingKeys: String, CodingKey { case profile, logs, timers, outbox, conflicts, sync, otherSpaces, version }
    var profile: BabyProfile?
    var logs: [CareLog] = []
    var timers: [SleepTimer] = []
    var outbox: [SyncOperation] = []
    var conflicts: [SyncConflict] = []
    var sync = SyncMetadata()
    var otherSpaces: [String: CloudJournal] = [:]
    var version = 2

    var sleepTimer: SleepTimer? { timers.first { $0.endedAt == nil } }
    var timer: Date? { sleepTimer?.start }

    init(profile: BabyProfile? = nil, logs: [CareLog] = [], sleepTimer: SleepTimer? = nil) {
        self.profile = profile
        self.logs = logs
        if let sleepTimer { timers = [sleepTimer] }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let source = try c.decode(Int.self, forKey: .version)
        guard source == 1 || source == 2 else { throw CocoaError(.fileReadCorruptFile) }
        version = source
        profile = try c.decodeIfPresent(BabyProfile.self, forKey: .profile)
        logs = try c.decode([CareLog].self, forKey: .logs)
        timers = try c.decodeIfPresent([SleepTimer].self, forKey: .timers) ?? []
        if source == 1, timers.isEmpty {
            enum LegacyKey: CodingKey { case timer }
            let legacy = try decoder.container(keyedBy: LegacyKey.self)
            if let start = try legacy.decodeIfPresent(Date.self, forKey: .timer) {
                timers = [SleepTimer(start: start, startedAt: start)]
            }
        }
        outbox = try c.decodeIfPresent([SyncOperation].self, forKey: .outbox) ?? []
        conflicts = try c.decodeIfPresent([SyncConflict].self, forKey: .conflicts) ?? []
        sync = try c.decodeIfPresent(SyncMetadata.self, forKey: .sync) ?? SyncMetadata()
        otherSpaces = try c.decodeIfPresent([String: CloudJournal].self, forKey: .otherSpaces) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(profile, forKey: .profile)
        try c.encode(logs, forKey: .logs)
        try c.encode(timers, forKey: .timers)
        try c.encode(outbox, forKey: .outbox)
        try c.encode(conflicts, forKey: .conflicts)
        try c.encode(sync, forKey: .sync)
        if !otherSpaces.isEmpty { try c.encode(otherSpaces, forKey: .otherSpaces) }
        try c.encode(2, forKey: .version)
    }

    var syncStatus: String { "\(outbox.count) 项未同步，\(conflicts.count) 项待核对。" }

    func exportJSON(at date: Date) throws -> Data {
        let snapshot = Backup.Snapshot(profile: profile, logs: logs, timers: timers.map(Backup.Timer.init), version: 3)
        return try JSONEncoder().encode(Backup(exportedAt: date, journal: snapshot))
    }

    mutating func put(_ log: CareLog) {
        guard canChange(log.id) else { return }
        if let index = timers.firstIndex(where: { $0.id == log.id }) {
            timers[index].start = log.date
            timers[index].end = log.end
            commit(log.id, Item(log: log, timer: timers[index]))
        } else {
            commit(log.id, Item(log: log))
        }
    }
}

// Backups carry care data only, never account, author or replication state.
private struct Backup: Codable {
    struct Timer: Codable, Equatable, Identifiable {
        let id: UUID
        let start: Date
        let end: Date?
        let startedAt: Date
        let endedAt: Date?

        init(_ timer: SleepTimer) {
            id = timer.id
            start = timer.start
            end = timer.end
            startedAt = timer.startedAt
            endedAt = timer.endedAt
        }
    }

    struct Snapshot: Codable {
        let profile: BabyProfile?
        let logs: [CareLog]
        let timers: [Timer]?
        let version: Int
        var timer: Date?
    }
    let exportedAt: Date
    let journal: Snapshot
}

struct RestorePreview {
    let exportedAt: Date
    let profile: BabyProfile
    let logs: [CareLog]
    let timers: [SleepTimer]
    let legacy: Bool

    init(data: Data) throws {
        let invalid = CocoaError(.fileReadCorruptFile)
        let decoder = JSONDecoder()
        // v1/v2 exports used ISO 8601. v3 retains subsecond precision like the local journal.
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer()
            if let seconds = try? value.decode(Double.self) {
                let date = Date(timeIntervalSinceReferenceDate: seconds)
                guard date >= .distantPast, date <= .distantFuture else { throw invalid }
                return date
            }
            return try Date.ISO8601FormatStyle().parse(value.decode(String.self))
        }
        let backup = try decoder.decode(Backup.self, from: data)
        let snapshot = backup.journal
        guard let baby = snapshot.profile, baby.birthDate <= Date.now,
              (1...30).contains(baby.nickname.trimmingCharacters(in: .whitespacesAndNewlines).count) else { throw invalid }
        profile = baby
        exportedAt = backup.exportedAt
        legacy = snapshot.version < 3

        func unique<T: Identifiable & Equatable>(_ items: [T]) throws -> [T] {
            var seen: [T.ID: Int] = [:]
            return try items.enumerated().compactMap { index, item in
                if let previous = seen[item.id] {
                    guard items[previous] == item else { throw invalid }
                    return nil
                }
                seen[item.id] = index
                return item
            }
        }
        var records = try unique(snapshot.logs)
        guard records.allSatisfy(\.valid) else { throw invalid }
        records.sort { $0.moment > $1.moment }
        logs = records
        switch snapshot.version {
        case 1, 2:
            guard snapshot.timers == nil else { throw invalid }
            timers = snapshot.timer.map { [SleepTimer(start: $0, startedAt: $0)] } ?? []
        case 3:
            guard let saved = snapshot.timers, snapshot.timer == nil else { throw invalid }
            let indices = Dictionary(uniqueKeysWithValues: records.indices.map { (records[$0].id, $0) })
            timers = try unique(saved).map { timer in
                if let index = indices[timer.id] {
                    let log = records[index]
                    guard log.kind == .sleep, log.date == timer.start, log.end == timer.end,
                          timer.endedAt != nil else { throw invalid }
                } else if timer.end != nil { throw invalid }
                return SleepTimer(id: timer.id, start: timer.start, end: timer.end,
                                  startedAt: timer.startedAt, endedAt: timer.endedAt)
            }
        default: throw invalid
        }
    }
}

@Observable final class SproutStore {
    private(set) var book = Journal()
    private(set) var unreadable = false
    var notice: String?
    var syncing = false
    var syncMessage = ""
    var invitation: String?
    var accountName: String? {
        book.sync.accountToken != nil || book.sync.token != nil ? book.sync.memberID : nil
    }
    var needsLogin: Bool { book.sync.active && book.sync.token == nil }
    var syncSummary: String {
        if book.sync.inactive == true { return book.sync.stopReason ?? "共享已停止 · 本机副本" }
        guard book.sync.active else { return "仅保存在本机" }
        if needsLogin { return book.sync.loginExpired == true ? "登录已过期，点此重新登录" : "同步已暂停，点此登录" }
        if !book.conflicts.isEmpty { return "\(book.conflicts.count) 项记录需要核对" }
        if syncing { return "正在同步…" }
        if !book.outbox.isEmpty { return "\(book.outbox.count) 项修改等待同步" }
        return syncMessage.isEmpty ? "等待同步" : syncMessage
    }

    var canRestore: Bool {
        !unreadable && !syncing && book.profile == nil && book.logs.isEmpty && book.timers.isEmpty
            && book.sync == SyncMetadata() && book.otherSpaces.isEmpty && book.outbox.isEmpty && book.conflicts.isEmpty
    }

    func restore(_ preview: RestorePreview) throws {
        guard canRestore else { throw CocoaError(.fileWriteFileExists) }
        try save {
            $0.profile = preview.profile
            $0.logs = preview.logs
            $0.timers = preview.timers
        }
        notice = "已恢复 \(preview.logs.count) 条记录"
    }

    func eraseDevice() throws {
        try save { $0 = Journal() }
        resetStart()
        invitation = nil
        notice = nil
        syncMessage = ""
    }
    private(set) var startChosen: Bool
    var hasChosenStart: Bool { startChosen }
    private let file: URL
    private var preview = false

    init(file: URL = URL.applicationSupportDirectory.appending(path: "Meadow/journal.json")) {
        self.file = file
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
            let data: Data
            do { data = try Data(contentsOf: file) }
            catch CocoaError.fileReadNoSuchFile { unreadable = false; return }
            var loaded = try JSONDecoder().decode(Journal.self, from: data)
            if loaded.version == 1 {
                loaded.version = 2
                try persist(loaded)
            }
            book = loaded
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
    func save(_ change: (inout Journal) throws -> Void) throws {
        guard !unreadable else { throw CocoaError(.fileReadCorruptFile) }
        var next = book
        try change(&next)
        try persist(next)
        book = next
    }

    private func persist(_ next: Journal) throws {
        if !preview {
            var folder = file.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
        }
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
