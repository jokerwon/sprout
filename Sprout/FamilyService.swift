import Foundation

struct WireOp: Codable, Equatable {
    let id: UUID
    let recordID: UUID
    let baseRevision: Int
    let item: Item
    var dispute: Bool? = nil
}

struct FamilyRequest: Encodable {
    var action: String
    var accountToken: String? = nil
    var account: String = ""
    var password: String? = nil
    var token: String? = nil
    var family: String? = nil
    var invite: String? = nil
    var member: String? = nil
    var profile: BabyProfile? = nil
    var cursor: Int? = nil
    var operation: WireOp? = nil
    var recovery: String? = nil
    var personal: Bool? = nil
}

struct FamilyChoice: Decodable, Identifiable, Equatable {
    let id: String
    let kind: FamilyKind
    let owner: String
    let nickname: String?

    var title: String {
        let space = kind == .personal ? "个人云端" : "共享家庭"
        return nickname.map { "\(space) · \($0)" } ?? space
    }
}

struct FamilyReply: Decodable {
    var accountToken: String?
    var account: String?
    var token: String?
    var family: String?
    var familyKind: FamilyKind?
    var owner: String?
    var members: [String]?
    var invite: String?
    var profile: BabyProfile?
    var child: Child?
    var events: [Revision]?
    var cursor: Int?
    var current: Revision?
    var recovery: String?
    var personal: Bool?
    var families: [FamilyChoice]?

    var resolvedProfile: BabyProfile? { child?.profile }
    var resolvedFamilyKind: FamilyKind? {
        familyKind ?? personal.map { $0 ? .personal : .shared }
    }
}

enum FamilyError: LocalizedError {
    case invalidEndpoint
    case invalidRequest(String)
    case unauthorized
    case revoked
    case invalidResponse
    case server(Int, String)
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            "服务地址无效：请使用 HTTPS，或本机 localhost HTTP 地址。"
        case let .invalidRequest(message):
            message
        case .unauthorized:
            "账号或密码错误，或登录已失效。"
        case .revoked:
            "你已不在该家庭中，同步权限已失效。"
        case .invalidResponse:
            "同步服务返回的数据无效，请稍后重试。"
        case let .server(status, message):
            message.isEmpty ? "同步服务错误（\(status)）。" : message
        case .transport:
            "无法连接同步服务，请检查网络后重试。"
        }
    }
}

final class FamilyService: SyncService {
    let account: String
    private(set) var token: String?
    var latest: FamilyReply?

    private let endpoint: URL?
    private let session: URLSession
    private let redirects: NoRedirects

