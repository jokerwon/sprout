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
                Button("备份原档案和记录") {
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
                        Text(log.summary).font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub)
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


struct ArchiveSections: View {
    @Environment(SproutStore.self) private var store
    var body: some View {
        if let original = store.book.sync.personal {
            Section("原本机档案 · 未上传") {
                NavigationLink("查看和导出原记录（\(original.logs.count) 条）") { PersonalArchiveView(personal: original) }
            }
        }
        ForEach(store.book.otherSpaces.keys.sorted(), id: \.self) { id in
            if let copy = store.book.otherSpaces[id], copy.sync.inactive == true {
                NavigationLink("已停止同步：\(copy.profile?.nickname ?? "宝宝") · \(copy.logs.count) 条") {
                    PersonalArchiveView(personal: PersonalJournal(profile: copy.profile, logs: copy.logs, timers: copy.timers))
                }
            }
        }
    }
}

struct AccountSettingsView: View {
    @Environment(SproutStore.self) private var store
    @State private var flow: AccountFlow?
    @State private var confirmLogout = false
    @State private var failure = ""
    private var sync: SyncMetadata { store.book.sync }

    var body: some View {
        List {
            Section {
                if let user = store.accountName { Label(user, systemImage: "person.crop.circle") }
                if store.needsLogin { Button("重新登录原档案") { flow = .resume } }
                else if store.accountName == nil { Button("登录或注册") { flow = .login } }
                Button("使用恢复码重置密码") { flow = .recover }
            } footer: { Text(sync.endpoint ?? "登录不会自动上传本机记录。") }
            if sync.familyID != nil { ConflictList() }
            Section {
                Text(store.syncSummary)
                if sync.active && !store.needsLogin {
                    if !store.syncMessage.isEmpty && store.syncSummary != store.syncMessage { Text(store.syncMessage).font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)) }
                    Button("立即同步") { Task { await store.syncNow() } }.disabled(store.syncing)
                }
                if sync.familyID == nil || (sync.active && sync.familyKind == .shared) {
                    Button(sync.familyID == nil ? "开启云端同步" : "使用个人云端") { flow = .personal }
                }
                if store.accountName != nil || sync.familyID != nil { Button("切换档案") { flow = .choose } }
            } header: { Text(sync.familyKind == .shared ? "家庭同步" : "个人同步") }
            footer: { Text("不同档案的记录分开保存，切换时不会合并。") }
            if sync.active && sync.familyKind == .personal && !store.needsLogin {
                Section { EndSharingButton(action: "close", title: "关闭个人云端") }
            }
            if store.accountName != nil {
                Section {
                    Button("退出登录", role: .destructive) { confirmLogout = true }.disabled(store.syncing)
                } footer: { Text("仅退出这台设备，不会退出家庭。需要清除记录时，请前往数据管理。") }
            }
            if !failure.isEmpty { Text(failure).foregroundStyle(.red) }
        }
        .scrollContentBackground(.hidden).background(Color.paper).navigationTitle("账号与同步")
        .sheet(item: $flow) { AccountView(flow: $0) }
        .confirmationDialog("退出登录？", isPresented: $confirmLogout, titleVisibility: .visible) {
            Button("保留本机记录并退出", role: .destructive) {
                Task {
                    do { _ = try await store.familyAction("logout"); failure = "" }
                    catch { failure = "退出失败。\(error.localizedDescription)" }
                }
            }
        } message: { Text("\(store.book.syncStatus)退出后同步暂停，记录仍可在此设备查看。重新登录原账号后可继续同步。") }
    }
}

