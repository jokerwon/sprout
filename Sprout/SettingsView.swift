import SwiftUI
import UniformTypeIdentifiers

struct SettingsLabel: View {
    let icon: String
    let title: String
    var detail = ""
    var color = Color.mint
    var showsChevron = true
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 12) {
            if !type.isAccessibilitySize {
                Image(systemName: icon).foregroundStyle(Color.ink).frame(width: 40, height: 40)
                    .background(color.opacity(0.25), in: Circle()).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline)).foregroundStyle(Color.ink)
                if !detail.isEmpty { Text(detail).font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub) }
            }
            Spacer(minLength: 0)
            if showsChevron { Chevron() }
        }.frame(minHeight: 44).contentShape(Rectangle()).multilineTextAlignment(.leading)
    }
}

struct SettingsView: View {
    @Environment(SproutStore.self) private var store
    let profile: BabyProfile
    @State private var edit = false
    @State private var privacy = false

    private var familySummary: String {
        let sync = store.book.sync
        guard sync.familyKind == .shared else { return "邀请家人或用邀请码加入" }
        guard sync.active else { return "已停止共享" }
        return sync.members.map { "\($0.count) 位家庭成员" } ?? "查看家庭成员"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Button { edit = true } label: {
                    VStack(spacing: 0) {
                        Hills().frame(height: 108)
                        HStack {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(profile.nickname).pageTitle()
                                Text(profile.birthDate.label("yyyy年M月d日出生")).font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub)
                            }
                            Spacer()
                            Text("编辑").font(.custom("LXGW975YuanSC-700W", size: 15, relativeTo: .subheadline)).padding(.horizontal, 16)
                                .padding(.vertical, 9).background(Color.paper, in: Capsule()).fixedSize()
                        }.padding(20)
                    }.multilineTextAlignment(.leading).page().contentShape(Rectangle())
                }.accessibilityHint("编辑宝宝档案")
                VStack(spacing: 16) {
                    NavigationLink { AccountSettingsView() } label: {
                        SettingsLabel(icon: "person.crop.circle", title: "账号与同步",
                                      detail: "\(store.accountName ?? "未登录") · \(store.syncSummary)", color: .apricot)
                    }
                    NavigationLink { FamilyView() } label: {
                        SettingsLabel(icon: "person.2.fill", title: "家庭共享", detail: familySummary)
                    }
                    NavigationLink { DataManagementView() } label: {
                        SettingsLabel(icon: "internaldrive", title: "数据管理", color: .peach)
                    }
                    Button { privacy = true } label: {
                        SettingsLabel(icon: "hand.raised", title: "隐私与使用说明", color: .lavender)
                    }
                }.padding(18).page()
                HStack(spacing: 6) {
                    Image(decorative: "Logo").resizable().scaledToFit().frame(width: 26, height: 24)
                    Text("稚芽").font(.custom("LXGW975YuanSC-700W", size: 16, relativeTo: .callout)).foregroundStyle(Color.actionInk)
                }.accessibilityHidden(true)
            }.padding(20).buttonStyle(Press())
        }.background(Color.paper).navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $privacy) { PrivacyView() }
            .sheet(isPresented: $edit) { ProfileView(profile: profile) }
    }
}

struct RestoreButton: View {
    @Environment(SproutStore.self) private var store
    @State private var picking = false
    @State private var reading = false
    @State private var preview: RestorePreview?
    @State private var confirming = false
    @State private var failed = false
    @State private var saveFailed = false

    var body: some View {
        Button(reading ? "正在读取备份…" : "从备份恢复") { picking = true }
            .disabled(reading)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
                guard case let .success(url) = result else { failed = true; return }
                let access = url.startAccessingSecurityScopedResource()
                reading = true
                Task {
                    defer {
                        if access { url.stopAccessingSecurityScopedResource() }
                        reading = false
                    }
                    do {
                        preview = try await Task.detached(priority: .userInitiated) {
                            try RestorePreview(data: Data(contentsOf: url, options: .mappedIfSafe))
                        }.value
                        confirming = true
                    } catch { failed = true }
                }
            }
            .alert("备份预览", isPresented: $confirming, presenting: preview) { backup in
                if store.canRestore {
                    Button("确认恢复到本机") {
                        do { try store.restore(backup) } catch { saveFailed = true }
                        preview = nil
                    }
                }
                Button("关闭", role: .cancel) { preview = nil }
            } message: { backup in
                Text(summary(backup))
            }
            .alert("无法读取备份", isPresented: $failed) {
                Button("好") {}
            } message: { Text("请选择稚芽生成的完整 JSON 文件。文件可能损坏、版本不支持或记录冲突。本机数据未更改。") }
            .saveAlert($saveFailed)
    }

    private func summary(_ backup: RestorePreview) -> String {
        var lines = [backup.profile.nickname, "备份于 \(backup.exportedAt.label("yyyy-MM-dd HH:mm"))", "共 \(backup.logs.count) 条记录"]
        if let first = backup.logs.lazy.map(\.date).min(), let last = backup.logs.first?.moment {
            lines.append("\(first.label("yyyy-MM-dd")) 至 \(last.label("yyyy-MM-dd"))")
        }
        if backup.legacy { lines.append("旧版文件未保存计时标识和已结束的计时详情。已有睡眠记录会保留。") }
        let running = backup.timers.count { $0.endedAt == nil }
        if running > 0 { lines.append("\(running) 个睡眠计时将从原开始时间继续。") }
        lines.append(store.canRestore ? "只恢复到本机，不恢复账号或家庭共享。" : "当前仅可预览。请在未建档、未登录的设备上恢复，不会覆盖或合并已有数据。")
        return lines.joined(separator: "\n")
    }
}

