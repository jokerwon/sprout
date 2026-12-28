import SwiftUI
import UIKit

enum AccountFlow: String, Identifiable {
    case login = "登录", resume = "重新登录", choose = "切换档案", personal = "开启云端同步", invite = "邀请家人", join = "加入家庭", recover = "重置密码"
    var id: Self { self }
}

struct AccountView: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .callout) private var labelWidth = 52.0
    let flow: AccountFlow
    private enum Step { case invite, login, register, recover, saveCode, choose, confirm, empty }
    private enum Field: Hashable { case account, password, repeatPassword, recovery, endpoint }
    @State private var step: Step = .login
    @State private var endpoint = UserDefaults.standard.string(forKey: "FamilyEndpoint") ?? ""
    @FocusState private var focusedField: Field?
    @State private var account = ""
    @State private var password = ""
    @State private var repeatPassword = ""
    @State private var invite = ""
    @State private var owner = ""
    @State private var recovery = ""
    @State private var busy = false
    @State private var message = ""
    @State private var errorText = ""
    @State private var choices: [FamilyChoice] = []
    @State private var selected: FamilyChoice?
    private var sync: SyncMetadata { store.book.sync }
    private var target: String { endpoint.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var user: String { account.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var title: String {
        switch step {
        case .invite: "加入家庭"
        case .login: "登录"
        case .register: "创建账号"
        case .recover: "重置密码"
        case .saveCode: "保存恢复码"
        case .choose: "选择档案"
        case .confirm: selected == nil ? flow.rawValue : "确认切换"
        case .empty: "已登录"
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .login, .register, .recover: credentialPage
                default: accountForm.navigationTitle(title)
                }
            }
            .disabled(busy)
            .toolbar {
                if step != .saveCode {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                }
            }
        }
        .interactiveDismissDisabled(busy || step == .saveCode)
        .onAppear {
            account = sync.memberID ?? ""
            endpoint = sync.endpoint ?? endpoint
            if flow == .join { step = .invite }
            else if flow == .recover { step = .recover }
            else { startLogin() }
        }
    }

    private var accountForm: some View {
        Form {
            if !message.isEmpty { Text(message).foregroundStyle(Color.leaf) }
            switch step {
            case .invite:
                Section {
                    TextField("一次性邀请码", text: $invite).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("查看邀请") { run { try await preview() } }
                } footer: { Text("请使用家人分享的服务器地址和邀请码。查看邀请不会使用掉邀请码。") }
                Section {
                    endpointField
                } header: { Text("同步服务器") } footer: { Text("仅使用你信任的服务器。") }
            case .saveCode:
                Section {
                    Text(recovery).font(.title2.monospaced().bold()).textSelection(.enabled)
                    Button("复制恢复码") { UIPasteboard.general.string = recovery; message = "已复制，请妥善保存。" }
                } footer: { Text("这是找回账号的唯一凭据，只显示一次。请保存在安全的地方，不要发给家人。") }
                Button("我已保存，继续") { recovery = ""; message = ""; step = .login; run { try await proceed() } }
            case .choose:
                Section("选择要进入的档案") {
                    ForEach(choices) { item in
                        Button { run { try await select(item) } } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                Text(item.id == sync.familyID ? "当前档案" : "创建者：\(item.owner) · \(item.id.suffix(6))").font(.footnote).foregroundStyle(Color.sub)
                            }
                        }
                    }
                }
            case .confirm: confirmation
            case .empty:
                Text("这个账号还没有云端档案。本机记录不会自动上传。")
                if store.book.profile != nil && sync.familyID == nil {
                    Button("开启个人同步") { step = .confirm }
                }
                Button(store.book.profile == nil ? "创建宝宝档案" : "继续使用本机记录") { finish() }
            case .login, .register, .recover: EmptyView()
            }
            if busy { ProgressView("正在处理…") }
            if !errorText.isEmpty { Text(errorText).foregroundStyle(.red) }
        }
        .scrollContentBackground(.hidden)
        .background(Color.paper)
    }

    private var credentialPage: some View {
        ScrollView {
            VStack(spacing: 0) {
                Image(decorative: "Meadow").resizable().scaledToFit()
                    .overlay(alignment: .leading) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("稚芽").font(.largeTitle.bold())
                            Text("S P R O U T").font(.caption.bold())
                        }.padding(.leading, 24).dynamicTypeSize(...DynamicTypeSize.large).accessibilityHidden(true)
                    }
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(step == .login ? "欢迎回来" : title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                        Text(step == .recover ? "重置后，所有设备都需要重新登录。" : "登录或注册不会自动上传本机记录。")
                            .font(.subheadline).foregroundStyle(Color.sub)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        credentialFields
                        Label("仅使用你信任的服务器。", systemImage: "lock.fill").font(.footnote).foregroundStyle(Color.sub)
                        if !message.isEmpty { Text(message).foregroundStyle(Color.leaf) }
                        if !errorText.isEmpty { Label(errorText, systemImage: "exclamationmark.circle").foregroundStyle(Color.ink) }
                    }.font(.callout)
                    VStack(spacing: 4) {
                        Button { focusedField = nil; run { try await submit() } } label: {
                            HStack {
                                if busy { ProgressView().tint(.white) }
                                Text(busy ? "正在处理…" : title)
                            }.primaryAction()
                        }.buttonStyle(Press())
                        accountLinks
                    }
                }.padding(20)
            }.foregroundStyle(Color.ink)
        }
        .ignoresSafeArea(edges: .top).scrollDismissesKeyboard(.interactively)
        .background(Color.paper).navigationBarTitleDisplayMode(.inline)
    }

    private var credentialFields: some View {
        let nextServer: Field? = serverLocked ? nil : .endpoint
        return VStack(spacing: 0) {
            fieldRow("账号", .account, next: step == .recover ? .recovery : .password) {
                if let member = sync.memberID { Text(member).fixedSize(horizontal: false, vertical: true).accessibilityValue(member) }
                else { TextField("输入账号", text: $account).textContentType(.username) }
            }
            if step == .recover {
                fieldRow("恢复码", .recovery, next: .password) { TextField("输入恢复码", text: $recovery) }
            }
            fieldRow(step == .recover ? "新密码" : "密码", .password, next: step == .login ? nextServer : .repeatPassword) {
                SecureField(step == .recover ? "输入新密码" : "输入密码", text: $password)
                    .textContentType(step == .login ? .password : .newPassword)
            }
            if step != .login {
                fieldRow("确认", .repeatPassword, next: nextServer) {
                    SecureField("再次输入密码", text: $repeatPassword).textContentType(.newPassword)
                }
            }
            fieldRow("服务器", .endpoint, next: nil) {
                if serverLocked { Text(endpoint).fixedSize(horizontal: false, vertical: true).accessibilityValue(endpoint) }
                else { endpointField }
            }
        }.padding(.horizontal, 16).page(16).textInputAutocapitalization(.never).autocorrectionDisabled()
    }

    private func fieldRow(_ label: String, _ field: Field, next: Field?, @ViewBuilder input: () -> some View) -> some View {
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(spacing: 0) {
            if field != .account { Divider() }
            layout {
                Text(label).font(.callout.weight(.medium)).frame(width: stacked ? nil : labelWidth, alignment: .leading)
                    .foregroundStyle(focusedField == field ? Color.leaf : Color.ink).accessibilityHidden(true)
                input().frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .accessibilityLabel(label).focused($focusedField, equals: field)
                    .submitLabel(next == nil ? .done : .next).onSubmit { focusedField = next }
            }.padding(.vertical, stacked ? 12 : 4)
        }
    }

    private var accountLinks: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 24))
        return layout {
            if step == .login {
                Button { change(.recover) } label: { Text("忘记密码？").frame(minHeight: 44) }
                if sync.memberID == nil {
                    Button { change(.register) } label: { Text("没有账号？注册").frame(minHeight: 44) }
                }
            } else {
                Button { change(.login) } label: { Text("返回登录").frame(minHeight: 44) }
            }
        }.font(.subheadline.weight(.medium)).foregroundStyle(Color.leaf)
    }

    private var serverLocked: Bool { sync.endpoint != nil || !owner.isEmpty }

    private var endpointField: some View {
        TextField("服务器地址", text: $endpoint).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            .disabled(serverLocked)
    }

    private func change(_ next: Step) {
        focusedField = nil
        password = ""; repeatPassword = ""; recovery = ""; message = ""; errorText = ""; step = next
    }

    @ViewBuilder private var confirmation: some View {
        let join = flow == .join
        let shared = flow == .invite
        let switching = selected != nil || join
        let book = store.book
        Section {
            Text(selected?.title ?? (join ? "加入 \(owner) 创建的家庭" : shared ? "与家人共享记录" : "仅自己可见的云端档案")).font(.headline)
            Text("账号：\(user)")
            if let profile = book.profile {
                Text("当前档案：\(profile.nickname) · \(book.logs.count) 条记录")
                if let timer = book.timer { Text("正在计时，开始于 \(timer.label("M月d日 HH:mm"))") }
                if switching {
                    Text(sync.familyID == nil ? "原档案、记录和计时将单独保存在本机，不合并、不上传。可在数据管理中查看和导出。" : "当前记录、计时和未同步修改保留在原档案，不会带入新档案。")
                } else {
                    Text(sync.familyID == nil ? "将上传宝宝档案、全部 \(book.logs.count) 条本机记录和计时。" : "只复制宝宝档案。原有记录和计时不会上传到新档案。")
                }
            }
            if shared || join { Text("所有成员都能查看、编辑和删除共享记录。退出后，其他设备上的副本仍会保留。") }
        }
        Button(switching ? (join ? "确认加入家庭" : "确认切换") : shared ? "确认并生成邀请" : "确认开启个人同步") {
            run {
                if let selected { try await enter(selected.id) }
                else {
                    _ = try await store.familyAction(join ? "join" : "create", invite: invite, personal: !shared)
                    finish()
                }
            }
        }
        if join { Button("更换邀请码") { owner = ""; step = .invite; errorText = "" } }
        if selected != nil && choices.count > 1 { Button("重新选择") { selected = nil; step = .choose } }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; errorText = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await work() }
            catch FamilyError.unauthorized {
                let resetting = step == .recover
                if !resetting { change(.login) }
                errorText = resetting ? "账号或恢复码不正确。" : "请检查账号和密码，重新登录。"
            } catch FamilyError.server(404, _) where flow == .join {
                owner = ""; step = .invite; errorText = "邀请码无效或已使用，请向家人索取新的邀请码。"
            } catch { errorText = error.localizedDescription }
        }
    }

    private func preview() async throws {
        invite = invite.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !invite.isEmpty else { throw FamilyError.invalidRequest("请填写邀请码。") }
        let service = FamilyService(endpoint: target, account: "")
        owner = try await service.send(FamilyRequest(action: "previewInvite", invite: invite)).owner ?? ""
        step = .login
        if sync.accountToken != nil { try await authenticate() }
    }

    private func startLogin() {
        if sync.accountToken != nil { run { try await authenticate() } }
    }

    private func submit() async throws {
        guard !user.isEmpty, !password.isEmpty else { throw FamilyError.invalidRequest("请填写账号和密码。") }
        guard step == .login || password == repeatPassword else { throw FamilyError.invalidRequest("两次密码不一致。") }
        if step == .recover {
            guard !recovery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FamilyError.invalidRequest("请填写恢复码。") }
            _ = try await store.familyAction("recover", endpoint: target, account: user, password: password, recovery: recovery)
            change(.login); message = "密码已重置，请使用新密码登录。其他设备也需要重新登录。"
        } else { try await authenticate() }
    }

    private func authenticate() async throws {
        let reply = try await store.familyAction(step == .register ? "register" : "authenticate", endpoint: target, account: user, password: password)
        UserDefaults.standard.set(target, forKey: "FamilyEndpoint")
        password = ""; repeatPassword = ""; message = ""
        choices = reply.families ?? []
        if let code = reply.recovery { recovery = code; step = .saveCode }
        else { step = .login; try await proceed() }
    }

    private func proceed() async throws {
        switch flow {
        case .join, .invite: step = .confirm
        case .personal:
            if let existing = choices.first(where: { $0.kind == .personal }) { selected = existing }
            step = .confirm
        case .resume where sync.active, .recover where sync.active:
            if let id = sync.familyID, choices.contains(where: { $0.id == id }) { try await enter(id) }
            else {
                try store.save { $0.stopSharing() }
                step = choices.isEmpty ? .empty : .choose
            }
        case .login, .choose, .recover, .resume:
            if choices.isEmpty { step = .empty }
            else if choices.count == 1 && flow != .choose { try await select(choices[0]) }
            else { step = .choose }
        }
    }

    private func select(_ item: FamilyChoice) async throws {
        if store.book.profile == nil || sync.familyID == item.id { try await enter(item.id) }
        else { selected = item; step = .confirm }
    }

    private func enter(_ id: String) async throws {
        _ = try await store.familyAction("login", selectedFamily: id)
        finish()
    }

    private func finish() {
        store.completeStart()
        dismiss()
        if sync.active { Task { await store.syncNow() } }
    }
}