struct FamilyView: View {
    @Environment(\.dynamicTypeSize) private var type
    @Environment(SproutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var flow: AccountFlow?
    @State private var failure = ""
    private var sync: SyncMetadata { store.book.sync }
    private var owner: Bool { sync.owner != nil && sync.owner == sync.memberID }

    private var sharing: Bool { sync.active && sync.familyKind == .shared }

    var body: some View {
        List {
            if sync.inactive == true {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(store.syncSummary, systemImage: "internaldrive").heading()
                        Text("原有记录仍可查看和导出。新记录只保存在这台设备上，不会上传到其他家庭。")
                            .font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)).lineSpacing(4).foregroundStyle(Color.sub)
                    }.padding(.vertical, 4)
                    Button("继续本机记录") { dismiss() }
                    Button("切换档案") { flow = .choose }
                    NavigationLink("查看和导出本机记录") { DataManagementView() }
                }
            } else if sharing {
                Section {
                    NavigationLink { AccountSettingsView() } label: {
                        SettingsLabel(icon: "person.2.fill", title: "\(store.book.profile?.nickname ?? "宝宝")的家庭",
                                      detail: store.syncSummary, showsChevron: false)
                    }
                }
                Section {
                    ForEach(sync.members ?? [], id: \.self) { member in
                        HStack {
                            Text(member == sync.memberID ? "\(member)（我）" : member).foregroundStyle(Color.ink)
                            Spacer(minLength: 8)
                            if member == sync.owner {
                                Text("创建者").font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.ink)
                                    .padding(.horizontal, 10).padding(.vertical, 4).background(Color.paper, in: Capsule()).fixedSize()
                            } else if owner && !store.needsLogin {
                                EndSharingButton(action: "remove", title: "移除", member: member)
                                    .accessibilityLabel("移除成员 \(member)")
                            }
                        }
                        .frame(minHeight: 44)
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                    if owner && !store.needsLogin {
                        Button {
                            Task {
                                do { _ = try await store.familyAction("invite"); failure = "" }
                                catch { failure = error.localizedDescription }
                            }
                        } label: { Label("邀请家人", systemImage: "person.badge.plus") }
                        .disabled(store.syncing)
                    }
                    if !failure.isEmpty { Text(failure).foregroundStyle(.red) }
                } header: { Text("家庭成员 · \(sync.members?.count ?? 0) 人") }
                footer: { Text("成员都能查看、编辑和删除记录。生成新邀请后，旧邀请码将失效。").foregroundStyle(Color.sub) }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 0) {
                        if !type.isAccessibilitySize {
                            Sunrise().frame(width: 112, height: 56).padding([.leading, .top], 20)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("和家人一起记录").font(.custom("LXGW975YuanSC-700W", size: 22, relativeTo: .title2)).foregroundStyle(Color.ink)
                            Text("宝宝几点喝了奶、睡了多久，家人都能查看和记录。")
                                .font(.custom("LXGW975YuanSC-400W", size: 15, relativeTo: .subheadline)).lineSpacing(4).foregroundStyle(Color.sub)
                            Button { flow = .invite } label: {
                                Text("邀请家人").primaryAction()
                            }.buttonStyle(Press()).padding(.top, 8)
                        }.padding(20)
                    }.fixedSize(horizontal: false, vertical: true).listRowInsets(EdgeInsets())
                }
            }
            Section {
                if store.needsLogin {
                    Button { flow = .resume } label: { Label("重新登录", systemImage: "person.crop.circle") }
                }
                Button { flow = .join } label: {
                    Label(sharing ? "加入其他家庭" : "用邀请码加入家庭", systemImage: "envelope.open")
                }
                if sync.active {
                    Button { flow = .choose } label: { Label("切换档案", systemImage: "arrow.left.arrow.right") }
                }
            }
            if sharing && !store.needsLogin {
                Section { EndSharingButton(action: owner ? "close" : "leave", title: owner ? "关闭家庭共享" : "退出家庭") }
            }
        }
        .listSectionSpacing(24)
        .contentMargins(.top, 16, for: .scrollContent)
        .scrollContentBackground(.hidden).background(Color.paper).navigationTitle("家庭共享")
        .sheet(item: $flow) { AccountView(flow: $0) }
    }
}

private struct EndSharingButton: View {
    @Environment(SproutStore.self) private var store
    let action: String
    let title: String
    var member = ""
    @State private var confirm = false
    @State private var failure = ""
    private var detail: String {
        switch action {
        case "remove": "移除 \(member) 后，对方将不能继续同步。其他设备上的历史副本无法远程抹除。"
        case "leave": "退出后只有本机副本能继续查看。其他成员不受影响，再次加入需要新邀请。"
        default: "关闭后，所有使用此档案的设备都将停止同步。本机记录保留。此操作无法撤销。"
        }
    }
    var body: some View {
        Button(role: .destructive) { confirm = true } label: {
            Text(title).frame(minWidth: 44, minHeight: member.isEmpty ? nil : 44).contentShape(Rectangle())
        }.buttonStyle(.borderless).disabled(store.syncing)
            .confirmationDialog("\(title)？", isPresented: $confirm, titleVisibility: .visible) {
                Button(title, role: .destructive) {
                    Task {
                        do { _ = try await store.familyAction(action, member: member) }
                        catch { failure = "\(title)失败。\(error.localizedDescription)" }
                    }
                }
            } message: { Text(detail + (action == "remove" ? "" : store.book.syncStatus)) }
            .alert(failure, isPresented: Binding(get: { !failure.isEmpty }, set: { if !$0 { failure = "" } })) { Button("好") {} }
    }
}

struct InvitationView: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    var body: some View {
        NavigationStack {
            if let code = store.invitation {
                VStack(spacing: 20) {
                    Text("一起记录\(store.book.profile?.nickname ?? "宝宝")的日常").font(.custom("LXGW975YuanSC-700W", size: 22, relativeTo: .title2))
                    Text(code).font(.largeTitle.monospaced().bold()).textSelection(.enabled)
                    Button(copied ? "已复制" : "复制邀请码") { UIPasteboard.general.string = code; copied = true }
                    ShareLink(item: "打开稚芽，选择“加入家庭”，使用自己的账号加入。\n邀请码：\(code)\n服务器：\(store.book.sync.endpoint ?? "")") {
                        Label("分享邀请", systemImage: "square.and.arrow.up").primaryAction()
                    }
                    Text("邀请码仅可使用一次，请只分享给信任的家人。重新生成后旧码失效。")
                        .font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub)
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.paper).navigationTitle("邀请家人")
                    .toolbar { Button("完成") { dismiss() } }
            }
        }.presentationDetents([.medium, .large])
    }
}