struct DataManagementView: View {
    @Environment(SproutStore.self) private var store
    @State private var confirmErase = false
    @State private var erase = false
    @State private var failed = false
    @State private var json = false
    @State private var confirmExport = false
    @State private var exporting = false
    @State private var document: ExportFile?
    @State private var exportError = false

    var body: some View {
        List {
            Section {
                Button("备份数据") { json = true; confirmExport = true }
                RestoreButton()
            } header: { Text("备份与恢复 · \(store.book.logs.count) 条记录") }
            footer: { Text("备份包含当前宝宝档案、记录和睡眠计时。已有档案时只能预览，不能覆盖或合并。") }
            Section {
                Button("导出 CSV 表格") { json = false; confirmExport = true }
            } header: { Text("数据导出") }
            footer: { Text("CSV 仅供查看和分析，不能用于恢复。文件包含宝宝的个人信息，请妥善保管。") }
            ArchiveSections()
            Section { Button("删除全部本机数据", role: .destructive) { confirmErase = true } }
        }.scrollContentBackground(.hidden).background(Color.paper).navigationTitle("数据管理")
            .confirmationDialog("删除档案、全部 \(store.book.logs.count) 条记录及计时？", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("继续删除", role: .destructive) { erase = true }
                Button("取消", role: .cancel) {}
            }
            .alert("删除后无法恢复", isPresented: $erase) {
                Button("取消", role: .cancel) {}
                Button("确认删除", role: .destructive) {
                    do { try store.eraseDevice() } catch { failed = true }
                }
            } message: { Text("会清除此设备上所有空间的档案、记录、未同步修改和登录信息。不会退出家庭、删除云端数据或已导出的文件。") }
            .saveAlert($failed)
            .confirmationDialog("将\(json ? "备份宝宝档案、睡眠计时" : "导出宝宝档案")和 \(store.book.logs.count) 条记录。\(store.book.outbox.isEmpty && store.book.conflicts.isEmpty ? "" : store.book.syncStatus)文件未加密，是否继续？", isPresented: $confirmExport, titleVisibility: .visible) {
                Button(json ? "确认备份" : "确认导出") {
                    do { document = try ExportFile(book: store.book, json: json); exporting = true }
                    catch { exportError = true }
                }
                Button("取消", role: .cancel) {}
            }
            .fileExporter(isPresented: $exporting, document: document, contentTypes: [json ? .json : .commaSeparatedText], defaultFilename: "稚芽-" + Date.now.label("yyyyMMdd")) { result in
                document = nil
                switch result {
                case .success: store.notice = json ? "已备份" : "已导出"
                case .failure: exportError = true
                }
            } onCancellation: { document = nil }
            .alert("导出失败", isPresented: $exportError) { Button("好") {} } message: { Text("原始记录未受影响，请重试。") }
    }
}

struct ExportFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json, .commaSeparatedText]
    let data: Data
    init(configuration: ReadConfiguration) throws {
        guard let contents = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = contents
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }

    init(book: Journal, json: Bool) throws {
        let date = Date.now
        if json {
            data = try book.exportJSON(at: date)
        } else {
            func escape(_ value: String) -> String {
                let first = value.trimmingCharacters(in: .whitespacesAndNewlines).first
                let prefix = first.map { "=+-@".contains($0) } == true ? "'" : ""
                return "\"" + prefix + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            var rows = ["昵称,出生日期,类型,时间,结束时间,数值,单位,补充,备注,录入时间,时区,导出时间,版本"]
            for item in book.logs {
                let value = item.kind == .sleep ? String(Int(item.moment.timeIntervalSince(item.date) / 60)) : item.number
                let fields = [book.profile?.nickname ?? "", book.profile?.birthDate.label("yyyy-MM-dd") ?? "", item.kind.rawValue, item.date.ISO8601Format(), item.end?.ISO8601Format() ?? "", value, item.kind.unit, item.detail, item.note, item.created.ISO8601Format(), item.timeZone, date.ISO8601Format(), String(book.version)]
                rows.append(fields.map(escape).joined(separator: ","))
            }
            data = Data(("\u{FEFF}" + rows.joined(separator: "\r\n")).utf8)
        }
    }
}
