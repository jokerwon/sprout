import SwiftUI
import UniformTypeIdentifiers

struct SettingsLabel: View {
    let icon: String
    let title: String
    let detail: String
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        HStack(spacing: 12) {
            if !type.isAccessibilitySize {
                Image(systemName: icon).foregroundStyle(Color.leaf).frame(width: 28).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(Color.ink)
                Text(detail).font(.footnote).foregroundStyle(Color.sub)
            }
        }
    }
}

struct SettingsView: View {
    @Environment(\.dynamicTypeSize) private var type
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
        List {
            Section {
                NavigationLink { AccountSettingsView() } label: {
                    SettingsLabel(icon: "person.crop.circle", title: "账号与同步",
                                  detail: "\(store.accountName ?? "未登录") · \(store.syncSummary)")
                }
            }
            Section("宝宝档案") {
                Button { edit = true } label: {
                    HStack(spacing: 12) {
                        if !type.isAccessibilitySize {
                            Image(decorative: "Meadow").resizable().frame(width: 152, height: 94)
                                .offset(x: -35, y: -14).frame(width: 56, height: 56).clipShape(Circle())
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(profile.nickname).heading()
                            Text(profile.birthDate.label("yyyy年M月d日出生")).font(.footnote).foregroundStyle(Color.sub)
                        }
                        Spacer(minLength: 0)
                        Text("编辑").font(.subheadline.weight(.medium)).foregroundStyle(Color.leaf).fixedSize()
                    }.padding(.vertical, 4)
                }
                NavigationLink { FamilyView() } label: {
                    SettingsLabel(icon: "person.2.fill", title: "家庭共享", detail: familySummary)
                }
            }
            Section {
                NavigationLink { DataManagementView() } label: {
                    Label("数据管理", systemImage: "internaldrive")
                }
                Button { privacy = true } label: {
                    Label("隐私与使用说明", systemImage: "hand.raised")
                }
            }
        }
        .foregroundStyle(Color.ink).listSectionSpacing(24)
        .contentMargins(.top, 16, for: .scrollContent)
        .scrollContentBackground(.hidden).background(Color.paper).navigationTitle("设置")
            .sheet(isPresented: $privacy) { PrivacyView() }
            .sheet(isPresented: $edit) { ProfileView(profile: profile) }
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
                Button("导出 CSV 表格") { json = false; confirmExport = true }
                Button("导出 JSON 文件") { json = true; confirmExport = true }
            } header: { Text("本机记录 · \(store.book.logs.count) 条") }
            footer: { Text("导出的文件包含宝宝的个人信息，请妥善保管。") }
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
            .confirmationDialog("将导出宝宝档案和 \(store.book.logs.count) 条记录。\(store.book.outbox.isEmpty ? "" : store.book.syncStatus)文件未加密，是否继续？", isPresented: $confirmExport, titleVisibility: .visible) {
                Button("确认导出") {
                    do { document = try ExportFile(book: store.book, json: json); exporting = true }
                    catch { exportError = true }
                }
                Button("取消", role: .cancel) {}
            }
            .fileExporter(isPresented: $exporting, document: document, contentTypes: [json ? .json : .commaSeparatedText], defaultFilename: "稚芽-" + Date.now.label("yyyyMMdd")) { result in
                document = nil
                switch result {
                case .success: store.notice = "已导出"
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
