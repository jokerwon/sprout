import SwiftUI

struct ProfileView: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var nickname: String
    @State private var birthDate: Date
    @State private var showPrivacy = false
    @State private var flow: AccountFlow?
    @State private var failed = false
    @State private var discard = false
    @State private var error = ""
    @FocusState private var typing: Bool
    let profile: BabyProfile?

    init(profile: BabyProfile? = nil) {
        self.profile = profile
        _nickname = State(initialValue: profile?.nickname ?? "")
        _birthDate = State(initialValue: profile?.birthDate ?? .now)
    }
    private var changed: Bool { profile.map { $0.nickname != nickname || $0.birthDate != birthDate } ?? false }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if profile == nil {
                            Image(decorative: "Meadow").resizable().frame(height: geo.size.width * 0.62)
                                .overlay(alignment: .leading) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("稚芽").font(.system(size: 37, weight: .bold))
                                        Text("S P R O U T").font(.caption.bold())
                                    }.foregroundStyle(Color.ink).padding(.leading, 30)
                                }
                        }
                        VStack(alignment: .leading, spacing: 22) {
                            if profile == nil {
                                VStack(alignment: .leading, spacing: 9) {
                                    Text("从认识宝宝开始").font(.title.bold())
                                    Text("记下每一次喂奶、排便、睡眠和称重。\n下次想知道是什么时候，翻开就能看见。")
                                        .font(.subheadline).lineSpacing(4).foregroundStyle(Color.sub).fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            VStack(spacing: 0) {
                                HStack {
                                    Text("宝宝昵称")
                                    TextField("例如：小芽", text: $nickname).multilineTextAlignment(.trailing)
                                        .focused($typing).submitLabel(.done).onSubmit { typing = false }
                                }.frame(minHeight: 60)
                                Divider()
                                DatePicker("出生日期", selection: $birthDate, in: ...Date.now, displayedComponents: .date).frame(minHeight: 62)
                            }.padding(.horizontal, 18).page(20)
                            if !error.isEmpty { Text(error).font(.callout).foregroundStyle(.red) }
                            if profile == nil {
                                Button { showPrivacy = true } label: {
                                    HStack(alignment: .top, spacing: 9) {
                                        Image(systemName: "lock.fill").foregroundStyle(Color.leaf)
                                        Text("个人模式无需注册，记录保存在本机。\n稚芽只记录事实，不做医疗判断。")
                                            .multilineTextAlignment(.leading).lineSpacing(4)
                                        Spacer(); Chevron()
                                    }.font(.footnote).foregroundStyle(Color.sub).frame(minHeight: 44).contentShape(Rectangle())
                                }.buttonStyle(Press()).accessibilityHint("查看隐私说明")
                            }
                            Button { save() } label: { Text(profile == nil ? "开始记录" : "保存修改").primaryAction() }.buttonStyle(Press())
                            if profile == nil {
                                RestoreButton().frame(maxWidth: .infinity, minHeight: 44)
                                Button("收到邀请？加入家庭") { flow = .join }.frame(maxWidth: .infinity, minHeight: 44)
                                Button(store.accountName == nil ? "已有账号？登录" : "查看云端档案") { flow = .login }
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                        }.padding(.horizontal, 24).padding(.vertical, 28)
                    }
                }.ignoresSafeArea(edges: profile == nil ? .top : []).scrollDismissesKeyboard(.interactively)
            }.background(Color.paper).foregroundStyle(Color.ink)
                .navigationTitle(profile == nil ? "" : "宝宝档案").navigationBarTitleDisplayMode(.inline)
                .toolbar(profile == nil ? .hidden : .visible, for: .navigationBar)
                .toolbar {
                    if profile != nil {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { if changed { discard = true } else { dismiss() } } }
                    }
                }
                .confirmationDialog("要放弃更改吗？", isPresented: $discard, titleVisibility: .visible) {
                    Button("放弃更改", role: .destructive) { dismiss() }; Button("继续编辑", role: .cancel) {}
                }
        }.interactiveDismissDisabled(changed).sheet(isPresented: $showPrivacy) { PrivacyView() }.saveAlert($failed)
            .sheet(item: $flow) { AccountView(flow: $0) }
    }
    private func save() {
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...30).contains(name.count) else { error = "请填写 1 至 30 个字的昵称。"; typing = true; return }
        do {
            try store.save { $0.profile = BabyProfile(nickname: name, birthDate: Calendar.current.startOfDay(for: birthDate)) }
            if profile != nil { dismiss(); store.notice = "档案已更新" }
        } catch { failed = true }
    }
}

struct PrivacyView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("个人模式") { Text("无需账号或网络。卸载应用可能导致本机数据丢失。") }
                Section("家庭共享") { Text("主动开启后，档案和照护记录会发送到你选择的服务。请只使用可信服务。成员可以查看、编辑和删除共享记录。退出、移除成员或关闭共享不会抹除其他设备已有的副本。") }
                Section("只记事实") { Text("没有记录不代表没有发生。稚芽不提供诊断、健康评分或喂养建议。") }
                Section("由你决定") { Text("可在设置中导出或清除记录。已另存的文件需要自行保管和删除。") }
            }.scrollContentBackground(.hidden).background(Color.paper).navigationTitle("隐私与使用说明")
                .navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }.presentationDetents([.height(490), .large])
    }
}
