import SwiftUI

struct RecordView: View {
    let profile: BabyProfile
    @Environment(SproutStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var compose: LogKind?
    @State private var selected: Date?
    @State private var calendar = false

    var body: some View {
        GeometryReader { geo in
            TimelineView(.everyMinute) { context in
                let now = context.date
                let day = selected ?? now
                let interval = Calendar.current.dateInterval(of: .day, for: day)!
                let events = store.book.logs.filter { $0.matches(interval) }
                ScrollView {
                    VStack(spacing: 0) {
                        MeadowHeader(profile: profile, now: now)
                            .frame(height: geo.safeAreaInsets.top + 139)
                        VStack(alignment: .leading, spacing: 22) {
                            if store.book.sync.familyID != nil {
                                NavigationLink { FamilyView() } label: {
                                    Label(store.book.sync.inactive == true ? "共享已停止 · 查看本机副本" : store.book.syncStatus,
                                          systemImage: "person.2.fill").font(.footnote)
                                }
                            }
                            LatestPage(now: now)
                            if let start = store.book.timer {
                                Button { compose = .sleep } label: {
                                    HStack {
                                        LogKind.sleep.art(36)
                                        Text("睡眠计时").bold()
                                        Text(start, style: .timer).monospacedDigit()
                                        Text("结束").font(.subheadline.bold())
                                    }.padding(14).background(LogKind.sleep.wash, in: RoundedRectangle(cornerRadius: 20))
                                }.buttonStyle(Press())
                            }
                            VStack(alignment: .leading, spacing: 12) {
                                Text("记一笔").heading()
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: type >= .xxLarge ? 3 : 5), spacing: 12) {
                                    ForEach(LogKind.allCases) { kind in
                                        Button { compose = kind } label: {
                                            VStack(spacing: 7) {
                                                kind.art(43).frame(maxWidth: .infinity, minHeight: 60)
                                                    .background(kind.wash, in: RoundedRectangle(cornerRadius: 20))
                                                Text(kind.rawValue).font(.subheadline.weight(.medium))
                                            }.contentShape(Rectangle())
                                        }.buttonStyle(Press()).accessibilityLabel("记录" + kind.rawValue)
                                    }
                                }
                            }
                            VStack(spacing: 7) {
                                HStack {
                                    Text(day.day + "记录").heading()
                                    Spacer()
                                    if selected != nil { Button("今天") { selected = nil }.foregroundStyle(Color.leaf) }
                                    Button { calendar = true } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: "calendar")
                                            Text(day.label("M月d日"))
                                        }.font(.subheadline.weight(.medium)).foregroundStyle(Color.leaf).frame(minHeight: 44)
                                    }.accessibilityLabel("选择日期，" + day.day)
                                }
                                if events.isEmpty {
                                    VStack(spacing: 7) {
                                        Text(day.day + "还没有记录").font(.headline)
                                        Text("点上面的图标，记下第一笔吧。").font(.subheadline).foregroundStyle(Color.sub)
                                    }.frame(maxWidth: .infinity).padding(.vertical, 25).page()
                                } else {
                                    LazyVStack(spacing: 0) {
                                        ForEach(events) { log in
                                            LogRow(log: log, date: false)
                                            if log.id != events.last?.id { Divider().padding(.leading, 62) }
                                        }
                                    }.padding(.horizontal, 16).page()
                                }
                            }
                        }.padding(.horizontal, geo.size.width < 370 ? 14 : 20).padding(.bottom, 28)
                    }
                }.ignoresSafeArea(edges: .top)
            }
        }
        .background(Color.paper).foregroundStyle(Color.ink).toolbar(.hidden, for: .navigationBar)
        .sheet(item: $compose) { kind in
            LogEditor(kind: kind, day: selected)
        }
        .sheet(isPresented: $calendar) {
            DayPicker(day: selected ?? .now) { selected = Calendar.current.isDateInToday($0) ? nil : $0 }
        }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("-bottle") { compose = .bottle } }
        #endif
    }
}

private struct LatestPage: View {
    @Environment(SproutStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    let now: Date

    var body: some View {
        let columns = type >= .xxLarge ? 1 : 2
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            let kinds: [LogKind] = [.bottle, .sleep, .stool, .weight]
            ForEach(0..<(4 / columns), id: \.self) { row in
                if row > 0 { Color.rule.frame(height: 1).gridCellColumns(columns * 2 - 1) }
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        if column > 0 { Color.rule.frame(width: 1).padding(.vertical, 13).gridCellUnsizedAxes(.vertical) }
                        let kind = kinds[row * columns + column]
                        let last = store.book.logs.first { $0.kind.category == kind }
                        NavigationLink { HistoryView(category: kind) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 5) {
                                    (last?.kind ?? kind).art(23)
                                    Text("上次" + kind.categoryName).font(.subheadline.weight(.medium))
                                    Spacer(minLength: 1)
                                    Chevron()
                                }
                                if let last {
                                    Text(reading(last)).font(.title3.bold()).monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
                                    Text(caption(last)).foregroundStyle(Color.sub).font(.footnote).lineLimit(1).minimumScaleFactor(0.8)
                                } else {
                                    Text("还没有记录").foregroundStyle(Color.sub).font(.body).frame(minHeight: 37)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 15).padding(.vertical, 13)
                            .contentShape(Rectangle())
                        }.buttonStyle(Press()).accessibilityElement(children: .combine).accessibilityHint("查看" + kind.categoryName + "历史")
                    }
                }
            }
        }.page()
    }
    private func reading(_ item: CareLog) -> String {
        switch item.kind {
        case .weight: item.summary
        case .sleep: item.moment.day + " " + item.moment.time
        default: item.date.ago(now)
        }
    }
    private func caption(_ item: CareLog) -> String {
        switch item.kind {
        case .weight: item.date.day + " " + item.date.time + " 测量"
        case .stool: item.date.time + (item.detail.isEmpty ? "" : " · " + item.detail)
        case .sleep: "睡了 " + item.summary
        default: item.date.time + " · " + item.kind.rawValue + " " + item.summary
        }
    }
}

struct DayPicker: View {
    @Environment(\.dismiss) var dismiss
    @State var day: Date
    var choose: (Date) -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                DatePicker("日期", selection: $day, in: ...Date.now, displayedComponents: .date)
                    .datePickerStyle(.graphical).padding()
            }.navigationTitle("选择日期").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("查看") { choose(day); dismiss() } }
                }
        }.presentationDetents([.height(470), .large])
    }
}
