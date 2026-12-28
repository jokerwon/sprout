import Foundation

@main struct FamilyHTTPCheck {
    @MainActor static func main() async throws {
        let endpoint = CommandLine.arguments[1]
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let owner = SproutStore(file: folder.appending(path: "owner"))
        let guest = SproutStore(file: folder.appending(path: "guest"))
        let restored = SproutStore(file: folder.appending(path: "restored"))
        let password = UUID().uuidString
        let name = UUID().uuidString, member = UUID().uuidString
        let milk = CareLog(kind: .bottle, value: 120)
        let privateLog = CareLog(kind: .stool, note: "personal")
        let start = Date.now - 600
        try owner.save {
            $0.profile = BabyProfile(nickname: "芽", birthDate: start)
            $0.put(milk); $0.startTimer(at: start)
        }
        try guest.save { $0.put(privateLog) }
        let created = try await owner.familyAction("create", endpoint: endpoint, account: name, password: password)
        assert(created.recovery != nil && owner.book.outbox.count == 2)
        assert(created.child != nil && created.familyKind == .shared && owner.book.sync.childID == created.child?.id && owner.book.sync.familyKind == .shared)
        await owner.syncNow()
        assert(owner.book.outbox.isEmpty, owner.syncMessage)
        let restoredLogin = try await restored.familyAction("login", endpoint: endpoint, account: name, password: password)
        assert(restoredLogin.child?.id == created.child?.id && restored.book.sync.childID == created.child?.id)
        try restored.save { $0.profile = nil }
        await restored.syncNow()
        assert(restored.book.profile == owner.book.profile, restored.syncMessage)
        assert(restored.book.logs == owner.book.logs, restored.syncMessage)
        let invitation = try await owner.familyAction("invite")
        _ = try await guest.familyAction("register", endpoint: endpoint, account: member, password: password)
        _ = try await guest.familyAction("join", invite: invitation.invite!)
        await guest.syncNow()
        assert(guest.book.sync.personal?.logs == [privateLog] && guest.book.logs == [milk], guest.syncMessage)
        let id = owner.book.sleepTimer!.id
        assert(guest.book.sleepTimer?.id == id)
        try owner.save { try $0.finishTimer(id, log: CareLog(kind: .sleep, end: start + 180)) }
        try guest.save { try $0.finishTimer(id, log: CareLog(kind: .sleep, end: start + 300)) }
        await owner.syncNow(); await guest.syncNow(); await owner.syncNow()
        assert(owner.book.disputedSleepIDs.contains(id), guest.syncMessage)
        assert(guest.book.disputedSleepIDs.contains(id))
        try owner.save { book in
            let conflict = book.conflicts[0]
            try book.resolve(conflict, keeping: conflict.local.submission)
        }
        await owner.syncNow(); await guest.syncNow()
        assert(guest.book.conflicts.isEmpty && owner.book.conflicts.isEmpty)
        assert(guest.book.logs == owner.book.logs && guest.book.logs.first { $0.id == id }?.end == start + 300)
        var left = milk, right = milk
        left.value = 160; right.note = "备注"
        try owner.save { $0.put(left) }; try guest.save { $0.put(right) }
        await guest.syncNow(); await owner.syncNow(); await guest.syncNow()
        left.note = right.note
        assert(guest.book.logs.contains(left) && owner.book.logs == guest.book.logs)
        let old = guest.book.sync
        let service = FamilyService(endpoint: endpoint, account: member, token: old.token)
        _ = try await owner.familyAction("remove", member: member)
        try guest.save { $0.delete(milk.id) }
        do { _ = try await service.push(family: old.familyID!, operation: guest.book.outbox[0]); fatalError() }
        catch FamilyError.revoked {}
        await guest.syncNow()
        assert(guest.book.sync.inactive == true && guest.book.outbox.count == 1 && guest.book.sync.personal?.logs == [privateLog])
        _ = try await owner.familyAction("close")
        let reopened = SproutStore(file: folder.appending(path: "owner"))
        assert(!reopened.book.sync.active && reopened.book.logs.contains(left))
        let solo = SproutStore(file: folder.appending(path: "solo"))
        let fresh = SproutStore(file: folder.appending(path: "fresh"))
        let soloName = UUID().uuidString
        let registration = try await solo.familyAction("register", endpoint: endpoint, account: soloName, password: password)
        let persisted = SproutStore(file: folder.appending(path: "solo"))
        assert(persisted.accountName == soloName && persisted.book.sync.familyID == nil)
        let auth = try await persisted.familyAction("authenticate")
        assert(auth.families?.isEmpty == true && auth.accountToken != nil)
        let emptyLogin = try await fresh.familyAction("login", endpoint: endpoint, account: soloName, password: password)
        assert(emptyLogin.families?.isEmpty == true && emptyLogin.token == nil && fresh.book.profile == nil)
        let personalProfile = BabyProfile(nickname: "小禾", birthDate: start)
        try solo.save { $0.profile = personalProfile; $0.put(privateLog) }
        let personal = try await solo.familyAction("create", personal: true)
        let personalID = personal.family!
        await solo.syncNow()
        assert(solo.book.outbox.isEmpty, solo.syncMessage)
        let shared = try await solo.familyAction("create")
        let preview = try await FamilyService(endpoint: endpoint, account: "").send(FamilyRequest(action: "previewInvite", invite: shared.invite))
        assert(preview.owner == soloName && solo.invitation == shared.invite)
        let sharedID = shared.family!
        assert(solo.book.logs.isEmpty && solo.book.outbox.isEmpty)
        let sharedLog = CareLog(kind: .bottle, value: 135)
        try solo.save { $0.put(sharedLog) }
        await solo.syncNow()
        assert(solo.book.outbox.isEmpty, solo.syncMessage)
        let choices = try await fresh.familyAction("login", endpoint: endpoint, account: soloName, password: password)
        assert(choices.token == nil && fresh.book.profile == nil)
        assert(Set(choices.families!.map(\.id)) == Set([personalID, sharedID]))
        _ = try await fresh.familyAction("login", endpoint: endpoint, account: soloName, password: password, selectedFamily: sharedID)
        await fresh.syncNow()
        assert(fresh.book.sync.childID == shared.child?.id && fresh.book.logs == [sharedLog], fresh.syncMessage)
        _ = try await fresh.familyAction("login", password: password, selectedFamily: personalID)
        await fresh.syncNow()
        assert(fresh.book.profile == personalProfile && fresh.book.logs == [privateLog], fresh.syncMessage)
        let pending = CareLog(kind: .bottle, value: 95)
        try fresh.save { $0.put(pending) }
        let previousToken = fresh.book.sync.token!
        _ = try await fresh.familyAction("login", password: password, selectedFamily: sharedID)
        let journalFile = folder.appending(path: "fresh")
        let saved = try String(contentsOf: journalFile, encoding: .utf8)
        assert(!saved.contains(previousToken))
        let reloaded = SproutStore(file: journalFile)
        assert(reloaded.book.logs == [sharedLog] && reloaded.book.outbox.isEmpty)
        _ = try await reloaded.familyAction("login", password: password, selectedFamily: personalID)
        assert(reloaded.book.outbox.map(\.recordID) == [pending.id] && reloaded.book.logs.contains(pending))
        await reloaded.syncNow()
        let secondDeviceLog = CareLog(kind: .bottle, value: 145)
        try solo.save { $0.put(secondDeviceLog) }
        await solo.syncNow()
        assert(solo.book.outbox.isEmpty, solo.syncMessage)
        _ = try await reloaded.familyAction("login", password: password, selectedFamily: sharedID)
        await reloaded.syncNow()
        assert(Set(reloaded.book.logs.map(\.id)) == [sharedLog.id, secondDeviceLog.id], reloaded.syncMessage)
        let changedPassword = UUID().uuidString
        _ = try await reloaded.familyAction("recover", password: changedPassword, recovery: registration.recovery!)
        let offline = CareLog(kind: .bottle, value: 115)
        try solo.save { $0.put(offline) }
        await solo.syncNow()
        assert(solo.needsLogin && solo.book.sync.active && solo.book.sync.loginExpired == true)
        assert(solo.book.outbox.map(\.recordID) == [offline.id])
        _ = try await solo.familyAction("authenticate", password: changedPassword)
        _ = try await solo.familyAction("login", selectedFamily: sharedID)
        await solo.syncNow()
        assert(!solo.needsLogin && solo.book.outbox.isEmpty && solo.book.logs.contains(offline), solo.syncMessage)
        let previousSession = FamilyService(endpoint: endpoint, account: soloName, token: solo.book.sync.token)
        _ = try await solo.familyAction("logout")
        let loggedOut = SproutStore(file: folder.appending(path: "solo"))
        assert(loggedOut.accountName == nil && loggedOut.book.logs.contains(offline) && loggedOut.needsLogin)
        assert(loggedOut.book.sync.loginExpired == false && loggedOut.book.sync.familyID == sharedID)
        do { _ = try await previousSession.pull(family: sharedID, after: 0); fatalError("退出后本设备仍在同步") }
        catch FamilyError.unauthorized {}
        let again = try await loggedOut.familyAction("authenticate", password: changedPassword)
        assert(again.families?.contains { $0.id == sharedID } == true)
        print("FamilyHTTPCheck passed")
    }
}
