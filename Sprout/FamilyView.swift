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
    @State private var families: [FamilyChoice] = []
    @State private var accountFlow: AccountFlow?
        case create, personalCreate, join, login, leave, close, remove(String), clearLocal
            case .personalCreate: "personal-create"
            case .create: "创建共享家庭？"
            case .personalCreate: "创建个人云端？"
            case .create: "创建家庭"
            case .personalCreate: "开启同步"
            case .create, .personalCreate, .join, .login: false
    private var isPersonalFamily: Bool { sync.familyKind == .personal }
            if isBound { ConflictList() }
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
                spacesContent
                spacesContent
                unboundContent
            if account.isEmpty { account = sync.memberID ?? store.accountName ?? "" }
            families = []
        .sheet(item: $accountFlow) { flow in
            AccountView(flow: flow) { reply in
                if reply.family != nil { Task { await store.syncNow() } }
            }
        }
    private var unboundContent: some View {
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
            if store.accountName != nil {
                    Button("只同步到云端") { personalCreateTapped() }
                    Button("创建家庭共享") { createTapped() }
                    Button("加入已有家庭") { joinTapped() }
                    Text("云端空间")
                    Text("个人云端用于跨设备恢复；共享家庭允许邀请家人共同记录。不同空间的记录分开保存。")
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

                if isPersonalFamily {
                    Label("个人云端同步", systemImage: "icloud.fill")
                    Text("这是仅你一人的云端日志。登录同一账号后，可在新设备恢复数据。")
                        .font(.subheadline).foregroundStyle(Color.sub)
                }
                Text(isPersonalFamily ? "个人空间" : "家庭")
            if !isPersonalFamily {
                Section {
                } header: {
            }
            if isOwner && !isPersonalFamily {
                Button("重新登录同一家庭") { accountFlow = .login(family: sync.familyID) }
                    .disabled(busy || sync.memberID == nil)
                    Button(isPersonalFamily ? "关闭个人云端" : "关闭家庭共享", role: .destructive) { pending = .close }
                Text("可登录账号切换到其他云端空间，或在“设置”导出此空间的本机记录。")
                Text("清空会删除此设备上所有空间的档案、记录、未同步修改和登录信息。不会删除云端数据。")
    private func personalCreateTapped() {
        guard store.book.profile != nil else { alertText = "请先填写宝宝档案，再开启同步。"; return }
        pending = .personalCreate
    }

        pending = .join
        pending = .login
        perform("login", endpoint: endpoint, account: member, password: password, selectedFamily: sync.familyID)
    private func switchTapped() {
        guard let member = sync.memberID else { return }
        perform("login", account: member, password: password)
    }

            accountFlow = .create(personal: false)
        case .personalCreate:
            accountFlow = .create(personal: true)
            accountFlow = .join
            accountFlow = .login()
            if isBound { return "将以“\(name)”的档案创建共享家庭。原空间记录和未同步修改不会上传到新家庭。" }
        case .personalCreate:
            let name = store.book.profile?.nickname ?? "宝宝"
            if isBound { return "将以“\(name)”的档案创建个人云端。原家庭的记录和未同步修改不会上传到新空间。" }
            return "将创建仅你一人的云端日志，并上传“\(name)”的档案和全部 \(store.book.logs.count) 条本机记录。之后可在新设备登录恢复。"
            if isBound { return "切换空间后，当前档案和记录仍保留在原空间，不会上传到目标空间。" }
            return "将清除此设备上所有空间的档案、记录和计时。请确认已导出备份，此操作无法撤销。"
        recovery: String = "",
        personal: Bool = false,
        selectedFamily: String? = nil
        let target = sync.endpoint ?? (endpoint ?? trimmedEndpoint).trimmingCharacters(in: .whitespacesAndNewlines)
                    recovery: recovery,
                    personal: personal,
                    selectedFamily: selectedFamily
                if action == "login", reply.family == nil {
                    families = reply.families ?? []
                    if families.isEmpty { alertText = "该账号没有可访问的云端空间。"; self.password = "" }
                    return
                }
                families = []
                if reply.family != nil { await store.syncNow() }
            store.resetStart()
            store.accountAuthenticated = false
            store.accountName = nil