import Foundation

extension Journal {
    mutating func stopSharing(_ reason: String = "家庭已关闭或你已被移除") {
        sync.inactive = true
        sync.stopReason = reason
        sync.token = nil
    }

    mutating func queueHistory(family: String, author: String) {
        var history = Dictionary(uniqueKeysWithValues: logs.map { ($0.id, Item(log: $0)) })
        for index in timers.indices where timers[index].endedAt == nil || timers[index].end != nil {
            timers[index].startedBy = author
            if timers[index].end != nil { timers[index].endedBy = author }
            let timer = timers[index]
            history[timer.id, default: Item()].timer = timer
        }
        for (id, item) in history {
            outbox.append(SyncOperation(familyID: family, recordID: id, base: nil, local: item, author: author))
        }
    }
}

@MainActor extension SproutStore {
    func familyAction(_ action: String, endpoint: String = "", account: String = "", password: String = "",
                      invite: String = "", member: String = "", recovery: String = "", personal: Bool = false,
                      selectedFamily: String? = nil) async throws -> FamilyReply {
        guard !syncing else { throw FamilyError.invalidRequest("正在同步，请稍后重试。") }
        syncing = true
        defer { syncing = false }
        let old = book.sync
        let user = old.memberID ?? account
        let url = old.endpoint ?? endpoint
        guard account.isEmpty || account == user, endpoint.isEmpty || endpoint == url else {
            throw FamilyError.invalidRequest("请使用原账号和服务器。")
        }
        let credential = ["create", "join", "login", "authenticate", "register", "recover"].contains(action)
        let logout = action == "logout"
        guard credential || logout || (old.active && old.token != nil) else { throw FamilyError.invalidRequest("请先登录。") }
        if ["create", "join"].contains(action), old.active, !book.outbox.isEmpty || !book.conflicts.isEmpty {
            throw FamilyError.invalidRequest("请先同步并核对当前档案的修改。")
        }
        if action == "create", book.profile == nil { throw FamilyError.invalidRequest("请先创建宝宝档案。") }
        let profile = book.profile
        let useSession = password.isEmpty && ["create", "join", "login", "authenticate", "logout"].contains(action)
        let service = FamilyService(endpoint: url, account: user, token: credential || logout ? nil : old.token)
        let request = FamilyRequest(action: action, accountToken: useSession ? old.accountToken : nil,
                                    account: user, password: credential && !password.isEmpty ? password : nil,
                                    token: logout ? old.token : nil,
                                    family: action == "login" ? selectedFamily : (credential ? nil : old.familyID),
                                    invite: action == "join" ? invite : nil, member: action == "remove" ? member : nil,
                                    profile: action == "create" ? profile : nil, recovery: action == "recover" ? recovery : nil,
                                    personal: action == "create" ? personal : nil)
        let reply: FamilyReply
        do { reply = try await service.send(request) }
        catch FamilyError.unauthorized where (useSession || !credential) && !logout {
            if book.sync == old { try expireLogin() }
            throw FamilyError.unauthorized
        }
        guard book.sync == old, book.profile == profile else {
            throw FamilyError.invalidRequest("本机档案已变化，请重新登录。")
        }
        switch action {
        case "register", "authenticate":
            try save {
                $0.sync.memberID = user
                $0.sync.endpoint = url
                $0.sync.accountToken = reply.accountToken
                $0.sync.loginExpired = nil
            }
        case "recover", "logout":
            if old.memberID != nil { try expireLogin(expired: !logout) }
        case "login" where reply.family == nil: break
        case "create", "join", "login":
            guard let family = reply.family else { throw FamilyError.invalidResponse }
            try save { journal in
                let initialUpload = old.familyID == nil && action == "create"
                if old.familyID != family && !initialUpload {
                    var archive = old.personal
                    if let previous = old.familyID {
                        journal.otherSpaces[previous] = CloudJournal(profile: journal.profile, logs: journal.logs,
                            timers: journal.timers, outbox: journal.outbox, conflicts: journal.conflicts,
                            sync: .init(cursor: old.cursor, confirmed: old.confirmed, inactive: old.inactive))
                    } else if journal.profile != nil || !journal.logs.isEmpty || !journal.timers.isEmpty {
                        archive = PersonalJournal(profile: journal.profile, logs: journal.logs, timers: journal.timers)
                    }
                    let cached = journal.otherSpaces.removeValue(forKey: family)
                    journal.logs = cached?.logs ?? []
                    journal.timers = cached?.timers ?? []
                    journal.outbox = cached?.outbox ?? []
                    journal.conflicts = cached?.conflicts ?? []
                    journal.sync = SyncMetadata()
                    journal.sync.cursor = cached?.sync.cursor ?? 0
                    journal.sync.confirmed = cached?.sync.confirmed ?? [:]
                    journal.sync.personal = archive
                }
                journal.profile = reply.resolvedProfile
                journal.sync.familyID = family
                journal.sync.memberID = user
                journal.sync.accountToken = old.accountToken
                journal.sync.loginExpired = nil
                journal.sync.stopReason = nil
                journal.sync.childID = reply.child?.id
                journal.sync.familyKind = reply.resolvedFamilyKind
                journal.sync.endpoint = url
                journal.sync.token = reply.token
                journal.sync.owner = reply.owner
                journal.sync.members = reply.members
                journal.sync.inactive = nil
                if initialUpload { journal.queueHistory(family: family, author: user) }
            }
            invitation = reply.invite
            syncMessage = ""
        case "invite": invitation = reply.invite
        case "leave", "close":
            try save { $0.stopSharing(action == "leave" ? "已退出家庭" : old.familyKind == .personal ? "个人云端已关闭" : "家庭共享已关闭") }
            invitation = nil
            syncMessage = "已停止共享。本机记录仍保留。"
        case "remove":
            try save { $0.sync.members?.removeAll { $0 == member } }
        default: break
        }
        return reply
    }

