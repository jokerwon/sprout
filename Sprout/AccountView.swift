import SwiftUI

enum AccountFlow: Identifiable {
    case initial
    case login(family: String? = nil)
    case create(personal: Bool)
    case join
    case recover

    var id: String {
        switch self {
        case .initial: "initial"
        case .login(let family): "login-\(family ?? "all")"
        case .create(let personal): personal ? "create-personal" : "create-shared"
        case .join: "join"
        case .recover: "recover"
        }
    }
}

struct FamilyChoiceSection: View {
    let families: [FamilyChoice]
    let select: (String) -> Void

    var body: some View {
        Section("选择云端空间") {
            ForEach(families) { family in
                Button { select(family.id) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(family.title)
                        if family.kind == .shared {
                            Text("创建者：\(family.owner) · \(family.id.suffix(6))")
                                .font(.footnote).foregroundStyle(Color.sub)
                        }
                    }
                }
            }
        }
    }
}

struct AccountView: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let flow: AccountFlow
    let onComplete: (FamilyReply) -> Void
    @State private var endpoint = UserDefaults.standard.string(forKey: "FamilyEndpoint") ?? ""
    @State private var account = ""
    @State private var password = ""
    @State private var invite = ""
    @State private var recovery = ""
    @State private var newPassword = ""
    @State private var register = false
    @State private var busy = false
    @State private var error = ""
    @State private var families: [FamilyChoice] = []

    private var isInitial: Bool {
        if case .initial = flow { return true }
        return false
    }

    private var title: String {
        switch flow {
        case .initial: register ? "注册" : "登录"
        case .login: "登录"
        case .create(let personal): personal ? "开启个人云端" : "创建家庭共享"
        case .join: "加入家庭"
        case .recover: "恢复账号"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("服务器地址", text: $endpoint)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                } header: { Text("同步服务器") }
                    .disabled(!families.isEmpty)

                Section {
                    TextField("账号", text: $account)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("密码", text: $password)
                    if case .join = flow {
                        TextField("一次性邀请码", text: $invite)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    if case .recover = flow {
                        TextField("恢复码", text: $recovery)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("新密码", text: $newPassword)
                    }
                    Button(submitTitle) { submit() }.disabled(busy)
                    if isInitial {
                        Button(register ? "已有账号，去登录" : "没有账号，去注册") { register.toggle() }
                            .font(.footnote)
                    }
                } header: {
                    Text(isInitial ? (register ? "注册账号" : "登录账号") : "账号验证")
                } footer: {
                    Text(footer)
                }

                if !families.isEmpty {
                    FamilyChoiceSection(families: families) { submit($0) }
                        .disabled(busy)
                    Button("取消选择") { families = []; password = "" }
                        .disabled(busy)
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if isInitial {
                    Button("改用纯本地模式") {
                        store.completeStart()
                        dismiss()
                    }
                }
            }
            .disabled(busy)
            .interactiveDismissDisabled(busy)
            .scrollContentBackground(.hidden).background(Color.paper)
            .navigationTitle(title)
            .onAppear {
                if endpoint.isEmpty, let saved = store.book.sync.endpoint { endpoint = saved }
                account = store.accountName ?? store.book.sync.memberID ?? account
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) } }
        }
    }

    private var submitTitle: String {
        switch flow {
        case .initial: register ? "注册并继续" : "登录并继续"
        case .login: "登录并切换"
        case .create(let personal): personal ? "创建个人云端" : "创建家庭共享"
        case .join: "加入家庭"
        case .recover: "重置密码"
        }
    }

    private var footer: String {
        switch flow {
        case .initial: "登录只恢复已开启同步的云端数据，不会自动上传本机记录。"
        case .login: "请选择要进入的云端空间。本机其他空间的记录不会上传。"
        case .create: "创建时只上传当前确认的宝宝档案；已有空间的记录不会带入新空间。"
        case .join: "加入家庭后显示家庭日志。本机原档案和记录不会上传。"
        case .recover: "使用创建家庭时保存的恢复码重置密码。"
        }
    }

    private func submit(_ selectedFamily: String? = nil) {
        let target = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, !user.isEmpty else { error = "请填写服务器和账号。"; return }
        guard !password.isEmpty else { error = "请填写密码。"; return }
        if case .join = flow, invite.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { error = "请填写邀请码。"; return }
        if case .recover = flow, recovery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { error = "请填写恢复码。"; return }
        if case .recover = flow, newPassword.isEmpty { error = "请填写新密码。"; return }

        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                let action: String
                let personal: Bool
                switch flow {
                case .initial: action = register ? "register" : "login"; personal = false
                case .login: action = "login"; personal = false
                case .create(let value): action = "create"; personal = value
                case .join: action = "join"; personal = false
                case .recover: action = "recover"; personal = false
                }
                let selected: String?
                if case .login(let family) = flow { selected = selectedFamily ?? family } else { selected = selectedFamily }
                let reply = try await store.familyAction(
                    action,
                    endpoint: target,
                    account: user,
                    password: action == "recover" ? newPassword : password,
                    invite: invite,
                    recovery: recovery,
                    personal: personal,
                    selectedFamily: selected
                )
                if action == "login", reply.family == nil, let choices = reply.families, choices.count > 1 {
                    families = choices
                    return
                }
                if action != "recover", reply.family == nil, !isInitial {
                    error = "该账号没有可访问的云端空间。"
                    return
                }
                UserDefaults.standard.set(target, forKey: "FamilyEndpoint")
                password = ""
                if isInitial { store.completeStart() }
                if reply.family != nil { store.notice = "已连接云端空间，正在同步" }
                onComplete(reply)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
