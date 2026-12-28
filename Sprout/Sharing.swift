import Foundation

extension CareLog {
    var valid: Bool {
        guard TimeZone(identifier: timeZone) != nil, kind == .sleep || end == nil else { return false }
        switch kind {
        case .sleep: return value == nil && detail.isEmpty && moment > date
        case .stool: return value == nil
        case .weight:
            guard let value else { return false }
            return detail.isEmpty && value > 0 && value <= 100 && (value * 100).rounded() / 100 == value
        case .nurse, .bottle:
            guard let value, value > 0, value.rounded() == value else { return false }
            return kind == .bottle ? value <= 2000 && ["", "母乳", "配方奶", "混合"].contains(detail)
                : value <= 1440 && ["", "左侧", "右侧", "双侧"].contains(detail)
        }
    }
}

enum CareLogMerge {
    case merged(CareLog)
    case conflict(local: CareLog, remote: CareLog, reason: String)

    static func resolve(base: CareLog?, local: CareLog, remote: CareLog) -> Self {
        guard let base, base.id == local.id, base.id == remote.id else {
            return .conflict(local: local, remote: remote, reason: "缺少共同基线")
        }
        func clashes(_ differs: (CareLog, CareLog) -> Bool) -> Bool {
            differs(base, local) && differs(base, remote) && differs(local, remote)
        }
        if clashes({ ($0.kind, $0.value) != ($1.kind, $1.value) }) ||
            clashes({ ($0.kind, $0.detail) != ($1.kind, $1.detail) }) ||
            clashes({ ($0.date, $0.end) != ($1.date, $1.end) }) || clashes({ $0.note != $1.note }) {
            return .conflict(local: local, remote: remote, reason: "同一业务组存在不同修改")
        }
        var result = remote
        let amount = (local.kind, local.value) != (base.kind, base.value) ? local : remote
        let detail = (local.kind, local.detail) != (base.kind, base.detail) ? local : remote
        guard amount.kind == detail.kind else {
            return .conflict(local: local, remote: remote, reason: "类型与单位或详情不一致")
        }
        (result.kind, result.value, result.detail) = (amount.kind, amount.value, detail.detail)
        if local.date != base.date || local.end != base.end { result.date = local.date; result.end = local.end }
        if local.note != base.note { result.note = local.note }
        guard result.valid else { return .conflict(local: local, remote: remote, reason: "记录无效") }
        return .merged(result)
    }
}

// 计时与完成记录共用一个身份；两者均为空表示永久删除。
struct Item: Codable, Equatable {
    var log: CareLog?
    var timer: SleepTimer?
    var deleted: Bool { log == nil && timer == nil }
}

struct Candidate: Codable, Equatable {
    let item: Item
    let author: String
}

struct Revision: Codable, Equatable {
    let operationID: UUID
    let recordID: UUID
    let revision: Int
    let item: Item
    let createdBy: String
    let updatedBy: String
    var alternative: Candidate?
}

struct PersonalJournal: Codable, Equatable {
    let profile: BabyProfile?
    let logs: [CareLog]
    let timers: [SleepTimer]
}

struct CloudJournal: Codable {
    struct SyncState: Codable {
        let cursor: Int
        let confirmed: [UUID: Revision]
        let inactive: Bool?
    }

    let profile: BabyProfile?
    let logs: [CareLog]
    let timers: [SleepTimer]
    let outbox: [SyncOperation]
    let conflicts: [SyncConflict]
    let sync: SyncState
}

struct SyncMetadata: Codable, Equatable {
    var accountToken: String?
    var loginExpired: Bool?
    var stopReason: String?
    var familyID: String?
    var memberID: String?
    var childID: String?
    var familyKind: FamilyKind?
    var cursor = 0
    var confirmed: [UUID: Revision] = [:]
    var endpoint: String?
    var token: String?
    var owner: String?
    var members: [String]?
    var inactive: Bool?
    var personal: PersonalJournal?

    var active: Bool { familyID != nil && inactive != true }
}

struct SyncSnapshot: Equatable {
    var changes: [Revision]
    var cursor: Int
    var profile: BabyProfile?
    var childID: String?
    var familyKind: FamilyKind?
}

struct SyncOperation: Codable, Equatable, Identifiable {
    var id = UUID()
    let familyID: String
    let recordID: UUID
    var base: Revision?
    let local: Item
    var merged: Item?
    var submission: Item { merged ?? local }
    let author: String
    var dispute: Bool?
    var baseRevision: Int { base?.revision ?? 0 }
}

