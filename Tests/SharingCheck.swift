import Foundation

private final class MemoryService: SyncService {
    var changes: [Revision] = []
    var loseReply = false
    func pull(family: String, after cursor: Int) async throws -> SyncSnapshot {
        SyncSnapshot(changes: Array(changes.dropFirst(cursor)), cursor: changes.count, profile: nil)
    }
    func push(family: String, operation op: SyncOperation) async throws -> Revision {
        if let seen = changes.first(where: { $0.operationID == op.id }) { return seen }
        let old = changes.last { $0.recordID == op.recordID }
        if let old, old.revision != op.baseRevision || old.item.deleted { return old }
        let alternative = op.dispute == true ? Candidate(item: op.submission, author: op.author) : nil
        let event = Revision(operationID: op.id, recordID: op.recordID, revision: op.baseRevision + 1,
                             item: alternative == nil ? op.submission : old!.item, createdBy: old?.createdBy ?? op.author,
                             updatedBy: op.author, alternative: alternative)
        changes.append(event)
        if loseReply { loseReply = false; throw CocoaError(.fileReadUnknown) }
        return event
    }
}

@main struct SharingCheck {
    @MainActor static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "old")
        let start = Date(timeIntervalSinceReferenceDate: 123)
        let milk = CareLog(kind: .bottle, date: start, value: 120)
        struct Old: Encodable { let version = 1; let logs: [CareLog]; let timer: Date? }
        for timer in [nil, start] {
            try JSONEncoder().encode(Old(logs: [milk], timer: timer)).write(to: file)
            let first = SproutStore(file: file), second = SproutStore(file: file)
            assert(!second.unreadable && second.book.logs == [milk] && second.book.timer == timer)
            assert(first.book.timers == second.book.timers && second.book.timers.count == (timer == nil ? 0 : 1))
            assert(second.book.sync == SyncMetadata() && second.book.conflicts.isEmpty)
            let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
            assert(saved["timer"] == nil && saved["version"] as? Int == 2)
            try second.save { book in
                var edit = milk; edit.value = 130; book.put(edit)
                for _ in 0..<10 { book.put(edit) }
                if let id = book.sleepTimer?.id { try book.finishTimer(id, log: nil) }
            }
            assert(second.book.logs.map(\.value) == [130] && second.book.outbox.isEmpty && second.book.timer == nil)
            let exported = try second.book.exportJSON(at: start)
            assert(String(decoding: exported, as: UTF8.self).contains("130"))
            try second.save { $0.delete(milk.id) }
            assert(SproutStore(file: file).book.logs.isEmpty)
        }
        let baby = BabyProfile(nickname: "芽", birthDate: start)
        var source = Journal(profile: baby, logs: [milk, milk])
        source.sync = SyncMetadata(familyID: "family", memberID: "private-author", token: "private-token")
        source.startTimer(at: start + 1.25)
        try source.finishTimer(source.sleepTimer!.id, log: CareLog(kind: .sleep, date: start, end: start + 90))
        source.startTimer(at: start + 100)
        try source.finishTimer(source.sleepTimer!.id, log: nil)
        source.startTimer(at: start + 120)
        let data = try source.exportJSON(at: start + 150)
        assert(!String(decoding: data, as: UTF8.self).contains("private-"))
        let preview = try RestorePreview(data: data)
        assert(preview.timers[1].end == nil && preview.timers[1].endedAt != nil)
        var orphan = source
        orphan.logs.removeFirst()
        assert((try? RestorePreview(data: orphan.exportJSON(at: start))) == nil)
        let target = dir.appending(path: "restored")
        let restored = SproutStore(file: target)
        try restored.restore(preview)
        let savedBook = SproutStore(file: target).book
        assert(savedBook.profile == baby && savedBook.logs == [source.logs[0], milk])
        assert(savedBook.sync == SyncMetadata() && savedBook.outbox.isEmpty && savedBook.timers.count == 3)
        for (original, copy) in zip(source.timers, savedBook.timers) {
            var clean = original; clean.startedBy = nil; clean.endedBy = nil
            assert(clean == copy)
        }
        let before = try Data(contentsOf: target)
        do { try restored.restore(preview); fatalError() } catch {}
        assert((try? Data(contentsOf: target)) == before)
        let shared = SproutStore(file: dir.appending(path: "shared"))
        try shared.save { $0.sync = source.sync }
        do { try shared.restore(preview); fatalError() } catch {}
        assert(shared.book.profile == nil && shared.book.sync == source.sync)
        let legacy = Data(#"{"exportedAt":"2025-01-01T01:00:00Z","journal":{"version":2,"profile":{"nickname":"芽","birthDate":"2024-01-01T00:00:00Z"},"logs":[],"timer":"2025-01-01T00:00:00Z"}}"#.utf8)
        let oldPreview = try RestorePreview(data: legacy)
        assert(oldPreview.legacy && oldPreview.timers.first?.start == oldPreview.exportedAt - 3600)
        let text = String(decoding: legacy, as: UTF8.self)
        assert((try? RestorePreview(data: Data(text.replacingOccurrences(of: "version\":2", with: "version\":99").utf8))) == nil)
        assert((try? RestorePreview(data: data.dropLast())) == nil)
        source.logs[1].value = 150
        assert((try? RestorePreview(data: source.exportJSON(at: start))) == nil)
        source.logs.removeLast(); source.logs[1].value = -1
        assert((try? RestorePreview(data: source.exportJSON(at: start))) == nil)
        let blocked = dir.appending(path: "blocked")
        let failing = SproutStore(file: blocked.appending(path: "file"))
        try data.write(to: blocked)
        do { try failing.restore(preview); fatalError() } catch {}
        assert(failing.canRestore)
        let unknown = Data(#"{"version":99,"logs":[]}"#.utf8)
        try unknown.write(to: file)
        let broken = SproutStore(file: file)
        assert(broken.unreadable)
        do { try broken.save { $0.put(milk) }; fatalError() } catch {}
        let after = try Data(contentsOf: file); assert(after == unknown)

        func conflict(_ base: CareLog?, _ a: CareLog, _ b: CareLog) {
            guard case let .conflict(left, right, _) = CareLogMerge.resolve(base: base, local: a, remote: b) else { fatalError() }
            assert(left == a && right == b)
        }
        var amount = milk, note = milk, kind = milk, detail = milk
        amount.value = 100; note.note = "备注"; kind.kind = .nurse; detail.detail = "母乳"
        conflict(milk, kind, amount); conflict(milk, detail, kind); conflict(nil, milk, amount)
        var noteAndAmount = amount; noteAndAmount.note = note.note
        guard case let .merged(noteMerged) = CareLogMerge.resolve(base: milk, local: noteAndAmount, remote: detail) else { fatalError() }
        assert(noteMerged.value == amount.value && noteMerged.note == note.note && noteMerged.detail == detail.detail)
        var differentNote = milk; differentNote.note = "另一条备注"
        conflict(milk, note, differentNote)
        guard case let .merged(changedKind) = CareLogMerge.resolve(base: milk, local: kind, remote: note) else { fatalError() }
        assert(changedKind.kind == .nurse && changedKind.note == note.note)
        var invalid = milk; invalid.value = -1; conflict(milk, invalid, note)
        let sleep = CareLog(kind: .sleep, date: start, end: start + 60)
        var early = sleep, late = sleep; early.date -= 1; late.end = start + 61
        conflict(sleep, early, late)
        let service = MemoryService()
        func device(_ member: String) throws -> SproutStore {
            let store = SproutStore(file: dir.appending(path: member))
            try store.save { $0.sync = SyncMetadata(familyID: "family", memberID: member) }
            return store
        }
        let a = try device("A"), b = try device("B")
        func sync(_ store: SproutStore) async throws { try await SyncCoordinator.synchronize(store, using: service) }
        try a.save { $0.put(milk) }; try b.save { $0.put(sleep) }
        let restarted = SproutStore(file: dir.appending(path: "A"))
        assert(restarted.book.outbox == a.book.outbox && restarted.book.logs == [milk])
        service.loseReply = true
        do { try await sync(b); fatalError() } catch {}
        assert(!b.book.outbox.isEmpty)
        try await sync(a); try await sync(b)
        assert(a.book.logs == b.book.logs && a.book.logs.count == 2 && service.changes.count == 2)
        try a.save { $0.put(amount) }; try b.save { $0.put(note) }
        try await sync(a); try await sync(b); try await sync(a)
        var both = amount; both.note = note.note
        assert(a.book.logs.contains(both) && b.book.logs == a.book.logs)
        var other = both; other.value = 150
        try a.save { $0.put(other) }; try b.save { $0.put(milk) }
        try await sync(a); try await sync(b)
        let disk = SproutStore(file: dir.appending(path: "B")).book
        assert(disk.conflicts.count == 1 && disk.conflicts[0].local.local.log == milk && disk.conflicts[0].remote.item.log == other)
        let json = try JSONSerialization.jsonObject(with: disk.exportJSON(at: start)) as! [String: Any]
        let snapshot = json["journal"] as! [String: Any]
        assert(Set(snapshot.keys) == ["logs", "timers", "version"] && (snapshot["logs"] as! [Any]).count == 2)
        try b.save { try $0.resolve(disk.conflicts[0], keeping: Item(log: other)) }
        try a.save { $0.delete(milk.id) }; try b.save { $0.put(amount) }
        try await sync(a); try await sync(b)
        assert(!b.book.logs.contains { $0.id == milk.id } && b.book.conflicts.first?.local.local.log == amount)
        var pending = a.book
        pending.put(note); assert(!pending.logs.contains(note))
        pending.put(early); let op = pending.outbox[0]; pending.put(late)
        pending.receive(try await service.push(family: "family", operation: op))
        assert(pending.outbox.count == 1 && pending.outbox[0].local.log == late && pending.logs.contains(late))
        for mode in 0...2 {
            let x = try device("X\(mode)"), y = try device("Y\(mode)")
            try x.save { $0.startTimer(at: start); $0.startTimer(at: start + 1) }
            try await sync(x); try await sync(y)
            let id = x.book.sleepTimer!.id
            assert(y.book.sleepTimer?.id == id)
            try y.save { try $0.finishTimer(id, log: sleep) }
            if mode != 0 { try x.save { try $0.finishTimer(id, log: mode == 1 ? sleep : late) } }
            try await sync(y); try await sync(x)
            let completed = x.book.logs.filter { $0.id == id }
            if mode == 2 {
                let c = x.book.conflicts[0]
                assert(completed.count == 1 && x.book.disputedSleepIDs.contains(id))
                assert(c.local.local.timer?.end == late.end && c.remote.item.timer?.end == sleep.end)
                try x.save { try $0.resolve(c, keeping: c.local.local) }; try await sync(x)
                assert(x.book.logs.first { $0.id == id }?.end == late.end)
            } else {
                assert(completed.count == 1 && x.book.conflicts.isEmpty && x.book.timer == nil)
                var edit = completed[0]; edit.end = start + 90
                try x.save { $0.put(edit) }
                assert(x.book.timers.first { $0.id == id }?.end == edit.end && x.book.outbox.last?.local.timer?.end == edit.end)
            }
        }
        let wire = Data(#"{"account":"a","token":"t","family":"F","familyKind":"shared","owner":"a","members":["a"],"profile":{"nickname":"芽","birthDate":123},"child":{"id":"C","nickname":"芽","birthDate":123},"personal":false}"#.utf8)
        let reply = try JSONDecoder().decode(FamilyReply.self, from: wire)
        assert(reply.resolvedFamilyKind == .shared && reply.child?.id == "C" && reply.child?.profile.nickname == "芽")
        assert(reply.child?.birthDate == Date(timeIntervalSinceReferenceDate: 123))
        let personalWire = Data(#"{"account":"a","token":"t","family":"P","familyKind":"personal","owner":"a","members":["a"],"child":{"id":"C","nickname":"芽","birthDate":123},"personal":true}"#.utf8)
        let personalReply = try JSONDecoder().decode(FamilyReply.self, from: personalWire)
        assert(personalReply.resolvedFamilyKind == .personal && personalReply.resolvedProfile == personalReply.child?.profile)
        print("SharingCheck passed")
    }
}