    init(endpoint: String, account: String, token: String? = nil) {
        self.account = account
        self.token = token
        self.endpoint = Self.endpointURL(endpoint)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        let redirects = NoRedirects()
        self.redirects = redirects
        self.session = URLSession(configuration: configuration, delegate: redirects, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func send(_ request: FamilyRequest) async throws -> FamilyReply {
        guard let endpoint else { throw FamilyError.invalidEndpoint }
        var outgoing = request
        if outgoing.account.isEmpty { outgoing.account = account }
        if ["pull", "push", "invite", "remove", "leave", "close"].contains(outgoing.action), outgoing.token == nil {
            outgoing.token = token
        }
        guard outgoing.action == "previewInvite" || !outgoing.account.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FamilyError.invalidRequest("请填写账号。")
        }
        if ["pull", "push"].contains(outgoing.action),
           outgoing.family?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
            throw FamilyError.invalidRequest("请先加入家庭。")
        }
        if outgoing.action == "push", outgoing.operation == nil {
            throw FamilyError.invalidRequest("缺少待同步操作。")
        }
        var urlRequest = URLRequest(url: endpoint)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.httpBody = try JSONEncoder().encode(outgoing)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw FamilyError.transport(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else { throw FamilyError.invalidResponse }
        switch http.statusCode {
        case 200: break
        case 401: throw FamilyError.unauthorized
        case 403: throw FamilyError.revoked
        default: throw FamilyError.server(http.statusCode, Self.errorMessage(from: data))
        }
        let reply: FamilyReply
        do {
            reply = try JSONDecoder().decode(FamilyReply.self, from: data)
        } catch {
            throw FamilyError.invalidResponse
        }
        try validate(reply, for: outgoing)
        if let newToken = reply.token, newToken != token { self.token = newToken }
        if outgoing.action == "pull" { latest = reply }
        return reply
    }

    private static func endpointURL(_ string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil, components.fragment == nil
        else { return nil }
        let local = host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
        guard scheme == "https" || (scheme == "http" && local) else { return nil }
        return components.url
    }

    private static func errorMessage(from data: Data) -> String {
        struct ErrorBody: Decodable { let error: String?; let message: String? }
        if let body = try? JSONDecoder().decode(ErrorBody.self, from: data) {
            return [body.error, body.message].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
        }
        return ""
    }

    private func validate(_ reply: FamilyReply, for request: FamilyRequest) throws {
        func fail() -> FamilyError { .invalidResponse }
        func present(_ value: String?) -> Bool {
            guard let value else { return false }
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if reply.token != nil, !present(reply.token) { throw fail() }
        if reply.family != nil, !present(reply.family) { throw fail() }
        if reply.owner != nil, !present(reply.owner) { throw fail() }
        if reply.invite != nil, !present(reply.invite) { throw fail() }
        if reply.recovery != nil, !present(reply.recovery) { throw fail() }
        if let profile = reply.profile, profile != reply.child?.profile { throw fail() }
        if let child = reply.child, !valid(child) { throw fail() }
        if let kind = reply.familyKind, let personal = reply.personal, (kind == .personal) != personal { throw fail() }
        if let members = reply.members {
            guard !members.isEmpty, members.allSatisfy({ present($0) }), Set(members).count == members.count else { throw fail() }
            if let owner = reply.owner, !members.contains(owner) { throw fail() }
        }
        if let events = reply.events, !events.allSatisfy({ valid($0) }) { throw fail() }
        if let cursor = reply.cursor, cursor < 0 { throw fail() }
        if let current = reply.current, !valid(current) { throw fail() }

        switch request.action {
        case "create", "join":
            guard let token = reply.token, present(token),
                  let family = reply.family, present(family),
                  let owner = reply.owner, present(owner),
                  let members = reply.members,
                  let profile = reply.resolvedProfile, valid(profile),
                  members.contains(owner), members.contains(request.account)
            else { throw fail() }
            if request.action == "create", owner != request.account { throw fail() }
        case "login":
            guard reply.account == request.account,
                  let families = reply.families, Set(families.map(\.id)).count == families.count,
                  families.allSatisfy({ UUID(uuidString: $0.id) != nil && present($0.owner) }) else { throw fail() }
            if let selected = request.family {
                guard reply.family == selected else { throw fail() }
            } else if families.count != 1, reply.family != nil { throw fail() }
            if reply.family == nil {
                guard families.count != 1, reply.token == nil, reply.owner == nil,
                      reply.members == nil, reply.child == nil, reply.resolvedFamilyKind == nil else { throw fail() }
            } else {
                guard let token = reply.token, present(token),
                      let family = reply.family, let owner = reply.owner,
                      families.contains(where: { $0.id == family && $0.kind == reply.familyKind && $0.owner == owner }),
                      let members = reply.members,
                      let profile = reply.resolvedProfile, valid(profile),
                      members.contains(owner), members.contains(request.account)
                else { throw fail() }
            }
        case "register", "authenticate":
            guard reply.account == request.account, present(reply.accountToken), reply.token == nil, reply.family == nil else { throw fail() }
            if request.action == "register" {
                guard present(reply.recovery) else { throw fail() }
            } else {
                guard let choices = reply.families, Set(choices.map(\.id)).count == choices.count,
                      choices.allSatisfy({ UUID(uuidString: $0.id) != nil && present($0.owner) }) else { throw fail() }
            }
        case "previewInvite":
            guard present(reply.owner) else { throw fail() }
        case "recover", "remove", "leave", "close":
            break
        case "invite":
            guard present(reply.invite) else { throw fail() }
        case "pull":
            guard reply.events != nil,
                  let cursor = reply.cursor,
                  let owner = reply.owner, present(owner),
                  let members = reply.members,
                  members.contains(owner), members.contains(request.account),
                  cursor >= (request.cursor ?? 0)
            else { throw fail() }
        case "push":
            guard let current = reply.current, let operation = request.operation,
                  current.recordID == operation.recordID,
                  current.revision > operation.baseRevision
            else { throw fail() }
        default:
            break
        }
    }

    private func valid(_ profile: BabyProfile) -> Bool {
        let name = profile.nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return (1...30).contains(name.count)
    }

    private func valid(_ child: Child) -> Bool {
        UUID(uuidString: child.id) != nil && valid(child.profile)
    }

    private func valid(_ revision: Revision) -> Bool {
        guard revision.revision > 0,
              validMember(revision.createdBy), validMember(revision.updatedBy),
              valid(revision.item, recordID: revision.recordID)
        else { return false }
        if let alternative = revision.alternative {
            guard validMember(alternative.author), valid(alternative.item, recordID: revision.recordID) else { return false }
        }
        return true
    }

    private func valid(_ item: Item, recordID: UUID) -> Bool {
        if let log = item.log {
            guard log.id == recordID, log.valid else { return false }
        }
        if let timer = item.timer {
            guard timer.id == recordID else { return false }
            if let end = timer.end, end < timer.start { return false }
            if let by = timer.startedBy, !validMember(by) { return false }
            if let by = timer.endedBy, !validMember(by) { return false }
        }
        if let log = item.log, item.timer != nil, log.kind != .sleep { return false }
        return true
    }

    private func validMember(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func pull(family: String, after cursor: Int) async throws -> SyncSnapshot {
        let reply = try await send(FamilyRequest(action: "pull", account: account, token: token, family: family, cursor: cursor))
        guard let events = reply.events, let next = reply.cursor else { throw FamilyError.invalidResponse }
        return SyncSnapshot(changes: events, cursor: next, profile: reply.resolvedProfile,
                            childID: reply.child?.id, familyKind: reply.resolvedFamilyKind)
    }

    func push(family: String, operation: SyncOperation) async throws -> Revision {
        let wire = WireOp(id: operation.id, recordID: operation.recordID, baseRevision: operation.baseRevision,
                          item: operation.submission, dispute: operation.dispute == true ? true : nil)
        let reply = try await send(FamilyRequest(action: "push", account: account, token: token, family: family, operation: wire))
        guard let current = reply.current else { throw FamilyError.invalidResponse }
        return current
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