struct SyncConflict: Codable, Equatable, Identifiable {
    let local: SyncOperation
    let remote: Revision
    var id: UUID { local.recordID }
}

extension Journal {
    mutating func startTimer(at start: Date = .now) {
        guard sleepTimer == nil else { return }
        let timer = SleepTimer(start: start, startedBy: sync.memberID)
        commit(timer.id, Item(timer: timer))
    }

    mutating func finishTimer(_ id: UUID, log: CareLog?) throws {
        guard var timer = timers.first(where: { $0.id == id && $0.endedAt == nil }) else {
            throw CocoaError(.fileWriteUnknown)
        }
        var entry = log
        entry?.id = id
        entry?.date = timer.start
        if let entry, entry.kind != .sleep || !entry.valid { throw CocoaError(.fileWriteUnknown) }
        timer.end = entry?.end
        timer.endedAt = .now
        timer.endedBy = sync.memberID
        commit(id, Item(log: entry, timer: timer))
    }

    mutating func delete(_ id: UUID) { commit(id, Item()) }

    func canChange(_ id: UUID) -> Bool {
        sync.confirmed[id]?.item.deleted != true && !conflicts.contains { $0.id == id }
    }

    mutating func commit(_ id: UUID, _ item: Item) {
        let base = sync.confirmed[id]
        guard canChange(id) else { return }
        if sync.active, let author = sync.memberID, let family = sync.familyID {
            outbox.append(SyncOperation(familyID: family, recordID: id, base: base, local: item, author: author))
        }
        display(id, item)
    }

    private mutating func display(_ id: UUID, _ item: Item) {
        logs.removeAll { $0.id == id }
        timers.removeAll { $0.id == id }
        if let log = item.log {
            logs.insert(log, at: logs.firstIndex { $0.moment < log.moment } ?? logs.endIndex)
        }
        if var timer = item.timer {
            timer.revision = sync.confirmed[id]?.revision ?? 0
            timers.append(timer)
        }
    }

    mutating func receive(_ remote: Revision) {
        let id = remote.recordID
        let previous = sync.confirmed[id]
        guard remote.revision > (previous?.revision ?? 0), previous?.item.deleted != true else { return }
        sync.confirmed[id] = remote
        let acknowledged = outbox.firstIndex { $0.id == remote.operationID && $0.recordID == id }
        if let acknowledged { outbox.remove(at: acknowledged) }
        if let alternative = remote.alternative, let family = sync.familyID {
            let candidate = SyncOperation(id: remote.operationID, familyID: family, recordID: id, base: previous,
                                          local: alternative.item, author: alternative.author)
            if let published = conflicts.first(where: { $0.id == id })?.local,
               published.submission == alternative.item, published.author == alternative.author {
                outbox.removeAll { $0.id == published.id }
            }
            outbox.removeAll { $0.recordID == id && $0.dispute == true }
            let local = outbox.last { $0.recordID == id } ?? candidate
            conflicts.removeAll { $0.id == id }
            conflicts.append(SyncConflict(local: local, remote: remote))
            display(id, local.submission)
            return
        }
        if (previous?.alternative != nil || acknowledged != nil), !outbox.contains(where: { $0.recordID == id }) {
            conflicts.removeAll { $0.id == id }
        }
        guard let pending = outbox.last(where: { $0.recordID == id }) else {
            display(id, remote.item)
            return
        }
        if acknowledged != nil {
            for index in outbox.indices where outbox[index].recordID == id { outbox[index].base = remote }
            return
        }
        let other = remote.item
        if other.deleted && pending.local.deleted && !outbox.contains(where: { $0.recordID == id && !$0.local.deleted }) {
            outbox.removeAll { $0.recordID == id && $0.local.deleted }
            display(id, other)
            return
        }
        var prior: Item?
        var result = other
        var rebased = outbox
        for index in outbox.indices where outbox[index].recordID == id {
            let op = outbox[index]
            guard !conflicts.contains(where: { $0.id == id }),
                  let merged = Self.merge(base: prior ?? op.base?.item, local: op.submission, other: result) else {
                if !conflicts.contains(where: { $0.id == id }) {
                    conflicts.append(SyncConflict(local: pending, remote: remote))
                    // 发布争议本身而不是其中一个醒来时间，让其他成员也暂停统计。
                    if pending.base?.item.timer?.endedAt == nil, pending.base?.item.timer != nil,
                       let a = pending.local.timer, let b = other.timer,
                       a.endedAt != nil, b.endedAt != nil, a.end != b.end {
                        outbox.append(SyncOperation(familyID: pending.familyID, recordID: id, base: remote,
                                                    local: pending.local, author: pending.author, dispute: true))
                    }
                }
                if other.deleted { display(id, Item()) }
                return
            }
            prior = op.submission
            result = merged
            rebased[index].base = remote
            rebased[index].merged = merged == op.local ? nil : merged
        }
        outbox = rebased
        display(id, result)
    }

