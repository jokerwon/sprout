import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct PersonalArchiveView: View {
    let personal: PersonalJournal
    @State private var document: ExportFile?
    @State private var exporting = false
    @State private var failed = false
    var body: some View {
        List {
            Section("本机副本") {
                if let profile = personal.profile { Text(profile.nickname) }
                if let timer = personal.timers.first(where: { $0.endedAt == nil }) {
                    Text("原计时开始于 \(timer.start.label("yyyy-MM-dd HH:mm"))")
                }
                Text("这份档案与当前空间的记录分开保存。导出文件未加密，请妥善保存。")
                Button("导出原档案和记录（JSON）") {
                    do {
                        var book = Journal(profile: personal.profile, logs: personal.logs)
                        book.timers = personal.timers
                        document = try ExportFile(book: book, json: true)
                        exporting = true
                    } catch { failed = true }
                }
            }
            Section {
                ForEach(personal.logs) { log in
                    VStack(alignment: .leading) {
                        Text("\(log.date.label("yyyy-MM-dd HH:mm")) · \(log.kind.rawValue)")
                        Text(log.summary).font(.footnote).foregroundStyle(Color.sub)
                        if !log.note.isEmpty { Text(log.note) }
                    }
                }
            }
        }.scrollContentBackground(.hidden).background(Color.paper).navigationTitle("本机副本")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "稚芽-原本机档案") { result in
            if case .failure = result { failed = true }
        }
        .alert("导出失败，原档案仍保留。", isPresented: $failed) { Button("好") {} }
    }
}


@MainActor
struct FamilyView: View {
    @Environment(SproutStore.self) private var store
    @State private var endpointText: String
    @State private var account = ""
    @State private var password = ""
    @State private var invite = ""
    @State private var recoveryInput = ""
    @State private var newPassword = ""
    @State private var mode: Mode = .join
    @State private var pending: Pending?
    @State private var alertText = ""
    @State private var acting = false
    @State private var inviteCode: String?
    @State private var showRelogin = false
    @State private var families: [FamilyChoice] = []
    @State private var accountFlow: AccountFlow?

    private enum Mode: String, CaseIterable, Identifiable {
        case join = "加入家庭", login = "登录", recover = "恢复账号"
        var id: Self { self }
    }

    private enum Pending: Identifiable {
        case create, personalCreate, join, login, leave, close, remove(String), clearLocal

