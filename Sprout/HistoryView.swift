import SwiftUI

func period(_ days: Int, ending date: Date = .now) -> DateInterval {
    let cal = Calendar.current
    let end = cal.dateInterval(of: .day, for: date)!.end
    return DateInterval(start: days == 0 ? .distantPast : cal.date(byAdding: .day, value: -days, to: end)!, end: end)
}

struct HistoryView: View {
    @Environment(SproutStore.self) private var store
    let category: LogKind
    @State var range = 0
    @State var day: Date?
    @State var feeding: LogKind?
    @State private var compose: LogKind?
    @State private var calendar = false

    var body: some View {
        let interval = day.map { period(1, ending: $0) } ?? period(range)
        let logs = store.book.logs.filter { $0.kind.category == category.category && (feeding == nil || $0.kind == feeding) && $0.matches(interval) }
        ScrollView {
            VStack(spacing: 14) {
                HStack {
                    let ranges = [(0, "全部"), (7, "近 7 天"), (30, "近 30 天")]
                    Segments(selection: $range, options: day == nil ? ranges : ranges + [(1, "单日")])
                        .onChange(of: range) { if range != 1 { day = nil } }
                    Button { calendar = true } label: { Image(systemName: "calendar").circleButton() }.accessibilityLabel("选择日期")
                }
                if let day { Text(day.label("yyyy年M月d日 EEEE")).font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline)) }
                if category.category == .bottle {
                    Segments(selection: $feeding, options: [(nil, "全部喂养"), (.bottle, "奶瓶"), (.nurse, "亲喂")])
                }
                if logs.isEmpty {
                    category.art(68).padding(.top, 38)
                    Text(range == 0 ? "还没有\(category.categoryName)记录" : "该时间段没有记录").font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline))
                    addButton
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(logs) { log in LogRow(log: log) }
                    }
                }
            }.padding(.horizontal, 20).padding(.bottom, 20)
        }.background(Color.paper).navigationTitle(category.categoryName + "历史").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .primaryAction) { addButton } }
            .sheet(item: $compose) { LogEditor(kind: $0, day: day) }
            .sheet(isPresented: $calendar) { DayPicker(day: day ?? .now) { day = $0; range = 1 } }
    }
    @ViewBuilder var addButton: some View {
        if category.category == .bottle && feeding == nil {
            Menu("记一笔") { Button("奶瓶") { compose = .bottle }; Button("亲喂") { compose = .nurse } }
        } else { Button("记一笔") { compose = feeding ?? category } }
    }
}

struct LogRow: View {
    let log: CareLog
    var diaryDay: Date?
    @Environment(\.dynamicTypeSize) private var type

    private var detail: String {
        guard let end = log.end else { return log.kind == .stool ? "" : log.detail }
        let day = diaryDay ?? log.date
        let startDay = Calendar.current.isDate(log.date, inSameDayAs: day) ? "" : log.date.day + "开始，"
        let endDay = Calendar.current.isDate(end, inSameDayAs: day) ? "" : end.day + " "
        return startDay + "至 " + endDay + end.time
    }

    var body: some View {
        let stacked = type >= .xxLarge
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        NavigationLink { DetailView(id: log.id, showHistory: diaryDay != nil) } label: {
            HStack(spacing: 10) {
                layout {
                    VStack(alignment: .leading, spacing: 3) {
                        if diaryDay == nil { Text(log.date.day).font(.custom("LXGW975YuanSC-400W", size: 12, relativeTo: .caption)).foregroundStyle(Color.sub) }
                        Text(log.date.time).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    }.frame(minWidth: 46, alignment: .leading)
                    HStack(spacing: 10) {
                        log.kind.art(44)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(log.kind.rawValue).font(.custom("LXGW975YuanSC-700W", size: 17, relativeTo: .headline)).fixedSize()
                            if !detail.isEmpty { Text(detail).font(.custom("LXGW975YuanSC-400W", size: 13, relativeTo: .footnote)).foregroundStyle(Color.sub) }
                        }
                    }
                    if !stacked { Spacer(minLength: 0) }
                    Text(log.summary).font(.subheadline.weight(.semibold)).monospacedDigit()
                        .multilineTextAlignment(stacked ? .leading : .trailing)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Chevron()
            }.foregroundStyle(Color.ink).padding(.horizontal, 16).padding(.vertical, 14).page().contentShape(Rectangle())
        }.buttonStyle(Press()).accessibilityElement(children: .combine)
    }
}

struct DetailView: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    var showHistory = true
    @State private var editing = false
    @State private var copy = false
    @State private var delete = false
    @State private var failed = false
    var body: some View {
        if let log = store.book.logs.first(where: { $0.id == id }) {
            ScrollView {
                VStack(spacing: 18) {
                    HStack(spacing: 14) {
                        log.kind.art(68)
                        if log.kind == .stool { Text(log.summary).font(.custom("LXGW975YuanSC-700W", size: 22, relativeTo: .title2)) }
                        else { Reading(value: log.summary) }
                        Spacer(minLength: 0)
                    }.foregroundStyle(Color.ink).padding(.vertical, 8)
                    VStack(spacing: 16) {
                        LabeledContent(log.end == nil ? "时间" : "开始", value: log.date.label("yyyy年M月d日 HH:mm"))
                        if let end = log.end { LabeledContent("结束", value: end.label("yyyy年M月d日 HH:mm")) }
                        if !log.detail.isEmpty && log.kind != .stool { LabeledContent("补充", value: log.detail) }
                        if !log.note.isEmpty { LabeledContent("备注", value: log.note) }
                        if let revision = store.book.sync.confirmed[id] {
                            LabeledContent("记录人", value: revision.createdBy)
                            LabeledContent("上次修改", value: revision.updatedBy)
                        }
                        if showHistory {
                            NavigationLink { HistoryView(category: log.kind.category) } label: {
                                HStack { Text("查看" + log.kind.categoryName + "历史"); Spacer(); Chevron() }.frame(minHeight: 44)
                            }
                        }
                    }.foregroundStyle(Color.ink, Color.sub).padding(18).page()
                    Button("复制为新记录") { copy = true; editing = true }.frame(minHeight: 44)
                    Button("删除记录", role: .destructive) { delete = true }.frame(minHeight: 44)
                }.padding(20).padding(.bottom, 32)
            }.safeAreaInset(edge: .bottom, spacing: 0) {
                Button { copy = false; editing = true } label: { Text("编辑记录").primaryAction() }.buttonStyle(Press()).bottomBar()
            }.background(Color.paper).navigationTitle(log.kind.rawValue + "详情").navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $editing) { LogEditor(kind: log.kind, original: log, copy: copy) }
                .confirmationDialog("删除 \(log.date.day) \(log.date.time) 的\(log.kind.rawValue)记录？\(store.book.sync.active ? "同步后所有家庭成员都将看不到此记录。" : "")", isPresented: $delete, titleVisibility: .visible) {
                    Button("确认删除", role: .destructive) {
                        do {
                            try store.save { book in
                                guard book.canChange(id) else { throw CocoaError(.fileWriteUnknown) }
                                book.delete(id)
                            }
                            dismiss(); store.notice = "已删除"
                        }
                        catch { failed = true }
                    }
                    Button("取消", role: .cancel) {}
                }.saveAlert($failed)
        } else { ContentUnavailableView("记录已不存在", systemImage: "book.closed") }
    }
}