    static func merge(base: Item?, local: Item, other: Item) -> Item? {
        var merged: Item?
        if local.deleted && other.deleted {
            merged = other
        } else if let base {
            if base == other { merged = local }
            else if base == local { merged = other }
            else if let a = local.log, let b = other.log {
                if base.timer?.endedAt == nil, base.timer != nil, a.date == b.date, a.end == b.end, a.note == b.note {
                    merged = other
                } else if case let .merged(log) = CareLogMerge.resolve(base: base.log, local: a, remote: b) {
                    var timer = other.timer
                    timer?.start = log.date
                    timer?.end = log.end
                    merged = Item(log: log, timer: timer)
                }
            } else if local.timer?.endedAt != nil && other.timer?.endedAt != nil && local.log == nil && other.log == nil {
                merged = other
            }
        }
        return merged
    }

    var disputedSleepIDs: Set<UUID> {
        Set(conflicts.compactMap { conflict in
            let a = conflict.local.local.timer, b = conflict.remote.item.timer
            return conflict.remote.alternative != nil || a?.end != b?.end ? conflict.id : nil
        })
    }

    mutating func resolve(_ conflict: SyncConflict, keeping choice: Item) throws {
        let id = conflict.id
        guard conflicts.contains(conflict), let current = sync.confirmed[id],
              choice.log.map({ $0.valid && $0.id == id }) ?? true,
              choice.timer.map({ $0.id == id }) ?? true,
              !current.item.deleted || choice.deleted else { throw CocoaError(.fileWriteUnknown) }
        conflicts.removeAll { $0.id == id }
        outbox.removeAll { $0.recordID == id }
        if current == conflict.remote {
            if choice == current.item && current.alternative == nil { display(id, choice) } else { commit(id, choice) }
        } else {
            sync.confirmed[id] = conflict.remote
            commit(id, choice)
            receive(current)
        }
    }
}

protocol SyncService {
    func pull(family: String, after cursor: Int) async throws -> SyncSnapshot
    // 返回确认版本，或基线过期时的当前版本。
    func push(family: String, operation: SyncOperation) async throws -> Revision
}

@MainActor enum SyncCoordinator {
    static func synchronize(_ store: SproutStore, using service: SyncService) async throws {
        let scope = store.book.sync
        guard scope.active, let family = scope.familyID, let author = scope.memberID else { return }
        func active() -> Bool {
            let sync = store.book.sync
            return sync.active && sync.familyID == family && sync.memberID == author && sync.token == scope.token
        }
        let page = try await service.pull(family: family, after: scope.cursor)
        guard active(), store.book.sync.cursor == scope.cursor else { return }
        let current = store.book.sync
        let needsSnapshot = page.cursor != scope.cursor || !page.changes.isEmpty ||
            (page.profile != nil && store.book.profile != page.profile) ||
            (page.childID != nil && current.childID != page.childID) ||
            (page.familyKind != nil && current.familyKind != page.familyKind)
        if needsSnapshot {
            try store.save { book in
                for event in page.changes { book.receive(event) }
                if let profile = page.profile { book.profile = profile }
                if let childID = page.childID { book.sync.childID = childID }
                if let kind = page.familyKind { book.sync.familyKind = kind }
                book.sync.cursor = page.cursor
            }
        }
        while active(), let op = store.book.outbox.first(where: { op in
            op.familyID == family && op.author == author && op.base?.item.deleted != true &&
                (op.dispute == true || !store.book.conflicts.contains { $0.id == op.recordID })
        }) {
            let reply = try await service.push(family: family, operation: op)
            guard active(), reply.recordID == op.recordID,
                  reply.revision > (store.book.sync.confirmed[op.recordID]?.revision ?? 0) else { return }
            try store.save { $0.receive(reply) }
        }
    }
}