    private func expireLogin(expired: Bool = true) throws {
        try save {
            $0.sync.accountToken = nil
            $0.sync.token = nil
            $0.sync.loginExpired = expired
            if $0.sync.familyID == nil {
                $0.sync.memberID = nil
                $0.sync.endpoint = nil
            }
        }
        invitation = nil
        syncMessage = ""
    }

    func syncNow() async {
        let scope = book.sync
        guard !syncing, scope.active, let endpoint = scope.endpoint, let account = scope.memberID,
              let token = scope.token else { return }
        syncing = true
        defer { syncing = false }
        let service = FamilyService(endpoint: endpoint, account: account, token: token)
        do {
            try await SyncCoordinator.synchronize(self, using: service)
            guard book.sync.token == token, let page = service.latest else { return }
            if page.members != book.sync.members || page.owner != book.sync.owner {
                try save { $0.sync.members = page.members; $0.sync.owner = page.owner }
            }
            if let members = page.members, let previous = scope.members, members.contains(where: { !previous.contains($0) }) { invitation = nil }
            syncMessage = "已同步 · \(Date.now.day) \(Date.now.time)"
        } catch is CancellationError {
            return
        } catch FamilyError.unauthorized {
            guard book.sync.token == token else { return }
            do { try expireLogin() } catch { syncMessage = "登录已失效，无法保存状态。" }
        } catch FamilyError.revoked {
            guard book.sync.token == token else { return }
            do {
                try save { $0.stopSharing() }
                invitation = nil
                syncMessage = "家庭已关闭或你已被移除。未同步修改仅保留在本机。"
            } catch { syncMessage = "已失去权限，本机未能保存状态。" }
        } catch {
            guard book.sync.token == token else { return }
            syncMessage = "同步未完成。\(error.localizedDescription) 本机记录仍可使用。"
        }
    }
}