        var id: String {
            switch self {
            case .create: "create"
            case .personalCreate: "personal-create"
            case .join: "join"
            case .login: "login"
            case .leave: "leave"
            case .close: "close"
            case .remove(let member): "remove-\(member)"
            case .clearLocal: "clear"
            }
        }
        var title: String {
            switch self {
            case .create: "创建共享家庭？"
            case .personalCreate: "创建个人云端？"
            case .join: "加入家庭并切换到家庭日志？"
            case .login: "登录并切换到家庭日志？"
            case .leave: "退出家庭？"
            case .close: "关闭家庭共享？"
            case .remove(let member): "移除成员 \(member)？"
            case .clearLocal: "清空本机全部数据？"
            }
        }
        var button: String {
            switch self {
            case .create: "创建家庭"
            case .personalCreate: "开启同步"
            case .join: "加入家庭"
            case .login: "登录"
            case .leave: "退出家庭"
            case .close: "关闭共享"
            case .remove: "移除成员"
            case .clearLocal: "确认清空"
            }
        }
        var destructive: Bool {
            switch self {
            case .create, .personalCreate, .join, .login: false
            case .leave, .close, .remove, .clearLocal: true
            }
        }
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "FamilyEndpoint") ?? ""
        var value = saved
        #if DEBUG && targetEnvironment(simulator)
        if value.isEmpty { value = "http://127.0.0.1:8787" }
        #endif
        _endpointText = State(initialValue: value)
    }

    private var sync: SyncMetadata { store.book.sync }
    private var trimmedEndpoint: String { endpointText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedAccount: String { account.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedInvite: String { invite.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedRecovery: String { recoveryInput.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isInactive: Bool { sync.inactive == true }
    private var isBound: Bool { sync.familyID != nil }
    private var isOwner: Bool { sync.owner.map { $0 == sync.memberID } ?? true }
    private var isPersonalFamily: Bool { sync.familyKind == .personal }
    private var busy: Bool { acting || store.syncing }

    var body: some View {
        List {
            if isBound { ConflictList() }
            if let personal = sync.personal {
                Section("原本机档案 · 未上传") {
                    NavigationLink("查看和导出原记录（\(personal.logs.count) 条）") { PersonalArchiveView(personal: personal) }
                }
            }
            ForEach(store.book.otherSpaces.keys.sorted(), id: \.self) { key in
                if let snapshot = store.book.otherSpaces[key], snapshot.sync.inactive == true {
                    NavigationLink("查看已停止同步的档案：\(snapshot.profile?.nickname ?? "宝宝")") {
                        PersonalArchiveView(personal: PersonalJournal(profile: snapshot.profile, logs: snapshot.logs, timers: snapshot.timers))
                    }
                }
            }
            if !families.isEmpty {
                FamilyChoiceSection(families: families) { family in
                    perform("login", account: sync.memberID ?? trimmedAccount, password: password, selectedFamily: family)
                }.disabled(busy)
                Button("取消切换") { families = []; password = "" }.disabled(busy)
            } else if isInactive {
                inactiveContent
                spacesContent
            } else if isBound {
                boundContent
                spacesContent
            } else {
                unboundContent
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper)
        .navigationTitle("家庭共享")
        .onAppear {
            if let endpoint = sync.endpoint, endpointText.isEmpty { endpointText = endpoint }
            if account.isEmpty { account = sync.memberID ?? store.accountName ?? "" }
        }
        .onChange(of: sync.familyID) { _, _ in
            inviteCode = nil
            password = ""
            showRelogin = false
            families = []
        }
        .confirmationDialog(
            pending?.title ?? "",
            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            titleVisibility: .visible
        ) {
            if let item = pending {
                Button(item.button, role: item.destructive ? .destructive : nil) {
                    pending = nil
                    execute(item)
                }
                Button("取消", role: .cancel) {}
            }
        } message: {
            if let item = pending { Text(pendingMessage(item)) }
        }
        .alert("提示", isPresented: Binding(get: { !alertText.isEmpty }, set: { if !$0 { alertText = "" } })) {
            Button("好") {}
        } message: {
            Text(alertText)
        }
        .sheet(item: $accountFlow) { flow in
            AccountView(flow: flow) { reply in
                if reply.family != nil { Task { await store.syncNow() } }
            }
        }
    }

    // MARK: - 未绑定

    private var unboundContent: some View {
        Group {
            Section {
                if let account = store.accountName {
                    Label("已登录：\(account)", systemImage: "person.crop.circle.fill")
                    Text("选择要开启或加入的云端空间。账号密码只在需要时输入，不常驻设置页。")
                        .font(.subheadline).foregroundStyle(Color.sub)
                } else {
                    Text("登录账号后，可以在这里开启个人云端或加入家庭共享。")
                        .font(.subheadline).foregroundStyle(Color.sub)
                }
                Button(store.accountName == nil ? "登录或注册账号" : "验证账号并继续") {
                    accountFlow = store.accountName == nil ? .initial : .login()
                }
                Button("恢复账号") { accountFlow = .recover }
            } header: {
                Text("账号")
            }
            if store.accountName != nil {
                Section {
                    Button("只同步到云端") { personalCreateTapped() }
                    Button("创建家庭共享") { createTapped() }
                    Button("加入已有家庭") { joinTapped() }
                } header: {
                    Text("云端空间")
                } footer: {
                    Text("个人云端用于跨设备恢复；共享家庭允许邀请家人共同记录。不同空间的记录分开保存。")
                }
            }
        }
    }

    private var spacesContent: some View {
        Section {
            Button("选择云端空间") { loginTapped() }.disabled(busy)
            if !isInactive {
                if !isPersonalFamily {
                    Button("创建个人云端") { personalCreateTapped() }.disabled(busy)
                }
                if isPersonalFamily {
                    Button("创建共享家庭") { createTapped() }.disabled(busy)
                }
                Button("加入其他家庭") { joinTapped() }.disabled(busy)
            }
        } header: {
            Text("云端空间")
        } footer: {
            Text("不同空间的记录分开保存，不会合并或互相上传。")
        }
    }

    // MARK: - 已绑定

    private var boundContent: some View {
        Group {
            Section {
                if isPersonalFamily {
                    Label("个人云端同步", systemImage: "icloud.fill")
                    Text("这是仅你一人的云端日志。登录同一账号后，可在新设备恢复数据。")
                        .font(.subheadline).foregroundStyle(Color.sub)
                }
                if let profile = store.book.profile {
                    HStack {
                        Text("宝宝")
                        Spacer()
                        Text(profile.nickname).foregroundStyle(Color.sub)
                    }
                }
                HStack {
                    Text("账号")
                    Spacer()
                    Text(sync.memberID ?? "—").foregroundStyle(Color.sub)
                }
                if let owner = sync.owner {
                    HStack {
                        Text("创建者")
                        Spacer()
                        Text(owner == sync.memberID ? "\(owner)（我）" : owner).foregroundStyle(Color.sub)
                    }
                }
                if let family = sync.familyID {
                    HStack {
                        Text("家庭编号")
                        Spacer()
                        Text(family).font(.footnote.monospaced()).foregroundStyle(Color.sub).lineLimit(1).truncationMode(.middle)
                    }
                }
            } header: {
                Text(isPersonalFamily ? "个人空间" : "家庭")
            }

            if !isPersonalFamily {
                Section {
                let members = sync.members ?? []
                if members.isEmpty {
                    Text("暂无成员信息").foregroundStyle(Color.sub)
                } else {
                    ForEach(members, id: \.self) { member in
                        HStack(spacing: 10) {
                            Text(member)
                            if member == sync.owner {
                                Text("创建者")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.leaf)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color.wash, in: Capsule())
                            }
                            Spacer()
                            if isOwner && member != sync.owner && member != sync.memberID {
                                Button("移除", role: .destructive) { pending = .remove(member) }
                                    .font(.subheadline)
                                    .buttonStyle(.borderless)
                                    .disabled(busy)
                            }
                        }
                    }
                }
                } header: {
                Text("成员 · \(sync.members?.count ?? 0) 人")
            } footer: {
                Text(isOwner ? "你可以邀请、移除成员或关闭共享。被移除的成员设备上的历史副本无法远程抹除。" : "成员可以共同新增、编辑、删除共享记录。")
            }
            }

            if isOwner && !isPersonalFamily {
                Section {
                    if let code = inviteCode {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("一次性邀请码").font(.footnote).foregroundStyle(Color.sub)
                            Text(code)
                                .font(.system(.title2, design: .monospaced).bold())
                                .foregroundStyle(Color.ink)
                                .textSelection(.enabled)
                            HStack(spacing: 18) {
                                ShareLink(item: inviteShareText(code)) {
                                    Label("分享", systemImage: "square.and.arrow.up")
                                }
                                Button {
                                    UIPasteboard.general.string = code
                                    store.notice = "已复制邀请码"
                                } label: {
                                    Label("复制", systemImage: "doc.on.doc")
                                }
                                .buttonStyle(.borderless)
                            }
                            .font(.subheadline.weight(.medium))
                        }
                        .padding(.vertical, 4)
                        Button("重新生成邀请码") { perform("invite") }
                            .disabled(busy)
                    } else {
                        Button("邀请家人 · 生成邀请码") { perform("invite") }
                            .disabled(busy)
                    }
                } header: {
                    Text("邀请成员")
                } footer: {
                    Text("把邀请码发给家人，对方选择“加入家庭”并输入邀请码和独立账号即可。邀请码使用一次后失效。")
                }
            }

            Section {
                HStack {
                    Text(store.syncing ? "正在同步…" : "同步状态")
                    Spacer()
                    if store.syncing { ProgressView() }
                }
                if !store.syncMessage.isEmpty {
                    Text(store.syncMessage).font(.footnote).foregroundStyle(Color.sub)
                }
                Group {
                    Text(store.book.syncStatus).font(.footnote).foregroundStyle(Color.sub)
                }
                Button {
                    Task { await store.syncNow() }
                } label: {
                    HStack {
                        Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if acting || store.syncing { ProgressView() }
                    }
                }
                .disabled(busy)
            } header: {
                Text("同步")
            } footer: {
                if let endpoint = sync.endpoint ?? (trimmedEndpoint.isEmpty ? nil : trimmedEndpoint) {
                    Text("服务器：\(endpoint)")
                }
            }

            Section {
                Button("重新登录同一家庭") { accountFlow = .login(family: sync.familyID) }
                    .disabled(busy || sync.memberID == nil)
            } header: {
                Text("账号验证")
            } footer: {
                Text("同步提示凭据失效（401）时，输入密码重新登录即可继续同步。本机记录保留，不会创建新家庭。")
            }

            Section {
                if isOwner {
                    Button(isPersonalFamily ? "关闭个人云端" : "关闭家庭共享", role: .destructive) { pending = .close }
                        .disabled(busy)
                } else {
                    Button("退出家庭", role: .destructive) { pending = .leave }
                        .disabled(busy)
                }
            } footer: {
                Text("退出或关闭只停止共享与同步，不会删除本机已有记录。")
            }
        }
    }

    // MARK: - 已移除 / 已关闭 / 已退出

    private var inactiveContent: some View {
        Group {
            Section {
                Label("家庭共享已失效", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(Color.ink)
                Text("你已被移出家庭、家庭已关闭，或已退出家庭。本机记录已保留，但不会继续同步，也不能把这份数据上传到其他家庭。")
                    .font(.subheadline).foregroundStyle(Color.sub)
                Text("可登录账号切换到其他云端空间，或在“设置”导出此空间的本机记录。")
                    .font(.subheadline).foregroundStyle(Color.sub)
            } header: {
                Text("需要处理")
            }
            Section {
                Button("清空本机数据", role: .destructive) { pending = .clearLocal }
                    .disabled(busy)
            } footer: {
                Text("清空会删除此设备上所有空间的档案、记录、未同步修改和登录信息。不会删除云端数据。")
            }
        }
    }

    // MARK: - 操作

    private func personalCreateTapped() {
        guard store.book.profile != nil else { alertText = "请先填写宝宝档案，再开启同步。"; return }
        pending = .personalCreate
    }

    private func createTapped() {
        guard store.book.profile != nil else { alertText = "请先填写宝宝档案，再创建家庭。"; return }
        pending = .create
    }

    private func joinTapped() {
        pending = .join
    }

    private func loginTapped() {
        pending = .login
    }

    private func reloginTapped() {
        guard let member = sync.memberID else { return }
        guard !password.isEmpty else { alertText = "请输入账号密码。"; return }
        let endpoint = sync.endpoint ?? trimmedEndpoint
        perform("login", endpoint: endpoint, account: member, password: password, selectedFamily: sync.familyID)
    }

    private func switchTapped() {
        guard let member = sync.memberID else { return }
        perform("login", account: member, password: password)
    }

    private func recoverTapped() {
        guard validateEndpoint() else { return }
        guard !trimmedAccount.isEmpty else { alertText = "请填写账号。"; return }
        guard !trimmedRecovery.isEmpty else { alertText = "请填写恢复码。"; return }
        guard !newPassword.isEmpty else { alertText = "请填写新密码。"; return }
        perform("recover", endpoint: trimmedEndpoint, account: trimmedAccount, password: newPassword, recovery: trimmedRecovery)
    }

    private func execute(_ item: Pending) {
        switch item {
        case .create:
            accountFlow = .create(personal: false)
        case .personalCreate:
            accountFlow = .create(personal: true)
        case .join:
            accountFlow = .join
        case .login:
            accountFlow = .login()
        case .leave:
            perform("leave")
        case .close:
            perform("close")
        case .remove(let member):
            perform("remove", member: member)
        case .clearLocal:
            clearLocal()
        }
    }

    private func validateEndpoint() -> Bool {
        if trimmedEndpoint.isEmpty {
            alertText = "请填写服务器地址。"
            return false
        }
        return true
    }

    private func validateCredentials() -> Bool {
        if trimmedAccount.isEmpty { alertText = "请填写账号。"; return false }
        if password.isEmpty { alertText = "请填写密码。"; return false }
        return true
    }

    private func pendingMessage(_ item: Pending) -> String {
        switch item {
        case .create:
            let name = store.book.profile?.nickname ?? "宝宝"
            if isBound { return "将以“\(name)”的档案创建共享家庭。原空间记录和未同步修改不会上传到新家庭。" }
            return "将创建家庭并上传“\(name)”的档案和全部 \(store.book.logs.count) 条本机记录。其他家庭成员都能看到这些记录。"
        case .personalCreate:
            let name = store.book.profile?.nickname ?? "宝宝"
            if isBound { return "将以“\(name)”的档案创建个人云端。原家庭的记录和未同步修改不会上传到新空间。" }
            return "将创建仅你一人的云端日志，并上传“\(name)”的档案和全部 \(store.book.logs.count) 条本机记录。之后可在新设备登录恢复。"
        case .join, .login:
            let name = store.book.profile?.nickname ?? "本机档案"
            if isBound { return "切换空间后，当前档案和记录仍保留在原空间，不会上传到目标空间。" }
            let verb = item.id == "join" ? "加入" : "登录"
            return "\(verb)后显示家庭日志。原档案“\(name)”和计时、记录单独保存在本机，不会合并或上传。可在家庭共享中查看和导出。"
        case .leave:
            return "退出后本机记录保留，但不会继续同步，也不能把这份数据上传到其他家庭。"
        case .close:
            return "关闭后所有成员都无法继续同步，已有本机记录保留。此操作无法撤销。"
        case .remove(let member):
            return "移除 \(member) 后，对方将无法继续读取或写入家庭记录。对方设备上的历史副本无法远程抹除。"
        case .clearLocal:
            return "将清除此设备上所有空间的档案、记录和计时。请确认已导出备份，此操作无法撤销。"
        }
    }

    private func perform(
        _ action: String,
        endpoint: String? = nil,
        account: String = "",
        password: String = "",
        invite: String = "",
        member: String = "",
        recovery: String = "",
        personal: Bool = false,
        selectedFamily: String? = nil
    ) {
        guard !acting else { return }
        let target = sync.endpoint ?? (endpoint ?? trimmedEndpoint).trimmingCharacters(in: .whitespacesAndNewlines)
        acting = true
        Task {
            do {
                let reply = try await store.familyAction(
                    action,
                    endpoint: target,
                    account: account,
                    password: password,
                    invite: invite,
                    member: member,
                    recovery: recovery,
                    personal: personal,
                    selectedFamily: selectedFamily
                )
                acting = false
                if !target.isEmpty { UserDefaults.standard.set(target, forKey: "FamilyEndpoint") }
                if action == "login", reply.family == nil {
                    families = reply.families ?? []
                    if families.isEmpty { alertText = "该账号没有可访问的云端空间。"; self.password = "" }
                    return
                }
                families = []
                self.password = ""
                if let code = reply.invite, !code.isEmpty {
                    inviteCode = code
                    store.notice = "邀请码已生成"
                }
                if let code = reply.recovery { store.recoveryCode = code }
                switch action {
                case "recover":
                    recoveryInput = ""
                    newPassword = ""
                    mode = .login
                    store.notice = "密码已重置，请重新登录"
                case "login":
                    showRelogin = false
                case "leave", "close":
                    inviteCode = nil
                    store.notice = action == "leave" ? "已退出家庭，本机记录保留" : "家庭共享已关闭，本机记录保留"
                case "remove", "create", "join", "invite":
                    store.notice = action == "invite" ? "邀请码已生成" : action == "remove" ? "成员已移除" : "操作成功"
                default:
                    break
                }
                if reply.family != nil { await store.syncNow() }
            } catch {
                acting = false
                alertText = error.localizedDescription.isEmpty ? "操作失败，请检查网络后重试。" : error.localizedDescription
            }
        }
    }

    private func clearLocal() {
        do {
            try store.save { $0 = Journal() }
            store.resetStart()
            store.accountAuthenticated = false
            store.accountName = nil
            inviteCode = nil
            password = ""
            account = ""
            alertText = ""
            store.notice = "本机数据已清空"
        } catch {
            alertText = "清空失败，本机数据没有改变，请重试。"
        }
    }

    private func inviteShareText(_ code: String) -> String {
        let server = sync.endpoint ?? trimmedEndpoint
        let base = "来加入我们的稚芽家庭，一起记录宝宝的日常。邀请码：\(code)"
        return server.isEmpty ? base : base + "\n服务器：\(server)"
    }
}

struct RecoveryCodeView: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let code: String

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(code)
                        .font(.system(.title3, design: .monospaced).bold())
                        .foregroundStyle(Color.ink)
                        .textSelection(.enabled)
                        .padding(.vertical, 6)
                    Button {
                        UIPasteboard.general.string = code
                        store.notice = "已复制恢复码"
                    } label: {
                        Label("复制恢复码", systemImage: "doc.on.doc")
                    }
                } header: {
                    Text("恢复码")
                } footer: {
                    Text("这是找回账号和重置密码的唯一凭据，只显示一次。请立即保存到安全的地方，不要发送给家庭成员。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.paper)
            .navigationTitle("请保存恢复码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
